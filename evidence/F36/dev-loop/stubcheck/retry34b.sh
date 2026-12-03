#!/bin/bash
# retry34b.sh: step 34 try 3 on F3605 (next-steps go 2026-11-29) with the stub kit a631688e. Try 2 ran the whole B unit, and the
# product behaved as designed; its receipt check failed on a kit checker bug (vs-check.py compared "allow", the broker's verdict is
# "ALLOW", protocol.go:356), fixed in a631688e. The guest is back at checkpoint $CK (retry34.sh restored it after the stop).
# Try 2's guest response stays as evidence in $HF/vs.aside2-<stamp>.
# Steps: archive attempt 1's step-34 files; move $HF/vs aside (34's own instruction); copy freeze-host.env into the LF copy as
# f3605-setup.sh does; re-prove the LF copy's tree (without .local); pre34 checks; 34 noeffect; restore $CK (re-apply before Start-VM);
# spend row 16 = 0 only if 34 measured the research ledger absent before and after. Any failure after the start restores $CK.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
D=/f/trust-boundary/.local/f36-devloop/stubcheck; HF=/home/tbound/tbh/f3605; NW=/home/tbound/neka631688e
NT=2c6fd54beb9dcb2a1d2620be106ec6f4c6cf0735; CK=f3605-noeffect-pre34-20261129T230115Z; ITER=16
WD='F:\trust-boundary\.local\f36-devloop'
TS=$(date -u +%Y%m%dT%H%M%SZ); AR=$D/attempt3-34try2-$TS
say() { echo "$(date -u +%FT%TZ) $*"; }
elev() { local f=$1; shift; local a="'-NoProfile','-ExecutionPolicy','Bypass','-File','$f'"; for x in "$@"; do a="$a,'$x'"; done
  powershell.exe -NoProfile -Command "Start-Process -FilePath powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList $a"; }
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / -e "$@" < /dev/null; }
ARMED=0
fail() {
  say "STOP: $*"
  if [ $ARMED = 1 ] && [ ! -e $D/ckpt-restored-$CK ]; then say "restoring $CK after the failure"; elev "$WD\\stubcheck\\ckpt.ps1" -Mode Restore -Name $CK
    [ -e $D/ckpt-restored-$CK ] && say "restored $CK" || say "RESTORE OF $CK FAILED: see ckpt-Restore-$CK.out; the guest may be off"; fi
  say "STUBCHECK_FAIL"; exit 1; }

[ -e $D/retry34.done ] && grep -q "restored $CK" $D/retry34.out && [ -e $D/ckpt-restored-$CK ] || fail "retry34 did not restore $CK"
grep -q '^34 noeffect end .* rc=1$' $D/run34.out && grep -q "a proposal was not allowed: \['ALLOW'" $D/run34.out || fail "run34.out is not try 2's checker stop"
[ ! -e $D/retry34b.done ] || fail "retry34b ran before"

say "a archive attempt 1's step-34 files to $AR"
mkdir $AR || fail "mkdir $AR"
for f in run34.out pre34.out pre34-status-pilot.txt pre34-catalog.jsonl ckpt-Restore-$CK.out ckpt-restored-$CK iso-$CK.txt retry34.out retry34.done; do
  [ -e $D/$f ] && { mv -n $D/$f $AR/ || fail "archive $f"; }
done
[ ! -e $D/ckpt-restored-$CK ] && [ ! -e $D/ckpt-Restore-$CK.out ] || fail "archive left restore files"
ARMED=1

say "b move \$HF/vs (try 2's evidence) aside; check the LF copy"
WX mv -T -n $HF/vs $HF/vs.aside2-$TS || fail "move $HF/vs aside"
WX test ! -e $HF/vs || fail "$HF/vs still exists"
WX grep -q '^OLDH=/home/tbound/tbh$' $NW/.local/freeze-host.env || fail "freeze-host.env has no OLDH=/home/tbound/tbh"
WX cmp -s /home/tbound/tbound-work/f3605-kit/.local/freeze-host.env $NW/.local/freeze-host.env || fail "freeze-host.env copy differs"
t=$(MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec bash -c "cd $NW && git -c core.autocrlf=false add -A -f -- . ':(exclude).local' && git write-tree" < /dev/null | tr -d '\r')
[ "$t" = $NT ] || fail "the LF copy's tree $t is not $NT"
say "b OK: $HF/vs.aside2-$TS, $NW/.local/freeze-host.env, tree $NT"

say "c pre34 checks"; bash $D/pre34-checks.sh > $D/pre34.out 2>&1 || fail "pre34 (see pre34.out)"
say "c OK"

say "d 34 noeffect"; bash $D/run34-noeffect.sh $CK > $D/run34.out 2>&1; rc=$?
[ $rc = 0 ] && WX test -e $HF/vs/NOEFFECT_OK || fail "34 noeffect rc $rc or no \$HF/vs/NOEFFECT_OK (see run34.out)"
say "d OK: rc 0, $HF/vs/NOEFFECT_OK"

say "e restore $CK"; elev "$WD\\stubcheck\\ckpt.ps1" -Mode Restore -Name $CK
[ -e $D/ckpt-restored-$CK ] || fail "no restored marker (see ckpt-Restore-$CK.out)"
say "e OK"

say "f spend row $ITER"
for t in research-before research-after; do
  [ "$(WX head -n 1 $HF/vs/$t.txt | tr -d '\r')" = "ledger absent" ] || fail "34's $t.txt does not say 'ledger absent': a dev ledger exists, book it by hand"
done
py -3 -I "$(cygpath -m $D/spend-zero-row.py)" $ITER > $D/logs/spend-zero-row.txt 2>&1 || fail "spend row $ITER (see logs/spend-zero-row.txt)"
say "f OK: $(cut -c1-200 $D/logs/spend-zero-row.txt)"
say "STUBCHECK_OK checkpoint $CK"
