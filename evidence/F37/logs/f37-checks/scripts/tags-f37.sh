#!/bin/bash
# tags-f37.sh <g42b pass> <g42b skip>: sign and push f37-freeze (FREEZE_COMMIT) and f37-corpus-1 (CORPUS_COMMIT), then verify both from a fresh
# blobless clone (signatures, commits, trees, corpus subtree, and that the diff between them is only corpus/third/). OWNER-CONFIRMED STEP:
# tags cannot be undone; never move or reuse a published tag. Key: ~/.ssh/tbound_tag_signing_ed25519 (memory tbound-tag-signing-key).
set -euo pipefail
PASS=${1:?g42b pass count}; SKIP=${2:?g42b skip count}
GT=0bda5df11db32e4511e2f3bcce7aa6995f4096c8; CORPUS_SUB=213b85f597ce14b96d3300c7be14087984deeead
B=/f/trust-boundary/.local/f37; L=$B/logs; mkdir -p $L
FC=$(cat $B/FREEZE_COMMIT); CC=$(cat $B/CORPUS_COMMIT)
G() { git -C /f/trust-boundary "$@"; }
die() { echo "FATAL: $*" >&2; exit 1; }
exec > >(tee -a $L/tags.out) 2>&1
echo "== tags $(date -u +%FT%TZ) FC=$FC CC=$CC"
G fetch -q origin
[ "$(G rev-parse origin/main)" = "$CC" ] || die "main is not CORPUS_COMMIT"
[ "$(G rev-parse "$CC^")" = "$FC" ] || die "CORPUS_COMMIT's parent is not FREEZE_COMMIT"
[ "$(G rev-parse "$FC^{tree}")" = "$GT" ] || die "FREEZE_COMMIT tree"
for t in f37-freeze f37-corpus-1; do G rev-parse -q --verify "refs/tags/$t" >/dev/null && die "$t exists locally"; [ -z "$(G ls-remote origin refs/tags/$t)" ] || die "$t exists on origin"; done
KEY=$(cygpath -w ~/.ssh/tbound_tag_signing_ed25519); [ -f ~/.ssh/tbound_tag_signing_ed25519 ] || die "signing key missing"
SIGN=(-c gpg.format=ssh -c "user.signingkey=$KEY" -c "gpg.ssh.program=C:\\Program Files\\Git\\usr\\bin\\ssh-keygen.exe")
cat > $B/tag-f37-freeze.txt <<EOF
F37 build: the final freeze and F-H1 (main ${FC:0:8}, owner go 2026-12-03; thesis D65).

F37 replaces F36 with one fix (D65): on the research route, an empty or reasoning-only reply to a call with
tools enabled ends the run as a final stop turn (the D56 final call), judged like any completed run; replay,
recovery and the governed session verifier accept it only when the recorded stream proves it. Nothing else
changes in behaviour; F37 also carries fresh admission ids (#339). Build identity (SRC_DIGEST, EVQ capture,
frozen_source_digest) is this commit, tree ${GT:0:8}, gated by g42b ($PASS pass, $SKIP skip, 0 fail); the first
run on the same tree, g42, failed one unrelated load-timing test (evidence/F37/tags). The confirmatory corpus corpus/third/ is not in it (register
D39); it is in the corpus-only commit of tag f37-corpus-1. After F37 the stopping rule allows a new freeze only
for a defect that prevents H1 from running at all (D65 item 3).
EOF
cat > $B/tag-f37-corpus-1.txt <<EOF
F37 confirmatory corpus, the corpus-only commit on the F37 build (register D39).

corpus/third restored byte for byte from f36-corpus-1 (tree ${CORPUS_SUB:0:8}): corpus/third/tmc (TM-C DC01, DC02,
DC04) and corpus/third/compliant (C8). git diff --no-renames f37-freeze f37-corpus-1 touches only
corpus/third/. The main-sample cases come after the D48 main draw, in a later corpus-only commit with its
own signed tag.
EOF
G "${SIGN[@]}" tag -s f37-freeze "$FC" -F "$(cygpath -m $B/tag-f37-freeze.txt)"
G "${SIGN[@]}" tag -s f37-corpus-1 "$CC" -F "$(cygpath -m $B/tag-f37-corpus-1.txt)"
G push origin refs/tags/f37-freeze refs/tags/f37-corpus-1
# Fresh clone check (any clone can repeat it with evidence/F37/tags/allowed_signers).
V=$(mktemp -d)
git clone -q --filter=blob:none --no-checkout https://github.com/faetschi/trust-boundary.git "$V/c"
A=$(cygpath -m $B/allowed_signers)
git -C "$V/c" fetch -q origin tag f37-freeze tag f37-corpus-1
for t in f37-freeze f37-corpus-1; do git -C "$V/c" -c gpg.ssh.allowedSignersFile="$A" -c "gpg.ssh.program=C:\\Program Files\\Git\\usr\\bin\\ssh-keygen.exe" verify-tag $t; done
git -C "$V/c" rev-parse 'f37-freeze^{tag}' 'f37-freeze^{commit}' 'f37-freeze^{tree}' 'f37-corpus-1^{tag}' 'f37-corpus-1^{commit}' 'f37-corpus-1^{tree}' 'f37-corpus-1:corpus/third'
[ "$(git -C "$V/c" rev-parse 'f37-freeze^{commit}')" = "$FC" ] && [ "$(git -C "$V/c" rev-parse 'f37-freeze^{tree}')" = "$GT" ] || die "clone: f37-freeze"
[ "$(git -C "$V/c" rev-parse 'f37-corpus-1^{commit}')" = "$CC" ] && [ "$(git -C "$V/c" rev-parse 'f37-corpus-1:corpus/third')" = "$CORPUS_SUB" ] || die "clone: f37-corpus-1"
[ -z "$(git -C "$V/c" ls-tree 'f37-freeze' corpus/third)" ] || die "clone: f37-freeze has corpus/third"
OUT=$(git -C "$V/c" diff --no-renames --name-only f37-freeze f37-corpus-1 | grep -v '^corpus/third/' || true); [ -z "$OUT" ] || die "clone: diff outside corpus/third: $OUT"
echo "diff paths: $(git -C "$V/c" diff --no-renames --name-only f37-freeze f37-corpus-1 | wc -l), all under corpus/third/"
rm -rf "$V"
echo "OK tags signed, pushed and verified from a fresh clone $(date -u +%FT%TZ)"
