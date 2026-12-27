import Foundation
import Deflate

/// Reads and verifies the data of one ZIP entry.
///
/// The reader works over `Data` for now; a random-access source comes with
/// the streaming reader later in M2.
public struct ZipEntryReader {
    private let data: Data
    private let entry: ZipEntry
    private let baseOffset: Int

    /// Create a reader for one entry of an archive.
    ///
    /// - Parameters:
    ///   - data: The whole archive.
    ///   - entry: The entry to read.
    ///   - baseOffset: The archive's base offset (the start of the ZIP data
    ///     when the archive carries a prefix).
    public init(data: Data, entry: ZipEntry, baseOffset: Int = 0) {
        self.data = data
        self.entry = entry
        self.baseOffset = baseOffset
    }

    /// Read the entry's data, decompress it when needed, and check the CRC.
    public func readData() throws -> Data {
        // 1. Find and parse the local header. The offset is checked against
        //    the data size before any conversion, so a huge ZIP64 offset
        //    cannot overflow Int.
        guard entry.localHeaderOffset <= UInt64(data.count) else {
            throw ZipError.truncated
        }
        let localOffset = baseOffset + Int(entry.localHeaderOffset)
        guard localOffset >= 0, localOffset + 30 <= data.count else {
            throw ZipError.truncated
        }
        let sig = try u32(data, localOffset)
        guard sig == 0x04034b50 else {
            throw ZipError.badLocalHeader
        }
        let flags = try u16(data, localOffset + 6)
        let method = try u16(data, localOffset + 8)
        let localCRC = try u32(data, localOffset + 14)
        let nameLength = Int(try u16(data, localOffset + 26))
        let extraLength = Int(try u16(data, localOffset + 28))

        // 2. Check the local header against the central directory.
        guard flags == entry.flags else {
            throw ZipError.localHeaderMismatch
        }
        guard method == entry.method else {
            throw ZipError.localHeaderMismatch
        }
        // The sizes may be zero in the local header when a data descriptor
        // follows (flag bit 3), or when the entry is streamed. The central
        // directory's sizes win.
        let useDescriptor = (flags & (1 << 3)) != 0

        // 3. The data starts after the local header's name and extra fields.
        //    nameLength and extraLength come from the mutated local header,
        //    so check the sum before converting.
        guard nameLength >= 0, extraLength >= 0,
              nameLength + extraLength <= data.count - localOffset - 30 else {
            throw ZipError.truncated
        }
        let dataStart = localOffset + 30 + nameLength + extraLength
        guard dataStart >= 0 else { throw ZipError.truncated }

        // 4. Read the compressed data. The compressed size comes from the
        //    central directory and can be huge (ZIP64), so check it against
        //    the data size before converting to Int.
        guard entry.compressedSize <= UInt64(data.count - dataStart) else {
            throw ZipError.truncated
        }
        var compressedData: Data
        var descriptorOffset: Int?

        if useDescriptor {
            // The sizes are in a data descriptor after the data. The local
            // header's sizes are zero (or the ZIP64 equivalents). We don't
            // know the compressed size yet, so we read until we find the
            // descriptor. This is complex; for now, use the central
            // directory's compressed size.
            compressedData = Data(data[data.index(data.startIndex, offsetBy: dataStart)...]
                .prefix(Int(entry.compressedSize)))
            guard compressedData.count == Int(entry.compressedSize) else {
                throw ZipError.truncated
            }
            // The descriptor follows the data.
            descriptorOffset = dataStart + Int(entry.compressedSize)
        } else {
            compressedData = Data(data[data.index(data.startIndex, offsetBy: dataStart)...]
                .prefix(Int(entry.compressedSize)))
            guard compressedData.count == Int(entry.compressedSize) else {
                throw ZipError.truncated
            }
        }

        // 5. Decompress or copy.
        let decompressed: Data
        switch entry.method {
        case 0: // stored
            decompressed = compressedData
            guard decompressed.count == Int(entry.uncompressedSize) else {
                throw ZipError.sizeMismatch
            }
        case 8: // deflated
            let out = try Deflate.inflate([UInt8](compressedData), wrapper: .raw)
            decompressed = Data(out)
            guard UInt64(decompressed.count) == entry.uncompressedSize else {
                throw ZipError.sizeMismatch
            }
        default:
            throw ZipError.unsupportedMethod(entry.method)
        }

        // 6. Check the CRC.
        // The CRC from the central directory wins. The local header's CRC
        // may be zero when a data descriptor follows.
        let expectedCRC = entry.crc32 != 0 ? entry.crc32 : localCRC
        let actualCRC = CRC32.checksum([UInt8](decompressed))
        guard actualCRC == expectedCRC else {
            throw ZipError.crcMismatch
        }

        // 7. If a data descriptor follows, verify it (optional for now).
        if let descOffset = descriptorOffset {
            // The descriptor is 16 bytes (signature 0x08074b50, CRC, compressed
            // size, uncompressed size) or 12 bytes without the signature.
            // For now, skip the check; M2 can add it later.
            _ = descOffset
        }

        return decompressed
    }

    // MARK: - Little-endian reads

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
}
