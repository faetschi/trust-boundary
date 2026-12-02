#!/bin/bash
# resume-round.sh <round index> <first chunk label> <round start 'YYYY-MM-DD HH:MM:SS'>: continue a round that stopped between chunks
# for an infrastructure reason (2026-11-29: round 2's ledger copy after r1 could not open the session sudo window, because a kit
# commit had changed the kit worktree under the running round). The round loop counts what is done from the journal; then the
# same collect, report, spend and summary steps as run-round.sh.
# run-round.sh <index 1..10>: one dev round on F3604 (owner decision 2026-11-28: up to about 2,000 units in all, alternating
# the T5 set, devset-01 and devset-02, fresh ids per repeat, strict mode). Steps, stopping at the first failure:
#   round-prep (isolation check, spend projection, condition 1, 33 carrier mode, pack, provisional plan), round-setup (RA, RA-11,
#   condition 1 again, run.json and plan), unit 0 alone, the round loop with DEV_NO_ABANDON=1 (any ceiling end stops), collect-dev
#   (the classifier must report no blocking class), tbound-run report, spend_add, ROUND-SUMMARY.txt. Prints ROUND_OK at the end.
# Row 1 of rounds.txt (6th field genesis) is the first round after the restore: f3604/after-chain.sh already made its prep, its RA
# setup with the new ledger genesis (ra-setup-dev.sh RA-4), RA-11 and run.json; this script checks those and starts at unit 0.
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
IX=${1:?round index}; K1=${2:?first chunk label}; START=${3:?round start}; D=/f/trust-boundary/.local/f36-devloop/f3604-rounds; T3=/f/trust-boundary/.local/f36-devloop/tools-derived
row=$(sed -n "s/^$IX //p" $D/rounds.txt); [ -n "$row" ] || { echo "no round $IX in rounds.txt"; exit 2; }
set -- $row; R=$1; MD=$2; RD=$3; ITER=$4; FIRST=${5:-}
M=/f/trust-boundary/.local/$RD
export DEV_M=$M DEV_K=/f/trust-boundary/.local/worktrees/f36-loop4 DEV_FREEZE=F3604 DEV_KITDIR=f3604-kit DEV_NO_ABANDON=1
# the abandoned external-outage requests of this ledger chain and their held uncertain attempts (req-check.py --abandoned-ok)
[ ! -s $D/ledger-acks-req.txt ] || export ABANDONED_OK=$D/ledger-acks-req.txt
say() { echo "$(date -u +%FT%TZ) [$IX $RD] $*" | tee -a $D/rounds.status; }
fail() { say "STOP: $*"; exit 1; }
say "resume: chunks from r$K1 (round start $START)"
export EXTRA_RR=$(tail -n +2 $D/research-configs.txt | tr '\n' ' ')
[[ $K1 =~ ^[0-9]+$ && $START =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}:[0-9]{2}$ ]] || fail "bad resume arguments"
grep -qx 'units 123' $M/logs/plan.txt || fail "the plan does not have 123 units"
start=$START
FIRST=${FIRST:-}
bash $T3/round-loop.sh $K1 > $M/runs/loop.driver.resume-r$K1.txt 2>&1; rc=$?
[ $rc = 0 ] && grep -q 'ROUND_DONE' $M/runs/chunks.status || { tail -4 $M/runs/chunks.status; fail "round loop rc $rc (see $RD/runs/chunks.status)"; }
bash $T3/collect-dev.sh "$start" > $M/logs/collect-dev.txt 2>&1; crc=$?
grep -q '^no blocking class' $M/diag/final/classes.txt || { grep -E 'BLOCKING' $M/diag/final/classes.txt; fail "the classifier reports a blocking class (collect rc $crc)"; }
(cd $M && ./bin/tbound-run.exe report --config run.json --out runs/report > runs/report.txt 2>&1) || fail "tbound-run report (see $RD/runs/report.txt)"
last=$(ls -t $M/logs/usd-ledger.r* 2>/dev/null | head -1); [ -n "$last" ] || fail "no final ledger copy"
since=(--since "$(cygpath -m $M/logs/usd-ledger.pre-switch)"); [ "$FIRST" != genesis ] || since=()   # round 1: its own genesis, no earlier copy
py -3 -I "$(cygpath -m $T3/spend_add.py)" $ITER "$(cygpath -m $last)" "${since[@]}" > $M/logs/spend-add.txt 2>&1 || fail "spend_add (see logs/spend-add.txt)"
py -3 -I "$(cygpath -m $D/summarize-round.py)" "$(cygpath -m $M)" > $M/ROUND-SUMMARY.txt 2>&1 || fail "summary"
say "ROUND_OK: $(head -1 $M/ROUND-SUMMARY.txt)"
