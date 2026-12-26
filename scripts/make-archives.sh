#!/usr/bin/env bash
# Build the "archives made by other tools" fixtures and commit them.
# Run from the repository root. Output goes to Tests/ZIPTests/Conformance/tools/.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="$(pwd)/Tests/ZIPTests/Conformance/tools"
rm -rf "$OUT"
mkdir -p "$OUT"

WORK="$OUT/work"
mkdir -p "$WORK/content/sub"
printf 'hello world\n' > "$WORK/content/hello.txt"
printf 'nested file\n' > "$WORK/content/sub/nested.txt"
printf 'utf8: \xc3\xa9\xc3\xa8\xc3\xaa\n' > "$WORK/content/utf8-name.txt"
ln -s hello.txt "$WORK/content/link-to-hello"
ln -s /etc/passwd "$WORK/content/absolute-symlink"
mkdir "$WORK/content/emptydir"

# Fixed timestamps so regenerating the fixtures gives the same bytes.
# Symlinks keep their own timestamps, so skip them.
find "$WORK/content" -type f -exec touch -t 202401020304 {} +
find "$WORK/content" -type d -exec touch -t 202401020304 {} +

cd "$WORK"

# --- Info-ZIP zip ---------------------------------------------------------

# A stored and deflated archive with a comment. The comment is piped in on
# stdin; zip reads it after the file list.
printf 'a comment\n' | zip -X -q "$OUT/comment.zip" content/hello.txt content/sub/nested.txt

# Streamed input from a pipe: zip cannot seek, so it writes data descriptors.
# Use the dash to name the stream "-" in the archive.
tar -C content -cf - hello.txt sub/nested.txt | zip -q "$OUT/streamed-descriptors.zip" -

# Symlinks kept as symlinks (-y), not as the file they point to.
zip -y -q "$OUT/symlinks.zip" content/link-to-hello content/absolute-symlink

# Directories, including an empty one.
zip -q -r "$OUT/dirs.zip" content/emptydir content/sub

# UTF-8 names.
zip -q "$OUT/utf8.zip" content/utf8-name.txt

# A real ZIP64 archive whose single stored entry is over 4 GiB. The data is
# all zeros, so the stored fixture compresses to a few MiB while the entry
# crosses the 4 GiB boundary. The temporary file lives inside the output
# directory so the stored entry name is the bare filename.
python3 - "$OUT" <<'PY'
import os
import subprocess
import sys

out = sys.argv[1]
tmpname = "big-zeros.bin"
tmp = os.path.join(out, tmpname)
try:
    with open(tmp, "wb") as f:
        f.write(b"\0" * ((4 << 30) + 42))
    r = subprocess.run(
        ["zip", "-q", "-fz", "zip64-infozip.zip", tmpname],
        cwd=out,
    )
    if r.returncode != 0:
        raise SystemExit("zip failed")
    print("wrote zip64-infozip.zip")
finally:
    os.unlink(tmp)
PY

cd ..

# --- Python zipfile -------------------------------------------------------

python3 - "$OUT" <<'PY'
import os
import sys
import zipfile

out = sys.argv[1]

# Empty archive.
with zipfile.ZipFile(os.path.join(out, "empty-python.zip"), "w") as z:
    pass

# ZIP64: an entry over 4 GiB declared by size alone, so no data is written.
# The reader must handle a central directory that claims 4 GiB + 1 bytes.
path = os.path.join(out, "zip64-python-declared.zip")
with zipfile.ZipFile(path, "w", allowZip64=True) as z:
    info = zipfile.ZipInfo("huge.bin")
    info.compress_type = zipfile.ZIP_STORED
    info.file_size = (4 << 30) + 1
    with z.open(info, "w", force_zip64=True) as dst:
        # Write no data: the archive records the size in the central
        # directory and in a ZIP64 extra field, then truncates. This is a
        # deliberately broken archive that tests the ZIP64 reader path.
        pass

# Deterministic archive: fixed timestamps, stored and deflated entries.
with zipfile.ZipFile(os.path.join(out, "deterministic-python.zip"), "w") as z:
    info = zipfile.ZipInfo("hello.txt", date_time=(2024, 1, 2, 3, 4, 0))
    info.compress_type = zipfile.ZIP_STORED
    z.writestr(info, b"hello world\n")
    info2 = zipfile.ZipInfo("sub/nested.txt", date_time=(2024, 1, 2, 3, 4, 0))
    info2.compress_type = zipfile.ZIP_DEFLATED
    z.writestr(info2, b"nested file\n")

print("wrote python fixtures")
PY

# Clean the scratch content directory.
rm -rf "$WORK"

echo "archives built in $OUT"
ls -la "$OUT"
