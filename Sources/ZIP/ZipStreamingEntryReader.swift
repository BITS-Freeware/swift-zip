import Foundation
import Deflate

/// Reads an entry's data through a `ZipSource`, inflating through
/// swift-deflate's `StreamingInflate` so an entry larger than memory can be
/// read. The data is never held in memory as a whole.
public struct ZipStreamingEntryReader {
    private let source: ZipSource
    private let entry: ZipEntry
    private let baseOffset: Int

    public init(source: ZipSource, entry: ZipEntry, baseOffset: Int = 0) {
        self.source = source
        self.entry = entry
        self.baseOffset = baseOffset
    }

    /// Read the entry's data in chunks, calling `consume` with each chunk.
    /// The CRC is checked at the end. Throws `ZipError` on any mismatch.
    public func readData(consume: (Data) throws -> Void) throws {
        // 1. Find and parse the local header.
        guard entry.localHeaderOffset <= UInt64(source.count) else {
            throw ZipError.truncated
        }
        let localOffset = baseOffset + Int(entry.localHeaderOffset)
        guard localOffset >= 0, localOffset + 30 <= source.count else {
            throw ZipError.truncated
        }
        let sig = try u32(source, localOffset)
        guard sig == 0x04034b50 else { throw ZipError.badLocalHeader }
        let flags = try u16(source, localOffset + 6)
        let method = try u16(source, localOffset + 8)
        let nameLength = Int(try u16(source, localOffset + 26))
        let extraLength = Int(try u16(source, localOffset + 28))

        guard flags == entry.flags else { throw ZipError.localHeaderMismatch }
        guard method == entry.method else { throw ZipError.localHeaderMismatch }

        guard nameLength >= 0, extraLength >= 0,
              nameLength + extraLength <= source.count - localOffset - 30 else {
            throw ZipError.truncated
        }
        let dataStart = localOffset + 30 + nameLength + extraLength
        guard dataStart >= 0 else { throw ZipError.truncated }
        guard entry.compressedSize <= UInt64(source.count - dataStart) else {
            throw ZipError.truncated
        }

        // 2. Read the compressed data in chunks. Stored entries are copied;
        //    deflated entries are inflated through StreamingInflate.
        let inflater = entry.method == 8 ? Deflate.streamingInflate(wrapper: .raw) : nil
        var crcState = CRC32.initial()
        var uncompressedTotal: UInt64 = 0
        let chunkSize = 1 << 20 // 1 MiB
        var compressedOffset: UInt64 = 0
        while compressedOffset < entry.compressedSize {
            let n = Int(min(UInt64(chunkSize), entry.compressedSize - compressedOffset))
            let chunk = try source.read(offset: dataStart + Int(compressedOffset), count: n)
            compressedOffset += UInt64(n)
            let out: [UInt8]
            if let inflater {
                try inflater.feed([UInt8](chunk))
                out = inflater.drain()
            } else {
                out = [UInt8](chunk) // stored: copy through
            }
            if !out.isEmpty {
                crcState = CRC32.update(crcState, out)
                uncompressedTotal += UInt64(out.count)
                try consume(Data(out))
            }
        }

        // 3. Check the sizes and CRC.
        guard uncompressedTotal == entry.uncompressedSize else {
            throw ZipError.sizeMismatch
        }
        let crc = CRC32.finalize(crcState)
        guard crc == entry.crc32 else { throw ZipError.crcMismatch }
    }

    // MARK: - Little-endian reads

    private func u16(_ source: ZipSource, _ offset: Int) throws -> UInt16 {
        let d = try source.read(offset: offset, count: 2)
        return UInt16(d[d.startIndex]) | (UInt16(d[d.index(after: d.startIndex)]) << 8)
    }

    private func u32(_ source: ZipSource, _ offset: Int) throws -> UInt32 {
        let d = try source.read(offset: offset, count: 4)
        var value: UInt32 = 0
        for i in 0..<4 {
            value |= UInt32(d[d.index(d.startIndex, offsetBy: i)]) << (8 * UInt32(i))
        }
        return value
    }
}
