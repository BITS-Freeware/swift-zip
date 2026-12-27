import Foundation

/// A random-access source of bytes for the reader (APPNOTE offsets are
/// absolute, so the reader needs random access).
///
/// Implementations adapt `Data` and a file handle; the reader reads through
/// the protocol without loading the whole archive.
public protocol ZipSource {
    /// The total size in bytes.
    var count: Int { get }

    /// Read exactly `count` bytes at `offset`. Throws `ZipError.truncated`
    /// when the range is past the end.
    func read(offset: Int, count: Int) throws -> Data
}

/// A random-access source over `Data`.
public struct ZipDataSource: ZipSource {
    private let data: Data

    public init(_ data: Data) {
        self.data = data
    }

    public var count: Int { data.count }

    public func read(offset: Int, count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset + count <= data.count else {
            throw ZipError.truncated
        }
        let start = data.index(data.startIndex, offsetBy: offset)
        let end = data.index(start, offsetBy: count)
        return data.subdata(in: start..<end)
    }
}

/// A random-access source over a file handle. The handle is read with
/// `seek` + `read`; the archive is never held in memory.
public final class ZipFileSource: ZipSource {
    private let handle: FileHandle
    private let fileSize: Int

    public init(handle: FileHandle, fileSize: Int) {
        self.handle = handle
        self.fileSize = fileSize
    }

    public var count: Int { fileSize }

    public func read(offset: Int, count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset + count <= fileSize else {
            throw ZipError.truncated
        }
        try handle.seek(toOffset: UInt64(offset))
        // Foundation's FileHandle.readData leaks its result on Darwin unless
        // the read runs inside an autorelease pool; without the pool, a long
        // read loop grows the resident set by the whole archive. The pool
        // drains each chunk, so the peak stays at one chunk. On Linux the
        // leak does not occur, so the pool is Darwin-only.
        #if canImport(Darwin)
        let data: Data = try autoreleasepool {
            let d = handle.readData(ofLength: count)
            guard d.count == count else { throw ZipError.truncated }
            return d
        }
        return data
        #else
        let data = handle.readData(ofLength: count)
        guard data.count == count else { throw ZipError.truncated }
        return data
        #endif
    }
}

/// A sink the writer streams to. A seekable sink may patch the local header
/// after the data; a non-seekable one uses data descriptors.
///
/// The protocol is class-bound so the writer's mutations are visible to the
/// caller: a value-type sink would be copied into the writer and its writes
/// would be lost.
public protocol ZipSink: AnyObject {
    /// Whether the sink can seek backwards to patch earlier bytes.
    var isSeekable: Bool { get }

    /// The number of bytes written so far.
    var count: Int { get }

    /// Append bytes to the end.
    func write(_ data: Data) throws

    /// Overwrite `count` bytes at `offset`. Only valid when `isSeekable`.
    func patch(offset: Int, _ data: Data) throws
}

/// A sink that accumulates into `Data`.
public final class ZipDataSink: ZipSink {
    private var buffer = Data()

    public init() {}

    /// The accumulated bytes.
    public var data: Data { buffer }

    public var isSeekable: Bool { true }
    public var count: Int { buffer.count }

    public func write(_ bytes: Data) throws {
        buffer.append(bytes)
    }

    public func patch(offset: Int, _ bytes: Data) throws {
        guard offset >= 0, offset + bytes.count <= buffer.count else {
            throw ZipError.truncated
        }
        let start = buffer.index(buffer.startIndex, offsetBy: offset)
        buffer.replaceSubrange(start..<buffer.index(start, offsetBy: bytes.count), with: bytes)
    }
}

/// A sink that streams to a file handle. The handle is written with `write`;
/// the archive is never held in memory. A file handle is seekable, so the
/// writer may patch the local header.
public final class ZipFileStreamSink: ZipSink {
    private let handle: FileHandle

    public init(handle: FileHandle) {
        self.handle = handle
    }

    public var isSeekable: Bool { true }
    public var count: Int {
        Int((try? handle.offset()) ?? 0)
    }

    public func write(_ data: Data) throws {
        handle.write(data)
    }

    public func patch(offset: Int, _ data: Data) throws {
        try handle.seek(toOffset: UInt64(offset))
        handle.write(data)
    }
}
