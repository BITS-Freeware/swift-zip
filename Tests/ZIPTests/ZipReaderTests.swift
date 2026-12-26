import XCTest
@testable import ZIP

/// Unit tests for the directory reader beyond the conformance archives.
final class ZipReaderTests: XCTestCase {
    /// A minimal stored archive with one entry "a.txt" containing "hi".
    private func minimalArchive() -> Data {
        var data = Data()
        // Local file header (30 bytes) + name (5) + data (2) = 37.
        data.append(contentsOf: [0x50, 0x4b, 0x03, 0x04]) // sig
        data.append(contentsOf: [0x14, 0x00]) // version needed
        data.append(contentsOf: [0x00, 0x00]) // flags
        data.append(contentsOf: [0x00, 0x00]) // method (stored)
        data.append(contentsOf: [0x00, 0x00]) // mod time
        data.append(contentsOf: [0x21, 0x00]) // mod date (1980-01-01)
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // crc
        data.append(contentsOf: [0x02, 0x00, 0x00, 0x00]) // compressed size
        data.append(contentsOf: [0x02, 0x00, 0x00, 0x00]) // uncompressed size
        data.append(contentsOf: [0x05, 0x00]) // name length
        data.append(contentsOf: [0x00, 0x00]) // extra length
        data.append(contentsOf: Array("a.txt".utf8))
        data.append(contentsOf: Array("hi".utf8))
        let cdOffset = data.count // 37
        // Central directory (46 bytes) + name (5) = 51.
        data.append(contentsOf: [0x50, 0x4b, 0x01, 0x02]) // sig
        data.append(contentsOf: [0x14, 0x00]) // version made by
        data.append(contentsOf: [0x14, 0x00]) // version needed
        data.append(contentsOf: [0x00, 0x00]) // flags
        data.append(contentsOf: [0x00, 0x00]) // method
        data.append(contentsOf: [0x00, 0x00]) // mod time
        data.append(contentsOf: [0x21, 0x00]) // mod date
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // crc
        data.append(contentsOf: [0x02, 0x00, 0x00, 0x00]) // compressed size
        data.append(contentsOf: [0x02, 0x00, 0x00, 0x00]) // uncompressed size
        data.append(contentsOf: [0x05, 0x00]) // name length
        data.append(contentsOf: [0x00, 0x00]) // extra length
        data.append(contentsOf: [0x00, 0x00]) // comment length
        data.append(contentsOf: [0x00, 0x00]) // disk number
        data.append(contentsOf: [0x00, 0x00]) // internal attrs
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // external attrs
        data.append(contentsOf: [0x00, 0x00, 0x00, 0x00]) // local header offset
        data.append(contentsOf: Array("a.txt".utf8))
        let cdSize = data.count - cdOffset // 51
        // End of central directory (22 bytes).
        data.append(contentsOf: [0x50, 0x4b, 0x05, 0x06]) // sig
        data.append(contentsOf: [0x00, 0x00]) // disk number
        data.append(contentsOf: [0x00, 0x00]) // disk with CD
        data.append(contentsOf: [0x01, 0x00]) // entries on this disk
        data.append(contentsOf: [0x01, 0x00]) // total entries
        data.append(contentsOf: [UInt8(cdSize & 0xFF), UInt8((cdSize >> 8) & 0xFF), UInt8((cdSize >> 16) & 0xFF), UInt8((cdSize >> 24) & 0xFF)])
        data.append(contentsOf: [UInt8(cdOffset & 0xFF), UInt8((cdOffset >> 8) & 0xFF), UInt8((cdOffset >> 16) & 0xFF), UInt8((cdOffset >> 24) & 0xFF)])
        data.append(contentsOf: [0x00, 0x00]) // comment length
        return data
    }

    func testMinimalArchive() throws {
        let data = minimalArchive()
        let reader = try ZipReader(data: data)
        XCTAssertEqual(reader.entries.count, 1)
        XCTAssertEqual(reader.entries[0].name, "a.txt")
        XCTAssertEqual(reader.entries[0].uncompressedSize, 2)
        XCTAssertEqual(reader.entries[0].compressedSize, 2)
        XCTAssertEqual(reader.entries[0].method, 0)
    }

    func testCodePage437Decode() {
        // 0x80 is Ç in code page 437.
        XCTAssertEqual(CodePage437.scalar(0x80), "Ç")
        // 0x41 is A in ASCII.
        XCTAssertEqual(CodePage437.scalar(0x41), "A")
        // Decode a name with high bytes.
        let name = CodePage437.decode([0x66, 0x69, 0x6c, 0x65, 0x80])
        XCTAssertEqual(name, "fileÇ")
    }
}
