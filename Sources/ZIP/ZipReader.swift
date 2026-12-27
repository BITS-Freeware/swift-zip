import Foundation

/// The compression method of an entry (APPNOTE 4.4.2).
public enum ZipMethod: UInt16, Sendable {
    case stored = 0
    case deflated = 8
}

/// The general-purpose flags of an entry (APPNOTE 4.4.4).
public struct ZipFlags: OptionSet, Sendable {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    /// Bit 0: the entry is encrypted (unsupported).
    public static let encrypted = ZipFlags(rawValue: 1 << 0)
    /// Bit 3: sizes live in a data descriptor after the entry's data.
    public static let dataDescriptor = ZipFlags(rawValue: 1 << 3)
    /// Bit 11: the file name and comment are UTF-8.
    public static let unicodeName = ZipFlags(rawValue: 1 << 11)
}

/// One entry of the central directory (APPNOTE 4.3.12).
public struct ZipEntry: Sendable {
    /// The entry's name, decoded per flag bit 11.
    public let name: String
    /// Uncompressed size in bytes.
    public let uncompressedSize: UInt64
    /// Compressed size in bytes.
    public let compressedSize: UInt64
    /// CRC-32 of the uncompressed data.
    public let crc32: UInt32
    /// The compression method.
    public let method: UInt16
    /// The raw general-purpose flags.
    public let flags: UInt16
    /// The raw MS-DOS modification time.
    public let dosTime: UInt16
    /// The raw MS-DOS modification date.
    public let dosDate: UInt16
    /// The external file attributes (APPNOTE 4.4.15).
    public let externalAttributes: UInt32
    /// The offset of the entry's local header from the start of the archive.
    public let localHeaderOffset: UInt64
    /// The version needed to extract (APPNOTE 4.4.4).
    public let versionNeededToExtract: UInt16
    /// The raw extra fields, in order, as (header ID, data) pairs.
    public let extraFields: [(id: UInt16, data: Data)]
    /// The extended timestamp's modification time (0x5455), in seconds since
    /// the Unix epoch, when the entry carries one. It wins over the DOS time.
    public let extendedTime: UInt32?
}

/// Reads the central directory of a ZIP archive (APPNOTE 4.3 and 4.4).
///
/// The reader reads through a `ZipSource` (a random-access source), so it
/// never loads the whole archive; the `Data` entry point is a thin wrapper.
public struct ZipReader {
    /// The archive's comment, from the end-of-central-directory record.
    public let comment: Data

    /// All entries, in central-directory order.
    public let entries: [ZipEntry]

    /// Read the whole directory from a source. Throws `ZipError` on any
    /// malformed input.
    public init(source: ZipSource) throws {
        let parsed = try ZipReader.parse(source: source)
        self.comment = parsed.comment
        self.entries = parsed.entries
        self.baseOffset = parsed.baseOffset
    }

    /// Read the whole directory from `Data`. A thin wrapper over
    /// `init(source:)`.
    public init(data: Data) throws {
        try self.init(source: ZipDataSource(data))
    }

    /// The archive's base offset: where the ZIP data starts. It is zero for
    /// ordinary archives and non-zero when the archive carries a prefix
    /// before the first local header. Entry offsets are relative to it.
    public let baseOffset: Int

    private static func parse(source: ZipSource) throws -> (comment: Data, entries: [ZipEntry], baseOffset: Int) {
        // 1. Find the end-of-central-directory record (APPNOTE 4.4.2),
        //    searching back past a comment of up to 65,535 bytes.
        let eocdOffset = try findEOCD(source)
        guard eocdOffset + 22 <= source.count else { throw ZipError.truncated }

        let diskNumber = try u16(source, eocdOffset + 4)
        let cdDisk = try u16(source, eocdOffset + 6)
        let cdEntriesOnDisk = try u16(source, eocdOffset + 8)
        var cdEntriesTotal = UInt64(try u16(source, eocdOffset + 10))
        var cdSize = UInt64(try u32(source, eocdOffset + 12))
        var cdOffset = UInt64(try u32(source, eocdOffset + 16))
        let commentLength = try u16(source, eocdOffset + 20)

        guard diskNumber == 0 && cdDisk == 0 else {
            throw ZipError.multiDiskUnsupported
        }

        // 2. The ZIP64 end-of-central-directory locator (APPNOTE 4.4.10),
        //    which sits right before the EOCD record.
        var zip64 = false
        var eocd64OffsetUsed = 0
        if cdOffset == UInt32.max || cdSize == UInt32.max
            || cdEntriesTotal == UInt64(UInt16.max) || cdEntriesOnDisk == UInt16.max {
            zip64 = true
            let locatorOffset = eocdOffset - 20
            guard locatorOffset >= 0 else { throw ZipError.truncated }
            let locatorSig = try u32(source, locatorOffset)
            guard locatorSig == 0x07064b50 else { throw ZipError.badZIP64Locator }
            let eocd64Offset = try u64(source, locatorOffset + 8)
            guard eocd64Offset + 56 <= UInt64(source.count) else { throw ZipError.truncated }
            let eocd64Sig = try u32(source, Int(eocd64Offset))
            guard eocd64Sig == 0x06064b50 else { throw ZipError.badZIP64EOCD }
            let eocd64Size = UInt64(try u64(source, Int(eocd64Offset) + 4))
            guard eocd64Size + 56 <= source.count else { throw ZipError.truncated }
            let versionMadeBy = try u16(source, Int(eocd64Offset) + 12)
            let versionNeeded = try u16(source, Int(eocd64Offset) + 14)
            guard versionNeeded >= 45 else { throw ZipError.badZIP64EOCD }
            cdSize = UInt64(try u64(source, Int(eocd64Offset) + 40))
            cdOffset = UInt64(try u64(source, Int(eocd64Offset) + 48))
            // The ZIP64 record carries the real entry count.
            cdEntriesTotal = UInt64(try u64(source, Int(eocd64Offset) + 32))
            eocd64OffsetUsed = Int(eocd64Offset)
            _ = versionMadeBy
        }

        // Check the central directory bounds without overflowing: cdOffset
        // and cdSize come from the archive and can be huge (ZIP64).
        guard cdOffset <= UInt64(source.count), cdSize <= UInt64(source.count) - cdOffset else {
            throw ZipError.truncated
        }
        // Archives can carry a prefix before the first local header (Go's
        // test-prefix.zip). The central directory's offsets are relative to
        // the start of the ZIP data, not the start of the file, so compute
        // the base the same way Go's reader does: from the end record that
        // was actually used (the ZIP64 one when the ZIP64 path was taken).
        let endRecordOffset = zip64 ? eocd64OffsetUsed : eocdOffset
        var baseOffset = endRecordOffset - Int(cdSize) - Int(cdOffset)
        guard baseOffset >= 0 else { throw ZipError.truncated }
        // Some writers give an incorrect baseOffset: if a valid central
        // directory entry sits at the raw offset with base 0, use base 0
        // (Go's reader does the same, for files like test-baddirsz.zip).
        if baseOffset > 0 {
            let rawStart = Int(cdOffset)
            if rawStart + 4 <= source.count,
               try u32(source, rawStart) == 0x02014b50 {
                baseOffset = 0
            }
        }
        let cdStart = baseOffset + Int(cdOffset)

        // 3. The comment follows the EOCD record.
        let commentStart = eocdOffset + 22
        guard commentStart + Int(commentLength) <= source.count else {
            throw ZipError.truncated
        }
        let comment = try source.read(offset: commentStart, count: Int(commentLength))

        // 4. Parse the central directory (APPNOTE 4.3.12).
        //
        // Some writers give a wrong cdSize (Go's test-baddirsz.zip), so the
        // loop reads entries until the signature stops matching or the data
        // ends, rather than trusting cdSize alone. The entry count from the
        // end-of-central-directory record caps the loop.
        var entries: [ZipEntry] = []
        var offset = cdStart
        var count = 0
        let maxEntries = Int(cdEntriesTotal)
        let dataLimit = source.count
        while offset + 46 <= dataLimit {
            let sig = try u32(source, offset)
            guard sig == 0x02014b50 else { break }
            guard count < maxEntries else { break }

            let flags = try u16(source, offset + 8)
            let method = try u16(source, offset + 10)
            let dosTime = try u16(source, offset + 12)
            let dosDate = try u16(source, offset + 14)
            let crc32 = try u32(source, offset + 16)
            var compressedSize = UInt64(try u32(source, offset + 20))
            var uncompressedSize = UInt64(try u32(source, offset + 24))
            let nameLength = Int(try u16(source, offset + 28))
            let extraLength = Int(try u16(source, offset + 30))
            let commentLen = Int(try u16(source, offset + 32))
            let versionNeeded = try u16(source, offset + 6)
            let externalAttributes = try u32(source, offset + 38)
            var localOffset = UInt64(try u32(source, offset + 42))

            let nameStart = offset + 46
            guard nameStart + nameLength + extraLength + commentLen <= dataLimit else {
                throw ZipError.truncated
            }
            let nameData = try source.read(offset: nameStart, count: nameLength)
            let extraData = try source.read(offset: nameStart + nameLength, count: extraLength)

            // 5. The extra fields (APPNOTE 4.5): ZIP64 (0x0001), extended
            //    timestamp (0x5455), Info-ZIP Unix (0x7875), Unicode path
            //    and comment (0x7075 and 0x6375).
            var extraFields: [(id: UInt16, data: Data)] = []
            var unicodePath: String?
            var extendedTime: UInt32? // modification time, seconds since epoch
            let extraSource = ZipDataSource(extraData)
            var extraOffset = 0
            while extraOffset + 4 <= extraData.count {
                let id = try u16(extraSource, extraOffset)
                let size = Int(try u16(extraSource, extraOffset + 2))
                guard extraOffset + 4 + size <= extraData.count else {
                    throw ZipError.truncated
                }
                let payloadStart = extraData.index(extraData.startIndex, offsetBy: extraOffset + 4)
                let payloadEnd = extraData.index(payloadStart, offsetBy: size)
                let payload = extraData.subdata(in: payloadStart..<payloadEnd)
                extraFields.append((id, payload))
                if id == 0x0001 {
                    // ZIP64: uncompressed, compressed, then local offset,
                    // each present only when the 32-bit value is maxed.
                    var p = 0
                    if uncompressedSize == UInt32.max && p + 8 <= payload.count {
                        uncompressedSize = try u64(ZipDataSource(payload), p); p += 8
                    }
                    if compressedSize == UInt32.max && p + 8 <= payload.count {
                        compressedSize = try u64(ZipDataSource(payload), p); p += 8
                    }
                    if localOffset == UInt32.max && p + 8 <= payload.count {
                        localOffset = try u64(ZipDataSource(payload), p); p += 8
                    }
                } else if id == 0x5455 && size >= 1 {
                    // Extended timestamp (Info-ZIP): a flags byte, then the
                    // times that are present, in order modification, access,
                    // creation, each 4 bytes little-endian (seconds since
                    // 1970). The modification time wins over the DOS time.
                    let tsFlags = payload[payload.startIndex]
                    var p = 1
                    if tsFlags & 0x01 != 0 && p + 4 <= payload.count {
                        let start = payload.index(payload.startIndex, offsetBy: p)
                        var secs: UInt32 = 0
                        for i in 0..<4 {
                            secs |= UInt32(payload[payload.index(start, offsetBy: i)]) << (8 * UInt32(i))
                        }
                        extendedTime = secs
                        p += 4
                    }
                    if tsFlags & 0x02 != 0 { p += 4 } // access time
                    if tsFlags & 0x04 != 0 { p += 4 } // creation time
                } else if id == 0x7875 && size >= 1 {
                    // Info-ZIP Unix (0x7875): version (1 byte). Version 1 is
                    // followed by a type flag (1), then UID (2), GID (2), and
                    // mode (4), all little-endian. Version 0 has no payload.
                    // Kept in extraFields; the external attributes carry the
                    // same mode.
                    let version = payload[payload.startIndex]
                    if version == 1 {
                        guard size >= 10 else { throw ZipError.badExtraField }
                    }
                } else if id == 0x7075 {
                    // Unicode path (Info-ZIP): version (2 bytes), CRC32 of
                    // the local header name, Unicode path UTF-8.
                    guard size >= 6 else { throw ZipError.truncated }
                    let nameCRC = try u32(ZipDataSource(payload), 2)
                    let pathStart = payload.index(payload.startIndex, offsetBy: 6)
                    let pathData = payload.subdata(in: pathStart..<payload.endIndex)
                    if let s = String(data: pathData, encoding: .utf8) {
                        unicodePath = s
                    }
                    _ = nameCRC // checked against the local header in M2
                } else if id == 0x6375 {
                    // Unicode comment: version, CRC32 of the comment, then
                    // the UTF-8 comment. Stored for M2's comment checks.
                    guard size >= 6 else { throw ZipError.truncated }
                }
                extraOffset += 4 + size
            }

            let name = try decodeName(nameData, flags: flags, unicodePath: unicodePath)

            entries.append(ZipEntry(
                name: name,
                uncompressedSize: uncompressedSize,
                compressedSize: compressedSize,
                crc32: crc32,
                method: method,
                flags: flags,
                dosTime: dosTime,
                dosDate: dosDate,
                externalAttributes: externalAttributes,
                localHeaderOffset: localOffset,
                versionNeededToExtract: versionNeeded,
                extraFields: extraFields,
                extendedTime: extendedTime
            ))

            offset = nameStart + nameLength + extraLength + commentLen
            count += 1
            guard count <= 1_000_000 else { throw ZipError.tooManyEntries }
        }

        _ = cdEntriesTotal
        _ = cdEntriesOnDisk
        return (comment, entries, baseOffset)
    }

    /// Decode a name per flag bit 11 (APPNOTE 4.4.2.2 and 4.6.13). When a
    /// Unicode path extra field (0x7075) is present, its path wins.
    private static func decodeName(_ data: Data, flags: UInt16, unicodePath: String?) throws -> String {
        if let unicodePath {
            return unicodePath
        }
        if flags & (1 << 11) != 0 {
            guard let s = String(data: data, encoding: .utf8) else {
                throw ZipError.badUTF8Name
            }
            return s
        }
        // Code page 437 otherwise.
        return CodePage437.decode([UInt8](data))
    }

    /// Find the end-of-central-directory record, searching back past a
    /// comment of up to 65,535 bytes (APPNOTE 4.4.2).
    ///
    /// The comment length in the record is trusted but not required to
    /// match the bytes that follow: some writers (Info-ZIP among them)
    /// leave a trailing byte or write a short length, and readers such as
    /// Go's take whatever remains as the comment. But a record whose stated
    /// comment length exceeds the remaining bytes is a truncated comment,
    /// and the archive is rejected rather than the record skipped past
    /// (Go's issue 66869): a hidden earlier record must not win.
    private static func findEOCD(_ source: ZipSource) throws -> Int {
        let minSize = 22
        guard source.count >= minSize else { throw ZipError.truncated }
        var offset = source.count - minSize
        let limit = max(0, source.count - minSize - 65_535)
        while offset >= limit {
            if try u32(source, offset) == 0x06054b50 {
                let commentLength = try u16(source, offset + 20)
                guard Int(commentLength) <= source.count - offset - 22 else {
                    throw ZipError.noEOCD
                }
                return offset
            }
            offset -= 1
        }
        throw ZipError.noEOCD
    }

    // MARK: - Little-endian reads

    private static func u16(_ source: ZipSource, _ offset: Int) throws -> UInt16 {
        let d = try source.read(offset: offset, count: 2)
        return UInt16(d[d.startIndex]) | (UInt16(d[d.index(after: d.startIndex)]) << 8)
    }

    private static func u32(_ source: ZipSource, _ offset: Int) throws -> UInt32 {
        let d = try source.read(offset: offset, count: 4)
        var value: UInt32 = 0
        for i in 0..<4 {
            value |= UInt32(d[d.index(d.startIndex, offsetBy: i)]) << (8 * UInt32(i))
        }
        return value
    }

    private static func u64(_ source: ZipSource, _ offset: Int) throws -> UInt64 {
        let d = try source.read(offset: offset, count: 8)
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(d[d.index(d.startIndex, offsetBy: i)]) << (8 * UInt64(i))
        }
        return value
    }
}

/// Errors the reader throws.
public enum ZipError: Error, CustomStringConvertible {
    case truncated
    case noEOCD
    case multiDiskUnsupported
    case badZIP64Locator
    case badZIP64EOCD
    case badCentralDirectory
    case badExtraField
    case badUTF8Name
    case badLocalHeader
    case localHeaderMismatch
    case sizeMismatch
    case crcMismatch
    case unsupportedMethod(UInt16)
    case limitExceeded(String)
    case overlap(String, String)
    case tooManyEntries

    public var description: String {
        switch self {
        case .truncated: return "archive ends in the middle of a record"
        case .noEOCD: return "no end-of-central-directory record found"
        case .multiDiskUnsupported: return "multi-disk archives are not supported"
        case .badZIP64Locator: return "bad ZIP64 end-of-central-directory locator"
        case .badZIP64EOCD: return "bad ZIP64 end-of-central-directory record"
        case .badCentralDirectory: return "bad central directory header signature"
        case .badExtraField: return "bad extra field"
        case .badUTF8Name: return "file name is not valid UTF-8"
        case .badLocalHeader: return "bad local header signature"
        case .localHeaderMismatch: return "local header disagrees with the central directory"
        case .sizeMismatch: return "decompressed size does not match the central directory"
        case .crcMismatch: return "CRC does not match"
        case .unsupportedMethod(let m): return "unsupported compression method \(m)"
        case .limitExceeded(let what): return "limit exceeded: \(what)"
        case .overlap(let a, let b): return "overlapping entries: \(a) and \(b)"
        case .tooManyEntries: return "too many entries"
        }
    }
}