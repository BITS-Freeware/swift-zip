#!/usr/bin/env bash
# Run the M8 5 GiB gate in release mode. The gate writes a ZIP64 archive of
# more than 5 GiB of generated data to a sink that parses each record as it
# arrives, reads it back from a source that regenerates the bytes, checks every
# byte and the CRC-32, and measures the peak memory with getrusage (64 MiB over
# the baseline). Nothing is written to disk.
#
# The gate runs in release mode: the pattern generator is too slow in debug.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
swift run -c release FiveGiBGate
