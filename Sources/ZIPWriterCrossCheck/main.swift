import Foundation
import ZIP

/// The M7 writer cross-check tool: writes a fixed set of archives covering
/// both methods, seekable and non-seekable sinks, ZIP64 by size and by count,
/// UTF-8 names, empty files, directories, symbolic links, comments, and
/// deterministic mode into a folder, and prints a manifest that check.sh
/// cross-checks with Python's zipfile and unzip -t.
///
/// Usage: ZIPWriterCrossCheck <output-dir>
@main
struct ZIPWriterCrossCheck {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count > 1 else {
            FileHandle.standardError.write("usage: ZIPWriterCrossCheck <output-dir>\n".data(using: .utf8)!)
            exit(2)
        }
        let outDir = args[1]
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

        var manifest: [String] = []

        // 1. Stored and deflated, seekable sink (ZipDataSink).
        do {
            let writer = ZipWriter()
            try writer.startEntry(ZipWriteEntry(name: "stored.txt", method: 0))
            try writer.writeData(Data("stored content\n".utf8), method: 0)
            try writer.startEntry(ZipWriteEntry(name: "deflated.txt", method: 8))
            try writer.writeData(Data("deflated content\n".utf8), method: 8)
            let archive = try writer.finish()
            try archive.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("basic.zip"))
            manifest.append("basic.zip")
        }

        // 2. Non-seekable sink (a sink that refuses patch): the writer must
        //    use data descriptors. The sink accumulates the bytes; read them
        //    back from the sink, since finish() returns empty for non-Data
        //    sinks.
        do {
            let sink = NonSeekableSink()
            let writer = ZipWriter(sink: sink)
            try writer.startEntry(ZipWriteEntry(name: "streamed.txt", method: 8))
            try writer.writeData(Data("streamed through a non-seekable sink\n".utf8), method: 8)
            _ = try writer.finish()
            try sink.buffer.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("nonseekable.zip"))
            manifest.append("nonseekable.zip")
        }

        // 3. UTF-8 name, empty file, directory, comment.
        do {
            let writer = ZipWriter()
            try writer.startEntry(ZipWriteEntry(name: "héllo-wörld.txt", method: 8))
            try writer.writeData(Data("utf8 name\n".utf8), method: 8)
            try writer.startEntry(ZipWriteEntry(name: "empty.txt", method: 0))
            try writer.writeData(Data(), method: 0)
            try writer.startEntry(ZipWriteEntry(name: "dir/", method: 0))
            try writer.writeData(Data(), method: 0)
            let archive = try writer.finish(comment: Data("a comment".utf8))
            try archive.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("utf8-empty-dir.zip"))
            manifest.append("utf8-empty-dir.zip")
        }

        // 4. Symbolic link (Unix mode in the external attributes).
        do {
            let writer = ZipWriter()
            // Symlink: mode 0xA1FF in the high 16 bits; the data is the target.
            try writer.startEntry(ZipWriteEntry(
                name: "link.txt",
                method: 0,
                externalAttributes: 0xA1FF0000
            ))
            try writer.writeData(Data("target.txt".utf8), method: 0)
            let archive = try writer.finish()
            try archive.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("symlink.zip"))
            manifest.append("symlink.zip")
        }

        // 5. Deterministic mode: the same bytes twice.
        do {
            func build() throws -> Data {
                let writer = ZipWriter(deterministic: true)
                try writer.startEntry(ZipWriteEntry(
                    name: "det.txt",
                    method: 8,
                    lastMod: Date(timeIntervalSince1970: 1_700_000_000)
                ))
                try writer.writeData(Data("deterministic\n".utf8), method: 8)
                return try writer.finish()
            }
            let first = try build()
            let second = try build()
            precondition(first == second, "deterministic mode gave different bytes")
            try first.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("deterministic.zip"))
            manifest.append("deterministic.zip")
        }

        // 6. ZIP64 by size: an entry over 4 GiB, written through the
        //    streaming writer to a file (never held in memory).
        do {
            let zip64Path = URL(fileURLWithPath: outDir).appendingPathComponent("zip64-size.zip")
            let handle = try FileHandle(forWritingTo: {
                let url = zip64Path
                FileManager.default.createFile(atPath: url.path, contents: nil)
                return url
            }())
            let sink = ZipFileStreamSink(handle: handle)
            let writer = ZipStreamWriter(sink: sink)
            try writer.startEntry(ZipWriteEntry(name: "big.bin", method: 0))
            let chunk = Data(repeating: 0, count: 1 << 20)
            let entrySize: UInt64 = (4 << 30) + 42
            var written: UInt64 = 0
            while written < entrySize {
                let n = Int(min(UInt64(1 << 20), entrySize - written))
                try writer.writeChunk(chunk.prefix(n))
                written += UInt64(n)
            }
            try writer.finishEntry()
            try writer.finish()
            try handle.close()
            manifest.append("zip64-size.zip")
        }

        // 7. ZIP64 by count: more than 65,535 entries.
        do {
            let writer = ZipWriter()
            for i in 0..<(65_536 + 10) {
                try writer.startEntry(ZipWriteEntry(name: "entry-\(i).txt", method: 0))
                try writer.writeData(Data("x".utf8), method: 0)
            }
            let archive = try writer.finish()
            try archive.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("zip64-count.zip"))
            manifest.append("zip64-count.zip")
        }

        // Write the manifest, with a trailing newline so that a
        // while-read loop sees every line.
        let manifestPath = URL(fileURLWithPath: outDir).appendingPathComponent("manifest.txt")
        try (manifest.joined(separator: "\n") + "\n").write(to: manifestPath, atomically: true, encoding: .utf8)

        // Write the library's listing of each archive next to it, so the
        // script can compare zipfile's listing with the library's field by
        // field. The listing is one line per entry:
        //   name<TAB>compressedSize<TAB>uncompressedSize<TAB>crc32<TAB>method<TAB>isDir<TAB>isSymlink
        for name in manifest {
            let archivePath = URL(fileURLWithPath: outDir).appendingPathComponent(name)
            let data = try Data(contentsOf: archivePath)
            let reader = try ZipReader(data: data)
            var lines: [String] = []
            for entry in reader.entries {
                let unixMode = entry.externalAttributes >> 16
                let isDir = entry.name.hasSuffix("/")
                let isSymlink = (unixMode & 0xF000) == 0xA000
                lines.append([
                    entry.name,
                    String(entry.compressedSize),
                    String(entry.uncompressedSize),
                    String(format: "%08x", entry.crc32),
                    String(entry.method),
                    isDir ? "1" : "0",
                    isSymlink ? "1" : "0",
                ].joined(separator: "\t"))
            }
            let listingPath = archivePath.deletingPathExtension().appendingPathExtension("listing.txt")
            try (lines.joined(separator: "\n") + "\n").write(to: listingPath, atomically: true, encoding: .utf8)
        }
        print("wrote \(manifest.count) archives to \(outDir)")
    }
}

/// A sink that reports it cannot seek, so the writer must use data
/// descriptors. It accumulates into Data for the test.
final class NonSeekableSink: ZipSink {
    var buffer = Data()
    var isSeekable: Bool { false }
    var count: Int { buffer.count }
    func write(_ data: Data) throws { buffer.append(data) }
    func patch(offset: Int, _ data: Data) throws {
        throw ZipError.truncated // not seekable
    }
}
