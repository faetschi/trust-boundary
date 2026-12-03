#!/bin/bash
# Read-only: the service journal of the round in journalctl's default format (round_checks.py reads diag/final/service-journal.txt), as the rehearsal-dev-01 diag held.
set -u
M=/f/trust-boundary/.local/round-@R@-f37; F=$M/diag/final; K=/f/trust-boundary/.local/worktrees/f37-kit
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh; export GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local MSYS_NO_PATHCONV=1
G(){ sh $K/infra/freeze/tools/gssh.sh "$@" </dev/null; }
since=$(cat $M/runs/full.start)
G "journalctl -u tbound-pi.service --since '$since' --until '$(cat $F/collected-at.txt)' --no-pager" > $F/service-journal.txt 2>&1
