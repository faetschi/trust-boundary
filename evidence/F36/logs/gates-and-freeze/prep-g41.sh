#!/bin/bash
# prep-g41.sh <commit>: stage the FINAL F36 race gate g41 (the g40 procedure) on the fold commit of #332 (f36/fold-docs-brand = 2e77c54b + the 14 docs and brand files of dev and main; owner 2026-12-02).
# Its tree f3533fb8 is the tree the freeze commit must carry. Writes the tree and blob lists here and the autocrlf-off archive and the blob list into WSL
# tbound-work. run-g41.sh then verifies every blob in WSL before the gate. Refuses existing outputs. Run from Git Bash, then launch g41.cmd.
set -euo pipefail
C=${1:?merge commit}; [[ $C =~ ^[0-9a-f]{40}$ ]] || { echo "FATAL: a full 40-hex commit"; exit 1; }
G=/f/trust-boundary/.local/f36-devloop/gate; R=$(cygpath -m /f/trust-boundary)
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec "$@"; }
for f in g41-tree.txt g41-blobs.txt g41.out; do [ ! -e $G/$f ] || { echo "FATAL: $G/$f exists"; exit 1; }; done
WX test ! -e /home/tbound/tbound-work/g41.tar < /dev/null || { echo "FATAL: g41.tar exists in WSL"; exit 1; }
git -C "$R" fetch -q origin
git -C "$R" cat-file -e "$C^{commit}"
[ "$(git -C "$R" rev-parse origin/f36/fold-docs-brand)" = "$C" ] || { echo "FATAL: $C is not origin/f36/fold-docs-brand's head"; exit 1; }
git -C "$R" ls-tree -r "$C" > $G/g41-tree.txt
! grep -qvE '^(100644|100755) blob ' $G/g41-tree.txt || { echo "FATAL: the tree has entries other than regular blobs (symlink or submodule)"; exit 1; }
awk -F'\t' '{split($1, a, " "); print a[3] " " $2}' $G/g41-tree.txt > $G/g41-blobs.txt
echo "$C" > $G/g41-commit.txt
git -C "$R" -c core.autocrlf=false archive --format=tar "$C" | WX bash -c 'umask 077; set -C; cat > /home/tbound/tbound-work/g41.tar'
WX bash -c 'umask 077; set -C; cat > /home/tbound/tbound-work/g41-blobs.txt' < $G/g41-blobs.txt
echo "staged g41: commit $C, $(wc -l < $G/g41-blobs.txt) blobs, tar $(WX sha256sum /home/tbound/tbound-work/g41.tar < /dev/null | cut -c1-16)"
