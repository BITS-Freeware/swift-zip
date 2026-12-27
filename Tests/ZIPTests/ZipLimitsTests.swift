import XCTest
@testable import ZIP

/// Tests for the safety limits.
final class ZipLimitsTests: XCTestCase {
    /// A small archive with one entry.
    private func smallArchive() throws -> Data {
        let w = ZipWriter()
        try w.startEntry(ZipWriteEntry(name: "a.txt", method: 0))
        try w.writeData(Data("hello".utf8), method: 0)
        return try w.finish()
    }

    /// The default limits allow a small archive.
    func testDefaultLimitsAllowSmallArchive() throws {
        let data = try smallArchive()
        let reader = try ZipReader(data: data)
        let limits = ZipLimits()
        XCTAssertNoThrow(try limits.check(archive: reader.entries))
    }

    /// A low entry-count limit rejects the archive.
    func testMaxEntries() throws {
        let data = try smallArchive()
        let reader = try ZipReader(data: data)
        let limits = ZipLimits(maxEntries: 0)
        XCTAssertThrowsError(try limits.check(archive: reader.entries)) { error in
            guard case ZipError.limitExceeded(let what) = error else {
                XCTFail("wrong error: \(error)")
                return
            }
            XCTAssertTrue(what.contains("entries"))
        }
    }

    /// A low per-entry size limit rejects the archive.
    func testMaxEntrySize() throws {
        let data = try smallArchive()
        let reader = try ZipReader(data: data)
        let limits = ZipLimits(maxEntryUncompressedSize: 1)
        XCTAssertThrowsError(try limits.check(archive: reader.entries)) { error in
            guard case ZipError.limitExceeded(let what) = error else {
                XCTFail("wrong error: \(error)")
                return
            }
            XCTAssertTrue(what.contains("uncompressed size"))
        }
    }

    /// A low total size limit rejects the archive.
    func testMaxTotalSize() throws {
        let data = try smallArchive()
        let reader = try ZipReader(data: data)
        let limits = ZipLimits(maxTotalUncompressedSize: 1)
        XCTAssertThrowsError(try limits.check(archive: reader.entries)) { error in
            guard case ZipError.limitExceeded(let what) = error else {
                XCTFail("wrong error: \(error)")
                return
            }
            XCTAssertTrue(what.contains("total"))
        }
    }

    /// A high compression ratio limit rejects a highly compressed entry.
    func testMaxCompressionRatio() throws {
        // Write a highly compressible entry: 1000 bytes of zeros.
        let w = ZipWriter()
        try w.startEntry(ZipWriteEntry(name: "zeros.bin", method: 8))
        try w.writeData(Data(repeating: 0, count: 1000), method: 8)
        let data = try w.finish()
        let reader = try ZipReader(data: data)
        let limits = ZipLimits(maxCompressionRatio: 10)
        XCTAssertThrowsError(try limits.check(archive: reader.entries)) { error in
            guard case ZipError.limitExceeded(let what) = error else {
                XCTFail("wrong error: \(error)")
                return
            }
            XCTAssertTrue(what.contains("ratio"))
        }
    }

    /// A short name limit rejects a long name.
    func testMaxNameLength() throws {
        let w = ZipWriter()
        try w.startEntry(ZipWriteEntry(name: String(repeating: "a", count: 100), method: 0))
        try w.writeData(Data("x".utf8), method: 0)
        let data = try w.finish()
        let reader = try ZipReader(data: data)
        let limits = ZipLimits(maxNameLength: 10)
        XCTAssertThrowsError(try limits.check(archive: reader.entries)) { error in
            guard case ZipError.limitExceeded(let what) = error else {
                XCTFail("wrong error: \(error)")
                return
            }
            XCTAssertTrue(what.contains("name"))
        }
    }

    /// Unlimited limits allow anything.
    func testUnlimitedLimits() throws {
        let data = try smallArchive()
        let reader = try ZipReader(data: data)
        XCTAssertNoThrow(try ZipLimits.unlimited.check(archive: reader.entries))
    }
}
