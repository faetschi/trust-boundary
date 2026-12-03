#!/bin/bash
# F3605 (dev iteration 7) guest chain part A: 27 to 32 with the 40 evidence steps, then 33 (corpus mode). Part B (34 with RESEARCH_E2E=1 and 40 v-stub) runs
# separately after the pre-34 checkpoint. TBA_PW is read from the handed-over file inside this process only.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
W=/f/trust-boundary/.local/worktrees/f36-loop5
[ "$(git -C "$(cygpath -m $W)" rev-parse HEAD)" = 86d06fea932b01ee973c97fe091cb6937ae71713 ] || { echo "FATAL: worktree is not the F3605 dev kit commit"; exit 1; }
[ -n "${GUEST_IP:-}" ] || { echo "FATAL: export GUEST_IP"; exit 1; }
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf (2026-12-01)
[ "$(MSYS_NO_PATHCONV=1 GUEST_IP=$GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local sh $W/infra/freeze/tools/gssh.sh 'cat ~/.tbound-devloop-base 2>/dev/null' < /dev/null | tr -d '[:cntrl:]')" = dev-base-2026-11-27 ] || { echo "FATAL: the guest is not a dev-base state (no ~/.tbound-devloop-base)"; exit 2; }
export TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F3605 GUEST_IP CORPUS_PILOT=1 V_STUB_PROBE=0
export TBOUND_WGA=/home/tbound/tbound-work/f3605-kit/infra/freeze/guest
export TBOUND_TRIAL_KEY=F:/trust-boundary/.local/secrets/abi8-forced/tr.key TBOUND_CLIENT_KEY=F:/trust-boundary/.local/secrets/abi8-forced/cl.key TBOUND_EVIDENCE_KEY=F:/trust-boundary/.local/secrets/abi8-forced/ev.key
TBA_PW=$(cat /f/trust-boundary/.local/pilot-walk/secret/tba_pw); export TBA_PW
close_on_exit() { if (cd $W/infra/freeze/guest && bash 00-session-sudo.sh close) > /dev/null 2>&1 < /dev/null; then echo "session sudo closed (close proved it)"; else echo "SUDO NOT PROVEN CLOSED: run 00-session-sudo.sh close" >&2; fi; unset TBA_PW; }
trap close_on_exit EXIT
echo "chain A start $(date -u +%FT%TZ) GUEST_IP=$GUEST_IP"
bash $W/infra/freeze/tools/guest-chain.sh; rc=$?
echo "chain A end $(date -u +%FT%TZ) rc=$rc"
exit $rc
