import XCTest
@testable import ZIP

/// The README API guide's examples, verified against the real API. Every
/// code block in README.md that shows a call must run here and produce the
/// result the guide claims.
final class ReadmeExampleTests: XCTestCase {
    /// Reading an archive: the guide's first example.
    func testReadArchive() throws {
        // Build a small archive first.
        let writer = ZipWriter()
        try writer.startEntry(ZipWriteEntry(name: "hello.txt", method: 0))
        try writer.writeData(Data("hello world\n".utf8), method: 0)
        let data = try writer.finish()

        // The guide's reading example.
        let reader = try ZipReader(data: data)
        XCTAssertEqual(reader.entries.count, 1)
        for entry in reader.entries {
            XCTAssertEqual(entry.name, "hello.txt")
            XCTAssertEqual(entry.uncompressedSize, 12)
            XCTAssertEqual(entry.compressedSize, 12)
        }
    }

    /// Reading an entry's data: the guide's second example.
    func testReadEntryData() throws {
        let writer = ZipWriter()
        try writer.startEntry(ZipWriteEntry(name: "hello.txt", method: 0))
        try writer.writeData(Data("hello world\n".utf8), method: 0)
        let data = try writer.finish()

        let reader = try ZipReader(data: data)
        let entry = reader.entries[0]
        let entryReader = ZipEntryReader(data: data, entry: entry, baseOffset: reader.baseOffset)
        let content = try entryReader.readData()
        XCTAssertEqual(String(data: content, encoding: .utf8), "hello world\n")
    }

    /// Writing an archive: the guide's third example.
    func testWriteArchive() throws {
        let writer = ZipWriter()
        try writer.startEntry(ZipWriteEntry(name: "hello.txt", method: 0))
        try writer.writeData(Data("hello world\n".utf8), method: 0)
        try writer.startEntry(ZipWriteEntry(name: "nested.txt", method: 8))
        try writer.writeData(Data("nested file\n".utf8), method: 8)
        let archive = try writer.finish()

        // Read it back to confirm the guide's write produces a valid archive.
        let reader = try ZipReader(data: archive)
        XCTAssertEqual(reader.entries.count, 2)
        XCTAssertEqual(reader.entries[0].name, "hello.txt")
        XCTAssertEqual(reader.entries[1].name, "nested.txt")
    }

    /// Safety limits: the guide's fourth example.
    func testSafetyLimits() throws {
        let writer = ZipWriter()
        try writer.startEntry(ZipWriteEntry(name: "a.txt", method: 0))
        try writer.writeData(Data("x".utf8), method: 0)
        let data = try writer.finish()
        let reader = try ZipReader(data: data)

        let limits = ZipLimits(maxEntries: 1000, maxTotalUncompressedSize: 1 << 30)
        XCTAssertNoThrow(try limits.check(archive: reader.entries))
    }

    /// Extraction safety: the guide's fifth example.
    func testExtractionSafety() {
        XCTAssertNoThrow(try ZipExtraction.checkName("sub/file.txt"))
        XCTAssertThrowsError(try ZipExtraction.checkName("../etc/passwd"))
    }
}
