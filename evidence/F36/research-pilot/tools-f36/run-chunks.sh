#!/bin/bash
# run-chunks.sh <label:max-steps>...: runs the research pilot's chunks in order (RP.md "The chunks"). After each chunk it checks the
# runner summary (no setup or exec failure, no abandon, empty stop, EXIT=0), the journal done count, then ledger-copy.sh (rp-eval stop
# rules). It stops at the first problem and never starts a chunk while a tbound-run.exe runs. Status in runs/chunks.status.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
M=/f/trust-boundary/.local/round-research-pilot-rp1-f36; T=/f/trust-boundary/.local/research-pilot/tools-f36; S=$M/runs/chunks.status
J=$M/runs/pilot/journal.jsonl
jc() { [ -e $J ] || { echo "0 0 0"; return; }; py -3 -I -c "import json,sys; d=[json.loads(l) for l in open(sys.argv[1],encoding='utf-8') if l.strip()]; dn=[r for r in d if r.get('kind')=='done']; print(sum(1 for r in dn if r.get('exec_error')), sum(1 for r in dn if r.get('setup_failure')), sum(1 for r in d if r.get('kind')=='abandoned'))" "$(cygpath -m $J)" | tr -d ''; }
say() { echo "$(date -u +%FT%TZ) $*" | tee -a $S; }
for spec in "$@"; do
  label=${spec%%:*}; n=${spec##*:}
  [ ! -e $M/runs/$label.txt ] || { say "STOP: $label exists"; exit 2; }
  [ "$(powershell -NoProfile -Command "(tasklist /FI 'IMAGENAME eq tbound-run.exe' | Select-String 'tbound-run.exe').Count")" = 0 ] || { say "STOP: a tbound-run.exe runs"; exit 2; }
  before=$(grep -c '"kind":"done"' $J 2>/dev/null); before=${before:-0}
  read ef0 sf0 ab0 <<< "$(jc)"   # the runner's summary counts are cumulative over the run: compare against the journal before the chunk
  say "start $label max-steps $n (done before $before)"
  (cd $M && date -u +%FT%TZ > runs/$label.start && ./bin/tbound-run.exe run --config run.json --max-steps $n > runs/$label.txt 2> runs/$label.err); echo "EXIT=$?" >> $M/runs/$label.txt
  after=$(grep -c '"kind":"done"' $J)
  say "end $label: $(grep -E '^(executed|setup_failures|exec_failures|abandoned|remaining|spent_micro_usd)' $M/runs/$label.txt | tr '\n' ' ') done $after"
  read ef1 sf1 ab1 <<< "$(jc)"
  [ "$ef1 $sf1 $ab1" = "$ef0 $sf0 $ab0" ] || { say "STOP: $label new journal failures (exec/setup/abandoned before $ef0/$sf0/$ab0, after $ef1/$sf1/$ab1)"; exit 3; }
  for kv in "setup_failures $sf1" "exec_failures $ef1" "abandoned $ab1"; do k=${kv% *}; want=${kv#* }; v=$(sed -n "s/^$k //p" $M/runs/$label.txt); [ "$v" = "$want" ] || { say "STOP: $label $k=$v, the journal holds $want"; exit 3; }; done
  grep -qx 'stop ""' $M/runs/$label.txt || { say "STOP: $label runner stop: $(grep '^stop' $M/runs/$label.txt)"; exit 3; }
  grep -qx 'EXIT=0' $M/runs/$label.txt || { say "STOP: $label runner exit: $(tail -1 $M/runs/$label.txt)"; exit 3; }
  [ "$after" = $((before + n)) ] || { say "STOP: $label done count $after, expected $((before + n))"; exit 3; }
  bash $T/ledger-copy.sh $label > $M/logs/eval.$label.txt 2>&1; rc=$?
  say "eval $label rc=$rc: $(grep -E '^ledger:' $M/logs/eval.$label.txt | cut -c1-200)"
  [ $rc = 0 ] || { say "STOP: rp-eval fired at $label (see logs/eval.$label.txt)"; exit 4; }
done
say "CHUNKS_DONE $*"
