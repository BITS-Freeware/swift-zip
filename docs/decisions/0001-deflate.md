# 0001: The swift-deflate dependency

## Context

The ROADMAP fixes one dependency: BITS-Freeware/swift-deflate, pinned
`exact: "0.2.1"`, for the deflate method (8) and CRC-32. The library must
stay dependency-free outside the Swift standard library and Foundation: no
libarchive, zlib, or the Compression framework, and no `Process` call to
`zip` or `unzip` in the library.

## Decision

swift-deflate is the single dependency, pinned exactly. It provides:

- `Deflate.inflate`/`Deflate.deflate` for one-shot compression (the writer's
  `writeData` path).
- `StreamingDeflate`/`StreamingInflate` for per-chunk compression (the
  streaming writer and reader, which handle entries larger than memory).
- The CRC-32 implementation the library's own `CRC32.swift` mirrors.

swift-deflate's CRC-32 module (`Checksums.swift`) is internal, not public, so
the ZIP library keeps its own table-driven CRC-32 in `Sources/ZIP/CRC32.swift`
instead of depending on swift-deflate's internals. The copy is small,
verified against the same polynomial (0xEDB88320, reflected), and stays in
step with the format, not with the dependency's API.

## Consequences

- The package resolves one dependency; `Package.resolved` is not committed
  (the pin is exact, so resolution is deterministic).
- The CRC copy must be kept correct if the ZIP format's checksum ever changes
  (it will not; CRC-32 is fixed by APPNOTE 4.4.8 and 5.11).
- If swift-deflate ever exposes its CRC-32 publicly, the copy can be replaced
  by the dependency's, with no behavior change.
