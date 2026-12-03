#!/bin/bash
# mk-kit-worktree.sh: after the tags record and the kit PR merged into dev, create the Windows kit worktree .local/worktrees/f36-kit at dev's
# head with LF line endings, verify it, and write KIT_COMMIT. Refuses an existing worktree or KIT_COMMIT file.
set -euo pipefail
B=/f/trust-boundary/.local/f36-freeze; W=/f/trust-boundary/.local/worktrees/f36-kit; G() { git -C /f/trust-boundary "$@"; }
die() { echo "FATAL: $*" >&2; exit 1; }
[ ! -e $W ] && [ ! -e $B/KIT_COMMIT ] || die "$W or KIT_COMMIT exists"
FC=$(cat $B/FREEZE_COMMIT); G fetch -q origin
KC=$(G rev-parse origin/codex/tbound-prototype)
for p in evidence/F36/tags/README.md infra/freeze/freezes/F36.env infra/freeze/freezes/F36-research-ledger.json; do [ -n "$(G ls-tree $KC $p)" ] || die "$p is not on dev $KC"; done
kd=$(G diff --name-only $FC $KC -- infra/freeze infra/guest/v-stub)
extra=$(printf '%s\n' "$kd" | grep -vxE 'infra/freeze/(README\.md|freezes/F36\.env|freezes/F36-research-ledger\.json|guest/05-runtime-swap\.sh)' | grep . || true)
[ -z "$extra" ] || die "dev differs from FREEZE_COMMIT in kit files beyond the allowlist: $extra"
G -c core.autocrlf=false worktree add --detach "$(cygpath -m $W)" $KC
[ "$(git -C "$(cygpath -m $W)" rev-parse HEAD)" = $KC ] && [ -z "$(git -C "$(cygpath -m $W)" status --porcelain)" ] || die "worktree not clean at $KC"
[ -z "$(git -C "$(cygpath -m $W)" ls-files --eol -- infra/freeze infra/guest/v-stub | grep -E 'w/(crlf|mixed)' || true)" ] || die "CRLF in the kit worktree"
echo $KC > $B/KIT_COMMIT
echo "KIT_COMMIT $KC; worktree $W (LF); kit diff to FREEZE_COMMIT: $(printf '%s ' $kd)"
