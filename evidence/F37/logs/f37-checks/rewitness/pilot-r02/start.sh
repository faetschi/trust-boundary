#!/bin/bash
# Starts F37 re-witness round pilot-r02 detached: recover.sh (kit) starts runner chunk-01 and supervises it; its Windows PID in recover.pid.
M=/f/trust-boundary/.local/round-pilot-r02-f37; . /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh; export MSYS_NO_PATHCONV=1 GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local
cd $M || exit 2
[ ! -e runs/chunk-01.txt ] || { echo "chunk-01 exists" >> recover.log; exit 2; }
date -u +%FT%TZ > runs/full.start
cat /proc/$$/winpid > recover.pid
exec bash /f/trust-boundary/.local/worktrees/f37-kit/infra/freeze/tools/recover.sh $M > $M/recover.out 2> $M/recover.err
