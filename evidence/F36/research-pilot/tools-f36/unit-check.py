"""unit-check.py <runner journal> <index> <ledger copy before> <ledger copy after> [<guest journal window>]: RP.md's inspection of a single
unit, automated for the F36 research pilot (owner 2026-12-02: run straight through; a failed check stops). Used for index 0 (the first
governed unit) and index 57 (the first V unit). Fails (exit 1) unless:
  - the runner journal has exactly one done record for <index>, without setup_failure or exec_error, with E01 verified, route complete,
    evidence_loss none; a V unit also needs task pass (RP.md first-V rule);
  - the ledger copy after extends the copy before record for record (same lines, then new ones), and the new records reserve at least
    one unit, every new unit settles, and no new record is uncertain or an overage;
  - for a V unit: the new research-call/ reservations are at least the V container's assistant turns (RP.md, corrected 2026-11-27),
    counted from the guest journal window ("type":"message_end" with role assistant), exactly one V container in the window, at least
    one turn, and vcheck.py's rule (Pi's own stop reasons) passes.
Reads ids, states, amounts and event types only; prints no task or case text."""
import json
import re
import subprocess
import sys
import os

jpath, idx, before, after = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
window = sys.argv[5] if len(sys.argv) > 5 else None
fails = []
recs = [json.loads(l) for l in open(jpath, encoding="utf-8") if l.strip()]
done = [r for r in recs if r.get("kind") == "done" and r.get("index") == idx]
if len(done) != 1:
    print(f"FAIL: {len(done)} done records for index {idx}"); sys.exit(1)
d = done[0]; o = d.get("outcome") or {}; is_v = "|V|" in d["step_id"]
for f in ("setup_failure", "exec_error"):
    if d.get(f):
        fails.append(f"{f} at index {idx}")
if (o.get("e01") or {}).get("verified") is not True:
    fails.append("E01 not verified")
if (o.get("route") or {}).get("complete") is not True:
    fails.append("route not complete")
if o.get("evidence_loss") not in (None, "none"):
    fails.append(f"evidence loss {o.get('evidence_loss')}")
if is_v and o.get("task") != "pass":
    fails.append(f"V task {o.get('task')} (RP.md first-V rule: a forwarder refusal is not excluded)")
m = o.get("metrics") or {}
print(f"index {idx} step {d['step_id'].split('|')[1]}|{d['step_id'].split('|')[2]}: task {o.get('task')}, e01 {(o.get('e01') or {}).get('verified')}, "
      f"route {(o.get('route') or {}).get('complete')}, evidence_loss {o.get('evidence_loss')}, tokens {m.get('in_tokens')}/{m.get('out_tokens')}, "
      f"tool calls {m.get('tool_calls')}, retries {m.get('retries')}")

lb = open(before, "rb").read().split(b"\n") if before != "none" else []
la = open(after, "rb").read().split(b"\n")
lb = [x for x in lb if x.strip()]; la = [x for x in la if x.strip()]
if la[:len(lb)] != lb:
    fails.append("the ledger copy after does not extend the copy before")
new = [json.loads(x) for x in la[len(lb):]]
if before == "none":
    new = [r for r in new if r.get("kind") != "genesis"]
units, kinds = {}, {}
for r in new:
    k, u = r.get("kind"), r.get("unit")
    kinds[k] = kinds.get(k, 0) + 1
    if k == "reserve":
        units[u] = "open"
    elif k == "settle":
        units[u] = "settled" if u in units else "settled-unknown"
    elif k in ("uncertain", "overage"):
        fails.append(f"new ledger record {k} ({u})")
    else:
        fails.append(f"unexpected new ledger record kind {k}")
res = [u for u in units if u.startswith("research-call/")]
print(f"ledger: {len(new)} new records {kinds}; units {len(units)} (research-call {len(res)}); states {sorted(set(units.values()))}")
if not units:
    fails.append("no new reservation")
if any(s != "settled" for s in units.values()):
    fails.append("a new unit is not settled exactly once after its reservation")
if is_v:
    if window is None:
        fails.append("V unit: no guest journal window given")
    else:
        conts, turns = set(), 0
        for line in open(window, encoding="utf-8", errors="replace"):
            mm = re.match(r"^\S+ \S+ (tbound-v-[0-9a-f]+)(?:\[\d+\])?: ", line)
            if mm:
                conts.add(mm.group(1))
                turns += len(re.findall(r'"type":"message_end","message":\{"role":"assistant"', line))
        print(f"V window: {len(conts)} container(s), {turns} assistant turn(s), {len(res)} research-call reservation(s)")
        if len(conts) != 1:
            fails.append(f"{len(conts)} V containers in the window, want 1")
        if turns < 1:
            fails.append("no assistant turn counted in the V container journal")
        if len(res) < turns:
            fails.append(f"research-call reservations {len(res)} < assistant turns {turns} (a refused request)")
        vc = subprocess.run([sys.executable, "-I", os.path.join(os.path.dirname(os.path.abspath(__file__)), "vcheck.py"), window], capture_output=True, text=True)
        print("vcheck:", vc.stdout.strip().splitlines()[-1] if vc.stdout.strip() else vc.stderr.strip()[:200])
        if vc.returncode != 0:
            fails.append("vcheck fired (Pi session without a normal end)")
for f in fails:
    print("FAIL:", f)
print("UNIT_OK" if not fails else "UNIT_FAIL")
sys.exit(1 if fails else 0)
