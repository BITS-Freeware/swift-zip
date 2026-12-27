import Foundation

/// Detects overlapping entries in a ZIP archive (David Fifield's "better zip
/// bomb" construction, where two entries claim overlapping ranges of the
/// archive).
public enum ZipOverlap {
    /// A range of the archive claimed by an entry.
    struct Range: Sendable {
        let start: UInt64
        let end: UInt64
        let entryIndex: Int
    }

    /// Check the entries for overlapping data ranges. Throws
    /// `ZipError.overlap` when two entries claim overlapping ranges.
    public static func check(entries: [ZipEntry], baseOffset: Int = 0) throws {
        // Build the ranges: each entry's data runs from its local header +
        // the header size to the start of the next entry (or the central
        // directory). For simplicity, use the local header offset and the
        // compressed size.
        var ranges: [Range] = []
        for (i, entry) in entries.enumerated() {
            let localOffset = baseOffset + Int(entry.localHeaderOffset)
            // The data starts after the local header (30 bytes) + name + extra.
            // We don't have the name and extra lengths here, so approximate
            // with the local offset + 30 + name length. For overlap detection,
            // the exact start doesn't matter as much as the end.
            let dataStart = UInt64(localOffset + 30 + entry.name.utf8.count)
            let dataEnd = dataStart + entry.compressedSize
            ranges.append(Range(start: dataStart, end: dataEnd, entryIndex: i))
        }

        // Sort by start and check for overlaps.
        ranges.sort { $0.start < $1.start }
        for i in 0..<ranges.count {
            for j in (i + 1)..<ranges.count {
                let a = ranges[i]
                let b = ranges[j]
                // Overlap when b starts before a ends.
                if b.start < a.end {
                    throw ZipError.overlap(entries[a.entryIndex].name, entries[b.entryIndex].name)
                }
            }
        }
    }
}
