import XCTest
@testable import ZIP

/// Tests for the streaming writer.
final class ZipWriterTests: XCTestCase {
    /// Write a small archive and read it back with the directory reader.
    func testRoundTrip() throws {
        let w = ZipWriter()
        try w.startEntry(ZipWriteEntry(name: "hello.txt", method: 0))
        try w.writeData(Data("hello world\n".utf8), method: 0)
        try w.startEntry(ZipWriteEntry(name: "sub/nested.txt", method: 8))
        try w.writeData(Data("nested file\n".utf8), method: 8)
        let archive = try w.finish()

        // Read it back.
        let reader = try ZipReader(data: archive)
        XCTAssertEqual(reader.entries.count, 2)
        XCTAssertEqual(reader.entries[0].name, "hello.txt")
        XCTAssertEqual(reader.entries[0].method, 0)
        XCTAssertEqual(reader.entries[0].uncompressedSize, 12)
        XCTAssertEqual(reader.entries[1].name, "sub/nested.txt")
        XCTAssertEqual(reader.entries[1].method, 8)

        // Read the data.
        let r0 = ZipEntryReader(data: archive, entry: reader.entries[0], baseOffset: reader.baseOffset)
        let d0 = try r0.readData()
        XCTAssertEqual(String(data: d0, encoding: .utf8), "hello world\n")

        let r1 = ZipEntryReader(data: archive, entry: reader.entries[1], baseOffset: reader.baseOffset)
        let d1 = try r1.readData()
        XCTAssertEqual(String(data: d1, encoding: .utf8), "nested file\n")
    }

    /// The deterministic mode gives the same bytes for the same input.
    func testDeterministic() throws {
        func build() throws -> Data {
            let w = ZipWriter(deterministic: true)
            try w.startEntry(ZipWriteEntry(
                name: "a.txt",
                method: 8,
                lastMod: Date(timeIntervalSince1970: 1_700_000_000)
            ))
            try w.writeData(Data("content\n".utf8), method: 8)
            return try w.finish()
        }
        let first = try build()
        let second = try build()
        XCTAssertEqual(first, second)
    }

    /// An empty archive is valid.
    func testEmptyArchive() throws {
        let w = ZipWriter()
        let archive = try w.finish()
        let reader = try ZipReader(data: archive)
        XCTAssertEqual(reader.entries.count, 0)
    }

    /// A comment survives the round trip.
    func testComment() throws {
        let w = ZipWriter()
        try w.startEntry(ZipWriteEntry(name: "a.txt", method: 0))
        try w.writeData(Data("x".utf8), method: 0)
        let comment = Data("a comment".utf8)
        let archive = try w.finish(comment: comment)
        let reader = try ZipReader(data: archive)
        XCTAssertEqual(reader.comment, comment)
    }
}
