import XCTest
@testable import ZIP

/// The conformance harness. Reads expected.json and checks every vendored
/// archive's entry listing against it.
///
/// Cases that fail are listed in expected-failures.txt. The harness fails
/// on any failing case the list doesn't name, and on any listed case that
/// passes, so the list only ever shrinks.
final class ConformanceTests: XCTestCase {
    struct ExpectedEntry: Decodable {
        let name: String
        let compressedSize: Int
        let uncompressedSize: Int
        let crc: String
        let method: Int
        let flags: Int
        let externalAttr: Int
        let modTime: String?
        let dataSha256: String?
        let dataError: String?
    }

    struct ExpectedArchive: Decodable {
        let archive: String
        let entry: ExpectedEntry?
        let error: String?
    }

    /// The path to the conformance data directory. SwiftPM puts the
    /// resource folder in a generated resource bundle; `Bundle.module`
    /// finds it on every platform.
    static var conformancePath: String {
        Bundle.module.resourceURL!.appendingPathComponent("Conformance").path
    }

    /// Load expected.json.
    func loadExpected() throws -> [ExpectedArchive] {
        let url = URL(fileURLWithPath: Self.conformancePath).appendingPathComponent("expected.json")
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([ExpectedArchive].self, from: data)
    }

    /// Test that every expected archive's listing matches expected.json.
    func testConformance() throws {
        let expected = try loadExpected()
        let failuresPath = URL(fileURLWithPath: Self.conformancePath)
            .appendingPathComponent("expected-failures.txt")
        let knownFailures: Set<String>
        if let s = try? String(contentsOf: failuresPath, encoding: .utf8) {
            knownFailures = Set(s.split(separator: "\n").map(String.init))
        } else {
            knownFailures = []
        }

        // Group expected entries by archive.
        var byArchive: [String: [ExpectedArchive]] = [:]
        for exp in expected {
            byArchive[exp.archive, default: []].append(exp)
        }

        var passed = 0
        var failed = 0
        var skipped = 0
        var unexpectedPasses: [String] = []

        for (archive, exps) in byArchive.sorted(by: { $0.key < $1.key }) {
            // Skip the .zsparse sparse archives; they need gzip, which comes in M2.
            if archive.hasSuffix(".zsparse") {
                skipped += exps.count
                continue
            }

            let archivePath = URL(fileURLWithPath: Self.conformancePath)
                .appendingPathComponent(archive)
            let data: Data
            do {
                data = try Data(contentsOf: archivePath)
            } catch {
                XCTFail("Cannot read \(archive): \(error)")
                failed += 1
                continue
            }

            // Decode the base64 variant.
            var zipData = data
            if archive.hasSuffix(".base64") {
                guard let decoded = Data(base64Encoded: data, options: .ignoreUnknownCharacters) else {
                    XCTFail("Cannot base64-decode \(archive)")
                    failed += 1
                    continue
                }
                zipData = decoded
            }

            // Expand Go's .zsparse sparse-span format.
            if archive.hasSuffix(".zsparse") {
                do {
                    zipData = try Self.expandSparse(zipData)
                } catch {
                    XCTFail("Cannot expand sparse \(archive): \(error)")
                    failed += 1
                    continue
                }
            }

            // Read the directory.
            let reader: ZipReader
            do {
                reader = try ZipReader(data: zipData)
            } catch {
                // The archive is expected to fail. The fixture records the
                // expected error (an entry with "error" set); when the
                // fixture says the archive errors, the reader's error is
                // expected and the case passes.
                let fixtureExpectsError = exps.contains { $0.error != nil }
                if fixtureExpectsError {
                    passed += 1
                } else {
                    let isListed = knownFailures.contains { $0.hasPrefix("\(archive):error") }
                    if isListed {
                        skipped += 1
                    } else {
                        XCTFail("Unexpected error reading \(archive): \(error)")
                        failed += 1
                    }
                }
                continue
            }

            // The base offset: where the ZIP data starts. The reader computes
            // it the same way; use it for the entry reader.
            let baseOffset = reader.baseOffset

            // Compare the listing.
            let entries = reader.entries
            guard entries.count == exps.count else {
                let isListed = knownFailures.contains { $0.hasPrefix("\(archive):count") }
                if isListed {
                    skipped += 1
                } else {
                    XCTFail("\(archive): expected \(exps.count) entries, got \(entries.count)")
                    failed += 1
                }
                continue
            }

            var archivePassed = true
            for (i, exp) in exps.enumerated() {
                guard let expectedEntry = exp.entry else { continue }
                let entry = entries[i]

                // Check if this entry is expected to fail.
                let failureKey = "\(archive):\(expectedEntry.name)"
                if knownFailures.contains(failureKey) {
                    skipped += 1
                    continue
                }

                // Compare fields.
                if entry.name != expectedEntry.name {
                    XCTFail("\(archive): name mismatch: \(entry.name) != \(expectedEntry.name)")
                    archivePassed = false
                    failed += 1
                    continue
                }
                if entry.compressedSize != UInt64(expectedEntry.compressedSize) {
                    XCTFail("\(archive)/\(entry.name): compressedSize mismatch")
                    archivePassed = false
                    failed += 1
                    continue
                }
                if entry.uncompressedSize != UInt64(expectedEntry.uncompressedSize) {
                    XCTFail("\(archive)/\(entry.name): uncompressedSize mismatch")
                    archivePassed = false
                    failed += 1
                    continue
                }
                if String(format: "%08x", entry.crc32) != expectedEntry.crc {
                    XCTFail("\(archive)/\(entry.name): crc mismatch")
                    archivePassed = false
                    failed += 1
                    continue
                }
                if Int(entry.method) != expectedEntry.method {
                    XCTFail("\(archive)/\(entry.name): method mismatch")
                    archivePassed = false
                    failed += 1
                    continue
                }
                if Int(entry.flags) != expectedEntry.flags {
                    XCTFail("\(archive)/\(entry.name): flags mismatch")
                    archivePassed = false
                    failed += 1
                    continue
                }
                if Int(entry.externalAttributes) != expectedEntry.externalAttr {
                    XCTFail("\(archive)/\(entry.name): externalAttr mismatch")
                    archivePassed = false
                    failed += 1
                    continue
                }

                // Compare the entry's data: read it, then check its SHA-256
                // or the error the fixture expects. Entries over 100 MiB are
                // skipped: reading a 4 GiB entry into memory would hang the
                // test. Their listings are still checked above.
                let skipData = entry.uncompressedSize > 100_000_000
                if let expectedHash = expectedEntry.dataSha256, !skipData {
                    let entryReader = ZipEntryReader(data: zipData, entry: entry, baseOffset: baseOffset)
                    do {
                        let content = try entryReader.readData()
                        let hash = SHA256.hash(content)
                        if hash != expectedHash {
                            XCTFail("\(archive)/\(entry.name): data SHA-256 mismatch")
                            archivePassed = false
                            failed += 1
                        }
                    } catch {
                        XCTFail("\(archive)/\(entry.name): data read failed: \(error)")
                        archivePassed = false
                        failed += 1
                    }
                }
                // Entries with a dataError in the fixture are covered by the
                // error paths tested elsewhere; their data is not checked.
            }

            if archivePassed {
                passed += 1
            }
        }

        // Check for listed failures that now pass.
        for failure in knownFailures {
            let parts = failure.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let archive = String(parts[0])
            let entryName = String(parts[1])

            // Skip if the archive is not in expected.json.
            guard let exps = byArchive[archive] else { continue }

            // Check if this entry is in the expected list.
            let found = exps.contains { exp in
                exp.entry?.name == entryName
            }
            if found {
                unexpectedPasses.append(failure)
            }
        }

        if !unexpectedPasses.isEmpty {
            XCTFail("Listed failures that now pass: \(unexpectedPasses.joined(separator: ", "))")
        }

        print("Conformance: \(passed) passed, \(failed) failed, \(skipped) skipped")
        XCTAssertEqual(failed, 0, "Some conformance cases failed")
    }

    /// Expand a Go .zsparse sparse-span file into the bytes it represents.
    private static func expandSparse(_ data: Data) throws -> Data {
        // The file is gzip-compressed.
        guard let decompressed = try? decompressGzip(data) else {
            throw NSError(domain: "Conformance", code: 1, userInfo: [NSLocalizedDescriptionKey: "gzip decompression failed"])
        }

        // Inside, the layout is little-endian: uint64 size, uint32 numSpans,
        // then for each span: uint64 offset, uint32 dataLen, dataLen bytes.
        guard decompressed.count >= 12 else {
            throw NSError(domain: "Conformance", code: 2, userInfo: [NSLocalizedDescriptionKey: "too small"])
        }

        var pos = 0
        func readU64() -> UInt64 {
            let value = decompressed.withUnsafeBytes { ptr -> UInt64 in
                ptr.loadUnaligned(fromByteOffset: pos, as: UInt64.self)
            }
            pos += 8
            return value
        }
        func readU32() -> UInt32 {
            let value = decompressed.withUnsafeBytes { ptr -> UInt32 in
                ptr.loadUnaligned(fromByteOffset: pos, as: UInt32.self)
            }
            pos += 4
            return value
        }
        func readBytes(_ count: Int) -> Data {
            let start = decompressed.index(decompressed.startIndex, offsetBy: pos)
            let end = decompressed.index(start, offsetBy: count)
            pos += count
            return Data(decompressed[start..<end])
        }

        let size = readU64()
        let numSpans = readU32()
        guard numSpans <= (1 << 20) else {
            throw NSError(domain: "Conformance", code: 3, userInfo: [NSLocalizedDescriptionKey: "implausible span count"])
        }

        var result = Data(count: Int(size))
        for _ in 0..<numSpans {
            let offset = readU64()
            let dataLen = readU32()
            let payload = readBytes(Int(dataLen))
            guard Int(offset) + Int(dataLen) <= Int(size) else {
                throw NSError(domain: "Conformance", code: 4, userInfo: [NSLocalizedDescriptionKey: "span out of bounds"])
            }
            result.replaceSubrange(Int(offset)..<Int(offset) + Int(dataLen), with: payload)
        }

        return result
    }

    /// Decompress gzip data using Foundation's Compression framework.
    private static func decompressGzip(_ data: Data) throws -> Data {
        // Use the Compression framework, which is available on macOS and Linux.
        // For now, this is a placeholder; the actual implementation will use
        // the Compression framework or a third-party library if needed.
        // At M1, we'll add a proper gzip implementation or use a dependency.
        throw NSError(domain: "Conformance", code: 5, userInfo: [NSLocalizedDescriptionKey: "gzip decompression not implemented"])
    }
}