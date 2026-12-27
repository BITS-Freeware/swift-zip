#!/usr/bin/env python3
"""Read every vendored archive and write Tests/ZIPTests/Conformance/expected.json.

For each entry: name, sizes, CRC, method, flags, modification time, external
attributes, and SHA-256 of its data, or the error for a bad archive.
"""

import hashlib
import json
import os
import struct
import sys
import zipfile

CONFORMANCE = os.path.join(os.path.dirname(__file__), "..", "Tests", "ZIPTests", "Conformance")
GO_DIR = os.path.join(CONFORMANCE, "go")
PY_DIR = os.path.join(CONFORMANCE, "python")
EXPECTED = os.path.join(CONFORMANCE, "expected.json")


def read_sparse(path):
    """Expand a Go .zsparse sparse-span file into the bytes it represents.

    The file is gzip-compressed. Inside, the layout is little-endian:
    uint64 size, uint32 numSpans, then for each span: uint64 offset,
    uint32 dataLen, dataLen bytes. Bytes outside any span are zero.
    """
    import gzip
    with gzip.open(path, "rb") as f:
        blob = f.read()
    size = struct.unpack_from("<Q", blob, 0)[0]
    num_spans = struct.unpack_from("<I", blob, 8)[0]
    if num_spans > (1 << 20):
        raise ValueError(f"implausible span count {num_spans}")
    data = bytearray(size)
    pos = 12
    for _ in range(num_spans):
        offset = struct.unpack_from("<Q", blob, pos)[0]
        data_len = struct.unpack_from("<I", blob, pos + 8)[0]
        pos += 12
        data[offset:offset + data_len] = blob[pos:pos + data_len]
        pos += data_len
    return bytes(data)


def decode_base64_zip(path):
    """Decode a base64-encoded ZIP to bytes."""
    import base64
    with open(path, "rb") as f:
        text = f.read()
    return base64.b64decode(b"".join(text.split()))


def process_archive_bytes(data, relpath, entries):
    """Process one archive from bytes and append its entries."""
    import io
    try:
        zf = zipfile.ZipFile(io.BytesIO(data))
    except Exception as e:
        entries.append({
            "archive": relpath,
            "error": str(e),
        })
        return

    with zf:
        for info in zf.infolist():
            data_error = None
            sha256 = None
            # Skip the data hash for entries over 100 MiB: reading a 4 GiB
            # entry into memory is slow and the harness skips its data check
            # anyway. The listing fields below are still recorded.
            if info.file_size <= 100_000_000:
                try:
                    content = zf.read(info.filename)
                    sha256 = hashlib.sha256(content).hexdigest()
                except Exception as e:
                    data_error = str(e)
            else:
                data_error = "skipped: entry over 100 MiB"

            dos_time = info.date_time
            mod_time = None
            if dos_time and len(dos_time) == 6:
                year, month, day, hour, minute, second = dos_time
                try:
                    if year < 1980:
                        year = 1980
                    mod_time = f"{year:04d}-{month:02d}-{day:02d}T{hour:02d}:{minute:02d}:{second:02d}Z"
                except Exception:
                    mod_time = None

            entry = {
                "name": info.filename,
                "compressed_size": info.compress_size,
                "uncompressed_size": info.file_size,
                "crc": f"{info.CRC:08x}",
                "method": info.compress_type,
                "flags": info.flag_bits,
                "external_attr": info.external_attr,
            }

            # Tools archives embed the build timestamp; normalize it so
            # regenerating the fixtures does not change expected.json.
            if not relpath.startswith("tools/"):
                entry["mod_time"] = mod_time
            else:
                entry["mod_time"] = "normalized"

            if sha256:
                entry["data_sha256"] = sha256
            else:
                entry["data_error"] = data_error

            entries.append({
                "archive": relpath,
                "entry": entry,
            })


def process_archive(path, relpath, entries):
    """Process one vendored archive file."""
    try:
        if path.endswith(".zsparse"):
            data = read_sparse(path)
        elif path.endswith(".base64"):
            data = decode_base64_zip(path)
        else:
            with open(path, "rb") as f:
                data = f.read()
    except Exception as e:
        entries.append({
            "archive": relpath,
            "error": f"read failed: {e}",
        })
        return
    process_archive_bytes(data, relpath, entries)


def main():
    entries = []
    
    # Process Go archives
    for root, dirs, files in os.walk(GO_DIR):
        for fname in sorted(files):
            fpath = os.path.join(root, fname)
            relpath = os.path.relpath(fpath, CONFORMANCE)
            # Skip non-ZIP files
            if not fname.endswith((".zip", ".zsparse")) and not fname.endswith(".base64"):
                continue
            process_archive(fpath, relpath, entries)
    
    # Process Python archives
    for fname in sorted(os.listdir(PY_DIR)):
        if not fname.endswith(".zip"):
            continue
        fpath = os.path.join(PY_DIR, fname)
        relpath = os.path.relpath(fpath, CONFORMANCE)
        process_archive(fpath, relpath, entries)
    
    # Process tools archives (built by make-archives.sh)
    tools_dir = os.path.join(CONFORMANCE, "tools")
    if os.path.isdir(tools_dir):
        for fname in sorted(os.listdir(tools_dir)):
            if not fname.endswith(".zip"):
                continue
            fpath = os.path.join(tools_dir, fname)
            relpath = os.path.relpath(fpath, CONFORMANCE)
            process_archive(fpath, relpath, entries)
    
    # Write expected.json
    with open(EXPECTED, "w") as f:
        json.dump(entries, f, indent=2, sort_keys=True)
    
    print(f"Wrote {len(entries)} entries to {EXPECTED}")


if __name__ == "__main__":
    main()
