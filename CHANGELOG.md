# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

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
