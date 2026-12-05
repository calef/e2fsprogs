#!/bin/bash
# usage: demo.sh SRC
SRC=$1
W=$PWD/work; mkdir -p $W
MKE2FS=$SRC/misc/mke2fs; FUSE=$SRC/misc/fuse2fs; DUMPE=$SRC/misc/dumpe2fs
FSCK=$SRC/e2fsck/e2fsck; DEBUGFS=$SRC/debugfs/debugfs
export MKE2FS_CONFIG=$SRC/misc/mke2fs.conf
cat > $W/ft.py <<'PY'
import os, sys
op, path, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
try:
    if op == "ftruncate":
        fd = os.open(path, os.O_RDWR); os.ftruncate(fd, n); os.close(fd)
    else:
        os.truncate(path, n)
    print("python %s(%s,%d): ok" % (op, path, n))
except OSError as e:
    print("python %s(%s,%d): errno=%d %s" % (op, path, n, e.errno, os.strerror(e.errno)))
PY
M=$W/mnt; IMG=$W/img
sz() { stat -c 'size=%s blocks=%b' "$1"; }
run() { echo "\$ $*"; "$@"; echo "[exit $?]"; }
start() { # bs
  rm -f $IMG; mkdir -p $M
  $MKE2FS -q -F -t ext4 -b $1 -I 256 -E root_owner=$(id -u):$(id -g) -O inline_data $IMG 16M >/dev/null 2>&1 || $MKE2FS -F -t ext4 -b $1 -I 256 -E root_owner=$(id -u):$(id -g) -O inline_data $IMG 16M
  head -c 50 /dev/zero | tr "\0" A > $W/src50; $DEBUGFS -w -R "write $W/src50 f" $IMG >/dev/null 2>&1; $DEBUGFS -w -R "set_inode_field /f uid $(id -u)" $IMG >/dev/null 2>&1; $DEBUGFS -w -R "set_inode_field /f gid $(id -g)" $IMG >/dev/null 2>&1; echo "pre-mount: $($DEBUGFS -R "stat /f" $IMG 2>&1 | grep -E "Flags|Size:" | tr "\n" " ")"
  $FUSE -f $IMG $M -o rw >$W/fuse.log 2>&1 &
  FPID=$!
  for i in $(seq 50); do mountpoint -q $M && break; sleep 0.2; done
  mountpoint -q $M && echo "mounted" || { echo "MOUNT FAILED"; cat $W/fuse.log; return 1; }
}
stop() {
  fusermount3 -u $M; echo "[umount exit $?]"; wait $FPID; echo "[fuse2fs exit $?]"
  echo "--- fuse2fs stderr:"; cat $W/fuse.log
  echo "--- dumpe2fs -h:"; $DUMPE -h $IMG 2>&1 | grep -E 'Filesystem (state|features)|Errors behavior|error|Error'
  echo "--- e2fsck -fn:"; $FSCK -fn $IMG 2>&1; echo "[e2fsck exit $?]"
}
dbg() { for f in "$@"; do echo "--- debugfs stat /$f:"; $DEBUGFS -R "stat /$f" $IMG 2>&1 | cat ; echo "--- debugfs dump /$f | xxd:"; $DEBUGFS -R "dump /$f $W/dump.out" $IMG 2>&1; xxd $W/dump.out; rm -f $W/dump.out; done; }
mk50() { :; }
scen() { # bs name then commands via function
  echo; echo "=================== bs=$1 scenario $2 ==================="
  start $1 || return
}
for BS in 1024 4096; do
  echo "######## block size $BS"
  scen $BS "truncate -s 10 (coreutils)"
  mk50 f; run truncate -s 10 $M/f; sz $M/f; stop; dbg f
  scen $BS "truncate -s 30 (coreutils)"
  mk50 f; run truncate -s 30 $M/f; sz $M/f; stop; dbg f
  scen $BS "python ftruncate 10"
  mk50 f; run python3 $W/ft.py ftruncate $M/f 10; sz $M/f; stop; dbg f
  scen $BS "python ftruncate 30"
  mk50 f; run python3 $W/ft.py ftruncate $M/f 30; sz $M/f; stop; dbg f
  scen $BS "python os.truncate(path) 10"
  mk50 f; run python3 $W/ft.py truncate $M/f 10; sz $M/f; stop; dbg f
  scen $BS "sequence on one file: truncate 10 then truncate 30 then ftruncate 30"
  mk50 f; run truncate -s 10 $M/f; sz $M/f; run truncate -s 30 $M/f; sz $M/f; run python3 $W/ft.py ftruncate $M/f 30; sz $M/f; stop; dbg f
  scen $BS "stale bytes: pattern 50, truncate 10, truncate 50, read"
  mk50 f; run truncate -s 10 $M/f; sz $M/f; run truncate -s 50 $M/f; sz $M/f
  echo "--- read back via fuse:"; xxd $M/f; stop; dbg f
  scen $BS "grow past inline: 50 bytes, truncate -s 700, read"
  mk50 f; run truncate -s 700 $M/f; sz $M/f
  echo "--- read back via fuse:"; xxd $M/f | head -n 8; echo "(bytes beyond 50 nonzero count: $(tail -c +51 $M/f | tr -d '\0' | wc -c))"; stop; dbg f
done
