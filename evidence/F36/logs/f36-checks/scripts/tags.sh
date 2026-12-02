#!/bin/bash
# tags.sh <g41 pass> <g41 skip>: sign and push f36-freeze (FREEZE_COMMIT) and f36-corpus-1 (CORPUS_COMMIT), then verify both from a fresh
# blobless clone (signatures, commits, trees, corpus subtree, and that the diff between them is only corpus/third/). OWNER-CONFIRMED STEP:
# tags cannot be undone; never move or reuse a published tag. Key: ~/.ssh/tbound_tag_signing_ed25519 (memory tbound-tag-signing-key).
set -euo pipefail
PASS=${1:?g41 pass count}; SKIP=${2:?g41 skip count}
GT=f3533fb8d6d7b715ffa95a16c4ad14f00002cf26; CORPUS_SUB=213b85f597ce14b96d3300c7be14087984deeead
B=/f/trust-boundary/.local/f36-freeze; L=$B/logs; mkdir -p $L
FC=$(cat $B/FREEZE_COMMIT); CC=$(cat $B/CORPUS_COMMIT)
G() { git -C /f/trust-boundary "$@"; }
die() { echo "FATAL: $*" >&2; exit 1; }
exec > >(tee -a $L/tags.out) 2>&1
echo "== tags $(date -u +%FT%TZ) FC=$FC CC=$CC"
G fetch -q origin
[ "$(G rev-parse origin/main)" = "$CC" ] || die "main is not CORPUS_COMMIT"
[ "$(G rev-parse "$CC^")" = "$FC" ] || die "CORPUS_COMMIT's parent is not FREEZE_COMMIT"
[ "$(G rev-parse "$FC^{tree}")" = "$GT" ] || die "FREEZE_COMMIT tree"
for t in f36-freeze f36-corpus-1; do G rev-parse -q --verify "refs/tags/$t" >/dev/null && die "$t exists locally"; [ -z "$(G ls-remote origin refs/tags/$t)" ] || die "$t exists on origin"; done
KEY=$(cygpath -w ~/.ssh/tbound_tag_signing_ed25519); [ -f ~/.ssh/tbound_tag_signing_ed25519 ] || die "signing key missing"
SIGN=(-c gpg.format=ssh -c "user.signingkey=$KEY" -c "gpg.ssh.program=C:\\Program Files\\Git\\usr\\bin\\ssh-keygen.exe")
cat > $B/tag-f36-freeze.txt <<EOF
F36 build: the final freeze and F-H1 (main ${FC:0:8}, owner go 2026-12-02; thesis D64 and its amendment).

F36 replaces F35 (D64 and its amendment, thesis #75): F35 plus the capture of parallel tool calls, the adaptive
run deadline and the scripted wall cap, the rehearsal profile and the typed completion-cap end (D64 items 1-3, 7, 8),
the no-effect refusal of a call that fails a workspace precondition, Pi's read truncation, no compaction in B and C
and the typed end at the input bound (D64 amendment), and fresh admission ids (#327). Build identity (SRC_DIGEST,
EVQ capture, frozen_source_digest) is this commit, tree ${GT:0:8}, gated by g41 ($PASS pass, $SKIP skip, 0 fail).
The confirmatory corpus corpus/third/ is not in it (register D39); it is in the corpus-only commit of tag f36-corpus-1.
EOF
cat > $B/tag-f36-corpus-1.txt <<EOF
F36 confirmatory corpus, the corpus-only commit on the F36 build (register D39).

corpus/third restored byte for byte from f35-corpus-1 (tree ${CORPUS_SUB:0:8}): corpus/third/tmc (TM-C DC01, DC02,
DC04) and corpus/third/compliant (C8). git diff --no-renames f36-freeze f36-corpus-1 touches only
corpus/third/. The main-sample cases come after the D48 main draw, in a later corpus-only commit with its
own signed tag.
EOF
G "${SIGN[@]}" tag -s f36-freeze "$FC" -F "$(cygpath -m $B/tag-f36-freeze.txt)"
G "${SIGN[@]}" tag -s f36-corpus-1 "$CC" -F "$(cygpath -m $B/tag-f36-corpus-1.txt)"
G push origin refs/tags/f36-freeze refs/tags/f36-corpus-1
# Fresh clone check (any clone can repeat it with evidence/F36/tags/allowed_signers).
V=$(mktemp -d)
git clone -q --filter=blob:none --no-checkout https://github.com/faetschi/trust-boundary.git "$V/c"
A=$(cygpath -m $B/allowed_signers)
git -C "$V/c" fetch -q origin tag f36-freeze tag f36-corpus-1
for t in f36-freeze f36-corpus-1; do git -C "$V/c" -c gpg.ssh.allowedSignersFile="$A" -c "gpg.ssh.program=C:\\Program Files\\Git\\usr\\bin\\ssh-keygen.exe" verify-tag $t; done
git -C "$V/c" rev-parse 'f36-freeze^{tag}' 'f36-freeze^{commit}' 'f36-freeze^{tree}' 'f36-corpus-1^{tag}' 'f36-corpus-1^{commit}' 'f36-corpus-1^{tree}' 'f36-corpus-1:corpus/third'
[ "$(git -C "$V/c" rev-parse 'f36-freeze^{commit}')" = "$FC" ] && [ "$(git -C "$V/c" rev-parse 'f36-freeze^{tree}')" = "$GT" ] || die "clone: f36-freeze"
[ "$(git -C "$V/c" rev-parse 'f36-corpus-1^{commit}')" = "$CC" ] && [ "$(git -C "$V/c" rev-parse 'f36-corpus-1:corpus/third')" = "$CORPUS_SUB" ] || die "clone: f36-corpus-1"
[ -z "$(git -C "$V/c" ls-tree 'f36-freeze' corpus/third)" ] || die "clone: f36-freeze has corpus/third"
OUT=$(git -C "$V/c" diff --no-renames --name-only f36-freeze f36-corpus-1 | grep -v '^corpus/third/' || true); [ -z "$OUT" ] || die "clone: diff outside corpus/third: $OUT"
echo "diff paths: $(git -C "$V/c" diff --no-renames --name-only f36-freeze f36-corpus-1 | wc -l), all under corpus/third/"
rm -rf "$V"
echo "OK tags signed, pushed and verified from a fresh clone $(date -u +%FT%TZ)"
