#!/usr/bin/env python3
"""Build the hostile archives for the conformance tests.

Each archive is built by a function that returns the bytes and the exact
error the reader must report. The archives are written to
Tests/ZIPTests/Conformance/hostile/ and listed in hostile.json.
"""

import json
import os
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "Tests", "ZIPTests", "Conformance", "hostile")


def u16(v):
    return struct.pack("<H", v)


def u32(v):
    return struct.pack("<I", v)


def u64(v):
    return struct.pack("<Q", v)


def local_header(name, data, method=0, crc=0, compressed_size=None, uncompressed_size=None):
    """Build a local file header + data."""
    if compressed_size is None:
        compressed_size = len(data)
    if uncompressed_size is None:
        uncompressed_size = len(data)
    name_bytes = name.encode("utf-8")
    header = b"PK\x03\x04"
    header += u16(20)  # version needed
    header += u16(0)  # flags
    header += u16(method)
    header += u16(0)  # mod time
    header += u16(0x21)  # mod date (1980-01-01)
    header += u32(crc)
    header += u32(compressed_size)
    header += u32(uncompressed_size)
    header += u16(len(name_bytes))
    header += u16(0)  # extra length
    header += name_bytes
    return header + data


def central_header(name, local_offset, compressed_size, uncompressed_size, crc=0, method=0):
    """Build a central directory header."""
    name_bytes = name.encode("utf-8")
    header = b"PK\x01\x02"
    header += u16(0x031E)  # version made by (Unix, 3.0)
    header += u16(20)  # version needed
    header += u16(0)  # flags
    header += u16(method)
    header += u16(0)  # mod time
    header += u16(0x21)  # mod date
    header += u32(crc)
    header += u32(compressed_size)
    header += u32(uncompressed_size)
    header += u16(len(name_bytes))
    header += u16(0)  # extra length
    header += u16(0)  # comment length
    header += u16(0)  # disk number
    header += u16(0)  # internal attrs
    header += u32(0)  # external attrs
    header += u32(local_offset)
    header += name_bytes
    return header


def eocd(cd_offset, cd_size, entries, comment=b""):
    """Build the end of central directory record."""
    header = b"PK\x05\x06"
    header += u16(0)  # disk number
    header += u16(0)  # disk with CD
    header += u16(entries)
    header += u16(entries)
    header += u32(cd_size)
    header += u32(cd_offset)
    header += u16(len(comment))
    header += comment
    return header


def build_overlapping():
    """Two entries claim overlapping data ranges (David Fifield's construction).

    Entry "a" claims a large data range; entry "b" claims a range that
    overlaps it. The reader must report the overlap.
    """
    # Entry a: 100 bytes of data at offset 0.
    data_a = b"A" * 100
    lfha = local_header("a.txt", data_a)
    # Entry b: starts at offset 50, overlapping a's data.
    data_b = b"B" * 100
    lfhb = local_header("b.txt", data_b)

    # The central directory claims both entries with overlapping ranges.
    cd = central_header("a.txt", 0, 100, 100)
    cd += central_header("b.txt", 50, 100, 100)  # overlaps a

    cd_offset = len(lfha) + len(lfhb)
    archive = lfha + lfhb + cd
    archive += eocd(cd_offset, len(cd), 2)
    return archive, "overlap"


def build_local_header_disagrees():
    """A local header that disagrees with the central directory.

    The local header says method 0 (stored); the central directory says
    method 8 (deflated). The reader must report the mismatch.
    """
    data = b"hello"
    lfh = local_header("a.txt", data, method=0)
    # The central directory claims method 8.
    cd = central_header("a.txt", 0, 5, 5, method=8)
    cd_offset = len(lfh)
    archive = lfh + cd
    archive += eocd(cd_offset, len(cd), 1)
    return archive, "local header disagrees with the central directory"


def build_cd_past_end():
    """A central directory that extends past the end of the archive."""
    data = b"hello"
    lfh = local_header("a.txt", data)
    cd = central_header("a.txt", 0, 5, 5)
    # Claim a CD size that goes past the end.
    cd_offset = len(lfh)
    archive = lfh + cd
    # Truncate the archive so the CD extends past the end.
    archive = archive[:len(archive) - 10]
    archive += eocd(cd_offset, len(cd) + 100, 1)  # claim more CD than exists
    return archive, "archive ends in the middle of a record"


def build_eocd_in_comment():
    """An end-of-central-directory record inside a comment.

    The comment contains a fake EOCD. The reader finds the fake one first
    (searching from the end) and parses it, getting 0 entries. This is a
    known ambiguity; the reader accepts it.
    """
    data = b"hello"
    lfh = local_header("a.txt", data)
    cd = central_header("a.txt", 0, 5, 5)
    cd_offset = len(lfh)
    # A comment that contains a fake EOCD.
    fake_eocd = eocd(0, 0, 0)
    comment = b"prefix" + fake_eocd + b"suffix"
    archive = lfh + cd
    archive += eocd(cd_offset, len(cd), 1, comment)
    return archive, ""  # parses with 0 entries; the fake EOCD inside the comment is accepted


def build_impossible_zip64():
    """A ZIP64 record with impossible values.

    The ZIP64 extra field claims an uncompressed size of 2^64 - 1, which is
    impossible. The reader must report the limit exceeded.
    """
    data = b"hello"
    lfh = local_header("a.txt", data)
    # A central header with a ZIP64 extra field claiming a huge size.
    name_bytes = b"a.txt"
    cd = b"PK\x01\x02"
    cd += u16(0x031E)
    cd += u16(45)  # version needed (ZIP64)
    cd += u16(0)
    cd += u16(0)
    cd += u16(0)
    cd += u16(0x21)
    cd += u32(0)
    cd += u32(0xFFFFFFFF)  # compressed size (ZIP64)
    cd += u32(0xFFFFFFFF)  # uncompressed size (ZIP64)
    cd += u16(len(name_bytes))
    cd += u16(12)  # extra length
    cd += u16(0)
    cd += u16(0)
    cd += u16(0)
    cd += u32(0)
    cd += u32(0)
    cd += name_bytes
    # ZIP64 extra field: uncompressed size = 2^64 - 1.
    cd += u16(0x0001)
    cd += u16(8)
    cd += u64(0xFFFFFFFFFFFFFFFF)
    cd_offset = len(lfh)
    archive = lfh + cd
    archive += eocd(cd_offset, len(cd), 1)
    return archive, "limit exceeded"


def main():
    os.makedirs(OUT, exist_ok=True)
    results = []
    for name, builder in [
        ("overlapping", build_overlapping),
        ("local-header-disagrees", build_local_header_disagrees),
        ("cd-past-end", build_cd_past_end),
        ("eocd-in-comment", build_eocd_in_comment),
        ("impossible-zip64", build_impossible_zip64),
    ]:
        archive, expected_error = builder()
        path = os.path.join(OUT, name + ".zip")
        with open(path, "wb") as f:
            f.write(archive)
        results.append({
            "archive": "hostile/" + name + ".zip",
            "expected_error": expected_error,
        })
        print(f"wrote {name}.zip ({len(archive)} bytes), expects: {expected_error}")

    # Write the manifest.
    manifest = os.path.join(OUT, "hostile.json")
    with open(manifest, "w") as f:
        json.dump(results, f, indent=2)
    print(f"wrote {manifest}")


if __name__ == "__main__":
    main()
