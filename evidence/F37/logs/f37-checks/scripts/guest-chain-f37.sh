#!/bin/bash
# F37 guest chain part A: 27 to 32 with the 40 evidence steps, then 33 (corpus mode). The 34 runs come after the pre-34 checkpoints
# (run34-f37.sh). TBA_PW is read from the handed-over file inside this process only; session sudo is proven closed on exit.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
B=/f/trust-boundary/.local/f37; W=/f/trust-boundary/.local/worktrees/f37-kit; KC=$(cat $B/KIT_COMMIT)
[[ $KC =~ ^[0-9a-f]{40}$ ]] && [ "$(git -C "$(cygpath -m $W)" rev-parse HEAD)" = $KC ] && [ -z "$(git -C "$(cygpath -m $W)" status --porcelain)" ] || { echo "FATAL: $W is not a clean F37 kit commit $KC"; exit 1; }
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf
[ "$(MSYS_NO_PATHCONV=1 GUEST_IP=$GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local sh $W/infra/freeze/tools/gssh.sh 'test -e ~/.tbound-devloop-base && echo DEV || echo STUDY' < /dev/null | tr -d '[:cntrl:]')" = STUDY ] || { echo "FATAL: the guest is a development base state, not the pre-F31 restore"; exit 2; }
export TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F37 GUEST_IP CORPUS_PILOT=1 V_STUB_PROBE=0
export TBOUND_WGA=/home/tbound/tbound-work/f37-kit/infra/freeze/guest
export TBOUND_TRIAL_KEY=F:/trust-boundary/.local/secrets/abi8-forced/tr.key TBOUND_CLIENT_KEY=F:/trust-boundary/.local/secrets/abi8-forced/cl.key TBOUND_EVIDENCE_KEY=F:/trust-boundary/.local/secrets/abi8-forced/ev.key
TBA_PW=$(cat "${TBA_PW_FILE:-/f/trust-boundary/.local/pilot-walk/secret/tba_pw}"); export TBA_PW   # the password file path comes from TBA_PW_FILE; never printed
close_on_exit() { if (cd $W/infra/freeze/guest && bash 00-session-sudo.sh close) > /dev/null 2>&1 < /dev/null; then echo "session sudo closed (close proved it)"; else echo "SUDO NOT PROVEN CLOSED: run 00-session-sudo.sh close" >&2; fi; unset TBA_PW; }
trap close_on_exit EXIT
echo "chain A start $(date -u +%FT%TZ) GUEST_IP=$GUEST_IP kit $KC"
bash $W/infra/freeze/tools/guest-chain.sh; rc=$?
echo "chain A end $(date -u +%FT%TZ) rc=$rc"
exit $rc
