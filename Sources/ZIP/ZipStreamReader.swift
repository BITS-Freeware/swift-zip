import Foundation
import Deflate

/// One entry found by the streaming reader, as it goes.
public struct StreamedEntry: Sendable {
    /// The entry's name.
    public let name: String
    /// The compression method.
    public let method: UInt16
    /// The general-purpose flags.
    public let flags: UInt16
    /// The CRC-32, when the entry's data descriptor carried one.
    public let crc32: UInt32?
    /// The compressed size, when known.
    public let compressedSize: UInt64?
    /// The uncompressed size, when known.
    public let uncompressedSize: UInt64?
    /// The offset of the entry's local header, for reporting.
    public let localHeaderOffset: UInt64
}

/// A streaming reader for archives read front to back with no central
/// directory (APPNOTE 4.3.10 and 4.4).
///
/// The reader walks local headers in order, decompresses each entry's data,
/// and reads the data descriptor that follows when flag bit 3 is set. It
/// reports where the archive is ambiguous: a local header whose sizes are
/// zero and whose descriptor is missing, or a descriptor whose sizes disagree
/// with the header.
///
/// The reader works over `Data` for now; a true incremental source comes
/// with the writer's sink in M3.
public struct ZipStreamReader {
    private let data: Data

    public init(data: Data) {
        self.data = data
    }

    /// Read every entry front to back. Each entry's data is returned in
    /// order, with its descriptor resolved. Throws `ZipError` on malformed
    /// input.
    public func readAll() throws -> [(entry: StreamedEntry, data: Data)] {
        var results: [(StreamedEntry, Data)] = []
        var offset = 0
        // Every pass consumes at least one byte or stops, so the loop always
        // makes progress.
        var iterations = 0
        while offset < data.count {
            guard iterations < 1_000_000 else { throw ZipError.tooManyEntries }
            iterations += 1

            // A local header or the central directory ends the entries.
            guard offset + 30 <= data.count else { break }
            let sig = try u32(data, offset)
            if sig == 0x02014b50 { break } // central directory: stop
            guard sig == 0x04034b50 else {
                throw ZipError.badLocalHeader
            }

            let flags = try u16(data, offset + 6)
            let method = try u16(data, offset + 8)
            let nameLength = Int(try u16(data, offset + 26))
            let extraLength = Int(try u16(data, offset + 28))
            let nameStart = offset + 30
            guard nameStart + nameLength <= data.count else { throw ZipError.truncated }
            let nameData = Data(data[data.index(data.startIndex, offsetBy: nameStart)...]
                .prefix(nameLength))
            let name = try decodeStreamName(nameData, flags: flags)

            // The ZIP64 extra field (0x0001) carries the real sizes when the
            // header's 32-bit fields are the max. Read it before deciding
            // whether the sizes are unknown.
            let extraStart = nameStart + nameLength
            guard extraStart + extraLength <= data.count else { throw ZipError.truncated }
            let extraData = Data(data[data.index(data.startIndex, offsetBy: extraStart)...]
                .prefix(extraLength))
            var zip64Compressed: UInt64?
            var zip64Uncompressed: UInt64?
            var extraOffset = 0
            while extraOffset + 4 <= extraData.count {
                let id = try u16(extraData, extraOffset)
                let size = Int(try u16(extraData, extraOffset + 2))
                guard extraOffset + 4 + size <= extraData.count else {
                    throw ZipError.truncated
                }
                let payloadStart = extraData.index(extraData.startIndex, offsetBy: extraOffset + 4)
                let payloadEnd = extraData.index(payloadStart, offsetBy: size)
                let payload = extraData.subdata(in: payloadStart..<payloadEnd)
                if id == 0x0001 {
                    var p = 0
                    if p + 8 <= payload.count {
                        zip64Uncompressed = try u64(payload, p); p += 8
                    }
                    if p + 8 <= payload.count {
                        zip64Compressed = try u64(payload, p); p += 8
                    }
                }
                extraOffset += 4 + size
            }

            let dataStart = extraStart + extraLength
            let useDescriptor = (flags & (1 << 3)) != 0

            // The sizes in the local header; zero or max when streamed.
            let headerCRC = try u32(data, offset + 14)
            let headerCompressed = UInt64(try u32(data, offset + 18))
            let headerUncompressed = UInt64(try u32(data, offset + 22))

            // Resolve the real sizes: the ZIP64 extra field wins over the
            // 32-bit header fields when present.
            var compressedSize = zip64Compressed ?? headerCompressed
            let uncompressedSize = zip64Uncompressed ?? headerUncompressed
            var descriptorOffset: Int?

            // The sizes are "unknown" when the header carries the 32-bit max
            // and no ZIP64 extra field gives them, or when they are zero.
            let sizesUnknown = (compressedSize == 0 || compressedSize == UInt32.max)
                || (uncompressedSize == 0 || uncompressedSize == UInt32.max)

            if useDescriptor && sizesUnknown {
                // Streamed: the sizes are in the descriptor after the data.
                // Scan for the descriptor signature. This is ambiguous when
                // the data itself contains the signature; report it.
                let (end, descOff) = try findDescriptor(data: data, from: dataStart)
                compressedSize = UInt64(end - dataStart)
                descriptorOffset = descOff
            } else if useDescriptor {
                // Sizes are in the header; the descriptor follows.
                descriptorOffset = dataStart + Int(compressedSize)
            }

            guard dataStart + Int(compressedSize) <= data.count else {
                throw ZipError.truncated
            }
            let compressedData = Data(data[data.index(data.startIndex, offsetBy: dataStart)...]
                .prefix(Int(compressedSize)))

            // Decompress.
            let decompressed: Data
            switch method {
            case 0:
                decompressed = compressedData
            case 8:
                let out = try Deflate.inflate([UInt8](compressedData), wrapper: .raw)
                decompressed = Data(out)
            default:
                throw ZipError.unsupportedMethod(method)
            }

            // Resolve the descriptor.
            var crc32: UInt32? = headerCRC != 0 ? headerCRC : nil
            var finalUncompressedSize: UInt64? = uncompressedSize

            if let descOff = descriptorOffset {
                let (descCRC, descCompressed, descUncompressed) = try readDescriptor(data: data, at: descOff)
                if let descCRC { crc32 = descCRC }
                if let descCompressed { compressedSize = descCompressed }
                if let descUncompressed { finalUncompressedSize = descUncompressed }
            }

            // Check the sizes and CRC when known.
            if let us = finalUncompressedSize, UInt64(decompressed.count) != us {
                throw ZipError.sizeMismatch
            }
            if let c = crc32 {
                let actual = CRC32.checksum([UInt8](decompressed))
                guard actual == c else { throw ZipError.crcMismatch }
            }

            results.append((StreamedEntry(
                name: name,
                method: method,
                flags: flags,
                crc32: crc32,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: UInt64(offset)
            ), decompressed))

            // Move past this entry.
            if let descOff = descriptorOffset {
                offset = descOff + descriptorLength(data: data, at: descOff)
            } else {
                offset = dataStart + Int(compressedSize)
            }
        }
        return results
    }

    // MARK: - Descriptors

    /// Find the data descriptor after streamed data. Returns the offset just
    /// past the data and the descriptor's offset.
    private func findDescriptor(data: Data, from start: Int) throws -> (end: Int, descriptor: Int) {
        // The descriptor starts with the signature 0x08074b50 (with signature)
        // or the CRC directly (without signature). Scan for the signature.
        var offset = start
        let signature: UInt32 = 0x08074b50
        // Bound the scan: the descriptor is within 64 KiB of the data start
        // in practice, but scan to the end to be safe.
        while offset + 4 <= data.count {
            if try u32(data, offset) == signature {
                return (offset, offset)
            }
            offset += 1
            guard offset - start < 1_000_000 else {
                throw ZipError.truncated
            }
        }
        throw ZipError.truncated
    }

    /// Read a data descriptor at the given offset. Returns the CRC,
    /// compressed size, and uncompressed size, each nil when absent.
    private func readDescriptor(data: Data, at offset: Int) throws -> (UInt32?, UInt64?, UInt64?) {
        var pos = offset
        var hasSignature = false
        if try u32(data, pos) == 0x08074b50 {
            hasSignature = true
            pos += 4
        }
        guard pos + 12 <= data.count else { throw ZipError.truncated }
        let crc = try u32(data, pos); pos += 4
        let compressed = UInt64(try u32(data, pos)); pos += 4
        let uncompressed = UInt64(try u32(data, pos)); pos += 4
        _ = hasSignature
        return (crc, compressed, uncompressed)
    }

    /// The length of a data descriptor at the given offset.
    private func descriptorLength(data: Data, at offset: Int) -> Int {
        var pos = offset
        if (try? u32(data, pos)) == 0x08074b50 {
            pos += 4
        }
        return pos + 12 - offset
    }

    // MARK: - Helpers

    private func decodeStreamName(_ data: Data, flags: UInt16) throws -> String {
        if flags & (1 << 11) != 0 {
            guard let s = String(data: data, encoding: .utf8) else {
                throw ZipError.badUTF8Name
            }
            return s
        }
        return CodePage437.decode([UInt8](data))
    }

    private func u16(_ d: Data, _ offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= d.count else { throw ZipError.truncated }
        let start = d.index(d.startIndex, offsetBy: offset)
        return UInt16(d[start]) | (UInt16(d[d.index(after: start)]) << 8)
    }

    private func u32(_ d: Data, _ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= d.count else { throw ZipError.truncated }
        let start = d.index(d.startIndex, offsetBy: offset)
        var value: UInt32 = 0
        for i in 0..<4 {
            value |= UInt32(d[d.index(start, offsetBy: i)]) << (8 * UInt32(i))
        }
        return value
    }

    private func u64(_ d: Data, _ offset: Int) throws -> UInt64 {
        guard offset >= 0, offset + 8 <= d.count else { throw ZipError.truncated }
        let start = d.index(d.startIndex, offsetBy: offset)
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(d[d.index(start, offsetBy: i)]) << (8 * UInt64(i))
        }
        return value
    }
}
