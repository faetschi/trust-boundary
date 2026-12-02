#!/bin/bash
# run34-noeffect.sh <checkpoint name>: 34-v-stub-probe.sh RESEARCH_E2E=noeffect from the stub kit a631688e = c031c60b + F3605.env + the ALLOW checker fix (next-steps:
# only the stub and its script come from that kit; the guest runs the F3605 dev freeze). Needs PRE34_OK and the checkpoint marker. TBA_PW is read from the handed-over
# file inside this process only; session sudo is closed on exit. Output: run34.out (the caller redirects), done marker run34.done.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
D=/f/trust-boundary/.local/f36-devloop/stubcheck
K=/f/trust-boundary/.local/worktrees/f36-noeffect-kit5
CK=${1:?checkpoint name}
[[ $CK =~ ^f3605-noeffect-pre34-[0-9]{8}T[0-9]{6}Z$ ]] || { echo "FATAL: bad checkpoint name"; exit 1; }
[ -e $D/ckpt-made-$CK ] || { echo "FATAL: no checkpoint marker $D/ckpt-made-$CK"; exit 1; }
grep -q '^PRE34_OK ' $D/pre34.out || { echo "FATAL: no PRE34_OK in $D/pre34.out"; exit 1; }
[ "$(git -C "$(cygpath -m $K)" rev-parse HEAD)" = a631688ecdc1eb113862466d3da87a75abd3adef ] || { echo "FATAL: $K is not a631688e"; exit 1; }
[ -z "$(git -C "$(cygpath -m $K)" status --porcelain)" ] || { echo "FATAL: $K is dirty"; exit 1; }
TBA_PW=$(cat /f/trust-boundary/.local/pilot-walk/secret/tba_pw); export TBA_PW
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf (2026-12-01)
export TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F3605 GUEST_IP RESEARCH_E2E=noeffect E2E_CHECKPOINT=$CK
export TBOUND_WGA=/home/tbound/neka631688e/infra/freeze/guest
export TBOUND_TRIAL_KEY=F:/trust-boundary/.local/secrets/abi8-forced/tr.key TBOUND_CLIENT_KEY=F:/trust-boundary/.local/secrets/abi8-forced/cl.key TBOUND_EVIDENCE_KEY=F:/trust-boundary/.local/secrets/abi8-forced/ev.key
close_on_exit() { if (cd $K/infra/freeze/guest && bash 00-session-sudo.sh close) > /dev/null 2>&1 < /dev/null; then echo "session sudo closed (close proved it)"; else echo "SUDO NOT PROVEN CLOSED: run 00-session-sudo.sh close" >&2; fi; unset TBA_PW; }
trap close_on_exit EXIT
echo "34 noeffect start $(date -u +%FT%TZ) checkpoint $CK"
bash $K/infra/freeze/guest/34-v-stub-probe.sh; rc=$?
echo "34 noeffect end $(date -u +%FT%TZ) rc=$rc"
exit $rc
