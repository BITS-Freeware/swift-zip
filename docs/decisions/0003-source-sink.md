# 0003: The source and sink design

## Context

The ROADMAP's Fixed choices require the reader to work over any
random-access source (a file handle, `Data`, or a caller's protocol type)
without loading the whole archive, and the writer to stream to any sink,
seekable or not. The 0.1.0 review found that `ZipReader` and
`ZipStreamReader` only took `Data`, and `ZipWriter` built the whole archive in
a `Data` it returned from `finish()`. This changes the public API, hence 0.2.0.

## Decision

Two public protocols in `Sources/ZIP/ZipSourceSink.swift`:

- **`ZipSource`** — random access: `count` and
  `read(offset:count:) throws -> Data`. Adapters: `ZipDataSource` (over
  `Data`) and `ZipFileSource` (over a `FileHandle`, reading with
  seek + read, never loading the archive). `ZipReader.init(source:)` parses
  through the protocol; `init(data:)` is a thin wrapper.
- **`ZipSink`** — class-bound (`AnyObject`), with `isSeekable`, `count`,
  `write(_:)`, and `patch(offset:_:)`. Adapters: `ZipDataSink` (accumulates
  into `Data`) and `ZipFileStreamSink` (over a `FileHandle`). A non-seekable
  sink uses data descriptors; a seekable one may patch the local header.

The protocols are class-bound because a value-type sink would be copied into
the writer and its writes would be lost — a bug found while building the
streaming writer (the writer's sink was a struct copy; every write went to
the copy).

For entries larger than memory:

- **`ZipStreamWriter`** compresses each entry per chunk through
  swift-deflate's `StreamingDeflate` and drains to the sink, writing one data
  descriptor after the last chunk. The archive is never held in memory.
- **`ZipStreamingEntryReader`** inflates per chunk through
  `StreamingInflate` (or copies stored entries through), checks the CRC and
  size, and hands each chunk to a `consume` closure without holding the
  entry.

`ZipFileSource.read` wraps `FileHandle.readData` in an `autoreleasepool` on
Darwin: Foundation's `readData` leaks its result otherwise, and a long read
loop grows the resident set by the whole archive (found by the 5 GiB gate:
5,168 MiB peak before the fix, 27 MiB after).

## Consequences

- The reader and writer work over any source or sink the caller provides,
  including a file handle, without loading the archive.
- The `Data` entry points stay as thin wrappers, so existing code keeps
  working.
- The class-bound sink is a small API constraint but prevents the copy bug.
- The autoreleasepool wrap is Darwin-only (`#if canImport(Darwin)`); Linux's
  Foundation does not leak, so the plain path is used there.
