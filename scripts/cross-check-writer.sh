#!/usr/bin/env bash
# Cross-check the writer's archives with Python's zipfile and unzip -t.
# Run from the repository root. Builds the release-mode cross-check tool,
# writes the fixed set of archives to a scratch folder, and verifies each
# with unzip -t and Python's zipfile, failing on any disagreement.
set -euo pipefail
cd "$(dirname "$0")/.."

# The scratch folder: made by mktemp -d, under the system temp directory, or
# under .build/ — never outside the repository or a fixed external path.
SCRATCH="$(mktemp -d)"
OUT="$SCRATCH/crosscheck-check"
rm -rf "$OUT"
mkdir -p "$OUT"

# Build and run the release-mode tool.
swift build -c release
swift run -c release ZIPWriterCrossCheck "$OUT"

# Verify each archive with unzip -t, Python's zipfile, and a field-by-field
# comparison of zipfile's listing with the library's own.
fail=0
while IFS= read -r name; do
    [ -z "$name" ] && continue
    path="$OUT/$name"
    listing="$OUT/${name%.zip}.listing.txt"
    if ! unzip -t "$path" >/dev/null 2>&1; then
        echo "unzip -t failed: $name" >&2
        fail=1
        continue
    fi
    # Compare zipfile's listing with the library's, field by field.
    if ! python3 - "$path" "$listing" <<'PY'
import sys
import zipfile

archive, listing = sys.argv[1], sys.argv[2]
z = zipfile.ZipFile(archive)

# The library's listing: one line per entry, tab-separated:
#   name, compressedSize, uncompressedSize, crc32, method, isDir, isSymlink
lib_lines = []
with open(listing) as f:
    for line in f:
        line = line.rstrip("\n")
        if line:
            lib_lines.append(line.split("\t"))

zf_lines = []
for i in z.infolist():
    unix_mode = i.external_attr >> 16
    is_dir = i.filename.endswith("/")
    is_symlink = (unix_mode & 0xF000) == 0xA000
    zf_lines.append([
        i.filename,
        str(i.compress_size),
        str(i.file_size),
        "%08x" % i.CRC,
        str(i.compress_type),
        "1" if is_dir else "0",
        "1" if is_symlink else "0",
    ])

if lib_lines != zf_lines:
    print("listing mismatch:", file=sys.stderr)
    print("  library:", lib_lines, file=sys.stderr)
    print("  zipfile:", zf_lines, file=sys.stderr)
    sys.exit(1)
PY
    then
        echo "listing comparison failed: $name" >&2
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
