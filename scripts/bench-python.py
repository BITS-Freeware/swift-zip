#!/usr/bin/env python3
"""Benchmark Python's zipfile on the same data as the Swift benchmark.

Writes a 1 GiB archive of 10,000 mixed entries (half stored, half deflated;
half text-like, half random-like) with the same chunk pattern, then reads it
back, and prints the throughput in MiB/s.
"""

import os
import sys
import time
import zipfile

OUTPUT = sys.argv[1] if len(sys.argv) > 1 else "bench-python-1g.zip"
ENTRY_COUNT = 10_000
TARGET_SIZE = 1 << 30
PER_ENTRY = TARGET_SIZE // ENTRY_COUNT

text_chunk = bytes((0x61 + (i % 26)) for i in range(1024))
seed = 0x123456789ABCDEF0
random_chunk = bytearray()
for _ in range(1024):
    seed = (seed * 6364136223846793005 + 1442695040888963407) & ((1 << 64) - 1)
    random_chunk.append((seed >> 33) & 0xFF)
random_chunk = bytes(random_chunk)

print(f"writing {ENTRY_COUNT} entries (~{PER_ENTRY} bytes each) to {OUTPUT}")

write_bytes = 0
start = time.perf_counter()
with zipfile.ZipFile(OUTPUT, "w", allowZip64=True) as zf:
    for i in range(ENTRY_COUNT):
        method = zipfile.ZIP_STORED if i % 2 == 0 else zipfile.ZIP_DEFLATED
        info = zipfile.ZipInfo(f"entry-{i}.bin")
        info.compress_type = method
        with zf.open(info, "w", force_zip64=True) as dst:
            written = 0
            while written < PER_ENTRY:
                chunk = text_chunk if i % 4 < 2 else random_chunk
                n = min(len(chunk), PER_ENTRY - written)
                dst.write(chunk[:n])
                written += n
                write_bytes += n
end = time.perf_counter()

write_seconds = end - start
write_mib = write_bytes / (1024 * 1024)
write_rate = write_mib / write_seconds

print(f"reading {OUTPUT} back")
start = time.perf_counter()
read_bytes = 0
with zipfile.ZipFile(OUTPUT, "r") as zf:
    for info in zf.infolist():
        with zf.open(info) as src:
            while True:
                chunk = src.read(1 << 20)
                if not chunk:
                    break
                read_bytes += len(chunk)
end = time.perf_counter()

read_seconds = end - start
read_mib = read_bytes / (1024 * 1024)
read_rate = read_mib / read_seconds

print(f"write: {write_rate:.1f} MiB/s ({write_seconds:.2f} s, {write_mib:.1f} MiB out)")
print(f"read:  {read_rate:.1f} MiB/s ({read_seconds:.2f} s, {read_mib:.1f} MiB in)")
print(f"archive: {os.path.getsize(OUTPUT) / (1024 * 1024):.1f} MiB")

if "--keep" not in sys.argv:
    os.remove(OUTPUT)
