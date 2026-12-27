import XCTest
@testable import ZIP

/// Tests for overlap detection.
final class ZipOverlapTests: XCTestCase {
    /// A normal archive has no overlaps.
    func testNoOverlap() throws {
        let w = ZipWriter()
        try w.startEntry(ZipWriteEntry(name: "a.txt", method: 0))
        try w.writeData(Data("aaa".utf8), method: 0)
        try w.startEntry(ZipWriteEntry(name: "b.txt", method: 0))
        try w.writeData(Data("bbb".utf8), method: 0)
        let archive = try w.finish()
        let reader = try ZipReader(data: archive)
        XCTAssertNoThrow(try ZipOverlap.check(entries: reader.entries, baseOffset: reader.baseOffset))
    }

    /// An archive with overlapping entries is refused.
    func testOverlapDetected() throws {
        // Build an archive where two entries claim the same data range.
        // This is a simplified overlap: two entries with the same local
        // header offset.
        let w = ZipWriter()
        try w.startEntry(ZipWriteEntry(name: "a.txt", method: 0))
        try w.writeData(Data("aaa".utf8), method: 0)
        let archive = try w.finish()
        let reader = try ZipReader(data: archive)

        // Create a fake entry that overlaps the first.
        let overlapping = reader.entries[0]
        // Shift the local offset to overlap with the first entry's data.
        // (In a real attack, the central directory would claim two entries
        // point at the same data.)
        let fakeEntry = ZipEntry(
            name: "b.txt",
            uncompressedSize: overlapping.uncompressedSize,
            compressedSize: overlapping.compressedSize,
            crc32: overlapping.crc32,
            method: overlapping.method,
            flags: overlapping.flags,
            dosTime: overlapping.dosTime,
            dosDate: overlapping.dosDate,
            externalAttributes: overlapping.externalAttributes,
            localHeaderOffset: overlapping.localHeaderOffset, // same offset
            versionNeededToExtract: overlapping.versionNeededToExtract,
            extraFields: overlapping.extraFields,
            extendedTime: overlapping.extendedTime
        )

        XCTAssertThrowsError(
            try ZipOverlap.check(entries: [overlapping, fakeEntry], baseOffset: reader.baseOffset)
        ) { error in
            guard case ZipError.overlap = error else {
                XCTFail("wrong error: \(error)")
                return
            }
        }
    }
}
