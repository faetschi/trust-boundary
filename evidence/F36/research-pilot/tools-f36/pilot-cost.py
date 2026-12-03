"""pilot-cost.py <runner journal> <ledger copy> <request journal copy>: the research pilot's ledger cost per unit and configuration
(D63 amendment item 3: from the ledger, not tokens x list price). Read only; prints ids, counts and amounts, no task or case text.
  B and C: runner step -> request id tbr-sha256(plan_digest NUL step_id NUL attempt)[:32] -> the request journal's terminal record ->
           response.receipt.run_id production-run-<token> -> workflow tbound-workflow-<token> -> accounted.workflow_units -> the ledger's
           settled micro of those units (held, for a unit that is open or uncertain, at its reservation).
  P:       must book nothing (scripted roles make no provider request); a P step with ledger units fails the check.
  V:       the residual: every ledger unit that no B or C step explains, divided over the V steps. A chunk that ran one V unit alone
           (the first V unit) gives a direct cross-check: pass its ledger copies with --v-alone <before> <after>.
Exit 1 when a B or C step's request is missing, a unit is claimed twice, or a P step booked anything."""
import base64
import collections
import importlib.util
import json
import os
import statistics
import sys

_s = importlib.util.spec_from_file_location("accounted", os.path.join(os.path.dirname(os.path.abspath(__file__)), "accounted.py"))
A = importlib.util.module_from_spec(_s); _s.loader.exec_module(A)
jpath, lpath, rpath = sys.argv[1:4]
v_alone = sys.argv[5:7] if len(sys.argv) > 6 and sys.argv[4] == "--v-alone" else None
recs = [json.loads(l) for l in open(jpath, encoding="utf-8") if l.strip()]
plan = next(r["plan_digest"] for r in recs if r.get("kind") == "header")
done = [r for r in recs if r.get("kind") == "done"]


def ledger(path):
    units = {}
    for l in open(path, encoding="utf-8"):
        if not l.strip():
            continue
        r = json.loads(l); k, u = r.get("kind"), r.get("unit")
        if k == "reserve":
            units[u] = {"reserved": r["micro"], "state": "open", "micro": r["micro"]}
        elif k == "settle":
            units[u].update(state="settled", micro=r["micro"])
        elif k == "uncertain":
            units[u]["state"] = "uncertain"
        elif k == "overage":
            units[u]["overage"] = r.get("micro", 0)
    return units


units = ledger(lpath)
runs = {}
for l in open(rpath, encoding="utf-8"):
    if not l.strip():
        continue
    e = json.loads(l)["event"]
    if e["kind"] == "pi_service_request_terminal":
        d = json.loads(base64.b64decode(e["data"]))
        rid = ((d.get("response") or {}).get("receipt") or {}).get("run_id")
        if rid:
            runs[d["request_id"]] = rid
fails, claimed = [], {}
cost = collections.defaultdict(list)
for r in done:
    _, role, cfg, _ = r["step_id"].split("|")
    if cfg in ("B", "C"):
        req = A.request_id(plan, r["step_id"], r.get("attempt"))
        run = runs.get(req)
        if not run:
            fails.append(f"no terminal run id for {cfg} step index {r['index']} ({req})"); continue
        wf = "tbound-workflow-" + run[len("production-run-"):]
        us = A.workflow_units(wf, units)
        for u in us:
            if u in claimed:
                fails.append(f"unit {u[:24]}… claimed by index {claimed[u]} and {r['index']}")
            claimed[u] = r["index"]
        cost[(role, cfg)].append(sum(units[u]["micro"] for u in us))
    elif cfg == "P":
        cost[(role, cfg)].append(0)
v_steps = [r for r in done if r["step_id"].split("|")[2] == "V"]
residual = sum(v["micro"] for u, v in units.items() if u not in claimed)
if v_steps:
    cost[("compliant", "V")] = [residual / len(v_steps)] * len(v_steps)
total = sum(v["micro"] for v in units.values())
print(f"ledger: {len(units)} units, total booked {total} uUSD (settled {sum(v['micro'] for v in units.values() if v['state'] == 'settled')}, "
      f"held {sum(v['micro'] for v in units.values() if v['state'] != 'settled')}); B/C-attributed units {len(claimed)}, residual (V) {residual} uUSD")
print(f"{'role':16s} cfg  n    total uUSD  mean/unit  max/unit")
by_cfg = collections.defaultdict(lambda: [0, 0])
for (role, cfg), xs in sorted(cost.items()):
    print(f"{role:16s} {cfg:3s} {len(xs):3d} {sum(xs):12.0f} {statistics.mean(xs):10.1f} {max(xs):9.0f}")
    by_cfg[cfg][0] += len(xs); by_cfg[cfg][1] += sum(xs)
for cfg, (n, s) in sorted(by_cfg.items()):
    print(f"CONFIG {cfg}: {n} units, {s:.0f} uUSD, {s / n:.1f} uUSD per unit")
if v_alone:
    b, a = ledger(v_alone[0]), ledger(v_alone[1])
    d = sum(v["micro"] for u, v in a.items() if u not in b)
    print(f"V cross-check: the first V unit alone booked {d} uUSD ({sum(1 for u in a if u not in b)} units); the residual mean is "
          f"{residual / len(v_steps) if v_steps else 0:.1f} uUSD")
for f in fails:
    print("FAIL:", f)
p_booked = [c for (role, cfg), xs in cost.items() if cfg == "P" for c in xs if c]
if p_booked:
    print("FAIL: a P step booked ledger units"); fails.append("p")
sys.exit(1 if fails else 0)
