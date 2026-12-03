#!/bin/bash
# mk-kit.sh <tags|kit> <freeze PR number>: build the two post-tag PRs into dev (codex/tbound-prototype), as #313 and #314 did for F35.
#   tags  evidence/F36/tags/README.md and allowed_signers, from the pushed signed tags (run after tags.sh)
#   kit   infra/freeze/freezes/F36.env (mk-f36-env.py), F36-research-ledger.json (cap 9,866,649, D64 item 5), one README line and the
#         (13ed1193, FREEZE_COMMIT) measurer pair in guest/05-runtime-swap.sh (run after the tags PR merged)
# Commits are built in a temporary index from blobs (autocrlf-safe), pushed to a new branch, and opened as a PR. No working tree is touched.
set -euo pipefail
WHAT=${1:?tags|kit}; PRN=${2:?freeze PR number}
B=/f/trust-boundary/.local/f36-freeze; G() { git -C /f/trust-boundary "$@"; }; die() { echo "FATAL: $*" >&2; exit 1; }
cd /f/trust-boundary   # mk-f36-env.py reads evidence/F23/logs with git show from the current repository
FC=$(cat $B/FREEZE_COMMIT); CC=$(cat $B/CORPUS_COMMIT); GT=f3533fb8d6d7b715ffa95a16c4ad14f00002cf26; DAY=$(date -u +%F)
G fetch -q origin; G fetch -q origin tag f36-freeze tag f36-corpus-1
D=$(G rev-parse origin/codex/tbound-prototype)
X=$(mktemp -d); export GIT_INDEX_FILE=$(cygpath -m "$X")/index; G read-tree $D
put() { local mode=$1 path=$2 file=$3; G update-index --add --cacheinfo "$mode,$(G hash-object -w --no-filters "$(cygpath -m "$file")"),$path"; }
case $WHAT in
tags)
  [ -z "$(G ls-tree $D evidence/F36/tags/)" ] || die "evidence/F36/tags exists on dev"
  TO=$(G rev-parse f36-freeze); TC=$(G rev-parse f36-corpus-1)
  [ "$(G rev-parse 'f36-freeze^{commit}')" = $FC ] && [ "$(G rev-parse 'f36-corpus-1^{commit}')" = $CC ] || die "tags do not name FC/CC"
  CT=$(G rev-parse "$CC^{tree}"); NC=$(G diff --no-renames --name-only $FC $CC | wc -l); TIME=$(sed -n 's/^OK tags signed, pushed and verified from a fresh clone //p' $B/logs/tags.out | tail -1)
  P=$(G log -1 --format=%P $FC); M0=${P%% *}; FM=${P##* }; DV=$(G log -1 --format=%P $FM | cut -d' ' -f2)
  cat > $X/README.md <<EOF
# F36 signed tags (register D39, D64)

| Tag | Tag object | Commit | Tree | Content |
|---|---|---|---|---|
| \`f36-freeze\` | \`$TO\` | \`$FC\` | \`$GT\` | The F36 build, the final freeze (F-H1, D64 and its amendment). It is FREEZE_COMMIT, the merge of PR #$PRN (\`$FM\`, built from dev \`$DV\`, into main \`$M0\`). Its tree equals dev \`${DV:0:8}\`'s, which the full race gate g41 passed (8038 pass, 53 skip, 0 fail). |
| \`f36-corpus-1\` | \`$TC\` | \`$CC\` | \`$CT\` | The corpus-only commit on F36. It restores \`corpus/third\` byte for byte from \`f35-corpus-1\` (subtree \`213b85f597ce14b96d3300c7be14087984deeead\`). |

F36 replaces F35 (D64 and its amendment, thesis #75). F35's tags \`f35-freeze\` and \`f35-corpus-1\` (\`evidence/F35/tags/\`) stay published and were neither moved nor reused.

Main held F35's corpus-only commit (\`f35-corpus-1\`) and the docs and brand commits of 2026-11-28. Those 14 files came into the candidate byte for byte through #332 before the gate, so the build tree equals the gated tree. A plain dev→main merge would have put \`corpus/third\` into the F36 build commit, which D39 forbids. The merge \`${FM:0:8}\` drops \`corpus/third\` ($NC files), and the corpus-only commit restores it. Main was without \`corpus/third\` from 17:52:39 UTC (PR #$PRN merged) to 17:52:44 UTC (fast-forward to \`${CC:0:8}\`). Nothing else merged into main in between. Main's CI (linux-ci, 7 of 7 checks) passed on the PR head \`${FM:0:8}\` before the merge.

Both tags were signed on $DAY with the TBound release-tag key \`ssh-ed25519 SHA256:pWxRejfdFUUE5LuTqLITNEIC+BGXgG8pTHlbctNonwE\`, the key of \`evidence/F32/tags/\` to \`evidence/F35/tags/\`. The tagger is the owner's GitHub no-reply address. Its public key line is \`allowed_signers\` in this folder.

Verify (any clone):

\`\`\`sh
git fetch origin tag f36-freeze tag f36-corpus-1
A=evidence/F36/tags/allowed_signers
git -c gpg.ssh.allowedSignersFile=\$A verify-tag f36-freeze
git -c gpg.ssh.allowedSignersFile=\$A verify-tag f36-corpus-1
git rev-parse 'f36-freeze^{commit}' 'f36-freeze^{tree}' 'f36-corpus-1^{commit}' 'f36-corpus-1:corpus/third'
git diff --no-renames --name-only f36-freeze f36-corpus-1 | grep -v '^corpus/third/'   # must print nothing
\`\`\`

Result on $DAY, from a fresh blobless clone and tag fetch (${TIME:-see the evidence log}): both tags print \`Good "git" signature\` for that key; the tags resolve to the commits and trees above; \`f36-corpus-1:corpus/third\` is \`213b85f5…\`; \`f36-freeze\` has no \`corpus/\` entry named \`third\`; the diff has $NC paths, all under \`corpus/third/\`.
EOF
  put 100644 evidence/F36/tags/README.md $X/README.md
  put 100644 evidence/F36/tags/allowed_signers $B/allowed_signers
  MSG="evidence: F36 signed tags record (D39, D64)"; BR=evidence/f36-tags ;;
kit)
  [ -n "$(G ls-tree $D evidence/F36/tags/README.md)" ] || die "the tags record is not on dev yet"
  [ -z "$(G ls-tree $D infra/freeze/freezes/F36.env)" ] || die "F36.env exists on dev"
  G show $D:infra/freeze/freezes/F35.env > $X/F35.env
  py -3 -I "$(cygpath -m $B/mk-f36-env.py)" "$(cygpath -m $X/F35.env)" "$(cygpath -m $X/F36.env)" $FC $PRN $(G rev-parse "$FC^2^2") $DAY
  G show $D:infra/freeze/guest/05-runtime-swap.sh > $X/05.sh
  py -3 -I - "$(cygpath -m $X/05.sh)" $FC <<'PY'
import sys
p, fc = sys.argv[1:3]; t = open(p, encoding="utf-8", newline="").read()
anchor = 'if [ "$PREV_COMMIT" = 13ed11939c06e552a2d8662fb752bf2b3640ac68 ] &&\n   [ "$F" = 9165c43657951f7b3db972cfe228b68249312a7e ]; then ALLOW_PREV_MEASURER=1; fi\n'
assert t.count(anchor) == 1 and "\r" not in t
t = t.replace(anchor, anchor + f'if [ "$PREV_COMMIT" = 13ed11939c06e552a2d8662fb752bf2b3640ac68 ] &&\n   [ "$F" = {fc} ]; then ALLOW_PREV_MEASURER=1; fi\n')
open(p, "w", encoding="utf-8", newline="\n").write(t)
PY
  G show $D:infra/freeze/README.md > $X/README.md
  py -3 -I - "$(cygpath -m $X/README.md)" $FC <<'PY'
import sys
p, fc = sys.argv[1:3]; t = open(p, encoding="utf-8", newline="").read()
anchor = "F35 accepts the pinned F23 measurer (F35 replaces F34 as the final freeze, thesis D63; the guest is restored to F23 again): the same four files are unchanged in 13ed1193..9165c436 (git diff --quiet, checked 2026-11-26).\n"
assert t.count(anchor) == 1 and "\r" not in t
line = (f"F36 accepts the pinned F23 measurer (F36 replaces F35 as the final freeze, thesis D64; the guest is restored to F23 again): `launcher_linux.go`, `host.go` and "
        f"`profile_tooling_linux.go` are unchanged in 13ed1193..{fc[:8]} (git diff --quiet); `cmd/tbound-profile/main_linux.go` changed only in two usage lines "
        "(a1bd208e, the quota profiles `screening` and `rehearsal`), and `runRuntimeBundleDigest` is byte-identical, so the change is off the runtime-bundle-digest "
        "path, as the F18 line records for its deletions; the development freezes F3604 and F3605 (0c359126, which contains a1bd208e) ran 05 with the same pair.\n")
open(p, "w", encoding="utf-8", newline="\n").write(t.replace(anchor, anchor + line))
PY
  put 100644 infra/freeze/freezes/F36.env $X/F36.env
  put 100644 infra/freeze/freezes/F36-research-ledger.json $B/F36-research-ledger.json
  put "$(G ls-tree $D infra/freeze/guest/05-runtime-swap.sh | cut -d' ' -f1)" infra/freeze/guest/05-runtime-swap.sh $X/05.sh
  put 100644 infra/freeze/README.md $X/README.md
  MSG="kit: F36 values file, the F36 study ledger configuration and the F23 measurer pair for F36"; BR=kit/f36-values ;;
*) die "tags or kit" ;;
esac
T=$(G write-tree); unset GIT_INDEX_FILE
G diff --no-renames --stat $D $T
N=$(echo "$MSG" | G commit-tree $T -p $D); echo "commit $N on dev $D"; echo "$N" > $B/$WHAT-commit.txt
cp -r $X $B/logs/mk-$WHAT-$(date -u +%Y%m%dT%H%M%SZ); rm -rf "$X"
echo "review, then: git -C /f/trust-boundary push origin $N:refs/heads/$BR and open the PR into codex/tbound-prototype"
