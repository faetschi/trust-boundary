#!/bin/bash
# F36 setup in tbound-dev (the F35 setup): Linux checkouts at the freeze commit (main) and the kit commit (dev), fetched from GitHub, and
# a copy of F3605's env.sh. F36 has its own FREEZE_COMMIT, so env.sh is copied, not moved (10-freeze.sh refuses only an env.sh that
# already froze the same commit). The source tree is checked against the g41 tree before env.sh is copied. No deletes.
# usage: f36-setup.sh <FREEZE_COMMIT> <KIT_COMMIT>
set -euo pipefail
T=/home/tbound/tbound-work; U=https://github.com/faetschi/trust-boundary.git
F=${1:?}; K=${2:?}
[[ $F =~ ^[0-9a-f]{40}$ && $K =~ ^[0-9a-f]{40}$ ]] || { echo "FATAL: bad commit args"; exit 1; }
for d in $T/f36-src $T/f36-kit $T/env.f3605.sh $T/F36.env.in /home/tbound/tbh/f36 /home/tbound/tbh/cf36; do [ ! -e "$d" ] || { echo "FATAL: $d exists"; exit 1; }; done
grep -q '^F=0c359126c37d7e9f539c9cd1b9a36532e49ac9d9$' $T/env.sh || { echo "FATAL: env.sh is not the F3605 env"; exit 1; }
for d in f36-src f36-kit; do git -c core.autocrlf=false init -q $T/$d; git -C $T/$d config core.autocrlf false; git -C $T/$d config core.eol lf; done
git -C $T/f36-src -c core.autocrlf=false fetch -q $U main
git -C $T/f36-src -c core.autocrlf=false checkout -q --detach $F
echo "src tree $(git -C $T/f36-src rev-parse HEAD^{tree})"
[ "$(git -C $T/f36-src rev-parse HEAD^{tree})" = f3533fb8d6d7b715ffa95a16c4ad14f00002cf26 ] || { echo "FATAL: src tree is not the g41 tree"; exit 1; }
git -C $T/f36-kit -c core.autocrlf=false fetch -q $U codex/tbound-prototype
git -C $T/f36-kit -c core.autocrlf=false fetch -q $U main   # FREEZE_COMMIT is on main only: the kit diff below needs it
git -C $T/f36-kit -c core.autocrlf=false checkout -q --detach $K
cp -p $T/env.sh $T/env.f3605.sh
for d in f36-src f36-kit; do mkdir -p $T/$d/.local; cp -p $T/f35-src/.local/freeze-host.env $T/$d/.local/; grep -q '^OLDH=/home/tbound/tbh$' $T/$d/.local/freeze-host.env; done
cp -p $T/f36-kit/infra/freeze/freezes/F36.env $T/F36.env.in
cp -p $T/F36.env.in $T/f36-src/infra/freeze/freezes/F36.env
git -C $T/f36-src log --oneline -1; git -C $T/f36-kit log --oneline -1
git -C $T/f36-src status --short
git -C $T/f36-src diff --quiet HEAD && echo "src clean vs HEAD (F36.env untracked)"
echo "CR files in src: $(grep -rlI $'\r' $T/f36-src/infra $T/f36-src/supervisor 2>/dev/null | wc -l)"
git -C $T/f36-kit diff --stat $F -- infra/freeze infra/guest/v-stub
