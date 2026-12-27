#!/usr/bin/env bash
# Cross-check the writer's archives with Python's zipfile and unzip -t.
# Run from the repository root. Builds the release-mode cross-check tool,
# writes the fixed set of archives to a scratch folder, and verifies each
# with unzip -t and Python's zipfile, failing on any disagreement.
set -euo pipefail
cd "$(dirname "$0")/.."

# The scratch folder: the external drive when mounted, the system temp dir
# otherwise (CI).
SCRATCH="/Volumes/BITS-m02-e01/hermes/geist9/scratch"
if [ ! -d "$SCRATCH" ]; then
    SCRATCH="$(mktemp -d)"
fi
OUT="$SCRATCH/crosscheck-check"
rm -rf "$OUT"
mkdir -p "$OUT"

# Build and run the release-mode tool.
swift build -c release
swift run -c release ZIPWriterCrossCheck "$OUT"

# Verify each archive with unzip -t and Python's zipfile.
fail=0
while IFS= read -r name; do
    [ -z "$name" ] && continue
    path="$OUT/$name"
    if ! unzip -t "$path" >/dev/null 2>&1; then
        echo "unzip -t failed: $name" >&2
        fail=1
        continue
    fi
    if ! python3 -c "
import zipfile, sys
z = zipfile.ZipFile(sys.argv[1])
names = [i.filename for i in z.infolist()]
" "$path" 2>/dev/null; then
        echo "python zipfile failed: $name" >&2
        fail=1
        continue
    fi
    echo "cross-check OK: $name"
done < "$OUT/manifest.txt"

if [ "$fail" -ne 0 ]; then
    echo "writer cross-check failed" >&2
    exit 1
fi
echo "writer cross-check passed"
