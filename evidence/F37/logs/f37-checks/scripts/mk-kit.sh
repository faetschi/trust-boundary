#!/bin/bash
# mk-kit.sh <tags|kit> <freeze PR number>: build the two post-tag PRs into dev (codex/tbound-prototype), as #313 and #314 did for F35 and F36.
#   tags  evidence/F37/tags/README.md and allowed_signers, from the pushed signed tags (run after tags-f37.sh)
#   kit   infra/freeze/freezes/F37.env (mk-f37-env.py), F37-research-ledger.json (cap 9,833,153, D65 item 4), one README line and the
#         (13ed1193, FREEZE_COMMIT) measurer pair in guest/05-runtime-swap.sh (run after the tags PR merged)
# Commits are built in a temporary index from blobs (autocrlf-safe), pushed to a new branch, and opened as a PR. No working tree is touched.
set -euo pipefail
WHAT=${1:?tags|kit}; PRN=${2:?freeze PR number}
B=/f/trust-boundary/.local/f37; G() { git -C /f/trust-boundary "$@"; }; die() { echo "FATAL: $*" >&2; exit 1; }
cd /f/trust-boundary   # mk-f37-env.py reads evidence/F23/logs with git show from the current repository
FC=$(cat $B/FREEZE_COMMIT); CC=$(cat $B/CORPUS_COMMIT); GT=$(G rev-parse "$FC^{tree}"); DAY=$(date -u +%F)   # GT: tags-f37.sh already refused unless it is the g42b tree
G fetch -q origin; G fetch -q origin tag f37-freeze tag f37-corpus-1
D=$(G rev-parse origin/codex/tbound-prototype)
X=$(mktemp -d); export GIT_INDEX_FILE=$(cygpath -m "$X")/index; G read-tree $D
put() { local mode=$1 path=$2 file=$3; G update-index --add --cacheinfo "$mode,$(G hash-object -w --no-filters "$(cygpath -m "$file")"),$path"; }
case $WHAT in
tags)
  [ -z "$(G ls-tree $D evidence/F37/tags/)" ] || die "evidence/F37/tags exists on dev"
  TO=$(G rev-parse f37-freeze); TC=$(G rev-parse f37-corpus-1)
  [ "$(G rev-parse 'f37-freeze^{commit}')" = $FC ] && [ "$(G rev-parse 'f37-corpus-1^{commit}')" = $CC ] || die "tags do not name FC/CC"
  # the g42b counts are the ones tags-f37.sh wrote into the tag text; the merge and fast-forward times are the commit times of FC and CC
  read -r GPASS GSKIP < <(sed -n 's/.*gated by g42b (\([0-9]*\) pass, \([0-9]*\) skip, 0 fail).*/\1 \2/p' $B/tag-f37-freeze.txt | head -1)
  [ -n "${GPASS:-}" ] && [ -n "${GSKIP:-}" ] || die "no g42b counts in $B/tag-f37-freeze.txt"
  T0=$(TZ=UTC G log -1 --date=format-local:%H:%M:%S --format=%cd $FC); T1=$(TZ=UTC G log -1 --date=format-local:%H:%M:%S --format=%cd $CC)
  CT=$(G rev-parse "$CC^{tree}"); NC=$(G diff --no-renames --name-only $FC $CC | wc -l); TIME=$(sed -n 's/^OK tags signed, pushed and verified from a fresh clone //p' $B/logs/tags.out | tail -1)
  P=$(G log -1 --format=%P $FC); M0=${P%% *}; FM=${P##* }; DV=$(G log -1 --format=%P $FM | cut -d' ' -f2)
  cat > $X/README.md <<EOF
# F37 signed tags (register D39, D65)

| Tag | Tag object | Commit | Tree | Content |
|---|---|---|---|---|
| \`f37-freeze\` | \`$TO\` | \`$FC\` | \`$GT\` | The F37 build, the final freeze (F-H1, D65). It is FREEZE_COMMIT, the merge of PR #$PRN (\`$FM\`, built from dev \`$DV\`, into main \`$M0\`). Its tree equals dev \`${DV:0:8}\`'s, which the full race gate g42b passed ($GPASS pass, $GSKIP skip, 0 fail, 59 packages). The first full gate on the same tree, g42, failed one test unrelated to F37: \`internal/netoracle\` \`TestConcurrentArrivalsAreAllJournaled\`, where 16 of 24 concurrent requests hit the test client's 10 s timeout under the full race load. The test was unchanged since 2026-10-18 and passed in g33 to g41; alone on the g42 tree it passed 30 of 30 runs and its package 3 of 3; g42b reran the gate on the same tree with no change (next-steps decision). Main's CI (linux-ci) on the corpus commit \`81eca5fc\`: 7 of 7 checks SUCCESS (run 47167637190, completed 2026-12-03T18:08:41Z); the tags were pushed after it. |
| \`f37-corpus-1\` | \`$TC\` | \`$CC\` | \`$CT\` | The corpus-only commit on F37. It restores \`corpus/third\` byte for byte from \`f36-corpus-1\` (subtree \`213b85f597ce14b96d3300c7be14087984deeead\`). |

F37 replaces F36 (D65, MSE_MA_Thesis #78, merged 2026-12-03T18:06:17Z as \`1fd0ca13ad9a4c1e11301641d3d84ef682c55849\` on the thesis main). F36's tags \`f36-freeze\` and \`f36-corpus-1\` (\`evidence/F36/tags/\`) stay published and were neither moved nor reused.

Main held F36's corpus-only commit (\`f36-corpus-1\`). A plain dev→main merge would have put \`corpus/third\` into the F37 build commit, which D39 forbids. The merge \`${FM:0:8}\` drops \`corpus/third\` ($NC files), and the corpus-only commit restores it. Main was without \`corpus/third\` from $T0 UTC (PR #$PRN merged) to $T1 UTC (fast-forward to \`${CC:0:8}\`), the commit times of \`${FC:0:8}\` and \`${CC:0:8}\`. Nothing else merged into main in between. Main's CI (linux-ci, 7 of 7 checks) passed on the PR head \`${FM:0:8}\` before the merge.

Both tags were signed on $DAY with the TBound release-tag key \`ssh-ed25519 SHA256:pWxRejfdFUUE5LuTqLITNEIC+BGXgG8pTHlbctNonwE\`, the key of \`evidence/F32/tags/\` to \`evidence/F36/tags/\`. The tagger is the owner's GitHub no-reply address. Its public key line is \`allowed_signers\` in this folder.

Verify (any clone):

\`\`\`sh
git fetch origin tag f37-freeze tag f37-corpus-1
A=evidence/F37/tags/allowed_signers
git -c gpg.ssh.allowedSignersFile=\$A verify-tag f37-freeze
git -c gpg.ssh.allowedSignersFile=\$A verify-tag f37-corpus-1
git rev-parse 'f37-freeze^{commit}' 'f37-freeze^{tree}' 'f37-corpus-1^{commit}' 'f37-corpus-1:corpus/third'
git diff --no-renames --name-only f37-freeze f37-corpus-1 | grep -v '^corpus/third/'   # must print nothing
\`\`\`

Result on $DAY, from a fresh blobless clone and tag fetch (${TIME:-see the evidence log}): both tags print \`Good "git" signature\` for that key; the tags resolve to the commits and trees above; \`f37-corpus-1:corpus/third\` is \`213b85f5…\`; \`f37-freeze\` has no \`corpus/\` entry named \`third\`; the diff has $NC paths, all under \`corpus/third/\`.
EOF
  put 100644 evidence/F37/tags/README.md $X/README.md
  put 100644 evidence/F37/tags/allowed_signers $B/allowed_signers
  MSG="evidence: F37 signed tags record (D39, D65)"; BR=evidence/f37-tags ;;
kit)
  [ -n "$(G ls-tree $D evidence/F37/tags/README.md)" ] || die "the tags record is not on dev yet"
  [ -z "$(G ls-tree $D infra/freeze/freezes/F37.env)" ] || die "F37.env exists on dev"
  # the F37 README line states these; mk-f37-env.py asserts the rest (the three piruntime files since 13ed1193, bundle inputs, package files)
  G diff --quiet 3a2da8a46bd1ac1df5f38298de479d91f3a70695 $FC -- supervisor/internal/piruntime supervisor/cmd/tbound-profile || die "piruntime or tbound-profile changed since F36"
  G show $D:infra/freeze/freezes/F36.env > $X/F36.env
  py -3 -I "$(cygpath -m $B/mk-f37-env.py)" "$(cygpath -m $X/F36.env)" "$(cygpath -m $X/F37.env)" $FC $PRN $(G rev-parse "$FC^2^2") $DAY
  G show $D:infra/freeze/guest/05-runtime-swap.sh > $X/05.sh
  py -3 -I - "$(cygpath -m $X/05.sh)" $FC <<'PY'
import sys
p, fc = sys.argv[1:3]; t = open(p, encoding="utf-8", newline="").read()
anchor = 'if [ "$PREV_COMMIT" = 13ed11939c06e552a2d8662fb752bf2b3640ac68 ] &&\n   [ "$F" = 3a2da8a46bd1ac1df5f38298de479d91f3a70695 ]; then ALLOW_PREV_MEASURER=1; fi\n'
assert t.count(anchor) == 1 and "\r" not in t
t = t.replace(anchor, anchor + f'if [ "$PREV_COMMIT" = 13ed11939c06e552a2d8662fb752bf2b3640ac68 ] &&\n   [ "$F" = {fc} ]; then ALLOW_PREV_MEASURER=1; fi\n')
open(p, "w", encoding="utf-8", newline="\n").write(t)
PY
  G show $D:infra/freeze/README.md > $X/README.md
  py -3 -I - "$(cygpath -m $X/README.md)" $FC <<'PY'
import re
import sys
p, fc = sys.argv[1:3]; t = open(p, encoding="utf-8", newline="").read()
found = re.findall(r"^F36 accepts the pinned F23 measurer .*\n", t, re.M)   # the whole F36 line, whatever tail a later review gave it
assert len(found) == 1 and t.count(found[0]) == 1 and "\r" not in t
anchor = found[0]
line = (f"F37 accepts the pinned F23 measurer (F37 replaces F36 as the final freeze, thesis D65; the guest is restored to F23 again): `launcher_linux.go`, `host.go` and "
        f"`profile_tooling_linux.go` are unchanged in 13ed1193..{fc[:8]} (git diff --quiet), as the F36 line above records for 13ed1193..3a2da8a4; "
        f"`cmd/tbound-profile/main_linux.go` is unchanged in 3a2da8a4..{fc[:8]} (git diff --quiet), so its a1bd208e usage-line change stays off the "
        "runtime-bundle-digest path; the F37 change (the empty-reply fix in the provider bridge and its replay, recovery and verifier code, thesis D65) leaves "
        "`supervisor/internal/piruntime/` and `supervisor/cmd/tbound-profile/` untouched.\n")
open(p, "w", encoding="utf-8", newline="\n").write(t.replace(anchor, anchor + line))
PY
  put 100644 infra/freeze/freezes/F37.env $X/F37.env
  put 100644 infra/freeze/freezes/F37-research-ledger.json $B/F37-research-ledger.json
  put "$(G ls-tree $D infra/freeze/guest/05-runtime-swap.sh | cut -d' ' -f1)" infra/freeze/guest/05-runtime-swap.sh $X/05.sh
  put 100644 infra/freeze/README.md $X/README.md
  MSG="kit: F37 values file, the F37 study ledger configuration and the F23 measurer pair for F37"; BR=kit/f37-values ;;
*) die "tags or kit" ;;
esac
T=$(G write-tree); unset GIT_INDEX_FILE
G diff --no-renames --stat $D $T
N=$(echo "$MSG" | G commit-tree $T -p $D); echo "commit $N on dev $D"; echo "$N" > $B/$WHAT-commit.txt
cp -r $X $B/logs/mk-$WHAT-$(date -u +%Y%m%dT%H%M%SZ); rm -rf "$X"
echo "review, then: git -C /f/trust-boundary push origin $N:refs/heads/$BR and open the PR into codex/tbound-prototype"
