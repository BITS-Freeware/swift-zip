# Roadmap

Goal: `swift-zip` 0.1.0 is a Swift library (5.10+, macOS 13+, iOS 16+, and Linux) that reads and writes ZIP archives exactly as PKWARE's APPNOTE.TXT defines them, safe against hostile archives by default, with identical results on every platform.

Fixed choices:
- Swift Package Manager only, with one library product, `ZIP`, and an MIT license.
- One dependency: BITS-Freeware/swift-deflate (`https://github.com/BITS-Freeware/swift-deflate`, product `Deflate`), pinned `exact: "0.2.1"`, for the deflate method (8) and CRC-32. Record the choice in `docs/decisions/0001-deflate.md`. Nothing else outside the Swift standard library and Foundation: no libarchive, zlib, or `Compression` framework, and no `Process` call to `zip` or `unzip` in the library.
- The specification is APPNOTE.TXT version 6.3.10 (1 November 2022), plus the Info-ZIP extra fields it points to. Name it in `docs/SPEC.md` with its source, cite sections by number, and write the rules in your own words.
- Methods: stored (0) and deflated (8). Any other method, encryption (traditional or strong), and multi-disk archives give a clear "unsupported" error that names the entry and the feature, never a wrong result.
- The reader works over any random-access source (a file handle, `Data`, or a caller's protocol type) without loading the whole archive. The writer streams to any sink, seekable or not.
- `scripts/check.sh` runs exactly what CI runs (`ubuntu-latest` and `macos-latest`, free on public repositories). It runs `swift test` through `scripts/run-bounded.py`.
- Safe by default: limits on entry count, total and per-entry uncompressed size, compression ratio, name length, and extra-field size, each with a test. Extraction helpers refuse absolute paths, `..` components, backslash tricks, and symlinks that point out of the target, and report them.

Oracles:
- **Go's `archive/zip` testdata** (BSD 3-Clause), vendored under `Tests/Conformance/go/` with `SOURCE.md` naming the Go release, the URL, and the license, and **Python's `zipfile` test archives** if their license allows (record what you find in a decision).
- **Expected listings.** `scripts/make-fixtures.py` reads every vendored archive with Python's `zipfile` (the Python on the runner images) and writes `Tests/Conformance/expected.json`: for each entry, the name, sizes, CRC, method, flags, modification time, external attributes, and the SHA-256 of its data, or the error for a bad archive. The fixtures are committed, and `check.sh` regenerates them and fails on any difference. Where Go's tests expect something Python doesn't do, follow APPNOTE and record the case in `docs/DIFFERENCES.md`.
- **Archives made by other tools.** `scripts/make-archives.sh` builds archives with the `zip` command on the runner (Info-ZIP: data descriptors, ZIP64 with `-fz`, streamed input from a pipe, symlinks with `-y`, directories, comments, and UTF-8 names) and with Python's `zipfile` (ZIP64 over 4 GiB written as a sparse stream, and empty archives). They're committed, small, and listed in `expected.json`.
- **Cross-checks of the writer.** Every archive the writer makes in the tests is listed by Python's `zipfile` and tested with `unzip -t`, both run from `check.sh`, and must agree with the library.
- **Hostile archives**, each built by a committed script with its exact expected error: overlapping entries (David Fifield's "better zip bomb" construction), a local header that disagrees with the central directory, a central directory past the end, an end-of-central-directory record inside a comment, a ZIP64 record with impossible values, a 1,000:1 ratio bomb, path-escape names, and a symlink chain.
- **Fuzzing.** 100,000 mutated archives (seeded) never crash or hang; record the run in `docs/FUZZ.md`.

Cases expected to fail for now are listed in `Tests/Conformance/expected-failures.txt`, one archive, entry, and reason per line, and are never skipped silently. The harness fails on any failing case the list doesn't name, and on any listed case that passes, so the list only ever shrinks.

## M0: Skeleton, data, and CI
Package `ZIP` with the swift-deflate dependency, `scripts/check.sh`, `.github/workflows/ci.yml` (actions pinned to SHAs, `contents: read`), the vendored archives with `SOURCE.md`, both fixture scripts and their committed output, and a harness that prints the pass count. Every case fails at first, so list them all.
Done when: `scripts/check.sh` passes locally and on CI, and `STATUS.md` records the starting pass counts.

## M1: Reading the directory
Find the end-of-central-directory record (searching back past a comment of up to 65,535 bytes), the ZIP64 locator and record, and the central directory. Parse every header field, the general-purpose flags, the MS-DOS date and time, the version fields, and the extra fields: ZIP64 (0x0001), extended timestamp (0x5455), Info-ZIP Unix (0x7875), and Unicode path and comment (0x7075 and 0x6375, checked against the CRC they carry). Names are UTF-8 when flag bit 11 is set, and code page 437 otherwise, decoded by a table of its own.
Done when: every vendored archive's entry listing matches `expected.json`, apart from entries' data.

## M2: Reading entries
Stored and deflated data through swift-deflate, CRC checks, data descriptors (with and without the signature, 32-bit and ZIP64 sizes), and the local header checked against the central directory. A streaming reader for archives read front to back with no central directory (from a pipe), which reports where that is ambiguous.
Done when: every case in `expected.json` passes, including each entry's data, and `expected-failures.txt` lists only writer cases.

## M3: Writing
A streaming writer: stored and deflated entries, data descriptors when the sink can't seek, ZIP64 switched on automatically per field when a value doesn't fit, UTF-8 names with flag bit 11, the extended timestamp and Unix extra fields, directories, symlinks, comments, and a deterministic mode (fixed times and order) that gives the same bytes for the same input.
Done when: every writer test archive passes the `zipfile` and `unzip -t` cross-checks, a 5 GiB ZIP64 archive of generated data is written to a sink that checks it as it goes and read back from a generated source, never held in memory or written to disk, and `expected-failures.txt` is empty.

## M4: Safety
The limits, the extraction helpers, overlap detection, and every hostile archive with its exact error.
Done when: each hostile archive fails as listed, each limit has a test, and the 100,000-archive fuzz is recorded with zero crashes and hangs.

## M5: Performance
A benchmark that writes and reads a 1 GiB archive of 10,000 mixed entries and records release-mode throughput in `docs/PERF.md`, next to Python's `zipfile` on the same data, measured by a committed script. It runs in quick mode in `scripts/check.sh`.
Done when: reading's time grows no more than 2.2 times when the archive's size doubles, and `docs/PERF.md` records the numbers.

## M6: Documentation and 0.1.0
README API guide with examples verified against the real API by a test, `CHANGELOG.md`, and tag `v0.1.0`.
Done when: the tag is pushed on a commit whose CI is green on both platforms, and `expected-failures.txt` is still empty. Then list "Move to BITS-Freeware" under Needs the Maintainer.

## M7: Close the gaps, 0.2.0
A review of 0.1.0 found that several Fixed choices and gates were never met:
1. **Sources and sinks (Fixed choices).** `ZipReader` and `ZipStreamReader` only take `Data`, and `ZipWriter` builds the whole archive in a `Data` it returns from `finish()`. Add a public random-access source protocol (with adapters for `Data` and a file handle) that the reader reads through without loading the whole archive, and a public sink protocol (seekable or not, with adapters for `Data` and a file handle) that the writer streams to. A non-seekable sink uses data descriptors; a seekable one may patch the local header. Keep the `Data` entry points as thin wrappers. This changes the API, hence 0.2.0.
2. **The 5 GiB gate (M3).** Write a ZIP64 archive of more than 5 GiB of generated data to a sink that checks each record as it arrives (keeping only the central directory's worth of state) and read it back from a generated source, never holding it in memory or writing it to disk. Run it in release mode from `check.sh` with its peak memory measured by `getrusage` (bytes on macOS, KiB on Linux) and a limit of 64 MiB over the baseline.
3. **Writer cross-checks (Oracles, M3).** Nothing runs Python's `zipfile` or `unzip -t` on the writer's output. Have a release-mode tool write a fixed set of archives covering both methods, seekable and non-seekable sinks, ZIP64 by size and by count, UTF-8 names, empty files, directories, symbolic links, comments, and deterministic mode into a scratch folder; have `check.sh` list each with `zipfile` and test it with `unzip -t`, and fail on any disagreement with the library's own listing.
4. **Hostile archives (Oracles, M4).** Three are missing: the 1,000:1 ratio bomb, path-escape names (absolute, `..`, backslash, and drive-letter forms), and a symbolic-link chain that escapes the target in two hops. Build them with `scripts/make-hostile.py`, each with its exact error, and give `eocd-in-comment.zip` the outcome it must have (an error or the entries it must list) instead of an empty string.
5. **Expected failures (M3, M6).** `expected-failures.txt` still lists three Go archives where Python and Go disagree. The Oracles section says to follow APPNOTE and record the difference: give those archives an override in `scripts/make-fixtures.py` that states the APPNOTE section, list each in `docs/DIFFERENCES.md`, and empty the list.
6. **Decisions.** `docs/decisions/` doesn't exist. Write `0001-deflate.md` (the swift-deflate dependency), `0002-python-archives.md` (what was found about Python's test archives and their license), and one for the source and sink design. Use swift-deflate's CRC-32 instead of the copy in `CRC32.swift` if swift-deflate exposes it publicly; otherwise record why the copy stays.
Done when: all six hold, `expected-failures.txt` is empty, CI is green on both platforms, `CHANGELOG.md` has a 0.2.0 entry that names the API change, and tag `v0.2.0` is pushed on a green commit. Then list "Move to BITS-Freeware" under Needs the Maintainer again.

## M8: Meet the M7 gates, 0.2.1
A review of 0.2.0 found that two of M7's gates aren't met and that the code names a path outside the repository:
- **The 5 GiB gate.** `FiveGiBTests` writes a stored 5 GiB archive to a file on disk through a `FileHandle` and reads it back from that file, though M7 said never to write it to disk. It returns early when `CI` or `GITHUB_ACTIONS` is set, so CI never runs it, which breaks the rule against skipping tests. Its limit is a fixed 512 MiB, not 64 MiB over the baseline, and it reads `ru_maxrss` as bytes on Linux too, where it is KiB. The read-back counts bytes and doesn't check them.
- **The writer cross-checks.** `scripts/cross-check-writer.sh` only checks that `zipfile` opens each archive. It never compares `zipfile`'s listing with the library's own, so it can't find a disagreement.
- **A local path.** `scripts/cross-check-writer.sh`, `Tests/ZIPTests/FiveGiBTests.swift`, and `Sources/ZIPBench/main.swift` name a scratch folder outside the repository. This is a public repository: no paths outside it.

Steps, one commit each with `scripts/check.sh` green:
1. Remove every path outside the repository. Scratch files go in a folder made by `mktemp -d` (or `FileManager.default.temporaryDirectory`), or under `.build/`, and nothing else.
2. Redo the 5 GiB test as M7 asked. A generated source yields more than 5 GiB of data from a seeded pattern, the writer writes the archive to a sink that parses each record as it arrives (local headers, data, data descriptors, the ZIP64 records, and the central directory) and keeps only the central directory's bytes, and the reader reads the archive back from a source that regenerates those same bytes on demand from the central directory and the pattern. Check every byte read back against the pattern and its CRC-32. Nothing is written to disk.
3. Measure peak memory with `getrusage` as bytes on macOS and KiB on Linux, take the baseline before the test starts, and fail at 64 MiB over it. Remove the CI skip. If the test is too slow for CI, make it faster (deflate level 1, bigger chunks, the release build) or move it into a release-mode tool that `check.sh` runs, but CI must run it.
4. Make the cross-check compare. The tool writes the library's listing of each archive (name, sizes, CRC-32, method, and whether it is a directory or a symbolic link) next to it, the script lists the archive with `zipfile` and compares field by field, and `unzip -t` must pass too. Add one deliberately wrong listing to a test of the script to prove it fails.
Done when: steps 1 to 4 are committed, `git grep` finds no path outside the repository, the 5 GiB test runs on CI on both platforms with no skip, `expected-failures.txt` is empty, `CHANGELOG.md` has a 0.2.1 entry, and tag `v0.2.1` is pushed on a green commit. Then list "Move to BITS-Freeware" under Needs the Maintainer again.
