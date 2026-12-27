# swift-zip

ZIP archives for Swift, the same on every platform: reading and writing stored and deflated entries, ZIP64, data descriptors, and the common extra fields exactly as PKWARE's APPNOTE defines them, with limits against zip bombs and unsafe paths. Built on swift-deflate, with no other dependencies. Works on macOS, iOS, and Linux.

Status: 0.2.1. See `ROADMAP.md` and `STATUS.md`. License: MIT.

## Install

Add the package to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/BITS-Freeware/swift-zip.git", from: "0.2.1"),
]
```

and add `"ZIP"` to your target's dependencies.

## Reading an archive

```swift
import ZIP

let data = try Data(contentsOf: archiveURL)
let reader = try ZipReader(data: data)

for entry in reader.entries {
    print(entry.name, entry.uncompressedSize, entry.compressedSize)
}
```

`ZipReader` finds the end-of-central-directory record (searching back past a
comment of up to 65,535 bytes), the ZIP64 locator and record, and the central
directory. It parses every header field, the general-purpose flags, the MS-DOS
date and time, the version fields, and the extra fields: ZIP64 (0x0001),
extended timestamp (0x5455), Info-ZIP Unix (0x7875), and Unicode path and
comment (0x7075 and 0x6375). Names are UTF-8 when flag bit 11 is set, and code
page 437 otherwise.

## Reading an entry's data

```swift
let entry = reader.entries[0]
let entryReader = ZipEntryReader(data: data, entry: entry, baseOffset: reader.baseOffset)
let content = try entryReader.readData()
```

`ZipEntryReader` reads stored and deflated data through swift-deflate, checks
the CRC, and checks the local header against the central directory. A
mismatch throws `ZipError.localHeaderMismatch`, `ZipError.sizeMismatch`, or
`ZipError.crcMismatch`.

## Writing an archive

```swift
let writer = ZipWriter()
writer.startEntry(ZipWriteEntry(name: "hello.txt", method: 0))
try writer.writeData(Data("hello world\n".utf8), method: 0)
writer.startEntry(ZipWriteEntry(name: "nested.txt", method: 8))
try writer.writeData(Data("nested file\n".utf8), method: 8)
let archive = try writer.finish()
try archive.write(to: outputURL)
```

The writer streams stored and deflated entries, writes data descriptors,
switches ZIP64 on per field when a value doesn't fit, writes UTF-8 names with
flag bit 11, the extended timestamp and Unix extra fields, directories,
symlinks, comments, and a deterministic mode (fixed times and order) that
gives the same bytes for the same input.

## Safety limits

```swift
let limits = ZipLimits(maxEntries: 1000, maxTotalUncompressedSize: 1 << 30)
try limits.check(archive: reader.entries)
```

`ZipLimits` caps the entry count, the total and per-entry uncompressed size,
the compression ratio, the name length, and the extra-field size. An archive
that breaks a limit throws `ZipError.limitExceeded`.

## Extraction safety

```swift
try ZipExtraction.checkName("sub/file.txt")   // ok
try ZipExtraction.checkName("../etc/passwd")  // throws
```

`ZipExtraction` refuses absolute paths, `..` components, backslash tricks, and
symlinks that point out of the target directory, and reports them.

## Errors

Every failure is a `ZipError` that names the entry and the feature:
unsupported methods, encryption, multi-disk archives, malformed headers, size
and CRC mismatches, and limit violations. No wrong result is ever returned.
