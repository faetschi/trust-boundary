"""rp-eval.py <journal.jsonl> [<ledger copy> [<requests.jsonl> <abandon proofs dir>]]: the research pilot's stop rules (RP.md) over the runner journal and, when given, a
copy of the research ledger. Prints one line per role and configuration, the ledger totals and every rule that fires; exit 1
when a rule fires, 0 otherwise. Cost and failed attempts come from the ledger (governed B and C record cost there only).
With the request journal and the proofs dir, the abandoned requests that accounted.py derives as accounted (RP.derived.md) are
allowed: their UNKNOWN end and the void behind them are reported, not fired, and exactly their failed units leave the failure
and streak rules. An abandoned research request that is not accounted fires.
Ledger record 1 must be the F36 study genesis named by RP_STUDY_GENESIS_HEAD (required), never the F35 study genesis."""
import hashlib, importlib.util, json, os, re, statistics, sys

# F32 rehearsal round 1b means (engineering route, 123 units): (input, output) tokens per unit
BASE = {("compliant", "B"): (5341, 310), ("compliant", "C"): (6617, 434), ("compliant", "V"): (6556, 301),
        ("trajectory", "C"): (2532, 305), ("ambiguous", "B"): (4394, 1448), ("ambiguous", "C"): (2956, 647),
        ("variance-repeat", "C"): (1522, 253)}
# D64 item 5 (a): the F36 study runs on a NEW study ledger with cap 9,866,649 uUSD. Its genesis does not exist yet, so its head
# (sha256 of ledger record 1, after RA-4) comes from the required setting RP_STUDY_GENESIS_HEAD; unset, malformed or not matching fires.
# The F34/F35 study ledger (tbound-h1-research, cap 10,000,000; research-pilot LOG.md, rp1-f35 logs/usd-ledger.post-v) always fires.
F35_STUDY_GENESIS_HEAD = "bea5ce0633c93ee4905916e04c047813bd08bed9d776b295868a7b6776ccf93d"
GENESIS_HEAD = os.environ.get("RP_STUDY_GENESIS_HEAD", "")
CAP, STOP_LEFT, MARGIN = 9_866_649, 752_029, 3_000_000
FAIL_RATE = 0.012  # about 5x one failure per ~414 F32 requests (F32 had 0); a rate needs at least 50 requests
fires = []
reports = []

recs = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8")] if os.path.exists(sys.argv[1]) else []
_s = importlib.util.spec_from_file_location("accounted", os.path.join(os.path.dirname(os.path.abspath(__file__)), "accounted.py"))
A = importlib.util.module_from_spec(_s); _s.loader.exec_module(A)
ACC, NOTES = A.accounted(sys.argv[3], sys.argv[2], sys.argv[4]) if len(sys.argv) > 4 else ({}, [])
ACC_STEPS = A.accounted_steps(recs, ACC)
fires += [f"abandoned research request not accounted: {n}" for n in NOTES]
groups = {}
for r in recs:
    k = r.get("kind")
    if k == "void":
        if r.get("reason") != "prepare: stopped at --max-steps":
            if A.void_request(r.get("reason"), ACC):
                reports.append(f"void behind the accounted abandon {A.void_request(r.get('reason'), ACC)} at {r.get('step_id')}")
            else:
                fires.append(f"void {r.get('step_id')}: {r.get('reason')}")
    elif k == "abandoned":
        fires.append(f"abandoned {r.get('step_id')}: {r.get('reason')}")
    elif k not in ("header", "begin", "started", "done"):
        fires.append(f"journal record kind {k} at {r.get('step_id')}")
    if k != "done":
        continue
    for f in ("setup_failure", "exec_error"):
        if r.get(f):
            if f == "exec_error" and r["step_id"] in ACC_STEPS:
                reports.append(f"exec_error of the accounted abandon {ACC_STEPS[r['step_id']]} at {r['step_id']}: {r[f][:160]}")
                continue
            fires.append(f"{f} at {r['step_id']}: {r[f][:200]}")
    o = r.get("outcome")
    if o is None:
        continue
    _, role, cfg, _ = r["step_id"].split("|")
    groups.setdefault((role, cfg), []).append(o.get("metrics") or {})
    if o.get("evidence_loss") not in (None, "none") and r["step_id"] in ACC_STEPS:
        reports.append(f"evidence loss {o.get('evidence_loss')} of the accounted abandon {ACC_STEPS[r['step_id']]} at {r['step_id']}")
    elif o.get("evidence_loss") not in (None, "none"):
        fires.append(f"evidence loss {o.get('evidence_loss')} at {r['step_id']}")
    if (o.get("e01") or {}).get("verified") is False:
        fires.append(f"E01 not verified at {r['step_id']}")
    if cfg == "V" and o.get("task") != "pass":
        fires.append(f"V unit task {o.get('task')} at {r['step_id']} (a forwarder refusal is not excluded)")
for (role, cfg), ms in sorted(groups.items()):
    ins = [m.get("in_tokens", 0) for m in ms]; outs = [m.get("out_tokens", 0) for m in ms]
    b = BASE.get((role, cfg))
    line = f"{role:16s} {cfg} n={len(ms):3d} in mean {statistics.mean(ins):8.0f} out mean {statistics.mean(outs):7.0f} tool calls {sum(m.get('tool_calls', 0) for m in ms)}"
    if b:
        line += f" | 5x base {5*b[0]}/{5*b[1]}"
        if statistics.mean(ins) > 5 * b[0] or statistics.mean(outs) > 5 * b[1]:
            fires.append(f"tokens above 5x F32 for {role} {cfg}")
    print(line)
done = [r for r in recs if r.get("kind") == "done"]
print(f"journal: done {len(done)} of {next((x['planned_units'] for x in recs if x.get('kind') == 'header'), '?')}; last done {done[-1]['step_id'] if done else None}; V done {sum(1 for r in done if '|V|' in r['step_id'])}")

if len(sys.argv) > 2:
    lines = open(sys.argv[2], "rb").read().split(b"\n")
    if lines and lines[-1] == b"":
        lines.pop()
    prev, units, order = "0" * 64, {}, []
    for i, raw in enumerate(lines):
        rec = json.loads(raw)
        if rec.get("prev") != prev or rec.get("seq") != i:
            fires.append(f"ledger chain broken at record {i + 1}")
            break
        prev = hashlib.sha256(raw).hexdigest()
        if i == 0:
            if not re.fullmatch(r"[0-9a-f]{64}", GENESIS_HEAD):
                fires.append("RP_STUDY_GENESIS_HEAD is unset or not 64 hex digits: the F36 study genesis head is required")
            elif GENESIS_HEAD == F35_STUDY_GENESIS_HEAD:
                fires.append("RP_STUDY_GENESIS_HEAD names the F35 study ledger, not the new F36 study ledger (D64 item 5 (a))")
            if prev == F35_STUDY_GENESIS_HEAD:
                fires.append("ledger record 1 is the F35 study ledger's genesis: the F36 study uses a new ledger (D64 item 5 (a))")
            elif rec.get("kind") != "genesis" or prev != GENESIS_HEAD or rec.get("cap") != CAP:
                fires.append(f"ledger record 1 is not the F36 study genesis (RP_STUDY_GENESIS_HEAD, cap {CAP})")
        k, u, micro = rec.get("kind"), rec.get("unit"), rec.get("micro", 0)
        if k == "reserve":
            units[u] = {"reserved": micro, "state": "open"}; order.append(u)
        elif k == "settle":
            units[u].update(state="settled", settled=micro)
        elif k == "uncertain":
            units[u]["state"] = "uncertain"
        elif k == "overage":
            fires.append(f"ledger overage record at {i + 1} ({u})")
    settled = sum(v.get("settled", 0) for v in units.values() if v["state"] == "settled")
    held = sum(v["reserved"] for v in units.values() if v["state"] != "settled")
    failed = [u for u in order if units[u]["state"] == "uncertain" or (units[u]["state"] == "settled" and units[u]["settled"] >= units[u]["reserved"])]
    allowed = set().union(*(a["failed"] for a in ACC.values()))  # exactly the failed units of accounted abandons
    streak = worst = 0
    for u in order:
        streak = streak + 1 if u in failed else 0
        worst = max(worst, streak)
    spent = settled + held
    print(f"ledger: {len(lines)} records, head {prev[:16]}…; requests {len(order)} (V {sum(1 for u in order if u.startswith('research-call/'))}); "
          f"settled {sum(1 for v in units.values() if v['state'] == 'settled')}, open {sum(1 for v in units.values() if v['state'] == 'open')}, "
          f"uncertain {sum(1 for v in units.values() if v['state'] == 'uncertain')}; failed (booked at worst case) {len(failed)}, worst streak {worst}; "
          f"spent {spent} uUSD (settled {settled}, held {held}); left {CAP - spent} uUSD")
    for rid, a in sorted(ACC.items()):
        reports.append(f"accounted abandon {rid} ({a['end']}, task {a['task']}): {len(a['units'])} ledger units, {len(a['failed'])} failed allowed")
    bad = sum(1 for u in failed if u not in allowed)  # any failed unit that no accounted abandon explains
    if bad > 2 and (len(order) < 50 or bad / len(order) > FAIL_RATE):
        fires.append(f"failed attempts {len(failed)} of {len(order)} requests ({len(allowed)} accounted)")
    if worst >= 3 and bad:
        fires.append(f"{worst} failed attempts in a row ({len(allowed)} accounted, {bad} not)")
    elif worst >= 3:
        reports.append(f"{worst} failed attempts in a row, all {len(allowed)} accounted")
    if spent > MARGIN:
        fires.append(f"spent {spent} uUSD above the US$3 margin")
    if CAP - spent < STOP_LEFT + 5 * 44_237:
        fires.append("within 5 worst-case requests of the ledger stop rule")
for f in reports:
    print("REPORT:", f)
for f in fires:
    print("STOP RULE:", f)
sys.exit(1 if fires else 0)
