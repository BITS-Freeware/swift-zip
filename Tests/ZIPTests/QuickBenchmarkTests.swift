import XCTest
@testable import ZIP

/// The M5 quick benchmark: a small archive written and read in quick mode,
/// run by scripts/check.sh. It checks that the writer and reader work
/// together at scale and records the throughput.
final class QuickBenchmarkTests: XCTestCase {
    /// Write and read a small archive of mixed entries.
    func testQuickBenchmark() throws {
        let entryCount = 200
        let perEntry = 4096

        var writeBytes: UInt64 = 0
        let writeStart = Date()
        let writer = ZipWriter()
        let chunk = Data(repeating: 0x61, count: 1024)
        for i in 0..<entryCount {
            let method: UInt16 = (i % 2 == 0) ? 0 : 8
            try writer.startEntry(ZipWriteEntry(name: "entry-\(i).bin", method: method))
            var written = 0
            while written < perEntry {
                let n = min(chunk.count, perEntry - written)
                let isLast = (written + n) >= perEntry
                try writer.writeDataChunked(chunk.prefix(n), method: method, last: isLast)
                written += n
                writeBytes += UInt64(n)
            }
        }
        let archive = try writer.finish()
        writeBytes += UInt64(archive.count)
        let writeSeconds = Date().timeIntervalSince(writeStart)

        let readStart = Date()
        let reader = try ZipReader(data: archive)
        var readBytes: UInt64 = 0
        for entry in reader.entries {
            let entryReader = ZipEntryReader(data: archive, entry: entry, baseOffset: reader.baseOffset)
            let content = try entryReader.readData()
            readBytes += UInt64(content.count)
        }
        let readSeconds = Date().timeIntervalSince(readStart)

        XCTAssertEqual(readBytes, UInt64(entryCount * perEntry))
        let writeRate = Double(writeBytes) / (1024 * 1024) / writeSeconds
        let readRate = Double(readBytes) / (1024 * 1024) / readSeconds
        print(String(format: "Quick benchmark: write %.1f MiB/s, read %.1f MiB/s, archive %.1f MiB",
                     writeRate, readRate, Double(archive.count) / (1024 * 1024)))
        // The test passes as long as the round trip is correct; the rates are
        // recorded, not gated.
        XCTAssertGreaterThan(writeRate, 0)
        XCTAssertGreaterThan(readRate, 0)
    }
}
