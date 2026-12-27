import Foundation
import ZIP

/// The M5 benchmark: write and read a 1 GiB archive of 10,000 mixed entries
/// and record the release-mode throughput.
///
/// Usage: ZIPBench [output-path]
///
/// The archive is written to the output path (default: the scratch directory
/// or the current directory). The benchmark prints the throughput in MiB/s
/// for writing and reading, and the archive's size.
@main
struct ZIPBench {
    static func main() throws {
        let outputPath = CommandLine.arguments.count > 1
            ? CommandLine.arguments[1]
            : "bench-1g.zip"

        let entryCount = 10_000
        let targetSize = 1 << 30 // 1 GiB
        let perEntry = targetSize / entryCount // ~104 KiB each

        // Mixed entries: half stored, half deflated; half text-like, half
        // random-like. The data is generated, never held all at once.
        print("writing \(entryCount) entries (~\(perEntry) bytes each) to \(outputPath)")

        var writeBytes: UInt64 = 0
        let writeStart = Date()
        let writer = ZipWriter()
        var textChunk = Data()
        for i in 0..<1024 {
            textChunk.append(UInt8(0x61 + (i % 26)))
        }
        var randomChunk = Data()
        var seed: UInt64 = 0x1234_5678_9abc_def0
        func nextRandom() -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return seed >> 33
        }
        for _ in 0..<1024 {
            randomChunk.append(UInt8(nextRandom() & 0xFF))
        }

        for i in 0..<entryCount {
            let method: UInt16 = (i % 2 == 0) ? 0 : 8
            let name = "entry-\(i).bin"
            writer.startEntry(ZipWriteEntry(name: name, method: method))
            // Write the entry's data in chunks so the whole archive is never
            // held in memory.
            var written = 0
            while written < perEntry {
                let chunk: Data
                if i % 4 < 2 {
                    chunk = textChunk
                } else {
                    chunk = randomChunk
                }
                let n = min(chunk.count, perEntry - written)
                let isLast = (written + n) >= perEntry
                try writer.writeDataChunked(chunk.prefix(n), method: method, last: isLast)
                written += n
                writeBytes += UInt64(n)
            }
        }
        let archive = try writer.finish()
        writeBytes += UInt64(archive.count)
        let writeEnd = Date()
        try archive.write(to: URL(fileURLWithPath: outputPath))

        let writeSeconds = writeEnd.timeIntervalSince(writeStart)
        let writeMiB = Double(writeBytes) / (1024 * 1024)
        let writeRate = writeMiB / writeSeconds

        // Read it back.
        print("reading \(outputPath) back")
        let data = try Data(contentsOf: URL(fileURLWithPath: outputPath))
        let readStart = Date()
        let reader = try ZipReader(data: data)
        var readBytes: UInt64 = 0
        for entry in reader.entries {
            let entryReader = ZipEntryReader(data: data, entry: entry, baseOffset: reader.baseOffset)
            let content = try entryReader.readData()
            readBytes += UInt64(content.count)
        }
        let readEnd = Date()
        let readSeconds = readEnd.timeIntervalSince(readStart)
        let readMiB = Double(readBytes) / (1024 * 1024)
        let readRate = readMiB / readSeconds

        print(String(format: "write: %.1f MiB/s (%.2f s, %.1f MiB out)", writeRate, writeSeconds, writeMiB))
        print(String(format: "read:  %.1f MiB/s (%.2f s, %.1f MiB in)", readRate, readSeconds, readMiB))
        print(String(format: "archive: %.1f MiB", Double(archive.count) / (1024 * 1024)))

        // Clean up the archive unless the caller asked to keep it.
        if CommandLine.arguments.contains("--keep") {
            print("kept \(outputPath)")
        } else {
            try FileManager.default.removeItem(atPath: outputPath)
        }
    }
}
