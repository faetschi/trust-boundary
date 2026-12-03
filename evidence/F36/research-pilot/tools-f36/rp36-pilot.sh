#!/bin/bash
# rp36-pilot.sh: the F36 research pilot end to end, unattended (owner 2026-12-02: go pilot given, run straight through; RP.md checks are
# automatic; stop only on a failed check, a ceiling end, the US$10 total or anything outside the rules). Launch DETACHED (rp36-pilot.cmd).
# One run at a time (lock). Every phase has a marker, so a rerun resumes after the last finished phase. This driver never abandons a
# request and never edits the ledger: an UNKNOWN unit (outage or ceiling) stops it, and recovery follows RP.derived.md by hand.
#   P1 prep        f36-freeze/rp36-prep.sh: isolation, clock, aside, 33 carrier install, pack, provisional plan (RP_PREP_OK)
#   P2 RA setup    ra-setup.sh RA-0..RA-10 (genesis at cap 9,866,649; RA-setup-done.txt)
#   P3 run.json    rp-mkrun.py with RR-PROFILE_DIGEST and RR-TD; plan: 123 units, unit lines equal to the provisional plan
#   P4 RA-3        ra-key.sh <key file> (the file is deleted on every exit); RA-11 ra-svc.sh 1
#   P5 genesis     ledger-copy.sh g0; record 1 is the F36 genesis (cap 9,866,649, ledger tbound-h1-research, not F35's bea5ce06...);
#                  RP_STUDY_GENESIS_HEAD = sha256 of record 1 goes into common.sh; rp-eval on g0 exits 0; selfcheck prints SELFCHECK_OK
#   P6 chunks      c00 index 0 alone + unit-check; c01 1-4; c02 5-9; c03 10-14; c04..c07 15-54; c08 55-56; c09 index 57 alone (the first
#                  V unit) + unit-check with its guest journal window; c10..c15 58-117; c16 118-122
# After each chunk: run-chunks.sh (runner summary clean, done count, ledger copy, rp-eval). An rp-eval fire stops the driver except:
#   - "spent ... above the US$3 margin": a NOTE (owner: status note at US$3, keep going);
#   - "V unit task ... at <step>" for a V unit other than index 57 whose chunk's guest journal passes vcheck.py (Pi's own session ended
#     normally: a model's task failure, not a refusal; the dev-round ruling of 2026-11-27); the step is recorded in logs/v-task-report.txt.
# The ledger cap enforces the US$10 study total (F35 booked 133,351 + F36 cap 9,866,649); rp-eval fires within 5 worst-case requests of
# the service's stop rule, and that fire stops the driver. Ends with PILOT_UNITS_DONE; RA-12, report, caps, export follow by hand.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
T=/f/trust-boundary/.local/research-pilot/tools-f36; B=/f/trust-boundary/.local/f36-freeze
M=/f/trust-boundary/.local/round-research-pilot-rp1-f36; LG=$M/logs; S=$B/rp36-pilot.status
F35_BOOKED=133351; TOTAL=10000000
say() { echo "$(date -u +%FT%TZ) $*" | tee -a $S; }
stop() { say "STOP: $*"; say "PILOT_STOP"; exit 1; }
mkdir $B/rp.lock 2>/dev/null || { echo "STOP: $B/rp.lock exists"; exit 1; }
trap 'rmdir $B/rp.lock 2>/dev/null' EXIT
c() { cygpath -m "$1"; }
J=$M/runs/pilot/journal.jsonl
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh
G() { MSYS_NO_PATHCONV=1 GUEST_IP=$GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local sh /f/trust-boundary/.local/worktrees/f36-kit/infra/freeze/tools/gssh.sh "$@" < /dev/null; }
say "start: F36 research pilot driver"

# P1 prep
if ! grep -q '^RP_PREP_OK ' $B/rp36-prep.out 2>/dev/null; then
  [ ! -e $M ] || stop "P1: $M exists without RP_PREP_OK (inspect rp36-prep.out; the prep runs once)"
  say "P1 prep"; bash $B/rp36-prep.sh > $B/rp36-prep.out 2>&1
  grep -q '^RP_PREP_OK ' $B/rp36-prep.out || stop "P1 prep (see f36-freeze/rp36-prep.out)"
fi
say "P1 OK: $(grep '^RP_PREP_OK' $B/rp36-prep.out)"

# P2 RA setup
if [ ! -e $LG/RA-setup-done.txt ]; then
  say "P2 RA-0..RA-10"; bash $T/ra-setup.sh > $LG/ra-setup.console.txt 2>&1
  grep -q '^RA-0..RA-10 (no RA-3) OK' $LG/RA-setup-done.txt 2>/dev/null || stop "P2 RA setup (see logs/RA-stop.txt, ra-setup.console.txt)"
fi
py -3 -I -c "import json,sys; g=json.load(open(sys.argv[1])); sys.exit(0 if g.get('cap_micro_usd')==9866649 and g.get('records')==1 and g.get('ledger_id')=='tbound-h1-research' else 1)" "$(c $LG/genesis.json)" || stop "P2: the genesis is not tbound-h1-research at cap 9866649 with 1 record (logs/genesis.json)"
say "P2 OK: $(cat $LG/RA-setup-done.txt)"

# P3 run.json and plan
if [ ! -e $LG/plan.txt ]; then
  (cd $M && py -3 -I "$(c $T/rp-mkrun.py)" "$(c $M)" run.json pilot "$(cat $LG/RR-PROFILE_DIGEST)" "$(cat $LG/RR-TD)") > $LG/mkrun.txt 2>&1 || stop "P3 rp-mkrun (see logs/mkrun.txt)"
  (cd $M && ./bin/tbound-run.exe plan --config run.json > logs/plan.txt 2> logs/plan.err) || { mv $LG/plan.txt $LG/plan.failed.txt; stop "P3 plan (see logs/plan.err)"; }
fi
diff <(grep -E '^(units|subset|route_complete|quota_profile|configuration|role) ' $LG/plan-provisional.txt) <(grep -E '^(units|subset|route_complete|quota_profile|configuration|role) ' $LG/plan.txt) > $LG/plan-compare.txt || stop "P3: plan unit lines differ from the provisional plan"
grep -qx 'units 123' $LG/plan.txt || stop "P3: plan is not 123 units"
say "P3 OK: $(grep -E '^(plan_digest|units) ' $LG/plan.txt | tr '\n' ' ')"

# P4 RA-3 key and RA-11 start
if ! grep -q '^RA-3 OK' $LG/RA-3-key.txt 2>/dev/null; then
  KF=$(cat $B/KEYFILE 2>/dev/null); [ -n "$KF" ] && [ -s "$KF" ] || stop "P4: the key file named in KEYFILE is missing (a new secret card is needed)"
  say "P4 RA-3"; bash $T/ra-key.sh "$KF" > $LG/ra-key.console.txt 2>&1
  [ ! -e "$KF" ] || say "WARNING: the key file still exists after ra-key.sh"
  grep -q '^RA-3 OK' $LG/RA-3-key.txt 2>/dev/null || stop "P4 RA-3 (see logs/RA-3-key.txt; the key file is deleted, a failed install needs a new card)"
fi
grep -q 'key file deleted' $LG/RA-3-key.txt || stop "P4: RA-3-key.txt does not record the key file's deletion"
if [ ! -e $LG/RA-11-done.txt ]; then
  say "P4 RA-11"; bash $T/ra-svc.sh 1 > $LG/ra-svc.console.txt 2>&1 || stop "P4 RA-11 (see logs/RA-11-pass1.*)"
fi
say "P4 OK: $(head -1 $LG/RA-3-key.txt | cut -c1-80) / $(cat $LG/RA-11-done.txt)"

# P5 the F36 study genesis head
if ! grep -q '^export RP_STUDY_GENESIS_HEAD=' $T/common.sh; then
  [ -e $LG/usd-ledger.g0 ] || bash $T/ledger-copy.sh g0 > $LG/eval.g0.txt 2>&1
  [ -s $LG/usd-ledger.g0 ] || stop "P5: no genesis ledger copy"
  H=$(py -3 -I - "$(c $LG/usd-ledger.g0)" <<'PY'
import hashlib, json, sys
lines = [l for l in open(sys.argv[1], "rb").read().split(b"\n") if l.strip()]
g = json.loads(lines[0])
assert len(lines) == 1, f"{len(lines)} records: the pilot ledger must be at genesis before c00"
assert g.get("kind") == "genesis" and g.get("cap") == 9866649 and g.get("ledger") == "tbound-h1-research", g
h = hashlib.sha256(lines[0]).hexdigest()
assert h != "bea5ce0633c93ee4905916e04c047813bd08bed9d776b295868a7b6776ccf93d", "the F35 study genesis"
print(h)
PY
) || stop "P5: the genesis copy is not the F36 study genesis at cap 9866649 (see logs/usd-ledger.g0)"
  printf '%s\n' "export RP_STUDY_GENESIS_HEAD=$H   # F36 study genesis (sha256 of ledger record 1, logs/usd-ledger.g0; RP.derived.md restart step 2)" >> $T/common.sh
fi
. $T/common.sh
RQ0=$LG/requests.g0.jsonl; [ -e $RQ0 ] || stop "P5: no request journal copy g0"
if [ ! -e $J ]; then   # before the first unit only; once units ran, every chunk's ledger copy is checked by rp-eval instead
  py -3 -I "$(c $T/rp-eval.py)" "$(c $J)" "$(c $LG/usd-ledger.g0)" "$(c $RQ0)" "$(c $AB)" > $LG/eval.g0.check.txt 2>&1 || stop "P5: rp-eval on the genesis copy fired (see logs/eval.g0.check.txt)"
fi
py -3 -I "$(c $T/selfcheck-accounted.py)" > $LG/selfcheck.txt 2>&1; grep -q '^SELFCHECK_OK' $LG/selfcheck.txt || stop "P5: selfcheck (see logs/selfcheck.txt)"
say "P5 OK: genesis head ${RP_STUDY_GENESIS_HEAD:0:16}…, rp-eval clean, $(grep '^SELFCHECK_OK' $LG/selfcheck.txt)"

ndone() { [ -e $J ] || { echo 0; return; }; grep -c '"kind":"done"' $J || true; }
window() {   # <label>: the guest journal since 60 s before the chunk start; fails on an ssh error or an empty window
  local since; since=$(date -u -d "$(cat $M/runs/$1.start) - 60 seconds" '+%Y-%m-%d %H:%M:%S') || return 1
  G "journalctl --since '$since UTC' --no-pager -o short-iso" > $M/diag/journal.$1.raw || return 1
  tr -d '\r' < $M/diag/journal.$1.raw > $M/diag/journal.$1.txt; rm -f $M/diag/journal.$1.raw
  [ -s $M/diag/journal.$1.txt ]; }
chunk_v() { py -3 -I -c "import json,sys; print(sum(1 for r in map(json.loads, open(sys.argv[1],encoding='utf-8')) if r.get('kind')=='done' and '|V|' in r['step_id'] and int(sys.argv[2]) <= r['index'] < int(sys.argv[3])))" "$(c $J)" "$1" "$2"; }
gate() {   # <label> <first index> <end index>: decide on an rp-eval fire of this chunk; any line not exempted stops
  local label=$1 lo=$2 hi=$3 f bad=0 nrule
  grep -q 'Traceback' $LG/eval.$label.txt && { say "rp-eval crashed at $label"; return 1; }
  nrule=$(grep -c '^STOP RULE: ' $LG/eval.$label.txt); [ "$nrule" -ge 1 ] || { say "rp-eval exited non-zero at $label without a STOP RULE line"; return 1; }
  while IFS= read -r f; do
    case "$f" in
      *" uUSD above the US\$3 margin") grep -q 'NOTE US\$3 point' $S || say "NOTE US\$3 point: $f (owner: status note, keep going)";;
      "V unit task fail at "*" (a forwarder refusal is not excluded)")
        step=${f#V unit task fail at }; step=${step% (a forwarder refusal is not excluded)}
        grep -qxF "$step" $LG/v-task-report.txt 2>/dev/null && continue
        [ "$label" != c09 ] && [ "$step" != "$(cat $LG/first-v-step.txt 2>/dev/null)" ] || { say "rp-eval: the first V unit's task failed: $f"; bad=1; continue; }
        local si; si=$(py -3 -I -c "import json,sys; print(*[r['index'] for r in map(json.loads, open(sys.argv[1],encoding='utf-8')) if r.get('kind')=='done' and r.get('step_id')==sys.argv[2]])" "$(c $J)" "$step")
        [[ $si =~ ^[0-9]+$ ]] && [ $si -gt 57 ] && [ $si -ge $lo ] && [ $si -lt $hi ] || { say "V task failure outside this chunk or at or below index 57 (index '$si', chunk $lo..$((hi - 1))): $f"; bad=1; continue; }
        local nv; nv=$(chunk_v $lo $hi)
        [ -e $M/diag/journal.$label.txt ] || window $label || { say "no guest journal window for $label: $f"; bad=1; continue; }
        if py -3 -I "$(c $T/vcheck.py)" "$(c $M/diag/journal.$label.txt)" > $LG/vcheck.$label.txt 2>&1 \
           && ! grep -q 'V-ALLOWANCE-END' $LG/vcheck.$label.txt \
           && [ "$(sed -n 's/^V containers: \([0-9]*\) .*/\1/p' $LG/vcheck.$label.txt)" -ge "$nv" ] && [ "$nv" -ge 1 ]; then
          echo "$step" >> $LG/v-task-report.txt; say "REPORT: $f; vcheck clean for the chunk's $nv V unit(s) (Pi ended normally, no allowance refusal), reported, not a stop"
        else say "V task failure at $label without a clean vcheck (see logs/vcheck.$label.txt): $f"; bad=1; fi;;
      "tokens above 5x F32 for "*)   # owner 2026-12-03: report-only for the rest of the pilot; every spend rule stays a stop
        echo "$(date -u +%FT%TZ) $label: $f" >> $LG/token-rule-reports.txt; say "TOKEN-RULE report-only (owner 2026-12-03): $f";;
      *) say "rp-eval: $f"; bad=1;;
    esac
  done < <(sed -n 's/^STOP RULE: //p' $LG/eval.$label.txt)
  return $bad
}
sudo_narrowed() { local s; s=$(G 'sudo -n true 2>&1; echo rc=$?' | tr -d '\r'); [[ $s == *"a password is required"* && $s == *"rc=1" ]]; }
chunk() {   # <label> <steps>
  local label=$1 n=$2 rc lo
  if [ -e $LG/chunk-ok.$label ]; then say "$label accepted earlier (resume): $(head -1 $LG/chunk-ok.$label)"; return 0; fi
  [ ! -e $M/runs/$label.txt ] || stop "$label ran but was not accepted: resolve it by hand, then write logs/chunk-ok.$label with the reason"
  sudo_narrowed || stop "session sudo is not narrowed before $label"
  lo=$(ndone)
  bash $T/run-chunks.sh $label:$n; rc=$?
  sudo_narrowed || stop "session sudo is not narrowed after $label (see logs/sudo-close.txt)"
  case $rc in
    0) ;;
    4) gate $label $lo $((lo + n)) || stop "rp-eval stop rule at $label (see logs/eval.$label.txt)";;
    *) stop "run-chunks $label rc $rc (see runs/chunks.status, runs/$label.txt; an UNKNOWN unit: outage abandon or ceiling go per RP.derived.md)";;
  esac
  sp=$(sed -n 's/.*spent \([0-9]*\) uUSD (settled.*/\1/p' $LG/eval.$label.txt | head -1)
  [[ $sp =~ ^[0-9]+$ ]] || stop "no spent line in logs/eval.$label.txt"
  total=$(( F35_BOOKED + sp ))
  [ $total -lt $TOTAL ] || stop "the study total $total uUSD reached US\$10"
  echo "accepted $(date -u +%FT%TZ): done $(ndone), F36 spent $sp, study total $total" > $LG/chunk-ok.$label
  say "$label OK: done $(ndone), study total booked $total uUSD (F35 $F35_BOOKED + F36 $sp)"
}

to() {   # <base label> <target done count>: chunks <base>, <base>.1, ... until the done count reaches the target. A chunk cut short by
          # an UNKNOWN that was recovered by hand under the owner's rules (its chunk-ok written) is finished under the next sub-label.
  local base=$1 target=$2 label=$1 k=0 d
  while d=$(ndone); [ "$d" -lt "$target" ]; do
    if [ -e $LG/chunk-ok.$label ]; then k=$((k + 1)); label=$base.$k; continue; fi
    chunk $label $((target - d))
    echo $label > $LG/last-chunk-label
  done
}

to c00 1
if [ ! -e $LG/unit-check.0.txt ]; then
  py -3 -I "$(c $T/unit-check.py)" "$(c $J)" 0 "$(c $LG/usd-ledger.g0)" "$(c $LG/usd-ledger.c00)" > $LG/unit-check.0.txt 2>&1 || { mv $LG/unit-check.0.txt $LG/unit-check.0.failed.txt; stop "index 0 check (see logs/unit-check.0.failed.txt)"; }
fi
say "index 0: $(grep -E '^(ledger|index)' $LG/unit-check.0.txt | tr '\n' ' ' | cut -c1-240)"
to c01 5; to c02 10; to c03 15; to c04 25; to c05 35; to c06 45; to c07 55; to c08 57
if [ ! -e $LG/chunk-ok.c09 ]; then   # before the first V unit only (a resume after c09 skips these)
  [ "$(ndone)" = 57 ] || stop "done count $(ndone) before the first V unit, want 57"
  [ "$(chunk_v 0 57)" = 0 ] || stop "a V unit ran before index 57: the plan order is not the one RP.md assumes"
  [ -e $LG/pre-c09-label ] || cp $LG/last-chunk-label $LG/pre-c09-label
fi
to c09 58
py -3 -I -c "import json,sys; d=[r for r in map(json.loads, open(sys.argv[1],encoding='utf-8')) if r.get('kind')=='done' and r.get('index')==57]; assert len(d)==1 and '|V|' in d[0]['step_id'], 'index 57 is not a V step'; open(sys.argv[2],'w').write(d[0]['step_id']+'\n')" "$(c $J)" "$(c $LG/first-v-step.txt)" || stop "index 57 is not the first V unit"
if [ ! -e $LG/unit-check.57.txt ]; then
  [ -e $M/diag/journal.c09.txt ] || window c09 || stop "no guest journal window for index 57"
  py -3 -I "$(c $T/unit-check.py)" "$(c $J)" 57 "$(c $LG/usd-ledger.$(cat $LG/pre-c09-label))" "$(c $LG/usd-ledger.c09)" "$(c $M/diag/journal.c09.txt)" > $LG/unit-check.57.txt 2>&1 || { mv $LG/unit-check.57.txt $LG/unit-check.57.failed.txt; stop "first V unit check (see logs/unit-check.57.failed.txt)"; }
fi
say "index 57 (first V): $(grep -E '^(V window|vcheck|ledger)' $LG/unit-check.57.txt | tr '\n' ' ' | cut -c1-260)"
to c10 68; to c11 78; to c12 88; to c13 98; to c14 108; to c15 118; to c16 123
[ "$(ndone)" = 123 ] || stop "done count $(ndone) after the last chunk, want 123"
say "PILOT_UNITS_DONE: 123 units; RA-12, the report, caps, the export and the projection follow"
