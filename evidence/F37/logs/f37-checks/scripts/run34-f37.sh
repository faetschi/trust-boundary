#!/bin/bash
# run34-f37.sh <noeffect|e2e> <checkpoint name>: 34-v-stub-probe.sh from the F37 kit after that checkpoint (ckpt-f37.ps1 Make).
#   noeffect: RESEARCH_E2E=noeffect (#325, D64 amendment); passes with rc 0 and $HF/vs/NOEFFECT_OK. Log guest-34-v-stub-probe.sh.noeffect.txt.
#   e2e:      RESEARCH_E2E=1 (B, P and V on the v-stub route, D63 item 4), then 40-guest-evidence.sh v-stub, as F35's part B; passes with
#             rc 0 and $HF/vs/CHECKS_OK. Logs guest-34-v-stub-probe.sh.txt and guest-40-guest-evidence.sh-v-stub.txt.
# The guest goes back to the checkpoint afterwards in every case (the caller). TBA_PW from the handed-over file, in this process only.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
MODE=${1:?mode}; CK=${2:?checkpoint name}
[[ $MODE =~ ^(noeffect|e2e)$ ]] && [[ $CK =~ ^f37-$MODE-pre34-[0-9]{8}T[0-9]{6}Z$ ]] || { echo "FATAL: bad mode or checkpoint name"; exit 1; }
B=/f/trust-boundary/.local/f37; W=/f/trust-boundary/.local/worktrees/f37-kit; KC=$(cat $B/KIT_COMMIT)
[ -e $B/ckpt-made-$CK ] || { echo "FATAL: no checkpoint marker $B/ckpt-made-$CK"; exit 1; }
grep -q '^PRE34_OK ' $B/pre34-$MODE.out || { echo "FATAL: no PRE34_OK in $B/pre34-$MODE.out"; exit 1; }
[[ $KC =~ ^[0-9a-f]{40}$ ]] && [ "$(git -C "$(cygpath -m $W)" rev-parse HEAD)" = $KC ] && [ -z "$(git -C "$(cygpath -m $W)" status --porcelain)" ] || { echo "FATAL: $W is not a clean $KC"; exit 1; }
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf
E=1; [ $MODE = noeffect ] && E=noeffect
export TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F37 GUEST_IP RESEARCH_E2E=$E E2E_CHECKPOINT=$CK
export TBOUND_WGA=/home/tbound/tbound-work/f37-kit/infra/freeze/guest
export TBOUND_TRIAL_KEY=F:/trust-boundary/.local/secrets/abi8-forced/tr.key TBOUND_CLIENT_KEY=F:/trust-boundary/.local/secrets/abi8-forced/cl.key TBOUND_EVIDENCE_KEY=F:/trust-boundary/.local/secrets/abi8-forced/ev.key
TBA_PW=$(cat "${TBA_PW_FILE:-/f/trust-boundary/.local/pilot-walk/secret/tba_pw}"); export TBA_PW   # the password file path comes from TBA_PW_FILE; never printed
close_on_exit() { if (cd $W/infra/freeze/guest && bash 00-session-sudo.sh close) > /dev/null 2>&1 < /dev/null; then echo "session sudo closed (close proved it)"; else echo "SUDO NOT PROVEN CLOSED: run 00-session-sudo.sh close" >&2; fi; unset TBA_PW; }
trap close_on_exit EXIT
. $W/infra/freeze/freeze-guard.sh || exit 2
. $W/infra/freeze/paths.sh
cd "$KIT_DIR/guest" || exit 2
L=$TBOUND_WORK_VIEW/receipts/$FREEZE/logs
LOG=$L/guest-34-v-stub-probe.sh.txt; [ $MODE = noeffect ] && LOG=$L/guest-34-v-stub-probe.sh.noeffect.txt
[ ! -e "$LOG" ] || { echo "FATAL: $LOG exists"; exit 1; }
echo "34 $MODE start $(date -u +%FT%TZ) checkpoint $CK kit $KC"
bash 34-v-stub-probe.sh > "$LOG" 2>&1; rc=$?
tail -6 "$LOG"
if [ $rc = 0 ] && [ $MODE = e2e ]; then
  echo "##### 40-guest-evidence.sh v-stub $(date +%T)"
  bash 40-guest-evidence.sh v-stub > "$L/guest-40-guest-evidence.sh-v-stub.txt" 2>&1; rc=$?
  tail -6 "$L/guest-40-guest-evidence.sh-v-stub.txt"
fi
echo "34 $MODE end $(date -u +%FT%TZ) rc=$rc"
exit $rc
