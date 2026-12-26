#!/usr/bin/env bash
# Run exactly what CI runs: build and test with a time limit.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 scripts/run-bounded.py "${TEST_TIMEOUT:-600}" swift test
