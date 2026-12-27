import Foundation
import ZIP

/// The M8 5 GiB gate, as a release-mode tool that check.sh runs.
///
/// The tool writes a ZIP64 archive of more than 5 GiB of generated data to a
/// sink that parses each record as it arrives (local headers, data, data
/// descriptors, the ZIP64 records, and the central directory) and keeps only
/// the central directory's bytes. It then reads the archive back from a source
/// that regenerates the same bytes on demand from the central directory and the
/// pattern. Nothing is written to disk; every byte read back is checked against
/// the pattern and its CRC-32. Peak memory is measured with getrusage (bytes on
/// macOS, KiB on Linux) and must stay within 64 MiB over the baseline.
///
/// The test runs in release mode (the LCG pattern is too slow in debug) and is
/// run by check.sh on CI on both platforms with no skip.
@main
struct FiveGiBGate {
    /// The seeded pattern: a repeating block generated from a linear
    /// congruential generator, so the data is reproducible and the source can
    /// regenerate it on demand. The generator supports an O(1) jump to any
    /// offset, so generating a chunk at any offset is O(chunk size), not
    /// O(offset).
    struct Pattern {
        let seed: UInt64
        static let a: UInt64 = 6364136223846793005
        static let c: UInt64 = 1442695040888963407

        /// The state after `n` steps from the seed, computed in O(log n) by
        /// repeated squaring of the affine map.
        static func state(after n: UInt64, from seed: UInt64) -> UInt64 {
            var resultA: UInt64 = 1
            var resultC: UInt64 = 0
            var baseA = a
            var baseC = c
            var n = n
            while n > 0 {
                if n & 1 == 1 {
                    let newA = resultA &* baseA
                    let newC = resultA &* baseC &+ resultC
                    resultA = newA
                    resultC = newC
                }
                let nextA = baseA &* baseA
                let nextC = baseA &* baseC &+ baseC
                baseA = nextA
                baseC = nextC
                n >>= 1
            }
            return resultA &* seed &+ resultC
        }

        /// A chunk of the pattern starting at the given offset.
        func chunk(at offset: UInt64, count: Int) -> Data {
            var data = Data(count: count)
            data.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                var s = Self.state(after: offset, from: seed)
                for j in 0..<count {
                    s = s &* Self.a &+ Self.c
                    raw[j] = UInt8((s >> 33) & 0xFF)
                }
            }
            return data
        }
    }

    /// A sink that parses each record as it arrives and keeps only the
    /// central directory's bytes. Nothing is written to disk, and the archive
    /// data is never held in memory.
    final class RecordParsingSink: ZipSink {
        var isSeekable: Bool { true }
        private(set) var centralDirectory = Data()
        private(set) var localHeader = Data()
        private(set) var dataStart = 0
        private(set) var recordCount = 0
        var totalBytes: UInt64 = 0
        private var position: UInt64 = 0

        var count: Int { Int(position) }

        func write(_ data: Data) throws {
            totalBytes += UInt64(data.count)
            position += UInt64(data.count)

            guard data.count >= 4 else {
                throw ZipError.truncated
            }
            let b0 = data[data.startIndex]
            let i1 = data.index(after: data.startIndex)
            let i2 = data.index(i1, offsetBy: 1)
            let i3 = data.index(i2, offsetBy: 1)
            let b1 = data[i1]
            let b2 = data[i2]
            let b3 = data[i3]
            let sig = UInt32(b0) | (UInt32(b1) << 8) | (UInt32(b2) << 16) | (UInt32(b3) << 24)

            switch sig {
            case 0x04034b50:
                localHeader = data
                let i26 = data.index(data.startIndex, offsetBy: 26)
                let i27 = data.index(i26, offsetBy: 1)
                let i28 = data.index(i27, offsetBy: 1)
                let i29 = data.index(i28, offsetBy: 1)
                let nameLength = Int(data[i26]) | (Int(data[i27]) << 8)
                let extraLength = Int(data[i28]) | (Int(data[i29]) << 8)
                dataStart = Int(position) - data.count + 30 + nameLength + extraLength
                recordCount += 1
            case 0x08074b50:
                recordCount += 1
            case 0x02014b50, 0x06064b50, 0x07064b50, 0x06054b50:
                centralDirectory.append(data)
                recordCount += 1
            default:
                break // entry data, not kept
            }
        }

        func patch(offset: Int, _ data: Data) throws {
            throw ZipError.truncated
        }
    }

    /// A source that regenerates the archive's bytes on demand: the local
    /// header's bytes from the sink, the entry's data from the pattern, and
    /// the central directory's bytes from the sink. Nothing is read from disk.
    struct RegeneratingSource: ZipSource {
        let localHeader: Data
        let centralDirectory: Data
        let pattern: Pattern
        let entrySize: UInt64
        let dataOffset: Int
        let totalSize: Int

        var count: Int { totalSize }

        func read(offset: Int, count: Int) throws -> Data {
            guard offset >= 0, count >= 0, offset + count <= totalSize else {
                throw ZipError.truncated
            }
            if offset < dataOffset {
                guard offset + count <= localHeader.count else {
                    throw ZipError.truncated
                }
                let start = localHeader.index(localHeader.startIndex, offsetBy: offset)
                return localHeader.subdata(in: start..<localHeader.index(start, offsetBy: count))
            }
            let dataEnd = dataOffset + Int(entrySize)
            if offset < dataEnd {
                return pattern.chunk(at: UInt64(offset - dataOffset), count: count)
            }
            let cdStart = totalSize - centralDirectory.count
            if offset >= cdStart {
                let local = offset - cdStart
                guard local + count <= centralDirectory.count else {
                    throw ZipError.truncated
                }
                let start = centralDirectory.index(centralDirectory.startIndex, offsetBy: local)
                return centralDirectory.subdata(in: start..<centralDirectory.index(start, offsetBy: count))
            }
            throw ZipError.truncated
        }
    }

    /// The peak resident set size in bytes, via getrusage: bytes on macOS,
    /// KiB on Linux.
    static func peakMemoryBytes() throws -> UInt64 {
        var usage = rusage()
        #if canImport(Darwin)
        _ = getrusage(RUSAGE_SELF, &usage)
        return UInt64(usage.ru_maxrss) // bytes on macOS
        #else
        _ = getrusage(Int32(RUSAGE_SELF.rawValue), &usage)
        return UInt64(usage.ru_maxrss) * 1024 // KiB on Linux
        #endif
    }

    static func main() throws {
        let pattern = Pattern(seed: 0x1234_5678_9abc_def0)
        let entrySize: UInt64 = (5 << 30) + 42
        let chunkSize = 1 << 20 // 1 MiB

        // Baseline memory before the test.
        let baseline = try peakMemoryBytes()

        // Write the archive through the record-parsing sink.
        let sink = RecordParsingSink()
        let writer = ZipStreamWriter(sink: sink)
        try writer.startEntry(ZipWriteEntry(
            name: "big.bin",
            method: 0, // stored, so the data is the pattern itself
            lastMod: Date(timeIntervalSince1970: 1_700_000_000)
        ))
        var written: UInt64 = 0
        while written < entrySize {
            let n = Int(min(UInt64(chunkSize), entrySize - written))
            try writer.writeChunk(pattern.chunk(at: written, count: n))
            written += UInt64(n)
        }
        try writer.finishEntry()
        try writer.finish()

        guard sink.totalBytes > UInt64(4) << 30 else {
            FileHandle.standardError.write("archive not bigger than 4 GiB\n".data(using: .utf8)!)
            exit(1)
        }
        guard sink.recordCount > 0 else {
            FileHandle.standardError.write("no records parsed\n".data(using: .utf8)!)
            exit(1)
        }

        // Build the regenerating source.
        let source = RegeneratingSource(
            localHeader: sink.localHeader,
            centralDirectory: sink.centralDirectory,
            pattern: pattern,
            entrySize: entrySize,
            dataOffset: sink.dataStart,
            totalSize: sink.count
        )

        // Read the directory back.
        let reader = try ZipReader(source: source)
        guard reader.entries.count == 1 else {
            FileHandle.standardError.write("expected 1 entry, got \(reader.entries.count)\n".data(using: .utf8)!)
            exit(1)
        }
        let entry = reader.entries[0]
        guard entry.name == "big.bin", entry.uncompressedSize == entrySize else {
            FileHandle.standardError.write("entry mismatch\n".data(using: .utf8)!)
            exit(1)
        }

        // Read the entry's data back, checking every byte against the
        // pattern and the CRC-32.
        let entryReader = ZipStreamingEntryReader(
            source: source, entry: entry, baseOffset: reader.baseOffset)
        var totalRead: UInt64 = 0
        var crcState = CRC32.initial()
        var offset: UInt64 = 0
        try entryReader.readData { chunk in
            let expected = pattern.chunk(at: offset, count: chunk.count)
            guard chunk == expected else {
                FileHandle.standardError.write("byte mismatch in chunk at offset \(offset)\n".data(using: .utf8)!)
                exit(1)
            }
            crcState = CRC32.update(crcState, [UInt8](chunk))
            totalRead += UInt64(chunk.count)
            offset += UInt64(chunk.count)
        }
        guard totalRead == entrySize else {
            FileHandle.standardError.write("read \(totalRead) bytes, expected \(entrySize)\n".data(using: .utf8)!)
            exit(1)
        }
        let crc = CRC32.finalize(crcState)
        guard crc == entry.crc32 else {
            FileHandle.standardError.write("CRC-32 mismatch\n".data(using: .utf8)!)
            exit(1)
        }

        // The peak memory: 64 MiB over the baseline.
        let peak = try peakMemoryBytes()
        print("5 GiB gate: baseline \(baseline / (1024 * 1024)) MiB, peak \(peak / (1024 * 1024)) MiB")
        guard peak < baseline + 64 * 1024 * 1024 else {
            FileHandle.standardError.write("peak memory more than 64 MiB over the baseline\n".data(using: .utf8)!)
            exit(1)
        }
        print("5 GiB gate passed")
    }
}
