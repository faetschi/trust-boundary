#!/bin/bash
# prep-g40.sh <merge commit>: stage the FINAL F36 race gate's input (the g38 procedure). The commit is the one next-steps names, after
# #322-#325 and #327 on fix/f36-candidate. It writes the tree and blob lists here and the autocrlf-off archive and the blob list into WSL
# tbound-work. run-g40.sh then verifies every blob in WSL before the gate. Refuses existing outputs. Run from Git Bash, then launch g40.cmd.
set -euo pipefail
C=${1:?merge commit}; [[ $C =~ ^[0-9a-f]{40}$ ]] || { echo "FATAL: a full 40-hex commit"; exit 1; }
G=/f/trust-boundary/.local/f36-devloop/gate; R=$(cygpath -m /f/trust-boundary)
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec "$@"; }
for f in g40-tree.txt g40-blobs.txt g40.out; do [ ! -e $G/$f ] || { echo "FATAL: $G/$f exists"; exit 1; }; done
WX test ! -e /home/tbound/tbound-work/g40.tar < /dev/null || { echo "FATAL: g40.tar exists in WSL"; exit 1; }
git -C "$R" fetch -q origin
git -C "$R" cat-file -e "$C^{commit}"
[ "$(git -C "$R" rev-parse origin/fix/f36-candidate)" = "$C" ] || { echo "FATAL: $C is not origin/fix/f36-candidate's head"; exit 1; }
git -C "$R" ls-tree -r "$C" > $G/g40-tree.txt
! grep -qvE '^(100644|100755) blob ' $G/g40-tree.txt || { echo "FATAL: the tree has entries other than regular blobs (symlink or submodule)"; exit 1; }
awk -F'\t' '{split($1, a, " "); print a[3] " " $2}' $G/g40-tree.txt > $G/g40-blobs.txt
echo "$C" > $G/g40-commit.txt
git -C "$R" -c core.autocrlf=false archive --format=tar "$C" | WX bash -c 'umask 077; set -C; cat > /home/tbound/tbound-work/g40.tar'
WX bash -c 'umask 077; set -C; cat > /home/tbound/tbound-work/g40-blobs.txt' < $G/g40-blobs.txt
echo "staged g40: commit $C, $(wc -l < $G/g40-blobs.txt) blobs, tar $(WX sha256sum /home/tbound/tbound-work/g40.tar < /dev/null | cut -c1-16)"
