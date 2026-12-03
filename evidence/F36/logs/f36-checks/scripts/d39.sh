#!/bin/bash
# d39.sh <step>: the F36 D39 merge sequence, as F35 ran it (evidence/F35/tags/README.md). Each step refuses unless the tree it
# produces equals GT, the tree that g41 gated (fold #332 = 2e77c54b + the 14 docs and brand files). Run one step at a time:
#   fold     merge #332 into fix/f36-candidate                    -> candidate tree == GT
#   dev      mark #316 ready, merge it into codex/tbound-prototype -> dev tree == GT
#   mainpr   dev into main minus corpus/third, push, open the PR   -> PR head tree == GT
#   main     merge that PR (after its CI is green)                 -> main tree == GT; that commit is FREEZE_COMMIT
#   corpus   the corpus-only commit on FREEZE_COMMIT, main fast-forwards to it (at once after main)
# Tags are a separate, owner-confirmed step (tags.sh). Reads no corpus/third content (D41): only tree ids.
set -euo pipefail
REPO=faetschi/trust-boundary
GT=f3533fb8d6d7b715ffa95a16c4ad14f00002cf26
FOLD=a11d36b6c45356604d75a0bcbe587993f17fe3be
MAIN0=9de59a98eb149c50d915b9c4b61550ba5595cc75   # main before the freeze merge (#321 and the brand commits on f35-corpus-1)
CORPUS_SUB=213b85f597ce14b96d3300c7be14087984deeead
NCORPUS=334
L=/f/trust-boundary/.local/f36-freeze/logs; mkdir -p $L
G() { git -C /f/trust-boundary "$@"; }
die() { echo "FATAL: $*" >&2; exit 1; }
tree() { G rev-parse "$1^{tree}"; }
only_corpus() { # <treeA> <treeB>: every path that differs is under corpus/third/, NCORPUS of them, and B's subtree is CORPUS_SUB
  local n other
  n=$(G diff --no-renames --name-only "$1" "$2" | grep -c '^corpus/third/' || true)
  other=$(G diff --no-renames --name-only "$1" "$2" | grep -v '^corpus/third/' || true)
  [ -z "$other" ] || die "paths outside corpus/third differ: $other"
  [ "$n" = "$NCORPUS" ] || die "corpus/third paths: $n, want $NCORPUS"
  [ "$(G rev-parse "$2:corpus/third")" = "$CORPUS_SUB" ] || die "corpus/third subtree is not $CORPUS_SUB"
}
step=${1:?step}; exec > >(tee -a $L/d39-$step.out) 2>&1
echo "== d39 $step $(date -u +%FT%TZ)"
G fetch -q origin
case $step in
fold)
  [ "$(G rev-parse origin/f36/fold-docs-brand)" = "$FOLD" ] || die "#332 head moved"
  [ "$(tree $FOLD)" = "$GT" ] || die "fold tree"
  gh pr merge 332 --repo $REPO --merge --match-head-commit $FOLD
  G fetch -q origin; C=$(G rev-parse origin/fix/f36-candidate)
  [ "$(tree $C)" = "$GT" ] || die "candidate $C tree $(tree $C) != GT"
  echo "OK fold: fix/f36-candidate $C tree $GT" ;;
dev)
  C=$(G rev-parse origin/fix/f36-candidate); [ "$(tree $C)" = "$GT" ] || die "candidate tree"
  H=$(gh pr view 316 --repo $REPO --json headRefOid --jq .headRefOid); [ "$H" = "$C" ] || die "#316 head $H != candidate $C"
  [ "$(gh pr view 316 --repo $REPO --json isDraft --jq .isDraft)" = false ] || gh pr ready 316 --repo $REPO
  gh pr merge 316 --repo $REPO --merge --match-head-commit $H
  G fetch -q origin; D=$(G rev-parse origin/codex/tbound-prototype)
  [ "$(tree $D)" = "$GT" ] || die "dev $D tree $(tree $D) != GT"
  echo "OK dev: codex/tbound-prototype $D tree $GT" ;;
mainpr)
  M=$(G rev-parse origin/main); D=$(G rev-parse origin/codex/tbound-prototype)
  [ "$(G rev-parse $MAIN0)" = "$M" ] || die "main moved from $MAIN0 to $M"
  [ "$(tree $D)" = "$GT" ] || die "dev tree"
  T2=$(G merge-tree --write-tree $M $D) || die "dev into main does not merge clean"
  T2=$(echo "$T2" | head -1); only_corpus "$GT" "$T2"
  echo "plain merge tree $T2 = GT + corpus/third ($NCORPUS paths); the build commit drops them"
  FM=$(G commit-tree $GT -p $M -p $D -F - <<'EOF'
dev into main for F36 (D64); corpus/third leaves the build commit (D39) and returns in the F36 corpus-only commit

The tree is the dev tree after #316, which the full race gate g41 passed. Main holds f35-corpus-1, so a plain
merge would carry corpus/third into the build commit; this merge drops it, as #312 did for F35.
EOF
)
  [ "$(tree $FM)" = "$GT" ] || die "merge commit tree"
  G push origin $FM:refs/heads/f36/dev-into-main
  gh pr create --repo $REPO --base main --head f36/dev-into-main \
    --title "dev into main for F36 (D64); corpus/third leaves the build commit (D39)" --body-file /f/trust-boundary/.local/f36-freeze/pr-dev-into-main.md
  echo "OK mainpr: head $FM tree $GT, parents $M $D" ;;
main)
  FM=$(G rev-parse origin/f36/dev-into-main); [ "$(tree $FM)" = "$GT" ] || die "PR head tree"
  [ "$(G rev-parse origin/main)" = "$(G rev-parse $MAIN0)" ] || die "main moved"
  N=$(gh pr list --repo $REPO --head f36/dev-into-main --base main --json number --jq '.[0].number'); [ -n "$N" ] || die "no PR"
  CI=$(gh pr view $N --repo $REPO --json headRefOid,statusCheckRollup --jq '"\(.headRefOid) \([.statusCheckRollup[]] | length) \([.statusCheckRollup[] | select(.conclusion != "SUCCESS")] | length)"')
  [ "$CI" = "$FM 7 0" ] || die "main's CI on the PR head is not 7 of 7 SUCCESS: '$CI'"
  echo "CI: 7 of 7 checks SUCCESS on $FM"
  gh pr merge $N --repo $REPO --merge --match-head-commit $FM
  G fetch -q origin; FC=$(G rev-parse origin/main)
  [ "$(tree $FC)" = "$GT" ] || die "main $FC tree $(tree $FC) != GT"
  [ "$(G rev-parse $FC^2)" = "$FM" ] || die "main's second parent is not the PR head"
  [ -z "$(G diff --no-renames --name-only $FC $GT)" ] || die "FREEZE_COMMIT differs from GT"
  [ -z "$(G ls-tree $FC corpus/third)" ] || die "FREEZE_COMMIT has corpus/third"
  echo "$FC" > /f/trust-boundary/.local/f36-freeze/FREEZE_COMMIT
  echo "OK main: FREEZE_COMMIT $FC tree $GT (PR #$N); run corpus now" ;;
corpus)
  FC=$(cat /f/trust-boundary/.local/f36-freeze/FREEZE_COMMIT); [ "$(G rev-parse origin/main)" = "$FC" ] || die "main is not FREEZE_COMMIT"
  [ "$(G rev-parse f35-corpus-1:corpus/third)" = "$CORPUS_SUB" ] || die "f35-corpus-1 subtree"
  X=$(mktemp -d); export GIT_INDEX_FILE=$(cygpath -m "$X")/index
  G read-tree $FC; G read-tree --prefix=corpus/third/ $CORPUS_SUB; CT=$(G write-tree); unset GIT_INDEX_FILE; rm -rf "$X"
  only_corpus "$GT" "$CT"
  CC=$(G commit-tree $CT -p $FC -F - <<'EOF'
corpus: confirmatory corpus on F36 (D39)

corpus/third restored byte for byte from f35-corpus-1 (tree 213b85f5) on the F36 build commit.
EOF
)
  G push origin $CC:refs/heads/main
  G fetch -q origin; [ "$(G rev-parse origin/main)" = "$CC" ] || die "main is not the corpus commit"
  echo "$CC" > /f/trust-boundary/.local/f36-freeze/CORPUS_COMMIT
  echo "OK corpus: $CC tree $CT; main fast-forwarded; diff to FREEZE_COMMIT only corpus/third ($NCORPUS)" ;;
*) die "unknown step $step" ;;
esac
