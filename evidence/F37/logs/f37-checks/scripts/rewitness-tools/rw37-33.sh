#!/bin/bash
# r-33.sh <round dir> <carrier R> <manifest sha256 hex> <carrier commit> <pass n>: 33-corpus-pilot.sh in carrier mode, as the
# walk tools/r-33.sh for the F37 re-witness: F37 kit worktree, F37 receipts, the handed-over password file (ROUND.md section 3).
# TBA_PW comes from $PWFILE, only inside this process; never printed.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
M=${1:?}; CAR=${2:?}; MD=${3:?}; CC=${4:?}; N=${5:?}
W=/f/trust-boundary/.local/worktrees/f37-kit
L=//wsl.localhost/tbound-dev/home/tbound/tbound-work/receipts/F37/logs/33-corpus-pilot.log
[ ! -e $M/logs/33-pass$N.log ] || { echo "pass $N exists"; exit 2; }
mkdir -p $M/logs; a=$(wc -l < $L)
[ "$(git -C "$(cygpath -w $W)" rev-parse HEAD)" = 65612477eca9ce91b9942e2f8e43a401e9e2aa53 ] || { echo "kit not 65612477"; exit 2; }
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh; export MSYS_NO_PATHCONV=1 TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F37 GUEST_IP TBOUND_WGA=/home/tbound/tbound-work/f37-kit/infra/freeze/guest
export TBOUND_TRIAL_KEY=F:/trust-boundary/.local/secrets/abi8-forced/tr.key TBOUND_CLIENT_KEY=F:/trust-boundary/.local/secrets/abi8-forced/cl.key TBOUND_EVIDENCE_KEY=F:/trust-boundary/.local/secrets/abi8-forced/ev.key
export CARRIER_DIR=/home/tbound/tbound-work/f33-rw-carriers/corpus/sampling/carriers/$CAR CARRIER_COMMIT=$CC CARRIER_MANIFEST_DIGEST=sha256:$MD
TBA_PW=$(cat "${TBA_PW_FILE:-/f/trust-boundary/.local/pilot-walk/secret/tba_pw}"); export TBA_PW   # the password file path comes from TBA_PW_FILE; never printed
cd $W/infra/freeze/guest || exit 2
bash 33-corpus-pilot.sh > $M/logs/33-pass$N.console.txt 2>&1 < /dev/null; rc=$?
unset TBA_PW
tail -n +$((a+1)) $L > $M/logs/33-pass$N.log
echo "pass $N rc=$rc lines=$(wc -l < $M/logs/33-pass$N.log)"; tail -5 $M/logs/33-pass$N.console.txt
