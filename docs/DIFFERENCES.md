# Differences between the oracles

The ROADMAP says: where Go's tests expect something Python doesn't do, follow
APPNOTE and record the case here.

## Python's `zipfile` miscomputes the prepended-data offset

Python's `_handle_prepended_data` computes `concat = eocd_location - size_cd -
offset_cd` and seeks to `offset_cd + concat`. When the archive's central
directory offset is wrong (as in Go's `test-badbase.zip` and
`test-baddirsz.zip`), Python reads the central directory from the wrong place
and either lists the wrong entries or fails with "Bad magic number for central
directory".

Go's reader computes the same `baseOffset` but then checks whether a valid
central directory entry sits at the *raw* offset (with `baseOffset = 0`); if
so, it uses `baseOffset = 0`. This recovers the correct listing.

APPNOTE says the central directory offset is relative to the start of the ZIP
data (the first local header), and the central directory contains all entries.
For `test-badbase.zip` and `test-baddirsz.zip`, the central directory has two
entries (`test.txt` and `gophercolor16x16.png`), and both should be listed.

**Decision:** follow APPNOTE and Go. The fixture (`expected.json`) is generated
by Python's `zipfile`, which is wrong for these two archives, so the harness
lists them as expected failures with a note. The reader implements the
APPNOTE-correct behavior.

## Python's `zipfile` reads a truncated end-of-central-directory comment

Go's `comment-truncated.zip` hides a second end-of-central-directory record
before the first one, with a truncated comment. Go's reader (since issue 66869)
rejects the archive rather than skipping past the truncated record to the hidden
one. Python's `zipfile` accepts it and lists the entry.

APPNOTE says the comment length in the end-of-central-directory record must
match the bytes that follow, or the archive is malformed.

**Decision:** follow APPNOTE and Go. The reader rejects the archive. The fixture
lists the entry (Python's view), so the harness lists the error as an expected
failure.
