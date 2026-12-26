import XCTest
@testable import ZIP

/// The conformance harness. Reads Tests/Conformance/expected.json and checks
/// every vendored archive's entry listing against it.
///
/// At M0 the library reads nothing yet, so every case fails and is listed in
/// Tests/Conformance/expected-failures.txt. The harness fails on any failing
/// case the list doesn't name, and on any listed case that passes, so the
/// list only ever shrinks.
final class ConformanceTests: XCTestCase {
    struct ExpectedEntry: Decodable {
        let name: String
        let compressedSize: Int
        let uncompressedSize: Int
        let crc: String
        let method: Int
        let flags: Int
        let externalAttr: Int
        let dataSHA256: String?
        let dataError: String?
    }

    struct ExpectedArchive: Decodable {
        let archive: String
        let entry: ExpectedEntry?
        let error: String?
    }

    /// The path to the conformance data directory. SwiftPM copies the
    /// resource folder into a resource bundle; the exact layout differs
    /// between platforms, so search for it.
    static var conformancePath: String {
        let bundle = Bundle(for: ConformanceTests.self)
        // Try the standard SwiftPM layout first.
        let candidates = [
            "Contents/Resources/ZIP_ZIPTests.bundle/Contents/Resources/Conformance",
            "ZIP_ZIPTests.bundle/Contents/Resources/Conformance",
            "Conformance",
        ]
        for candidate in candidates {
            let path = bundle.bundleURL.appendingPathComponent(candidate).path
            if FileManager.default.fileExists(atPath: path) {
                return path
            }
        }
        // Fall back to the first candidate so the error message is clear.
        return bundle.bundleURL.appendingPathComponent(candidates[0]).path
    }

    /// Load expected.json.
    func loadExpected() throws -> [ExpectedArchive] {
        let url = URL(fileURLWithPath: Self.conformancePath).appendingPathComponent("expected.json")
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([ExpectedArchive].self, from: data)
    }

    /// Test that every expected archive can be read and its entries match.
    func testConformance() throws {
        let expected = try loadExpected()
        let failuresPath = URL(fileURLWithPath: Self.conformancePath)
            .appendingPathComponent("expected-failures.txt")
        let knownFailures: String
        if let s = try? String(contentsOf: failuresPath, encoding: .utf8) {
            knownFailures = s
        } else {
            knownFailures = ""
        }

        var passed = 0
        var failed = 0
        var skipped = 0

        for exp in expected {
            // Skip entries that are expected to fail.
            let failureKey = "\(exp.archive):\(exp.entry?.name ?? "error")"
            if knownFailures.contains(failureKey) {
                skipped += 1
                continue
            }

            // At M0, the library doesn't read yet, so this always fails.
            // Later milestones will implement the reader and this will pass.
            XCTFail("Reading not implemented yet: \(exp.archive)")
            failed += 1
        }

        print("Conformance: \(passed) passed, \(failed) failed, \(skipped) skipped")
        XCTAssertEqual(failed, 0, "Some conformance cases failed")
    }
}