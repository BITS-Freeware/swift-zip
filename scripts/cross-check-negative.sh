#!/usr/bin/env bash
# Prove the cross-check comparison fails on a deliberately wrong listing.
# Run from the repository root. Builds the cross-check tool, writes the fixed
# set of archives, corrupts one library listing, and checks that the script
# fails on it.
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH="$(mktemp -d)"
OUT="$SCRATCH/crosscheck-negative"
rm -rf "$OUT"
mkdir -p "$OUT"

swift build -c release
swift run -c release ZIPWriterCrossCheck "$OUT" >/dev/null

# Corrupt one library listing: change a CRC so it disagrees with zipfile.
listing="$OUT/basic.listing.txt"
python3 - "$listing" <<'PY'
import sys
path = sys.argv[1]
with open(path) as f:
    lines = f.readlines()
# Flip the CRC of the first entry.
parts = lines[0].rstrip("\n").split("\t")
parts[3] = "deadbeef"
lines[0] = "\t".join(parts) + "\n"
with open(path, "w") as f:
    f.writelines(lines)
PY

# Run the comparison the same way check.sh does, and expect failure.
fail=0
while IFS= read -r name; do
    [ -z "$name" ] && continue
    path="$OUT/$name"
    listing="$OUT/${name%.zip}.listing.txt"
    if ! python3 - "$path" "$listing" <<'PY'
import sys
import zipfile

archive, listing = sys.argv[1], sys.argv[2]
z = zipfile.ZipFile(archive)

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
    sys.exit(1)
PY
    then
        if [ "$name" = "basic.zip" ]; then
            echo "negative test OK: the wrong listing was caught"
            fail=0
        else
            echo "negative test failed: $name should not have been checked" >&2
            fail=1
        fi
    else
        if [ "$name" = "basic.zip" ]; then
            echo "negative test failed: the wrong listing was not caught" >&2
            fail=1
        fi
    fi
done < "$OUT/manifest.txt"

rm -rf "$SCRATCH"
if [ "$fail" -ne 0 ]; then
    echo "negative test failed" >&2
    exit 1
fi
echo "negative test passed"
