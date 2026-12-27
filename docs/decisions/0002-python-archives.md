# 0002: Python's zipfile test archives

## Context

The ROADMAP's Oracles section says to vendor "Python's `zipfile` test
archives if their license allows (record what you find in a decision)". The
question was what Python ships, under what license, and whether it is usable
as a conformance oracle.

## What was found

- CPython's `Lib/test/archivetestdata/` contains three ZIP archives:
  `zip_cp437_header.zip`, `zipdir.zip`, and `zipdir_backslash.zip` (CPython
  v3.13.1, retrieved 2026-12-26). They are small and cover a CP437 name, a
  directory tree, and backslash names.
- CPython's `test_zipfile` generates most of its archives at runtime rather
  than vendoring them, so there is no larger vendored set to take.
- License: CPython is under the PSF license
  (https://docs.python.org/3/license.html). The archives are test data
  redistributed for conformance testing; the PSF license permits this with
  attribution, which `Tests/ZIPTests/Conformance/SOURCE.md` carries.

## Decision

Vendor the three archives under `Tests/ZIPTests/Conformance/python/` with
their source, version, and license recorded in `SOURCE.md`. Use Python's
`zipfile` (the version on the CI runner images) to generate
`expected.json`, with APPNOTE overrides where Python disagrees with APPNOTE
(see `docs/DIFFERENCES.md` and the overrides in
`scripts/make-fixtures.py`).

## Consequences

- The Python oracle is small but legitimate; the Go oracle (BSD 3-Clause)
  carries most of the conformance weight.
- Where Python's `zipfile` is wrong (the prepended-data offset, the truncated
  EOCD comment), the fixture follows APPNOTE, not Python, and the difference
  is recorded.
- The PSF attribution requirement is met by `SOURCE.md`.
