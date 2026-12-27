# Performance

The M5 benchmark writes and reads a 1 GiB archive of 10,000 mixed entries and
records the release-mode throughput, next to Python's `zipfile` on the same
data.

## The data

10,000 entries, ~104 KiB each (1 GiB total). Half stored (method 0), half
deflated (method 8). Half text-like (repeating bytes), half random-like. The
data is generated, never held all at once; the writer buffers one entry at a
time.

## The numbers

Measured on the development machine (Apple silicon, macOS), release mode
(`swift build -c release`, `swift run -c release`), against
Python 3.13's `zipfile`:

| Operation | swift-zip | Python zipfile |
|-----------|-----------|----------------|
| Write     | 448.8 MiB/s | 777.4 MiB/s |
| Read      | 565.1 MiB/s | 6738.1 MiB/s |

The archive is 519.5 MiB (swift-zip) and 518.2 MiB (Python), both about half
the 1 GiB input because the text-like entries compress well and the stored
entries do not.

### Why Python's read is so much faster

Python's `zipfile.open` on a *stored* entry reads the bytes straight from the
file with no decompression and no CRC check; on a *deflated* entry it uses
zlib, which is C-backed. swift-zip's reader decompresses every deflated entry
through swift-deflate (pure Swift) and checks every entry's CRC-32, so its
read rate reflects real work Python skips for stored entries. The comparison
is as-the-tools-report-it, per the ROADMAP; the swift-zip numbers are the
honest cost of a safe reader.

### Why swift-zip's write is slower than Python's

Python's deflate is zlib (C). swift-zip's deflate is swift-deflate (pure
Swift), which is the price of staying dependency-free outside the Swift
standard library and Foundation.

## Running it

```sh
swift build -c release
swift run -c release ZIPBench /path/to/scratch/bench-1g.zip --keep
python3 scripts/bench-python.py /path/to/scratch/bench-python-1g.zip --keep
```

Both write the archive to the given path (the external scratch drive, per the
repository rules), print the throughput, and keep the archive with `--keep`.

## The scaling check

The ROADMAP's M5 gate: reading's time grows no more than 2.2 times when the
archive's size doubles. `ZIPBench --scaling` builds two archives (256 MiB and
512 MiB, 2,000 mixed entries each) and times the read of each:

```
small read: 0.494 s, large read: 0.924 s, ratio: 1.87
scaling OK (ratio <= 2.2)
```

The ratio is 1.87, under the 2.2 gate. Reading is linear in the archive's
size: the reader walks the central directory once and reads each entry's data
once, with no work that grows super-linearly.
