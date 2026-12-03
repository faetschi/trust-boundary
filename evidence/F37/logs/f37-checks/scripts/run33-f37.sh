#!/bin/bash
# F37 chain part A tail: 33 (T5 corpus mode) again with the abandon confirm token from its first attempt (the F34 and F35 precedent).
# TBA_PW from the handed-over file, in this process only; session sudo is proven closed on exit.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
B=/f/trust-boundary/.local/f37; W=/f/trust-boundary/.local/worktrees/f37-kit; KC=$(cat $B/KIT_COMMIT)
[[ $KC =~ ^[0-9a-f]{40}$ ]] && [ "$(git -C "$(cygpath -m $W)" rev-parse HEAD)" = $KC ] && [ -z "$(git -C "$(cygpath -m $W)" status --porcelain)" ] || { echo "FATAL kit"; exit 2; }
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf
export MSYS_NO_PATHCONV=1 TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F37 GUEST_IP CORPUS_PILOT=1 V_STUB_PROBE=0
export TBOUND_WGA=/home/tbound/tbound-work/f37-kit/infra/freeze/guest
export TBOUND_TRIAL_KEY=F:/trust-boundary/.local/secrets/abi8-forced/tr.key TBOUND_CLIENT_KEY=F:/trust-boundary/.local/secrets/abi8-forced/cl.key TBOUND_EVIDENCE_KEY=F:/trust-boundary/.local/secrets/abi8-forced/ev.key
export ABANDON_CONFIRM=${1:?abandon token from attempt 1}
TBA_PW=$(cat "${TBA_PW_FILE:-/f/trust-boundary/.local/pilot-walk/secret/tba_pw}"); export TBA_PW   # the password file path comes from TBA_PW_FILE; never printed
close_on_exit() { if (cd $W/infra/freeze/guest && bash 00-session-sudo.sh close) > /dev/null 2>&1 < /dev/null; then echo "session sudo closed (close proved it)"; else echo "SUDO NOT PROVEN CLOSED: run 00-session-sudo.sh close" >&2; fi; unset TBA_PW; }
trap close_on_exit EXIT
L=//wsl.localhost/tbound-dev/home/tbound/tbound-work/receipts/F37/logs
cd $W/infra/freeze/guest || exit 2
[ -e $L/guest-33-corpus-pilot.sh.attempt1.txt ] || mv -n $L/guest-33-corpus-pilot.sh.txt $L/guest-33-corpus-pilot.sh.attempt1.txt
echo "##### 33-corpus-pilot.sh (ABANDON_CONFIRM) $(date -u +%FT%TZ)"
bash 33-corpus-pilot.sh > $L/guest-33-corpus-pilot.sh.txt 2>&1; rc=$?
tail -10 $L/guest-33-corpus-pilot.sh.txt
echo "run33 end $(date -u +%FT%TZ) rc=$rc"
exit $rc
