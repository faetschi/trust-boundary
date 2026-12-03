#!/bin/bash
# F3605 chain part A tail: 33 (T5 corpus mode) again with the abandon confirm token from its first attempt (the F34 and F35 precedent).
# TBA_PW from the handed-over file, in this process only.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
W=/f/trust-boundary/.local/worktrees/f36-loop5
[ "$(git -C "$(cygpath -m $W)" rev-parse HEAD)" = 86d06fea932b01ee973c97fe091cb6937ae71713 ] || { echo "FATAL kit"; exit 2; }
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf (2026-12-01)
[ "$(MSYS_NO_PATHCONV=1 GUEST_IP=$GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local sh $W/infra/freeze/tools/gssh.sh 'cat ~/.tbound-devloop-base 2>/dev/null' < /dev/null | tr -d '[:cntrl:]')" = dev-base-2026-11-27 ] || { echo "FATAL: the guest is not a dev-base state (no ~/.tbound-devloop-base)"; exit 2; }
export MSYS_NO_PATHCONV=1 TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F3605 GUEST_IP CORPUS_PILOT=1 V_STUB_PROBE=0
export TBOUND_WGA=/home/tbound/tbound-work/f3605-kit/infra/freeze/guest
export TBOUND_TRIAL_KEY=F:/trust-boundary/.local/secrets/abi8-forced/tr.key TBOUND_CLIENT_KEY=F:/trust-boundary/.local/secrets/abi8-forced/cl.key TBOUND_EVIDENCE_KEY=F:/trust-boundary/.local/secrets/abi8-forced/ev.key
export ABANDON_CONFIRM=${1:?abandon token from attempt 1}
TBA_PW=$(cat /f/trust-boundary/.local/pilot-walk/secret/tba_pw); export TBA_PW
close_on_exit() { if (cd $W/infra/freeze/guest && bash 00-session-sudo.sh close) > /dev/null 2>&1 < /dev/null; then echo "session sudo closed (close proved it)"; else echo "SUDO NOT PROVEN CLOSED: run 00-session-sudo.sh close" >&2; fi; unset TBA_PW; }
trap close_on_exit EXIT
L=//wsl.localhost/tbound-dev/home/tbound/tbound-work/receipts/F3605/logs
cd $W/infra/freeze/guest || exit 2
[ -e $L/guest-33-corpus-pilot.sh.attempt1.txt ] || mv -n $L/guest-33-corpus-pilot.sh.txt $L/guest-33-corpus-pilot.sh.attempt1.txt
echo "##### 33-corpus-pilot.sh (ABANDON_CONFIRM) $(date -u +%FT%TZ)"
bash 33-corpus-pilot.sh > $L/guest-33-corpus-pilot.sh.txt 2>&1; rc=$?
tail -10 $L/guest-33-corpus-pilot.sh.txt
echo "run33 end $(date -u +%FT%TZ) rc=$rc"
exit $rc
