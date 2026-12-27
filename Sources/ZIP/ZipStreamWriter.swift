import Foundation
import Deflate

/// A streaming writer that compresses each entry as it goes, so an entry
/// larger than memory can be written.
///
/// The writer feeds chunks to swift-deflate's `StreamingDeflate`, drains the
/// compressed bytes to the sink, and writes one data descriptor after the
/// last chunk. The archive is never held in memory.
public final class ZipStreamWriter {
    private var sink: ZipSink
    private var centralEntries: [CentralEntry] = []
    private var comment = Data()

    /// The entry being written, or nil between entries.
    private var current: CurrentEntry?

    public init(sink: ZipSink) {
        self.sink = sink
    }

    /// Start an entry. Its name and method are fixed here.
    public func startEntry(_ entry: ZipWriteEntry) throws {
        guard current == nil else {
            throw ZipError.localHeaderMismatch // an entry is already open
        }
        let localOffset = UInt64(sink.count)

        // The extra fields: extended timestamp and Info-ZIP Unix.
        let unixTime = UInt32(clamping: Int(entry.lastMod.timeIntervalSince1970))
        var ts = Data([0x01]) // flags: modification time
        for i in 0..<4 {
            ts.append(UInt8((unixTime >> (8 * UInt32(i))) & 0xFF))
        }
        var extra = Data()
        extra.append(littleEndian: UInt16(0x5455))
        extra.append(littleEndian: UInt16(ts.count))
        extra.append(ts)
        let unixMode = UInt32(entry.externalAttributes >> 16)
        var unixPayload = Data([0x01, 0x01])
        unixPayload.append(littleEndian: UInt16(0))
        unixPayload.append(littleEndian: UInt16(0))
        unixPayload.append(littleEndian: unixMode)
        extra.append(littleEndian: UInt16(0x7875))
        extra.append(littleEndian: UInt16(unixPayload.count))
        extra.append(unixPayload)

        // The local header.
        var b = ZipByteBuilder()
        b.signature(0x04034b50)
        b.u16(0x002D)
        let flags: UInt16 = 0x08 | 0x0800
        b.u16(flags)
        b.u16(entry.method)
        let (dosTime, dosDate) = dosDateTime(entry.lastMod)
        b.u16(dosTime)
        b.u16(dosDate)
        b.u32(0)
        b.u32(0)
        b.u32(0)
        let nameData = Data(entry.name.utf8)
        b.u16(UInt16(nameData.count))
        b.u16(UInt16(extra.count))
        b.bytes(nameData)
        b.bytes(extra)
        try sink.write(b.data)

        current = CurrentEntry(
            name: entry.name,
            method: entry.method,
            flags: flags,
            dosTime: dosTime,
            dosDate: dosDate,
            externalAttributes: entry.externalAttributes,
            internalAttributes: entry.internalAttributes,
            localOffset: localOffset,
            extra: extra,
            compressor: Deflate.streamingDeflate(level: 6, wrapper: .raw),
            crcState: CRC32.initial(),
            compressedSize: 0,
            uncompressedSize: 0
        )
    }

    /// Feed a chunk of the current entry's data.
    public func writeChunk(_ chunk: Data) throws {
        guard var current else {
            throw ZipError.localHeaderMismatch // no entry is open
        }
        current.crcState = CRC32.update(current.crcState, [UInt8](chunk))
        current.uncompressedSize += UInt64(chunk.count)
        if current.method == 8 {
            // Deflated: feed the compressor and drain.
            try current.compressor.feed([UInt8](chunk))
            let out = current.compressor.drain()
            if !out.isEmpty {
                try sink.write(Data(out))
                current.compressedSize += UInt64(out.count)
            }
        } else {
            // Stored: write the chunk through unchanged.
            try sink.write(chunk)
            current.compressedSize += UInt64(chunk.count)
        }
        self.current = current
    }

    /// Finish the current entry: close the deflate stream, write the data
    /// descriptor, and record the central directory entry.
    public func finishEntry() throws {
        guard var current else {
            throw ZipError.localHeaderMismatch // no entry is open
        }
        if current.method == 8 {
            try current.compressor.finish()
            let out = current.compressor.drain()
            if !out.isEmpty {
                try sink.write(Data(out))
                current.compressedSize += UInt64(out.count)
            }
        }
        let crc = CRC32.finalize(current.crcState)

        // The data descriptor.
        var b = ZipByteBuilder()
        b.signature(0x08074b50)
        b.u32(crc)
        b.u32(UInt32(clamping: current.compressedSize))
        b.u32(UInt32(clamping: current.uncompressedSize))
        try sink.write(b.data)

        centralEntries.append(CentralEntry(
            name: current.name,
            method: current.method,
            flags: current.flags,
            dosTime: current.dosTime,
            dosDate: current.dosDate,
            externalAttributes: current.externalAttributes,
            internalAttributes: current.internalAttributes,
            localOffset: current.localOffset,
            extra: current.extra,
            crc32: crc,
            compressedSize: current.compressedSize,
            uncompressedSize: current.uncompressedSize
        ))
        self.current = nil
    }

    /// Write the central directory and the end record.
    public func finish(comment: Data = Data()) throws {
        self.comment = comment
        let cdOffset = UInt64(sink.count)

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
                var zip64 = ZipByteBuilder()
                if uncompressedSize > UInt32.max { zip64.u64(uncompressedSize) }
                if compressedSize > UInt32.max { zip64.u64(compressedSize) }
                if localOffset > UInt32.max { zip64.u64(localOffset) }
                var header = ZipByteBuilder()
                header.u16(0x0001)
                header.u16(UInt16(zip64.data.count))
                extra.append(header.data)
                extra.append(zip64.data)
            }
            b.reset()
            b.signature(0x02014b50)
            b.u16(0x031E)
            b.u16(0x002D)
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
            b.u16(0)
            b.u16(0)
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

        var e = ZipByteBuilder()
        e.signature(0x06054b50)
        e.u16(0)
        e.u16(0)
        e.u16(needsZIP64 ? UInt16.max : UInt16(clamping: centralEntries.count))
        e.u16(needsZIP64 ? UInt16.max : UInt16(clamping: centralEntries.count))
        e.u32(needsZIP64 ? UInt32.max : UInt32(clamping: cdSize))
        e.u32(needsZIP64 ? UInt32.max : UInt32(clamping: cdOffset))
        e.u16(UInt16(comment.count))
        e.bytes(comment)
        try sink.write(e.data)
    }

    // MARK: - Helpers

    private struct CurrentEntry {
        var name: String
        var method: UInt16
        var flags: UInt16
        var dosTime: UInt16
        var dosDate: UInt16
        var externalAttributes: UInt32
        var internalAttributes: UInt16
        var localOffset: UInt64
        var extra: Data
        var compressor: StreamingDeflate
        var crcState: UInt32
        var compressedSize: UInt64
        var uncompressedSize: UInt64
    }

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
