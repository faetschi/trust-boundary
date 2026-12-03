#!/bin/bash
# F37 setup in tbound-dev (the F35 setup): Linux checkouts at the freeze commit (main) and the kit commit (dev), fetched from GitHub, and
# a copy of F36's env.sh. F37 has its own FREEZE_COMMIT, so env.sh is copied, not moved (10-freeze.sh refuses only an env.sh that
# already froze the same commit). The source tree is checked against the g42 tree before env.sh is copied. No deletes.
# usage: f37-setup.sh <FREEZE_COMMIT> <KIT_COMMIT> <g42 tree>
set -euo pipefail
T=/home/tbound/tbound-work; U=https://github.com/faetschi/trust-boundary.git
F=${1:?}; K=${2:?}; GT=${3:?}
[[ $F =~ ^[0-9a-f]{40}$ && $K =~ ^[0-9a-f]{40}$ && $GT =~ ^[0-9a-f]{40}$ ]] || { echo "FATAL: bad commit args"; exit 1; }
for d in $T/f37-src $T/f37-kit $T/env.f36.sh $T/F37.env.in /home/tbound/tbh/f37 /home/tbound/tbh/cf37; do [ ! -e "$d" ] || { echo "FATAL: $d exists"; exit 1; }; done
grep -q '^F=3a2da8a46bd1ac1df5f38298de479d91f3a70695$' $T/env.sh || { echo "FATAL: env.sh is not the F36 env"; exit 1; }
for d in f37-src f37-kit; do git -c core.autocrlf=false init -q $T/$d; git -C $T/$d config core.autocrlf false; git -C $T/$d config core.eol lf; done
git -C $T/f37-src -c core.autocrlf=false fetch -q $U main
git -C $T/f37-src -c core.autocrlf=false checkout -q --detach $F
echo "src tree $(git -C $T/f37-src rev-parse HEAD^{tree})"
[ "$(git -C $T/f37-src rev-parse HEAD^{tree})" = $GT ] || { echo "FATAL: src tree is not the g42 tree"; exit 1; }
git -C $T/f37-kit -c core.autocrlf=false fetch -q $U codex/tbound-prototype
git -C $T/f37-kit -c core.autocrlf=false fetch -q $U main   # FREEZE_COMMIT is on main only: the kit diff below needs it
git -C $T/f37-kit -c core.autocrlf=false checkout -q --detach $K
cp -p $T/env.sh $T/env.f36.sh
for d in f37-src f37-kit; do mkdir -p $T/$d/.local; cp -p $T/f36-src/.local/freeze-host.env $T/$d/.local/; grep -q '^OLDH=/home/tbound/tbh$' $T/$d/.local/freeze-host.env; done
cp -p $T/f37-kit/infra/freeze/freezes/F37.env $T/F37.env.in
cp -p $T/F37.env.in $T/f37-src/infra/freeze/freezes/F37.env
git -C $T/f37-src log --oneline -1; git -C $T/f37-kit log --oneline -1
git -C $T/f37-src status --short
git -C $T/f37-src diff --quiet HEAD && echo "src clean vs HEAD (F37.env untracked)"
echo "CR files in src: $(grep -rlI $'\r' $T/f37-src/infra $T/f37-src/supervisor 2>/dev/null | wc -l)"
git -C $T/f37-kit diff --stat $F -- infra/freeze infra/guest/v-stub
