import XCTest
@testable import ZIP

/// Tests for the extraction helpers.
final class ZipExtractionTests: XCTestCase {
    /// A safe name passes.
    func testSafeName() throws {
        XCTAssertNoThrow(try ZipExtraction.checkName("hello.txt"))
        XCTAssertNoThrow(try ZipExtraction.checkName("sub/nested.txt"))
        XCTAssertNoThrow(try ZipExtraction.checkName("a/b/c/d.txt"))
    }

    /// An absolute path is refused.
    func testAbsolutePath() {
        XCTAssertThrowsError(try ZipExtraction.checkName("/etc/passwd")) { error in
            guard case ZipExtraction.PathEscapeError.absolutePath = error else {
                XCTFail("wrong error: \(error)")
                return
            }
        }
    }

    /// A backslash is refused.
    func testBackslash() {
        XCTAssertThrowsError(try ZipExtraction.checkName("foo\\bar")) { error in
            guard case ZipExtraction.PathEscapeError.backslash = error else {
                XCTFail("wrong error: \(error)")
                return
            }
        }
    }

    /// A parent reference is refused.
    func testParentReference() {
        XCTAssertThrowsError(try ZipExtraction.checkName("../etc/passwd")) { error in
            guard case ZipExtraction.PathEscapeError.parentReference = error else {
                XCTFail("wrong error: \(error)")
                return
            }
        }
        XCTAssertThrowsError(try ZipExtraction.checkName("foo/../../etc/passwd")) { error in
            guard case ZipExtraction.PathEscapeError.parentReference = error else {
                XCTFail("wrong error: \(error)")
                return
            }
        }
    }

    /// A name that is just "." or empty is refused.
    func testDotAndEmpty() {
        XCTAssertThrowsError(try ZipExtraction.checkName("."))
        XCTAssertThrowsError(try ZipExtraction.checkName(""))
    }

    /// Resolve stays inside the target.
    func testResolveInside() throws {
        let target = URL(fileURLWithPath: "/tmp/target")
        let resolved = try ZipExtraction.resolve("sub/file.txt", target: target)
        XCTAssertTrue(resolved.path.hasPrefix("/tmp/target"))
    }

    /// Resolve refuses a path that escapes.
    func testResolveEscapes() {
        let target = URL(fileURLWithPath: "/tmp/target")
        XCTAssertThrowsError(try ZipExtraction.resolve("../escape.txt", target: target))
    }

    /// A symlink is detected by its Unix mode.
    func testIsSymlink() {
        let symlinkEntry = ZipEntry(
            name: "link",
            uncompressedSize: 5,
            compressedSize: 5,
            crc32: 0,
            method: 0,
            flags: 0,
            dosTime: 0,
            dosDate: 0,
            externalAttributes: 0xA1FF0000, // symlink mode in the high 16 bits
            localHeaderOffset: 0,
            versionNeededToExtract: 0,
            extraFields: [],
            extendedTime: nil
        )
        XCTAssertTrue(ZipExtraction.isSymlink(symlinkEntry))

        let regularEntry = ZipEntry(
            name: "file.txt",
            uncompressedSize: 5,
            compressedSize: 5,
            crc32: 0,
            method: 0,
            flags: 0,
            dosTime: 0,
            dosDate: 0,
            externalAttributes: 0x81A40000, // regular file mode
            localHeaderOffset: 0,
            versionNeededToExtract: 0,
            extraFields: [],
            extendedTime: nil
        )
        XCTAssertFalse(ZipExtraction.isSymlink(regularEntry))
    }

    /// A symlink target that escapes is refused.
    func testSymlinkTargetEscape() {
        XCTAssertThrowsError(try ZipExtraction.checkSymlinkTarget("/etc/passwd", from: "link"))
        XCTAssertThrowsError(try ZipExtraction.checkSymlinkTarget("../escape", from: "link"))
        XCTAssertThrowsError(try ZipExtraction.checkSymlinkTarget("foo\\bar", from: "link"))
    }

    /// A safe symlink target passes.
    func testSafeSymlinkTarget() {
        XCTAssertNoThrow(try ZipExtraction.checkSymlinkTarget("target.txt", from: "link"))
        XCTAssertNoThrow(try ZipExtraction.checkSymlinkTarget("sub/target.txt", from: "link"))
    }
}
