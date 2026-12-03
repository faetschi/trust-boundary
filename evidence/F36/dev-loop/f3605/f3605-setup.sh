#!/bin/bash
# F3605 (dev iteration 7) setup in tbound-dev: Linux checkouts at the freeze commit and the kit commit (fetched from GitHub), F3604 env.sh backup. No deletes.
# usage: f3605-setup.sh <FREEZE_COMMIT> <KIT_COMMIT>
set -euo pipefail
T=/home/tbound/tbound-work; U=https://github.com/faetschi/trust-boundary.git
F=${1:?}; K=${2:?}
[[ $F =~ ^[0-9a-f]{40}$ && $K =~ ^[0-9a-f]{40}$ ]] || { echo "FATAL: bad commit args"; exit 1; }
for d in $T/f3605-src $T/f3605-kit $T/env.f3604.sh $T/F3605.env.in; do [ ! -e "$d" ] || { echo "FATAL: $d exists"; exit 1; }; done
grep -q '^F=0c359126c37d7e9f539c9cd1b9a36532e49ac9d9$' $T/env.sh || { echo "FATAL: env.sh is not the F3604 env"; exit 1; }
# moved, not copied: F3605 has F3604's FREEZE_COMMIT, and 10-freeze.sh:12-14 refuses an env.sh that already froze that commit
mv -n $T/env.sh $T/env.f3604.sh; [ ! -e $T/env.sh ] && [ -e $T/env.f3604.sh ] || { echo "FATAL: env.sh not moved to env.f3604.sh"; exit 1; }
for d in f3605-src f3605-kit; do git -c core.autocrlf=false init -q $T/$d; git -C $T/$d config core.autocrlf false; git -C $T/$d config core.eol lf; done
git -C $T/f3605-src -c core.autocrlf=false fetch -q $U dev/f36-loop5
git -C $T/f3605-src -c core.autocrlf=false checkout -q --detach $F
git -C $T/f3605-kit -c core.autocrlf=false fetch -q $U dev/f36-loop5
git -C $T/f3605-kit -c core.autocrlf=false checkout -q --detach $K
for d in f3605-src f3605-kit; do mkdir -p $T/$d/.local; cp -p $T/f35-src/.local/freeze-host.env $T/$d/.local/; grep -q '^OLDH=/home/tbound/tbh$' $T/$d/.local/freeze-host.env; done
cp -p $T/f3605-kit/infra/freeze/freezes/F3605.env $T/F3605.env.in
cp -p $T/F3605.env.in $T/f3605-src/infra/freeze/freezes/F3605.env
git -C $T/f3605-src log --oneline -1; git -C $T/f3605-kit log --oneline -1
echo "src tree $(git -C $T/f3605-src rev-parse HEAD^{tree})"
git -C $T/f3605-src status --short
git -C $T/f3605-src diff --quiet HEAD && echo "src clean vs HEAD (F3605.env untracked)"
echo "CR files in src: $(grep -rlI $'\r' $T/f3605-src/infra $T/f3605-src/supervisor 2>/dev/null | wc -l)"
git -C $T/f3605-kit diff --stat $F -- infra/freeze
