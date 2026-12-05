#!/bin/sh
# A bitmap block whose checksum no longer matches its group descriptor (as a dropped or torn
# write of the bitmap block leaves it). debugfs refuses to open the file system unless -c or -n
# is given, so "ls -p /" prints no names; the file and its data are intact.
#
#     MKE2FS=... DEBUGFS=... stale-bitmap-csum.sh block|inode
set -eu
MKE2FS=${MKE2FS:-./misc/mke2fs}
DEBUGFS=${DEBUGFS:-./debugfs/debugfs}
which=${1:-block}
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
IMG=$dir/img
OUT=${KEEP_IMAGE:-}

"$MKE2FS" -q -F -t ext4 -b 4096 "$IMG" 2048
printf 'hello from the oracle triage\n' > "$dir/payload"
"$DEBUGFS" -w -R "write $dir/payload target" "$IMG"

case $which in
block) field="block bitmap at"; bit=1500 ;;
inode) field="inode bitmap at"; bit=100 ;;
*) echo "usage: $0 block|inode" >&2; exit 2 ;;
esac
blk=$("$DEBUGFS" -R "stats" "$IMG" 2>/dev/null | sed -n "s/.*Group  0: .*$field \([0-9]*\).*/\1/p" | head -1)
[ -n "$blk" ] || { echo "no $field in stats" >&2; exit 1; }
echo "== $which bitmap of group 0 is block $blk; flipping bit $bit of it (a free entry)"
"$DEBUGFS" -w -R "zap_block -b $bit $blk" "$IMG"

for flags in "" "-n" "-c"; do
    echo "== debugfs $flags -R 'ls -p /'"
    set +e
    "$DEBUGFS" $flags -R "ls -p /" "$IMG" > "$dir/out" 2> "$dir/err"
    code=$?
    set -e
    sed 's/^/  stdout: /' "$dir/out"
    sed 's/^/  stderr: /' "$dir/err"
    echo "  exit $code; names listed: $(grep -c '^/' "$dir/out" || true)"
done
echo "== debugfs -n -R 'cat target'"
"$DEBUGFS" -n -R "cat target" "$IMG" 2>/dev/null
if [ -n "$OUT" ]; then cp "$IMG" "$OUT"; fi
