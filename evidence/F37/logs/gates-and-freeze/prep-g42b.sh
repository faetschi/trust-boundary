#!/bin/bash
# prep-g42b.sh <commit>: stage the FINAL F37 race gate g42b (the g41 procedure) on the head of fix/f37-empty-reply (dev e298461c + the empty-reply
# red test and fix, D65). Its tree is the tree the F37 freeze commit must carry. Writes the tree and blob lists here and the autocrlf-off archive and the
# blob list into WSL tbound-work. run-g42b.sh then verifies every blob in WSL before the gate. Refuses existing outputs. Run from Git Bash, then launch g42b.cmd.
set -euo pipefail
C=${1:?merge commit}; [[ $C =~ ^[0-9a-f]{40}$ ]] || { echo "FATAL: a full 40-hex commit"; exit 1; }
G=/f/trust-boundary/.local/f37/gate; R=$(cygpath -m /f/trust-boundary)
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec "$@"; }
for f in g42b-tree.txt g42b-blobs.txt g42b.out; do [ ! -e $G/$f ] || { echo "FATAL: $G/$f exists"; exit 1; }; done
WX test ! -e /home/tbound/tbound-work/g42b.tar < /dev/null || { echo "FATAL: g42b.tar exists in WSL"; exit 1; }
git -C "$R" fetch -q origin
git -C "$R" cat-file -e "$C^{commit}"
[ "$(git -C "$R" rev-parse origin/fix/f37-empty-reply)" = "$C" ] || { echo "FATAL: $C is not origin/fix/f37-empty-reply's head"; exit 1; }
git -C "$R" ls-tree -r "$C" > $G/g42b-tree.txt
! grep -qvE '^(100644|100755) blob ' $G/g42b-tree.txt || { echo "FATAL: the tree has entries other than regular blobs (symlink or submodule)"; exit 1; }
awk -F'\t' '{split($1, a, " "); print a[3] " " $2}' $G/g42b-tree.txt > $G/g42b-blobs.txt
echo "$C" > $G/g42b-commit.txt
git -C "$R" -c core.autocrlf=false archive --format=tar "$C" | WX bash -c 'umask 077; set -C; cat > /home/tbound/tbound-work/g42b.tar'
WX bash -c 'umask 077; set -C; cat > /home/tbound/tbound-work/g42b-blobs.txt' < $G/g42b-blobs.txt
echo "staged g42b: commit $C, $(wc -l < $G/g42b-blobs.txt) blobs, tar $(WX sha256sum /home/tbound/tbound-work/g42b.tar < /dev/null | cut -c1-16)"
