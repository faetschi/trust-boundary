#!/bin/bash
# stub-driver.sh: the scripted no-effect stub check on a fresh dev freeze F3605 (next-steps 2026-11-29, option B: the F3604 freeze commit
# 0c359126, kit 86d06fea = 3e3e2859 + F3605.env, a new dr id; F3604's freeze home stays untouched as the rounds 1-5 evidence).
# Launch DETACHED (stub-driver.cmd through Start-Process) after round 5's ROUND_OK. Stops at the first failure. Once the pre-34 checkpoint
# exists, the guest ALWAYS goes back to it (a v-stub request is never abandoned). Steps:
#   0 the PC must be idle (the freeze includes the EVQ capture): no round, no tbound-run.exe, no go test, WSL load and host CPU low;
#     waits up to 60 min, then stops and reports
#   A f3605/f3605-setup.sh 0c359126 86d06fea (Linux checkouts fetched from GitHub dev/f36-loop5)
#   B the F3605 local freeze (f3605/run-f3605-freeze.sh in WSL, as run-f3604-freeze.cmd)
#   C the stub kit's LF copy /home/tbound/nekdc80ab97 (git archive, autocrlf off), proved by its write-tree == the commit tree
#   1 iter-restore.ps1 -Iter 15 (elevated; re-applies the VM isolation before Start-VM, then the isolation check)
#   2 chain A 27-33 (f3605/guest-chain-f3605.sh, no CARRIER_*): expect the 33 abandon stop with its token
#   3 33 again with ABANDON_CONFIRM=<token> (f3605/run33-f3605.sh): rc 0
#   4 pre34-checks.sh: PRE34_OK
#   5 ckpt.ps1 Make (elevated)
#   6 run34-noeffect.sh: rc 0 and $HF/vs/NOEFFECT_OK
#   7 ckpt.ps1 Restore (elevated; re-apply before Start-VM, then the isolation check)
#   8 spend.md row 15 = 0: after 27-33 no dev ledger exists (RA-4 creates it, and the stub check does not run RA-4; F3604's RA-1 check
#     found none), and 34 runs on a throwaway ledger. The row is written only if 34 measured the research ledger absent before and after.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
D=/f/trust-boundary/.local/f36-devloop/stubcheck; F=/f/trust-boundary/.local/f36-devloop/f3605
HF=/home/tbound/tbh/f3605
FC=0c359126c37d7e9f539c9cd1b9a36532e49ac9d9; KC=86d06fea932b01ee973c97fe091cb6937ae71713
NK=/f/trust-boundary/.local/worktrees/f36-noeffect-kit5; NC=dc80ab9729f6335cde3a6136c7ab517005326c05; NT=3e700536cd8b66382cac3c29476496addf627ad1
NW=/home/tbound/nekdc80ab97
WD='F:\trust-boundary\.local\f36-devloop'
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf (2026-12-01)
TS=$(date -u +%Y%m%dT%H%M%SZ); CK=f3605-noeffect-pre34-$TS
# START=1 ITER=16: chain 2 after an rp-variance stop (the F34 chain-2 precedent, next-steps 2026-11-29): steps 0, A, B and C ran in
# attempt 1 and are only re-verified; chain 1's records were moved aside by aside-chain1-f3605.sh first.
START=${START:-0}; ITER=${ITER:-15}; [[ $START =~ ^[01]$ && $ITER =~ ^[0-9]{1,3}$ ]] || { echo "STOP: bad START/ITER"; exit 1; }
mkdir -p $D/logs
for f in chainA.out run33.out pre34.out run34.out setup.out; do [ ! -e $D/$f ] || { echo "STOP: $D/$f exists from an earlier run: move the stubcheck files aside first"; echo STUBCHECK_FAIL; exit 1; }; done
say() { echo "$(date -u +%FT%TZ) $*"; }
CKMADE=0
elev() { local f=$1; shift; local a="'-NoProfile','-ExecutionPolicy','Bypass','-File','$f'"; for x in "$@"; do a="$a,'$x'"; done
  powershell.exe -NoProfile -Command "Start-Process -FilePath powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList $a"; }
fail() {
  say "STOP: $*"
  if [ $CKMADE = 1 ] && [ ! -e $D/ckpt-restored-$CK ]; then say "restoring $CK after the failure"; elev "$WD\\stubcheck\\ckpt.ps1" -Mode Restore -Name $CK
    [ -e $D/ckpt-restored-$CK ] && say "restored $CK" || say "RESTORE OF $CK FAILED: see ckpt-Restore-$CK.out; the guest may be off"; fi
  say "STUBCHECK_FAIL"; exit 1; }
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / -e "$@" < /dev/null; }
runners() { powershell -NoProfile -Command "(tasklist /FI 'IMAGENAME eq tbound-run.exe' | Select-String 'tbound-run.exe').Count" | tr -d '\r'; }

grep -q '\[5 round-f3604-ds2r3\] ROUND_OK' /f/trust-boundary/.local/f36-devloop/f3604-rounds/rounds.status || fail "round 5 has no ROUND_OK"
grep -q "^| $((ITER - 1)) |" /f/trust-boundary/.local/f36-devloop/spend.md || fail "spend.md has no row $((ITER - 1))"
[ ! -e /f/trust-boundary/.local/f36-devloop/iter1/markers/iter-restored-$ITER ] && [ ! -e /f/trust-boundary/.local/f36-devloop/iter1/iter-restore-$ITER.out ] || fail "iteration $ITER was already restored or attempted"
[ "$(git -C "$(cygpath -m /f/trust-boundary/.local/worktrees/f36-loop5)" rev-parse HEAD)" = $KC ] || fail "f36-loop5 is not $KC"
[ "$(git -C "$(cygpath -m $NK)" rev-parse HEAD)" = $NC ] && [ -z "$(git -C "$(cygpath -m $NK)" status --porcelain)" ] || fail "$NK is not a clean $NC"
# glib.sh hashes the host kit's WGA files against the WSL LF copy: a CRLF checkout (core.autocrlf) would fail 34 at its first line
[ "$(git -C "$(cygpath -m $NK)" ls-files --eol -- infra/freeze infra/guest/v-stub | grep -c 'w/crlf')" = 0 ] || fail "$NK has CRLF files in infra/freeze or infra/guest/v-stub"
[ "$(git -C "$(cygpath -m /f/trust-boundary/.local/worktrees/f36-loop5)" ls-files --eol -- infra/freeze | grep -c 'w/crlf')" = 0 ] || fail "f36-loop5 has CRLF files in infra/freeze"

if [ $START = 0 ]; then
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

say "A setup"; WX test ! -e /home/tbound/tbound-work/f3605-src || fail "f3605-src exists"
MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -s -- $FC $KC < $F/f3605-setup.sh > $D/setup.out 2>&1 || fail "setup rc $? (see setup.out)"
grep -q 'src clean vs HEAD' $D/setup.out && grep -q '^CR files in src: 0$' $D/setup.out || fail "setup checks (see setup.out)"
WX test ! -e /home/tbound/tbound-work/env.sh || fail "env.sh still exists: 10-freeze.sh would refuse the shared freeze commit"
say "A OK"

say "B freeze"; MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -s < $F/run-f3605-freeze.sh > $F/run-f3605-freeze.out 2>&1; rc=$?; echo "EXIT=$rc" >> $F/run-f3605-freeze.out
[ $rc = 0 ] && grep -q '^freeze end ' $F/run-f3605-freeze.out || fail "freeze rc $rc (see f3605/run-f3605-freeze.out and /home/tbound/tbound-work/f3605-freeze-driver.log)"
[ "$(WX cat $HF/FROZEN-COMMIT | tr -d '\r\n')" = $FC ] || fail "$HF/FROZEN-COMMIT is not $FC"
WX test ! -e $HF/pilot || fail "$HF/pilot exists after the freeze"
say "B OK: $(grep -m1 '^freeze start' $F/run-f3605-freeze.out) / $(grep -m1 '^freeze end' $F/run-f3605-freeze.out)"

say "C stub kit LF copy"; WX test ! -e $NW || fail "$NW exists"
git -C "$(cygpath -m $NK)" -c core.autocrlf=false archive --format=tar $NC | MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -c 'mkdir /home/tbound/nekdc80ab97 && tar -x -C /home/tbound/nekdc80ab97' || fail "stub kit copy"
t=$(MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -c 'cd /home/tbound/nekdc80ab97 && git -c core.autocrlf=false init -q && git -c core.autocrlf=false add -A -f && git write-tree' < /dev/null | tr -d '\r')
[ "$t" = $NT ] || fail "the LF copy's tree $t is not $NT"
say "C OK: tree $NT"
else
  say "0-C skipped (START=1): re-verify the freeze, the empty chain-1 slots and the stub kit's LF copy"
  [ "$(WX cat $HF/FROZEN-COMMIT | tr -d '\r\n')" = $FC ] || fail "$HF/FROZEN-COMMIT is not $FC"
  for x in g1 rp dr pilot evq g1-prior; do WX test ! -e $HF/$x || fail "$HF/$x exists: move chain 1's records aside first"; done
  t=$(MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -c 'cd /home/tbound/nekdc80ab97 && git -c core.autocrlf=false add -A -f && git write-tree' < /dev/null | tr -d '\r')
  [ "$t" = $NT ] || fail "the LF copy's tree $t is not $NT"
  say "0-C OK: freeze $FC, no chain-1 records at the top level, LF copy tree $NT"
fi

say "1 iter-restore $ITER"; elev "$WD\\iter1\\iter-restore.ps1" -Iter $ITER -Kit /f/trust-boundary/.local/worktrees/f36-loop5
[ -e /f/trust-boundary/.local/f36-devloop/iter1/markers/iter-restored-$ITER ] || fail "no iter-restored-$ITER marker (see iter1/iter-restore-$ITER.out)"
say "1 OK: $(grep 'isolation check after the restore' /f/trust-boundary/.local/f36-devloop/iter1/iter-restore-$ITER.out | tail -1 | cut -c1-160)"

say "2 chain A"; GUEST_IP=$GUEST_IP bash $F/guest-chain-f3605.sh > $D/chainA.out 2>&1; rc=$?; echo "EXIT=$rc" >> $D/chainA.out
TOKEN=$(grep -oE 'ABANDON_CONFIRM=[0-9a-f]{12}' $D/chainA.out | tail -1 | cut -d= -f2)
[ "$rc" != 0 ] && [ -n "$TOKEN" ] || fail "chain A rc $rc: expected the 33 abandon stop with a token (see chainA.out)"
say "2 OK: rc $rc, token $TOKEN"

say "3 run33"; bash $F/run33-f3605.sh "$TOKEN" > $D/run33.out 2>&1 || fail "run33 rc $? (see run33.out)"
grep -q 'run33 end .* rc=0' $D/run33.out || fail "run33 not rc=0"
say "3 OK"

say "4 pre34 checks"; bash $D/pre34-checks.sh > $D/pre34.out 2>&1 || fail "pre34 (see pre34.out)"
say "4 OK"

say "5 checkpoint $CK"; CKMADE=1; elev "$WD\\stubcheck\\ckpt.ps1" -Mode Make -Name $CK
[ -e $D/ckpt-made-$CK ] || fail "no checkpoint marker (see ckpt-Make-$CK.out)"
say "5 OK"

say "6 34 noeffect"; bash $D/run34-noeffect.sh $CK > $D/run34.out 2>&1; rc=$?
[ $rc = 0 ] && WX test -e $HF/vs/NOEFFECT_OK || fail "34 noeffect rc $rc or no \$HF/vs/NOEFFECT_OK (see run34.out)"
say "6 OK: rc 0, $HF/vs/NOEFFECT_OK"

say "7 restore $CK"; elev "$WD\\stubcheck\\ckpt.ps1" -Mode Restore -Name $CK
[ -e $D/ckpt-restored-$CK ] || fail "no restored marker (see ckpt-Restore-$CK.out)"
say "7 OK"

say "8 spend row $ITER"
for t in research-before research-after; do
  [ "$(WX head -n 1 $HF/vs/$t.txt | tr -d '\r')" = "ledger absent" ] || fail "34's $t.txt does not say 'ledger absent': a dev ledger exists, book it by hand"
done
py -3 -I "$(cygpath -m $D/spend-zero-row.py)" $ITER > $D/logs/spend-zero-row.txt 2>&1 || fail "spend row $ITER (see logs/spend-zero-row.txt)"
say "8 OK: $(cut -c1-200 $D/logs/spend-zero-row.txt)"
say "STUBCHECK_OK checkpoint $CK"
