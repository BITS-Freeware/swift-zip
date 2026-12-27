#!/usr/bin/env bash
# Run exactly what CI runs: regenerate the fixtures, check they did not
# change, and test with a time limit.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 scripts/make-fixtures.py
if ! git diff --quiet -- Tests/ZIPTests/Conformance/expected.json; then
    echo "expected.json differs from the committed one; run scripts/make-fixtures.py and commit" >&2
    git diff -- Tests/ZIPTests/Conformance/expected.json >&2
    exit 1
fi

# Cross-check the writer's archives with Python's zipfile and unzip -t.
scripts/cross-check-writer.sh

# Prove the comparison fails on a deliberately wrong listing.
scripts/cross-check-negative.sh

# The M8 5 GiB gate, in release mode.
scripts/fivegib-gate.sh

python3 scripts/run-bounded.py "${TEST_TIMEOUT:-600}" swift test
