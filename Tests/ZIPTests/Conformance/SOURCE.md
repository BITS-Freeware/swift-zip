# Vendored test archives

## Go's `archive/zip` testdata

- Source: https://github.com/golang/go
- Commit: `9affd0ffedd88def8409d99a04ac54a53fec1dc1` (main, retrieved 2026-12-26)
- Path: `src/archive/zip/testdata/`
- License: BSD 3-Clause (Go's license, https://github.com/golang/go/blob/master/LICENSE)

Notes:

- `zip64/*.zsparse` files are sparse files whose *content* is a ZIP archive
  (they carry a ZIP64 end-of-central-directory record). Python's `zipfile`
  cannot open them directly; they are parsed by reading through the sparse
  layer in `scripts/make-fixtures.py`.
- `go-no-datadesc-sig.zip.base64` is a base64-encoded ZIP; decode it before use.
- `readme.notzip` is intentionally not a ZIP archive (used for error tests).

## Python's `zipfile` test archives

- Source: https://github.com/python/cpython
- Tag: `v3.13.1` (retrieved 2026-12-26)
- Path: `Lib/test/archivetestdata/`
- License: PSF license (https://docs.python.org/3/license.html); the archives
  are test data, redistributed here for conformance testing.

The three archives vendored are `zip_cp437_header.zip`, `zipdir.zip`, and
`zipdir_backslash.zip`. CPython's `test_zipfile` generates most of its
archives at runtime rather than vendoring them, so the ones that exist are
used here.
