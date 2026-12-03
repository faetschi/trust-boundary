#!/bin/bash
# run-round.sh <index 1..10>: one dev round on F3604 (owner decision 2026-11-28: up to about 2,000 units in all, alternating
# the T5 set, devset-01 and devset-02, fresh ids per repeat, strict mode). Steps, stopping at the first failure:
#   round-prep (isolation check, spend projection, condition 1, 33 carrier mode, pack, provisional plan), round-setup (RA, RA-11,
#   condition 1 again, run.json and plan), unit 0 alone, the round loop with DEV_NO_ABANDON=1 (any ceiling end stops), collect-dev
#   (the classifier must report no blocking class), tbound-run report, spend_add, ROUND-SUMMARY.txt. Prints ROUND_OK at the end.
# Row 1 of rounds.txt (6th field genesis) is the first round after the restore: f3604/after-chain.sh already made its prep, its RA
# setup with the new ledger genesis (ra-setup-dev.sh RA-4), RA-11 and run.json; this script checks those and starts at unit 0.
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
IX=${1:?round index}; D=/f/trust-boundary/.local/f36-devloop/f3604-rounds; T3=/f/trust-boundary/.local/f36-devloop/tools-derived
row=$(sed -n "s/^$IX //p" $D/rounds.txt); [ -n "$row" ] || { echo "no round $IX in rounds.txt"; exit 2; }
set -- $row; R=$1; MD=$2; RD=$3; ITER=$4; FIRST=${5:-}
M=/f/trust-boundary/.local/$RD
export DEV_M=$M DEV_K=/f/trust-boundary/.local/worktrees/f36-loop4 DEV_FREEZE=F3604 DEV_KITDIR=f3604-kit DEV_NO_ABANDON=1
# the abandoned external-outage requests of this ledger chain and their held uncertain attempts (req-check.py --abandoned-ok)
[ ! -s $D/ledger-acks-req.txt ] || export ABANDONED_OK=$D/ledger-acks-req.txt
say() { echo "$(date -u +%FT%TZ) [$IX $RD] $*" | tee -a $D/rounds.status; }
fail() { say "STOP: $*"; exit 1; }
say "start: carrier $R manifest ${MD:0:12} spend iteration $ITER"
# condition 1's research-route scope: every research config this guest has run (RR_ITER2 in round-prep is the first)
export EXTRA_RR=$(tail -n +2 $D/research-configs.txt | tr '\n' ' ')
if [ "$FIRST" = genesis ]; then
  # the first round after the restore: f3604/after-chain.sh ran round-prep-dev.sh (isolation check, spend projection, 33 carrier mode,
  # provisional plan), ra-setup-dev.sh (RA-4: the new ledger genesis), RA-11 and run.json for this carrier; check them, prepare nothing
  grep -q 'AFTER_CHAIN_OK' /f/trust-boundary/.local/f36-devloop/f3604/after-chain.out || fail "no AFTER_CHAIN_OK in f3604/after-chain.out"
  grep -q '^RA-0..RA-10 (no RA-3) OK' $M/logs/RA-setup-done.txt && [ -s $M/logs/genesis.json ] && [ -s $M/run.json ] || fail "no RA setup, genesis.json or run.json in $RD"
  grep -Eqx "pilot/CARRIER=$R [0-9a-f]{40} sha256:$MD" $M/vals/values.txt || fail "the carrier after-chain.sh prepared is not row $IX of rounds.txt"
  cfg=$(sed -n 's|^\([0-9a-f]\{64\}\)  /home/tbound/tbh/f3604/rr/serve-pi-service.json$|\1|p' $M/logs/RA-5.txt | tail -1); [ -n "$cfg" ] || fail "no research config digest in logs/RA-5.txt"
  [ ! -s $D/research-configs.txt ] || [ "$(head -1 $D/research-configs.txt)" = "$cfg" ] || fail "research-configs.txt does not start with this round's research config"
else
  bash $D/round-prep.sh $R $MD $RD > $D/prep-$RD.out 2>&1; rc=$?
  [ $rc = 0 ] && grep -q '^PREP_OK' $D/prep-$RD.out || { tail -6 $D/prep-$RD.out; fail "round-prep rc $rc (see f3604-rounds/prep-$RD.out)"; }
  cp -n $D/prep-$RD.out $M/logs/ds-prep.out
  bash $D/round-setup.sh $RD > $D/setup-$RD.out 2>&1; rc=$?
  grep -q 'SETUP_OK' $D/setup-$RD.out && [ $rc = 0 ] || { tail -6 $D/setup-$RD.out; fail "round-setup rc $rc (see f3604-rounds/setup-$RD.out)"; }
  cfg=$(grep -o 'research config [0-9a-f]\{64\}' $D/setup-$RD.out | tail -1 | cut -d' ' -f3); [ -n "$cfg" ] || fail "no research config digest"
fi
grep -qx "$cfg" $D/research-configs.txt || echo "$cfg" >> $D/research-configs.txt
grep -qx 'units 123' $M/logs/plan.txt || fail "the plan does not have 123 units (round-loop.sh PLANNED=123)"
start=$(date -u +'%Y-%m-%d %H:%M:%S')
bash $T3/run-chunks.sh c00:1 > $M/runs/c00.driver.txt 2>&1 || { tail -4 $M/runs/c00.driver.txt; fail "unit 0"; }
say "unit 0 ok: $(tail -2 $M/runs/chunks.status | head -1 | cut -c1-160)"
bash $T3/round-loop.sh 1 > $M/runs/loop.driver.txt 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'ROUND_DONE' $M/runs/chunks.status || { tail -4 $M/runs/chunks.status; fail "round loop rc $rc (see $RD/runs/chunks.status)"; }
bash $T3/collect-dev.sh "$start" > $M/logs/collect-dev.txt 2>&1; crc=$?
grep -q '^no blocking class' $M/diag/final/classes.txt || { grep -E 'BLOCKING' $M/diag/final/classes.txt; fail "the classifier reports a blocking class (collect rc $crc)"; }
(cd $M && ./bin/tbound-run.exe report --config run.json --out runs/report > runs/report.txt 2>&1) || fail "tbound-run report (see $RD/runs/report.txt)"
last=$(ls -t $M/logs/usd-ledger.r* 2>/dev/null | head -1); [ -n "$last" ] || fail "no final ledger copy"
since=(--since "$(cygpath -m $M/logs/usd-ledger.pre-switch)"); [ "$FIRST" != genesis ] || since=()   # round 1: its own genesis, no earlier copy
py -3 -I "$(cygpath -m $T3/spend_add.py)" $ITER "$(cygpath -m $last)" "${since[@]}" > $M/logs/spend-add.txt 2>&1 || fail "spend_add (see logs/spend-add.txt)"
py -3 -I "$(cygpath -m $D/summarize-round.py)" "$(cygpath -m $M)" > $M/ROUND-SUMMARY.txt 2>&1 || fail "summary"
say "ROUND_OK: $(head -1 $M/ROUND-SUMMARY.txt)"
