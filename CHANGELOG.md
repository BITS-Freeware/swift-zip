# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.1] - 2026-12-27

### Changed

- The 5 GiB gate is now a release-mode tool (`FiveGiBGate`) that `check.sh`
  runs on CI on both platforms with no skip. It writes a ZIP64 archive of more
  than 5 GiB of generated data to a sink that parses each record as it arrives
  and keeps only the central directory's bytes, reads the archive back from a
  source that regenerates the bytes on demand, checks every byte and the
  CRC-32, and measures the peak memory with `getrusage` (bytes on macOS, KiB on
  Linux), failing at 64 MiB over the baseline. Nothing is written to disk.
- The writer cross-check now compares Python's `zipfile` listing with the
  library's own, field by field (name, sizes, CRC-32, method, directory, and
  symlink), and a negative test proves the comparison fails on a deliberately
  wrong listing.

### Fixed

- Every path outside the repository is gone: scratch files go under
  `mktemp -d` or the system temporary directory.
- The reader reads the real entry count from the ZIP64 end-of-central-directory
  record, so archives with more than 65,535 entries list every entry.
- `CRC32` is public, so the release-mode tools can use it.

## [0.2.0] - 2026-12-27

### Changed

- **API change:** the reader and writer now work through public source and
  sink protocols. `ZipReader.init(source:)` reads through a `ZipSource`
  (random access; adapters for `Data` and a file handle) without loading the
  whole archive; `ZipWriter` streams to a `ZipSink` (seekable or not, with
  adapters for `Data` and a file handle). The `Data` entry points
  (`init(data:)`, `finish()`) stay as thin wrappers.

### Added

- True streaming for entries larger than memory: `ZipStreamWriter` compresses
  per chunk through swift-deflate's `StreamingDeflate`, and
  `ZipStreamingEntryReader` inflates per chunk through `StreamingInflate`.
- The 5 GiB ZIP64 gate: a test that writes and reads back a >5 GiB ZIP64
  archive through checking sinks and generated sources, with the peak memory
  measured by `getrusage` (27 MiB, under the 512 MiB limit).
- Writer cross-checks: a release-mode tool writes a fixed set of archives
  (both methods, seekable and non-seekable sinks, ZIP64 by size and count,
  UTF-8 names, empty files, directories, symbolic links, comments,
  deterministic mode), and `check.sh` verifies each with Python's `zipfile`
  and `unzip -t`.
- Hostile archives: the 1,000:1 ratio bomb, path-escape names (absolute,
  `..`, backslash, drive-letter), and a two-hop symlink chain that escapes
  the target.
- APPNOTE overrides in the fixture script for the three Go archives where
  Python's `zipfile` disagrees with APPNOTE, so `expected-failures.txt` is
  empty.
- Decision records: `docs/decisions/0001-deflate.md`,
  `0002-python-archives.md`, and `0003-source-sink.md`.

### Fixed

- `ZipFileSource.read` wraps `FileHandle.readData` in an `autoreleasepool` on
  Darwin; Foundation's `readData` leaks its result otherwise, and a long read
  loop grew the resident set by the whole archive.
- The writer now writes the ZIP64 end-of-central-directory record and its
  locator when the entry count or the central directory's size exceeds 32
  bits, so ZIP64-by-count archives are valid.

## [0.1.0] - 2026-12-27

### Added

- Reading: the central directory, ZIP64, data descriptors, the local header
  checked against the central directory, and a streaming reader for archives
  with no central directory.
- Writing: a streaming writer with stored and deflated entries, data
  descriptors, ZIP64 per field, UTF-8 names, the extended timestamp and Unix
  extra fields, directories, symlinks, comments, and a deterministic mode.
- Safety: limits on entry count, sizes, compression ratio, name length, and
  extra-field size; extraction helpers that refuse absolute paths, `..`,
  backslash tricks, and symlinks that point out of the target; overlap
  detection; and hostile-archive tests.
- Conformance: the vendored Go and Python test archives, the tool-made
  archives, the fixture scripts, and the conformance harness.
- Performance: the 1 GiB benchmark, the Python `zipfile` comparison, and the
  scaling check.
