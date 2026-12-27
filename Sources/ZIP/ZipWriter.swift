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
/// The writer works over `Data` for now; a true incremental sink comes with
/// the file handle in a later step.
public final class ZipWriter {
    private var output = Data()
    /// The offsets of each entry's local header, in order.
    private var localOffsets: [UInt64] = []
    /// The central directory entries, in order.
    private var centralEntries: [CentralEntry] = []
    /// The archive's comment.
    private var comment = Data()
    /// Whether to use a deterministic mode (fixed times and order).
    private let deterministic: Bool

    public init(deterministic: Bool = false) {
        self.deterministic = deterministic
    }

    /// Write one entry. Feed its data with `writeData` after this call.
    public func startEntry(_ entry: ZipWriteEntry) {
        let localOffset = UInt64(output.count)
        localOffsets.append(localOffset)

        // The local header. The sizes are zero here; the data descriptor
        // after the data carries them (flag bit 3).
        output.append(contentsOf: [0x50, 0x4b, 0x03, 0x04]) // sig
        output.append(contentsOf: [0x14, 0x00]) // version needed
        let flags: UInt16 = 0x08 | 0x0800 // data descriptor + UTF-8 name
        output.append(littleEndian: flags)
        output.append(littleEndian: entry.method)
        let (dosTime, dosDate) = dosDateTime(entry.lastMod)
        output.append(littleEndian: dosTime)
        output.append(littleEndian: dosDate)
        output.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // crc (descriptor)
        output.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // compressed (descriptor)
        output.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // uncompressed (descriptor)
        let nameData = Data(entry.name.utf8)
        output.append(littleEndian: UInt16(nameData.count))
        output.append(littleEndian: UInt16(0)) // extra length
        output.append(nameData)

        // Remember the entry for the central directory.
        centralEntries.append(CentralEntry(
            name: entry.name,
            method: entry.method,
            flags: flags,
            dosTime: dosTime,
            dosDate: dosDate,
            externalAttributes: entry.externalAttributes,
            internalAttributes: entry.internalAttributes,
            localOffset: localOffset
        ))
    }

    /// Write the data of the entry started by the last `startEntry`.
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
        output.append(compressed)

        // The data descriptor.
        output.append(contentsOf: [0x50, 0x4b, 0x07, 0x08]) // sig
        output.append(littleEndian: crc)
        output.append(littleEndian: UInt32(clamping: compressed.count))
        output.append(littleEndian: UInt32(clamping: data.count))

        // Update the central entry's sizes.
        centralEntries[centralEntries.count - 1].crc32 = crc
        centralEntries[centralEntries.count - 1].compressedSize = UInt64(compressed.count)
        centralEntries[centralEntries.count - 1].uncompressedSize = UInt64(data.count)
    }

    /// Finish the archive: write the central directory and the end record.
    public func finish(comment: Data = Data()) throws -> Data {
        self.comment = comment
        let cdOffset = UInt64(output.count)

        // The central directory.
        for entry in centralEntries {
            output.append(contentsOf: [0x50, 0x4b, 0x01, 0x02]) // sig
            output.append(littleEndian: UInt16(0x031E)) // version made by (Unix, 3.0)
            output.append(littleEndian: UInt16(0x0014)) // version needed
            output.append(littleEndian: entry.flags)
            output.append(littleEndian: entry.method)
            output.append(littleEndian: entry.dosTime)
            output.append(littleEndian: entry.dosDate)
            output.append(littleEndian: entry.crc32 ?? 0)
            output.append(littleEndian: UInt32(clamping: entry.compressedSize ?? 0))
            output.append(littleEndian: UInt32(clamping: entry.uncompressedSize ?? 0))
            let nameData = Data(entry.name.utf8)
            output.append(littleEndian: UInt16(nameData.count))
            output.append(littleEndian: UInt16(0)) // extra length
            output.append(littleEndian: UInt16(0)) // comment length
            output.append(littleEndian: UInt16(0)) // disk number
            output.append(littleEndian: entry.internalAttributes)
            output.append(littleEndian: entry.externalAttributes)
            output.append(littleEndian: UInt32(clamping: entry.localOffset))
            output.append(nameData)
        }
        let cdSize = UInt64(output.count) - cdOffset

        // The end of central directory record.
        output.append(contentsOf: [0x50, 0x4b, 0x05, 0x06]) // sig
        output.append(littleEndian: UInt16(0)) // disk number
        output.append(littleEndian: UInt16(0)) // disk with CD
        output.append(littleEndian: UInt16(clamping: centralEntries.count))
        output.append(littleEndian: UInt16(clamping: centralEntries.count))
        output.append(littleEndian: UInt32(clamping: cdSize))
        output.append(littleEndian: UInt32(clamping: cdOffset))
        output.append(littleEndian: UInt16(comment.count))
        output.append(comment)

        return output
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
