#!/bin/bash
# f37-qual.sh: the F37 local freeze and guest qualification up to EVQ (F35-RESULT.md's list; the F3605 stub-driver pattern). Launch DETACHED
# (f37-qual.cmd through Start-Process), never as a session background job. One run at a time (the lock directory qual.lock; a driver that
# died hard leaves it: check that no driver or guest script runs, then move it aside). Stops at the first failure. A pre-34 checkpoint is
# ALWAYS restored (a v-stub request is never abandoned): on a failure, on EXIT/HUP/TERM, and at the next start if a driver died after Make.
# The static-P re-witness of the 11 pilot cases is a separate step.
#   P (new in F37) before anything else, once: ckpt-f37.ps1 Make post-F36-pilot-study-ledger-2026-12-03, a Hyper-V checkpoint of the CURRENT
#     post-F36-pilot guest state (F36 study ledger, pilot records), refused if that name exists; never restored or deleted. Runs on START=0,
#     or START=1 ATTEMPT=1 when its marker is missing; the restore in step 1 needs it to exist.
#   0 the PC must be idle (the freeze includes the EVQ capture): no tbound-run, no go test, WSL load and host CPU low; up to 60 min
#   A f37-setup.sh FC KC GT (Linux checkouts fetched from GitHub; src tree == the g42 tree, checked before env.sh is copied)
#   B the local freeze (run-f37-freeze.sh in WSL: 10 20 25 30 session-env 35 40)
#   1 f37-restore.ps1 -Attempt $ATTEMPT (elevated): restore pre-F31-2026-11-20, isolation re-applied before Start-VM, ISOLATION_OK;
#     then hold-check-f37.sh postrestore$ATTEMPT: HOLD_OK
#   2 chain A 27-33 (guest-chain-f37.sh): expect the 33 abandon stop with its token; anything else stops. rp variance at 31 is the
#     ISOLATION.md retry: chain-1 evidence, ckpt-f37.ps1 Make post-F37-chain1-<day>, aside-chain1-f37.sh, then START=1 ATTEMPT=2
#   3 33 again with ABANDON_CONFIRM=<token> (run33-f37.sh): rc 0
#   4 34 noeffect: pre34 checks, checkpoint, run34-f37.sh noeffect (NOEFFECT_OK), restore; then $HF/vs moves to $HF/vs.noeffect-<UTC>
#   5 34 e2e: pre34 checks, checkpoint, run34-f37.sh e2e (34 RESEARCH_E2E=1 and 40 v-stub, CHECKS_OK), restore
#   6 hold-check-f37.sh end (the H1 hold after the last restore), then evq37.sh: passed 22, not_passed 0, unmapped 0, covered 4,
#     pending_guest 0, missing 0, complete true
# START=<step> (1, 2, 4, 5 or 6) resumes after a stop that was understood; every step re-checks what it needs, and QUAL_OK needs the
# evidence of every step, whatever START was. ATTEMPT=2 only with START=1, for the rp-variance retry.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
B=/f/trust-boundary/.local/f37; HF=/home/tbound/tbh/f37; WD='F:\trust-boundary\.local\f37'
K=/f/trust-boundary/.local/worktrees/f37-kit; GT=0bda5df11db32e4511e2f3bcce7aa6995f4096c8   # tree of the g42-gated FREEZE_COMMIT
START=${START:-0}; [[ $START =~ ^(0|1|2|4|5|6)$ ]] || { echo "STOP: bad START (0, 1, 2, 4, 5 or 6)"; exit 1; }
ATTEMPT=${ATTEMPT:-1}; [[ $ATTEMPT =~ ^[12]$ ]] && { [ $ATTEMPT = 1 ] || [ $START = 1 ]; } || { echo "STOP: ATTEMPT=2 needs START=1"; exit 1; }
mkdir -p $B/logs $B/markers
mkdir $B/qual.lock 2>/dev/null || { echo "STOP: $B/qual.lock exists: another driver runs, or one died hard (check, then move the lock aside)"; exit 1; }
say() { echo "$(date -u +%FT%TZ) $*"; }
elev() { local f=$1; shift; local a="'-NoProfile','-ExecutionPolicy','Bypass','-File','$f'"; for x in "$@"; do a="$a,'$x'"; done
  powershell.exe -NoProfile -Command "Start-Process -FilePath powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList $a"; }
open_ck() { local m n; for m in $B/ckpt-made-f37-*-pre34-*; do [ -e "$m" ] || continue; n=${m##*/ckpt-made-}; [ -e $B/ckpt-restored-$n ] || echo "$n"; done; }
restore_open() {   # [name]: restore that pre-34 checkpoint, or the only open one; returns 1 if it stays open or more than one is open
  local ck=${1:-}; [ -n "$ck" ] || { [ "$(open_ck | grep -c .)" -le 1 ] || { say "MORE THAN ONE OPEN CHECKPOINT: $(open_ck | tr '\n' ' '); restore by hand"; return 1; }; ck=$(open_ck); }
  [ -n "$ck" ] || return 0
  say "restoring the open checkpoint $ck"; elev "$WD\\ckpt-f37.ps1" -Mode Restore -Name "$ck"
  if [ -e $B/ckpt-restored-$ck ]; then say "restored $ck"; return 0; fi
  say "RESTORE OF $ck FAILED: see ckpt-Restore-$ck.out; the guest may be off. ckpt-f37.ps1 allows one Restore per name: move that .out aside, then run ckpt-f37.ps1 -Mode Restore -Name $ck elevated by hand"; return 1; }
on_exit() { trap - EXIT HUP TERM; restore_open || say "QUAL_FAIL: a pre-34 checkpoint is still open"; rmdir $B/qual.lock 2>/dev/null; }
trap on_exit EXIT; trap 'say "signal: stopping"; exit 1' HUP TERM
fail() { say "STOP: $*"; say "QUAL_FAIL"; exit 1; }   # the EXIT trap restores an open checkpoint
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / -e "$@" < /dev/null; }
runners() { powershell -NoProfile -Command "(tasklist /FI 'IMAGENAME eq tbound-run.exe' | Select-String 'tbound-run.exe').Count" | tr -d '\r'; }
step() { [ "$START" = 0 ] || [ "$1" -ge "$START" ]; }   # A and B run only on START=0
sudo_closed() { grep -qx 'session sudo closed (close proved it)' "$1" || fail "session sudo not proven closed (see ${1##*/})"; }

[ -z "$(ps -ef | grep -E '(guest-chain|run33|run34|pre34-checks|hold-check)-f37\.sh' | grep -v grep)" ] || fail "a guest script from an earlier driver still runs"
restore_open || fail "an open pre-34 checkpoint could not be restored"
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh
FC=$(cat $B/FREEZE_COMMIT 2>/dev/null); KC=$(cat $B/KIT_COMMIT 2>/dev/null)
[[ $FC =~ ^[0-9a-f]{40}$ && $KC =~ ^[0-9a-f]{40}$ ]] || fail "FREEZE_COMMIT or KIT_COMMIT file"
git -C /f/trust-boundary fetch -q origin tag f37-freeze || fail "fetch f37-freeze"
[ "$(git -C /f/trust-boundary rev-parse 'f37-freeze^{commit}')" = $FC ] || fail "f37-freeze is not $FC"
[ "$(git -C /f/trust-boundary rev-parse "$FC^{tree}")" = $GT ] || fail "FREEZE_COMMIT's tree is not the g42 tree"
[ "$(git -C "$(cygpath -m $K)" rev-parse HEAD)" = $KC ] && [ -z "$(git -C "$(cygpath -m $K)" status --porcelain)" ] || fail "$K is not a clean $KC"
# glib.sh hashes the host kit's WGA files against the WSL LF copy: a CRLF or mixed checkout would fail at the first guest step
eol=$(git -C "$(cygpath -m $K)" ls-files --eol -- infra/freeze infra/guest/v-stub) || fail "ls-files --eol"
[ -z "$(printf '%s\n' "$eol" | grep -E 'w/(crlf|mixed)')" ] || fail "$K has CRLF or mixed files in infra/freeze or infra/guest/v-stub"
kd=$(git -C "$(cygpath -m $K)" diff --name-only $FC $KC -- infra/freeze infra/guest/v-stub) || fail "kit diff"
extra=$(printf '%s\n' "$kd" | grep -vxE 'infra/freeze/(README\.md|freezes/F37\.env|freezes/F37-research-ledger\.json|guest/05-runtime-swap\.sh)' | grep . || true)
[ -z "$extra" ] || fail "the kit differs from FREEZE_COMMIT beyond F37.env, the ledger file, the README line and 05's pair: $extra"
say "start START=$START ATTEMPT=$ATTEMPT FC=$FC KC=$KC GUEST_IP=$GUEST_IP"

PWF=${TBA_PW_FILE:-/f/trust-boundary/.local/pilot-walk/secret/tba_pw}; [ -s "$PWF" ] || fail "TBA_PW_FILE missing or empty (the guest password card); nothing done"
PP=post-F36-pilot-study-ledger-2026-12-03
if { [ "$START" = 0 ] || { [ "$START" = 1 ] && [ $ATTEMPT = 1 ]; }; } && [ ! -e $B/ckpt-made-$PP ]; then
[ ! -e $B/markers/restored-pre-F31-1 ] || fail "the P marker is missing but the guest was already restored: P would checkpoint the wrong state; nothing done"
say "P checkpoint $PP of the current guest state"; elev "$WD\\ckpt-f37.ps1" -Mode Make -Name $PP
[ -e $B/ckpt-made-$PP ] || fail "no checkpoint marker (see ckpt-Make-$PP.out); nothing was restored"
say "P OK: $PP"
fi

if [ "$START" = 0 ]; then
say "0 idle check (up to 60 min)"
idle=0
for i in $(seq 1 31); do
  la=$(WX cat /proc/loadavg | cut -d' ' -f1); gt=$(WX pgrep -fc 'go test|\.test -test' | tr -d '\r'); r=$(runners)
  cpu=$(powershell -NoProfile -Command "[int]((Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average)" | tr -d '\r')
  say "0 sample $i: wsl load $la, go tests $gt, tbound-run $r, host cpu $cpu%"
  if [ "$r" = 0 ] && [ "${gt:-1}" = 0 ] && awk "BEGIN{exit !($la < 1.0)}" && [ "${cpu:-100}" -lt 30 ]; then idle=$((idle + 1)); else idle=0; fi
  [ $idle -ge 2 ] && break
  sleep 120
done
[ $idle -ge 2 ] || fail "the PC is not idle after 60 min: no freeze under load"
say "0 OK: idle"

say "A setup"; MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -s -- $FC $KC $GT < $B/f37-setup.sh > $B/setup.out 2>&1 || fail "setup rc $? (see setup.out)"
grep -q 'src clean vs HEAD' $B/setup.out && grep -q '^CR files in src: 0$' $B/setup.out || fail "setup checks (see setup.out)"
say "A OK"

say "B freeze"; MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -s < $B/run-f37-freeze.sh > $B/run-f37-freeze.out 2>&1; rc=$?; echo "EXIT=$rc" >> $B/run-f37-freeze.out
[ $rc = 0 ] && grep -q '^freeze end ' $B/run-f37-freeze.out || fail "freeze rc $rc (see run-f37-freeze.out and /home/tbound/tbound-work/f37-freeze-driver.log)"
[ "$(WX cat $HF/FROZEN-COMMIT | tr -d '\r\n')" = $FC ] || fail "$HF/FROZEN-COMMIT is not $FC"
WX test ! -e $HF/pilot || fail "$HF/pilot exists after the freeze"
WX sync
say "B OK: $(grep -m1 '^freeze start' $B/run-f37-freeze.out) / $(grep -m1 '^freeze end' $B/run-f37-freeze.out)"
fi

if [ "$START" -le 2 ]; then   # chain A has not run on this restore: the freeze home must hold only the freeze (F3605 START=1 check)
  [ "$(WX cat $HF/FROZEN-COMMIT | tr -d '\r\n')" = $FC ] || fail "$HF/FROZEN-COMMIT is not $FC"
  for x in g1 rp dr pilot evq evq-report g1-prior vs; do WX test ! -e $HF/$x || fail "$HF/$x exists: chain records at the top of the freeze home (rp-variance retry: run aside-chain1-f37.sh first)"; done
  if [ $ATTEMPT = 2 ]; then
    WX bash -c 'ls -d /home/tbound/tbh/f37/chain1-* /home/tbound/tbound-work/receipts/F37/logs.chain1-*' > /dev/null 2>&1 || fail "ATTEMPT=2 needs the chain-1 aside (\$HF/chain1-*, receipts/F37/logs.chain1-*)"
  fi
  say "freeze home OK: FROZEN-COMMIT $FC, no chain records at the top$([ $ATTEMPT = 2 ] && echo ', chain-1 records aside')"
fi

if step 1; then
say "1 restore pre-F31-2026-11-20 (attempt $ATTEMPT)"; [ -e $B/markers/restored-pre-F31-$ATTEMPT ] || elev "$WD\\f37-restore.ps1" -Day $(date -u +%Y%m%d) -Attempt $ATTEMPT
[ -e $B/markers/restored-pre-F31-$ATTEMPT ] || fail "no restored-pre-F31-$ATTEMPT marker (see f37-restore-$ATTEMPT.out)"
say "1 restore OK: $(grep 'isolation check after the restore' $B/f37-restore-$ATTEMPT.out | tail -1 | cut -c1-160)"
[ -e $B/f37-h1-hold-postrestore$ATTEMPT.txt ] || bash $B/hold-check-f37.sh $K postrestore$ATTEMPT > $B/hold-postrestore$ATTEMPT.out 2>&1
grep -q '^HOLD_OK ' $B/hold-postrestore$ATTEMPT.out || fail "hold check (see hold-postrestore$ATTEMPT.out and f37-h1-hold-postrestore$ATTEMPT.txt)"
say "1 OK: $(cat $B/hold-postrestore$ATTEMPT.out)"
fi

if step 2; then
A=$(ls $B/markers/ | sed -n 's/^restored-pre-F31-\([12]\)$/\1/p' | sort | tail -1); [ -n "$A" ] || fail "no restore marker"
say "2 chain A (after restore attempt $A)"; [ ! -e $B/chainA-$A.out ] || fail "chainA-$A.out exists: chain A runs once per restore (rp variance: the ISOLATION.md retry)"
bash $B/guest-chain-f37.sh > $B/chainA-$A.out 2>&1; rc=$?; echo "EXIT=$rc" >> $B/chainA-$A.out
sudo_closed $B/chainA-$A.out
TOKEN=$(grep -oE 'ABANDON_CONFIRM=[0-9a-f]{12}' $B/chainA-$A.out | tail -1 | cut -d= -f2)
[ "$rc" != 0 ] && [ -n "$TOKEN" ] && grep -qE '^STOP rc=[0-9]+ at 33-corpus-pilot\.sh$' $B/chainA-$A.out || fail "chain A rc $rc: expected the 33 abandon stop with a token (see chainA-$A.out; an rp tool_sequence mismatch at 31 is the ISOLATION.md retry)"
echo "$TOKEN" > $B/ABANDON_TOKEN
say "2 OK: rc $rc, stopped at 33 with token $TOKEN"

say "3 run33"; [ ! -e $B/run33.out ] || fail "run33.out exists"
bash $B/run33-f37.sh "$TOKEN" > $B/run33.out 2>&1; rc=$?
sudo_closed $B/run33.out
[ $rc = 0 ] && grep -q 'run33 end .* rc=0' $B/run33.out || fail "run33 rc $rc (see run33.out)"
say "3 OK"
fi

run34() {   # <noeffect|e2e> <step>: pre34 checks, checkpoint, 34, restore
  local mode=$1 marker=NOEFFECT_OK ck rc; [ $mode = e2e ] && marker=CHECKS_OK
  [ ! -e $B/CK-$mode ] || fail "34 $mode already passed (CK-$mode exists)"
  say "$2 $mode: pre34 checks"; bash $B/pre34-checks-f37.sh $mode > $B/pre34-$mode.out 2>&1 || fail "pre34 $mode (see pre34-$mode.out)"
  ck=f37-$mode-pre34-$(date -u +%Y%m%dT%H%M%SZ)
  say "$2 $mode: checkpoint $ck"; elev "$WD\\ckpt-f37.ps1" -Mode Make -Name $ck
  [ -e $B/ckpt-made-$ck ] || fail "no checkpoint marker (see ckpt-Make-$ck.out)"
  say "$2 $mode: 34"; bash $B/run34-f37.sh $mode $ck > $B/run34-$mode.out 2>&1; rc=$?
  sudo_closed $B/run34-$mode.out
  [ $rc = 0 ] && WX test -e $HF/vs/$marker || fail "34 $mode rc $rc or no \$HF/vs/$marker (see run34-$mode.out)"
  for t in research-before research-after; do
    [ "$(WX head -n 1 $HF/vs/$t.txt | tr -d '\r')" = "ledger absent" ] || fail "34 $mode: $t.txt does not say 'ledger absent'"
  done
  say "$2 $mode: restore $ck"; restore_open $ck || fail "restore of $ck"
  [ -e $B/ckpt-restored-$ck ] || fail "no restored marker for $ck"
  echo "$ck" > $B/CK-$mode
  say "$2 OK: $mode rc 0, \$HF/vs/$marker, research ledger absent before and after, restored $ck"
}

if step 4; then
run34 noeffect 4
AS=$HF/vs.noeffect-$(date -u +%Y%m%dT%H%M%SZ); WX mv -T -n $HF/vs $AS || fail "move \$HF/vs aside"
WX test ! -e $HF/vs && WX test -e $AS/NOEFFECT_OK || fail "\$HF/vs aside"
echo "$AS" > $B/NOEFFECT_ASIDE
say "4 OK: noeffect records at $AS"
fi

if step 5; then
run34 e2e 5
fi

if step 6; then
say "6 end hold check"; [ -e $B/f37-h1-hold-end.txt ] || bash $B/hold-check-f37.sh $K end > $B/hold-end.out 2>&1
grep -q '^HOLD_OK end ' $B/hold-end.out || fail "end hold check (see hold-end.out and f37-h1-hold-end.txt)"
say "6 evq"; [ -e $B/evq37.out ] || { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -s -- $FC < $B/evq37.sh > $B/evq37.out 2>&1 || fail "evq37 rc $? (see evq37.out)"; }
say "6 OK"
fi

say "final checks"
A=$(ls $B/markers/ | sed -n 's/^restored-pre-F31-\([12]\)$/\1/p' | sort | tail -1)
[ -n "$A" ] && grep -q '^HOLD_OK ' $B/hold-postrestore$A.out || fail "final: restore and post-restore hold check"
[[ "$(cat $B/ABANDON_TOKEN 2>/dev/null)" =~ ^[0-9a-f]{12}$ ]] && grep -qE '^STOP rc=[0-9]+ at 33-corpus-pilot\.sh$' $B/chainA-$A.out && grep -q 'run33 end .* rc=0' $B/run33.out || fail "final: 33 and its rerun"
for f in chainA-$A.out run33.out run34-noeffect.out run34-e2e.out; do grep -qx 'session sudo closed (close proved it)' $B/$f || fail "final: $f has no sudo-closed line"; done
for mode in noeffect e2e; do ck=$(cat $B/CK-$mode 2>/dev/null); [ -n "$ck" ] && [ -e $B/ckpt-restored-$ck ] || fail "final: 34 $mode and its restore"; done
[ "$(WX cat /home/tbound/tbound-work/f37-kit/infra/freeze/freezes/F37.env | tr -d '\r' | sed -n 's/^FREEZE_COMMIT=//p')" = $FC ] || fail "final: F37.env FREEZE_COMMIT"
for l in 'adapter-capture exit=0' 'evq exit=0' 'route-report exit=0'; do grep -qx "$l" $B/evq37.out || fail "final: evq37 has no line '$l'"; done
[ -z "$(open_ck)" ] || fail "final: an open pre-34 checkpoint"
[ -e $B/ckpt-made-$PP ] || fail "final: no $PP checkpoint marker"
WX test -e "$(cat $B/NOEFFECT_ASIDE)/NOEFFECT_OK" && WX test -e $HF/vs/CHECKS_OK || fail "final: NOEFFECT_OK aside and CHECKS_OK"
grep -q '^HOLD_OK end ' $B/hold-end.out || fail "final: end hold check"
for l in 'passed 22' 'not_passed 0' 'unmapped 0' 'covered 4' 'pending_guest 0' 'missing 0' 'complete true'; do grep -qx "$l" $B/evq37.out || fail "final: evq37 has no line '$l'"; done
say "QUAL_OK: restore $A, chain A + 33, 34 noeffect and e2e restored, H1 hold at the end, EVQ 22/22, routes 4/4 (the static-P re-witness follows separately)"
