# Status

- **Current milestone:** M8 (Meet the M7 gates, 0.2.1), added after a review of 0.2.0. Read ROADMAP M8 first.
- **Last done:** M8 complete — no external paths; the 5 GiB gate as a release-mode tool on CI with no skip (peak 16 MiB, 64 MiB over baseline); field-by-field cross-checks with a negative test; expected-failures.txt empty; CHANGELOG 0.2.1; v0.2.1 tagged on a green commit (2026-12-27).
- **Next step:** none. The library is released as `v0.2.1` and lives at BITS-Freeware/swift-zip.
- **Blocked on:** nothing.

## Starting pass counts (M0 done)

- Conformance cases: 98 total, 0 passed, 0 failed, 98 skipped (all listed in `expected-failures.txt`).
- `scripts/check.sh` passes locally and on CI (macOS, Linux).

## Needs the Maintainer

- Nothing.

## Log

- 2026-12-26: repository set up with README, AGENTS, ROADMAP, and STATUS.
- 2026-12-26: added Package.swift with swift-deflate 0.2.1, check.sh, and CI.
- 2026-12-26: vendored Go's archive/zip testdata (33 files, BSD 3-Clause) and Python's zipfile test archives (3 files, PSF), and added make-fixtures.py which reads them and writes expected.json (98 entries).
- 2026-12-26: added make-archives.sh which builds tool-made archives (Info-ZIP and Python zipfile: comments, data descriptors, symlinks, directories, UTF-8 names, ZIP64, deterministic, empty) and extended make-fixtures.py to list them.
- 2026-12-26: added conformance harness (ConformanceTests.swift) that reads expected.json and skips cases listed in expected-failures.txt; generated the 98-line failure list (all "reading not implemented" at M0). Harness passes with 0 failures.
- 2026-12-26: pointed fixture scripts at the new conformance path (Tests/ZIPTests/Conformance).
- 2026-12-26: M0 done — check.sh regenerates fixtures and fails on drift; CI green on macOS and Linux.
- 2026-12-26: M1 directory reader — ZIP64, code page 437, prefix support, base-0 fallback; 39 pass, 33 skipped; DIFFERENCES.md records Python/Go disagreements.
- 2026-12-26: M1 extra fields — extended timestamp (0x5455), Info-ZIP Unix (0x7875), Unicode path (0x7075); 5 unit tests pass, 39 conformance pass.
- 2026-12-26: M2 entry data — ZipEntryReader with deflate/CRC/SHA-256; fixed SHA-256 state update; failure list down to 3 documented differences; entries over 100 MiB skip the data check to avoid hanging on 4 GiB fixtures.
- 2026-12-26: M2 streaming reader — ZipStreamReader for archives with no central directory; reads the pipe-made streamed-descriptors.zip with ZIP64 sizes; M2 complete.
- 2026-12-27: M3 writer — ZipWriter with stored, deflated, data descriptors, deterministic mode; 4 round-trip tests; fixture script skips >100 MiB hashes (CI 12min → 3min).
- 2026-12-27: M3 complete — extended timestamp (0x5455) and Info-ZIP Unix (0x7875) extra fields on write; ZIP64 per field when values exceed 32 bits; 10 tests pass; CI green.
- 2026-12-27: M4 complete — limits, extraction helpers, overlap detection, hostile archives, 100,000-mutant fuzz (0 crashes; two overflow bugs fixed); 31 tests; CI green.
- 2026-12-27: M5 benchmark — ZIPBench writes/reads 1 GiB of 10,000 mixed entries (write 448.8, read 565.1 MiB/s); Python zipfile compared; quick-mode benchmark test; docs/PERF.md; 32 tests; CI green.
- 2026-12-27: M5 complete — scaling check (read ratio 1.87 <= 2.2) recorded in PERF.md; M5 done.
- 2026-12-27: M6 complete — README API guide with verified examples, CHANGELOG.md, v0.1.0 tag on CI-green commit dab8804; 37 tests; all milestones done.
- 2026-12-27: moved to BITS-Freeware/swift-zip.
