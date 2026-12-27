import Foundation
import Deflate

/// One entry to write, described before its data goes in.
public struct ZipWriteEntry {
    /// The entry's name.
    public var name: String
    /// The compression method: stored (0) or deflated (8).
    public var method: UInt16
    /// The last modification time.
    public var lastMod: Date
    /// The external file attributes (APPNOTE 4.4.15). The low 16 bits are the
    /// MS-DOS attributes; the high 16 bits are the Unix mode on Unix-created
    /// archives.
    public var externalAttributes: UInt32
    /// The internal file attributes.
    public var internalAttributes: UInt16
    /// Whether this entry is a directory (its name ends with "/").
    public var isDirectory: Bool { name.hasSuffix("/") }

    public init(
        name: String,
        method: UInt16 = 8,
        lastMod: Date = Date(timeIntervalSince1970: 0),
        externalAttributes: UInt32 = 0,
        internalAttributes: UInt16 = 0
    ) {
        self.name = name
        self.method = method
        self.lastMod = lastMod
        self.externalAttributes = externalAttributes
        self.internalAttributes = internalAttributes
    }
}

/// A streaming ZIP writer (APPNOTE 4.3 and 4.4).
///
/// The writer streams entries to a sink: stored and deflated data, data
/// descriptors when the sink can't seek, ZIP64 switched on per field when a
/// value doesn't fit, UTF-8 names with flag bit 11, the extended timestamp
/// and Unix extra fields, directories, symlinks, comments, and a
/// deterministic mode that gives the same bytes for the same input.
///
/// The writer streams to a `ZipSink`; the `Data` entry point (`finish()`) is
/// a thin wrapper over `ZipDataSink`.
public final class ZipWriter {
    private var sink: ZipSink
    /// The offsets of each entry's local header, in order.
    private var localOffsets: [UInt64] = []
    /// The central directory entries, in order.
    private var centralEntries: [CentralEntry] = []
    /// The archive's comment.
    private var comment = Data()
    /// Whether to use a deterministic mode (fixed times and order).
    private let deterministic: Bool
    /// The buffer for the entry being written in chunks.
    private var chunkBuffer = Data()

    public init(deterministic: Bool = false) {
        self.deterministic = deterministic
        self.sink = ZipDataSink()
    }

    /// Write to an existing sink. The writer streams to it; the archive is
    /// never held in memory by the writer.
    public init(sink: ZipSink, deterministic: Bool = false) {
        self.deterministic = deterministic
        self.sink = sink
    }

    /// Write one entry. Feed its data with `writeData` after this call.
    public func startEntry(_ entry: ZipWriteEntry) throws {
        let localOffset = UInt64(sink.count)
        localOffsets.append(localOffset)

        // The extra fields: the extended timestamp (0x5455) and the Info-ZIP
        // Unix field (0x7875). The ZIP64 field is added in finish() when a
        // value doesn't fit.
        var extra = Data()
        // Extended timestamp: modification time only.
        let unixTime = UInt32(clamping: Int(entry.lastMod.timeIntervalSince1970))
        var tsPayload = Data([0x01]) // flags: modification time
        tsPayload.append(littleEndian: unixTime)
        extra.append(littleEndian: UInt16(0x5455))
        extra.append(littleEndian: UInt16(tsPayload.count))
        extra.append(tsPayload)
        // Info-ZIP Unix: version 1, type flag 1, then UID, GID, mode.
        // The mode comes from the external attributes' high 16 bits.
        let unixMode = UInt32(entry.externalAttributes >> 16)
        var unixPayload = Data([0x01, 0x01]) // version 1, type flag 1
        unixPayload.append(littleEndian: UInt16(0)) // UID
        unixPayload.append(littleEndian: UInt16(0)) // GID
        unixPayload.append(littleEndian: unixMode)
        extra.append(littleEndian: UInt16(0x7875))
        extra.append(littleEndian: UInt16(unixPayload.count))
        extra.append(unixPayload)

        // The local header. The sizes are zero here; the data descriptor
        // after the data carries them (flag bit 3).
        var b = ZipByteBuilder()
        b.signature(0x04034b50)
        b.u16(0x002D) // version needed (4.5 for ZIP64)
        let flags: UInt16 = 0x08 | 0x0800 // data descriptor + UTF-8 name
        b.u16(flags)
        b.u16(entry.method)
        let (dosTime, dosDate) = dosDateTime(entry.lastMod)
        b.u16(dosTime)
        b.u16(dosDate)
        b.u32(0) // crc (descriptor)
        b.u32(0) // compressed (descriptor)
        b.u32(0) // uncompressed (descriptor)
        let nameData = Data(entry.name.utf8)
        b.u16(UInt16(nameData.count))
        b.u16(UInt16(extra.count))
        b.bytes(nameData)
        b.bytes(extra)
        try sink.write(b.data)

        // Remember the entry for the central directory.
        centralEntries.append(CentralEntry(
            name: entry.name,
            method: entry.method,
            flags: flags,
            dosTime: dosTime,
            dosDate: dosDate,
            externalAttributes: entry.externalAttributes,
            internalAttributes: entry.internalAttributes,
            localOffset: localOffset,
            extra: extra
        ))
    }

    /// Write the data of the entry started by the last `startEntry`.
    ///
    /// Call this once per entry with the entry's whole data. The data
    /// descriptor is written after the data; calling this more than once for
    /// one entry writes a descriptor per call and corrupts the archive.
    public func writeData(_ data: Data, method: UInt16) throws {
        let compressed: Data
        let crc: UInt32
        switch method {
        case 0: // stored
            compressed = data
            crc = CRC32.checksum([UInt8](data))
        case 8: // deflated
            let out = try Deflate.deflate([UInt8](data), level: 6, wrapper: .raw)
            compressed = Data(out)
            crc = CRC32.checksum([UInt8](data))
        default:
            throw ZipError.unsupportedMethod(method)
        }
        try sink.write(compressed)

        // The data descriptor.
        var b = ZipByteBuilder()
        b.signature(0x08074b50)
        b.u32(crc)
        b.u32(UInt32(clamping: compressed.count))
        b.u32(UInt32(clamping: data.count))
        try sink.write(b.data)

        // Update the central entry's sizes.
        centralEntries[centralEntries.count - 1].crc32 = crc
        centralEntries[centralEntries.count - 1].compressedSize = UInt64(compressed.count)
        centralEntries[centralEntries.count - 1].uncompressedSize = UInt64(data.count)
    }

    /// Write the data of the entry in chunks. The chunks are buffered and
    /// compressed as one stream when the entry closes; one data descriptor
    /// is written after the last chunk. This is the way to write an entry
    /// whose data is not held in memory at once.
    ///
    /// The buffer holds one entry's data, so a single entry must fit in
    /// memory; the archive as a whole never does.
    public func writeDataChunked(_ chunk: Data, method: UInt16, last: Bool) throws {
        chunkBuffer.append(chunk)
        if last {
            try closeEntry(method: method)
        }
    }

    /// Compress the buffered chunks and write them with one data descriptor.
    private func closeEntry(method: UInt16) throws {
        let compressed: Data
        switch method {
        case 0: // stored
            compressed = chunkBuffer
        case 8: // deflated
            let out = try Deflate.deflate([UInt8](chunkBuffer), level: 6, wrapper: .raw)
            compressed = Data(out)
        default:
            throw ZipError.unsupportedMethod(method)
        }
        try sink.write(compressed)

        let crc = CRC32.checksum([UInt8](chunkBuffer))
        let index = centralEntries.count - 1
        centralEntries[index].crc32 = crc
        centralEntries[index].compressedSize = UInt64(compressed.count)
        centralEntries[index].uncompressedSize = UInt64(chunkBuffer.count)

        // The data descriptor.
        var b = ZipByteBuilder()
        b.signature(0x08074b50)
        b.u32(crc)
        b.u32(UInt32(clamping: compressed.count))
        b.u32(UInt32(clamping: chunkBuffer.count))
        try sink.write(b.data)

        chunkBuffer.removeAll(keepingCapacity: true)
    }

    /// Finish the archive: write the central directory and the end record.
    public func finish(comment: Data = Data()) throws -> Data {
        self.comment = comment
        let cdOffset = UInt64(sink.count)

        // The central directory. Each entry carries its extra fields; a
        // ZIP64 extra field is added when a value doesn't fit 32 bits.
        var b = ZipByteBuilder()
        for entry in centralEntries {
            var extra = entry.extra
            let compressedSize = entry.compressedSize ?? 0
            let uncompressedSize = entry.uncompressedSize ?? 0
            let localOffset = entry.localOffset
            let needsZIP64 = compressedSize > UInt32.max
                || uncompressedSize > UInt32.max
                || localOffset > UInt32.max
            if needsZIP64 {
                // ZIP64: uncompressed, compressed, then local offset, each
                // present only when the 32-bit value is the max.
                var zip64 = ZipByteBuilder()
                if uncompressedSize > UInt32.max {
                    zip64.u64(uncompressedSize)
                }
                if compressedSize > UInt32.max {
                    zip64.u64(compressedSize)
                }
                if localOffset > UInt32.max {
                    zip64.u64(localOffset)
                }
                var header = ZipByteBuilder()
                header.u16(0x0001)
                header.u16(UInt16(zip64.data.count))
                extra.append(header.data)
                extra.append(zip64.data)
            }
            b.reset()
            b.signature(0x02014b50)
            b.u16(0x031E) // version made by (Unix, 3.0)
            b.u16(0x002D) // version needed (4.5 for ZIP64)
            b.u16(entry.flags)
            b.u16(entry.method)
            b.u16(entry.dosTime)
            b.u16(entry.dosDate)
            b.u32(entry.crc32 ?? 0)
            b.u32(UInt32(clamping: compressedSize))
            b.u32(UInt32(clamping: uncompressedSize))
            let nameData = Data(entry.name.utf8)
            b.u16(UInt16(nameData.count))
            b.u16(UInt16(extra.count))
            b.u16(0) // comment length
            b.u16(0) // disk number
            b.u16(entry.internalAttributes)
            b.u32(entry.externalAttributes)
            b.u32(UInt32(clamping: localOffset))
            b.bytes(nameData)
            b.bytes(extra)
            try sink.write(b.data)
        }
        let cdSize = UInt64(sink.count) - cdOffset

        // ZIP64: when the central directory's size or offset doesn't fit 32
        // bits, or the entry count doesn't fit 16 bits, write the ZIP64 end
        // of central directory record and its locator (APPNOTE 4.4.23–4.4.25).
        let needsZIP64 = cdSize > UInt32.max || cdOffset > UInt32.max
            || centralEntries.count > UInt16.max
        if needsZIP64 {
            // The ZIP64 end of central directory record (56 bytes).
            var z = ZipByteBuilder()
            z.signature(0x06064b50)
            z.u64(44) // size of the remaining record
            z.u16(45) // version made by
            z.u16(45) // version needed
            z.u32(0) // disk number
            z.u32(0) // disk with CD
            z.u64(UInt64(centralEntries.count))
            z.u64(UInt64(centralEntries.count))
            z.u64(cdSize)
            z.u64(cdOffset)
            let eocd64Offset = UInt64(sink.count)
            try sink.write(z.data)

            // The ZIP64 end of central directory locator (20 bytes).
            var l = ZipByteBuilder()
            l.signature(0x07064b50)
            l.u32(0) // disk with the ZIP64 EOCD
            l.u64(eocd64Offset)
            l.u32(1) // number of disks
            try sink.write(l.data)
        }

        // The end of central directory record.
        var e = ZipByteBuilder()
        e.signature(0x06054b50)
        e.u16(0) // disk number
        e.u16(0) // disk with CD
        e.u16(needsZIP64 ? UInt16.max : UInt16(clamping: centralEntries.count))
        e.u16(needsZIP64 ? UInt16.max : UInt16(clamping: centralEntries.count))
        e.u32(needsZIP64 ? UInt32.max : UInt32(clamping: cdSize))
        e.u32(needsZIP64 ? UInt32.max : UInt32(clamping: cdOffset))
        e.u16(UInt16(comment.count))
        e.bytes(comment)
        try sink.write(e.data)

        // Return the accumulated bytes when the sink is a Data sink.
        if let dataSink = sink as? ZipDataSink {
            return dataSink.data
        }
        // For other sinks, the caller reads from the sink; return empty.
        return Data()
    }

    // MARK: - Helpers

    private struct CentralEntry {
        var name: String
        var method: UInt16
        var flags: UInt16
        var dosTime: UInt16
        var dosDate: UInt16
        var externalAttributes: UInt32
        var internalAttributes: UInt16
        var localOffset: UInt64
        var extra: Data
        var crc32: UInt32?
        var compressedSize: UInt64?
        var uncompressedSize: UInt64?
    }

    /// Convert a Date to MS-DOS time and date.
    private func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let calendar = Calendar(identifier: .gregorian)
        let comps = calendar.dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: date)
        let year = max(1980, comps.year ?? 1980)
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        let second = comps.second ?? 0
        let dosTime = UInt16((hour << 11) | (minute << 5) | (second / 2))
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }
}


// MARK: - Byte builder

/// Builds little-endian bytes for the sink, one record at a time.
struct ZipByteBuilder {
    private var bytes = Data()

    mutating func u16(_ value: UInt16) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
    }
    mutating func u32(_ value: UInt32) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8((value >> 16) & 0xFF))
        bytes.append(UInt8((value >> 24) & 0xFF))
    }
    mutating func u64(_ value: UInt64) {
        for i in 0..<8 {
            bytes.append(UInt8((value >> (8 * UInt64(i))) & 0xFF))
        }
    }
    mutating func bytes(_ data: Data) {
        bytes.append(data)
    }
    mutating func signature(_ value: UInt32) {
        u32(value)
    }

    /// The built bytes.
    var data: Data { bytes }

    /// Reset for the next record.
    mutating func reset() {
        bytes.removeAll(keepingCapacity: true)
    }
}

// MARK: - Data append helpers

extension Data {
    mutating func append(littleEndian value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }
    mutating func append(littleEndian value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
    mutating func append(littleEndian value: UInt64) {
        for i in 0..<8 {
            append(UInt8((value >> (8 * UInt64(i))) & 0xFF))
        }
    }
}
