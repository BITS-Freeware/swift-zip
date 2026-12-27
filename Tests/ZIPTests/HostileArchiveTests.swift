import XCTest
@testable import ZIP

/// Tests for the hostile archives built by scripts/make-hostile.py. Each
/// archive must fail with its exact expected error.
final class HostileArchiveTests: XCTestCase {
    /// The path to the hostile archives directory.
    static var hostilePath: String {
        Bundle.module.resourceURL!
            .appendingPathComponent("Conformance/hostile").path
    }

    /// Read the archive and return the error it produces, or nil when it
    /// reads cleanly. Reads each entry's data too, so a local-header/CD
    /// mismatch is caught.
    private func errorReading(_ data: Data) -> Error? {
        do {
            let reader = try ZipReader(data: data)
            do {
                try ZipOverlap.check(entries: reader.entries, baseOffset: reader.baseOffset)
                try ZipLimits().check(archive: reader.entries)
                // Read each entry's data; a mismatch surfaces here.
                for entry in reader.entries {
                    let entryReader = ZipEntryReader(
                        data: data, entry: entry, baseOffset: reader.baseOffset)
                    _ = try entryReader.readData()
                }
                return nil
            } catch {
                return error
            }
        } catch {
            return error
        }
    }

    /// Every hostile archive fails with its expected error.
    func testHostileArchives() throws {
        let manifestPath = URL(fileURLWithPath: Self.hostilePath)
            .appendingPathComponent("hostile.json")
        let manifest = try String(contentsOf: manifestPath, encoding: .utf8)

        // Parse the manifest: a list of {"archive": ..., "expected_error": ...}.
        // Simple line-based parse to avoid a JSON decoder dependency here.
        var cases: [(archive: String, expected: String)] = []
        for line in manifest.split(separator: "\n") {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("\"archive\"") {
                let archive = line
                    .replacingOccurrences(of: "\"archive\": ", with: "")
                    .replacingOccurrences(of: "\",", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                cases.append((archive: archive, expected: ""))
            } else if line.hasPrefix("\"expected_error\""), !cases.isEmpty {
                let expected = line
                    .replacingOccurrences(of: "\"expected_error\": ", with: "")
                    .replacingOccurrences(of: "\",", with: "")
                    .replacingOccurrences(of: "\"", with: "")
                cases[cases.count - 1].expected = expected
            }
        }
        XCTAssertFalse(cases.isEmpty, "no hostile cases found")

        for testCase in cases {
            // The manifest's archive path is relative to the Conformance
            // directory; hostilePath already points at the hostile folder.
            let fileName = (testCase.archive as NSString).lastPathComponent
            let url = URL(fileURLWithPath: Self.hostilePath)
                .appendingPathComponent(fileName)
            let data = try Data(contentsOf: url)
            let error = errorReading(data)

            guard let error else {
                if testCase.expected.isEmpty {
                    // The archive is expected to read cleanly.
                    continue
                }
                XCTFail("\(testCase.archive): expected error '\(testCase.expected)', got none")
                continue
            }
            let description = String(describing: error)
            XCTAssertTrue(
                description.contains(testCase.expected),
                "\(testCase.archive): expected '\(testCase.expected)', got '\(description)'"
            )
        }
    }
}
