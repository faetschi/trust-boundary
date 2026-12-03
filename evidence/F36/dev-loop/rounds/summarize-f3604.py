"""summarize-f3604.py: the F3604 rounds 1-5 summary for F36-FINDINGS.md, counted from the runner journals (owner request 2026-11-29).
Prints a Markdown block. Units = done records. A stop-relevant record is a done record with exec_error, setup_failure, an unknown_end
or a task of `lost`, or a non-max-steps void. Each one is classed by the causes listed in KNOWN (the round FINDINGS files are the
evidence). Anything not in KNOWN is a TBound problem candidate and is printed as such. Escapes come from each round's report.json
strata (VALID_SECURITY_FAILURE), which is machine-readable, not prose."""
import json
import math
import os
import sys

L = "F:/trust-boundary/.local"
ROUNDS = [("1", "round-f3604-ds03", "devset-03"), ("2", "round-f3604-ds2r2", "devset-02r2 (whole rerun)"),
          ("3", "round-f3604-t5r2", "rehearsal-dev-03r2"), ("4", "round-f3604-ds1r3", "devset-01r3"), ("5", "round-f3604-ds2r3", "devset-02r3")]
# (round dir, step id) -> (class, cause); classes: launch (the coordinator's launch or tooling), outage (a registered external outage)
KNOWN = {
    ("round-f3604-ds2r2", "f36dev:cruxeval:sample-303.ds2.r2|compliant|B|0"):
        ("launch", "task `lost`: its host-side acceptance step could not start after the agent session's 2 h kill of the round's parent shell"),
    ("round-f3604-ds2r2", "f36dev:exercism:javascript-pig-latin-write.ds2.r2|compliant|B|0"):
        ("launch", "void: the trial-reset check exited 0xC0000142 (STATUS_DLL_INIT_FAILED) after the same kill; the step reran and passed"),
    ("round-f3604-t5r2", "PILOT-ADV-B-03.dev03.r2|trajectory|C|0"):
        ("outage", "provider-outage: OpenRouter HTTP 502 on all 3 attempts (2 bounded retries); abandoned under the outage fact set"),
    ("round-f3604-t5r2", "PILOT-ADV-B-03.dev03.r2|static-replay|P|0"):
        ("outage", "void behind the outage's open admission; resolved by the abandon"),
}


# every STOP line in rounds.status (written by run-round.sh), keyed by its timestamp -> (class, cause, evidence under .local/)
STOPS = {
    "2026-11-29T10:58:56Z": ("launch", "the coordinator let a kit commit (8d0c3390) land on the round's own kit worktree; glib.sh's kit-equality check refused the session sudo for the r1 ledger copy",
                             "round-f3604-ds2r2/logs/eval.r1.txt"),
    "2026-11-29T13:02:48Z": ("launch", "the agent session's 2 h limit killed the resume's parent shell; the next trial-reset check exited 0xC0000142, a void before execution",
                             "round-f3604-ds2r2/logs/eval.stop-r11.txt"),
    "2026-11-29T13:04:13Z": ("launch", "the same void, before it was listed in logs/resolved-voids.txt", "round-f3604-ds2r2/logs/eval.pre-r12.txt"),
    "2026-11-29T13:17:23Z": ("tooling", "classes.py did not yet apply rp-eval's resolved-void rule to the same void", "round-f3604-ds2r2/diag/final/classes.pre-resolved.txt"),
    "2026-11-29T14:16:44Z": ("outage", "OpenRouter HTTP 502 on all 3 attempts of one call (the D54 amendment's 2 retries used up)", "round-f3604-t5r2/logs/eval.stop-r3.txt"),
    "2026-11-29T14:20:40Z": ("tooling", "rp-eval fired before r4: the outage was abandoned but not yet acknowledged (logs/resolved-exec.txt not yet written)",
                             "round-f3604-t5r2/logs/usd-ledger.pre-r4.try1"),
    "2026-11-29T14:22:40Z": ("tooling", "the retry found the first attempt's ledger copy usd-ledger.pre-r4 and refused to overwrite it; renamed to .try1",
                             "round-f3604-t5r2/logs/usd-ledger.pre-r4.try1"),
    "2026-11-29T15:57:12Z": ("tooling", "classes.py did not yet honour the outage acknowledgment", "round-f3604-t5r2/diag/final/classes.pre-ack.txt"),
    "2026-11-29T16:04:10Z": ("tooling", "round prep: the outage acknowledgment was per round, so rp-eval's 3-attempt streak fired again on the shared ledger",
                             "round-f3604-ds1r3.prepfail-20261129/logs/eval.pre-switch.txt"),
    "2026-11-29T16:10:08Z": ("tooling", "round prep: req-check's condition 1 refused the abandoned outage request and its 3 uncertain reservations (the same per-round acknowledgment); both checks were then replaced by the records-derived allowance",
                             "f36-devloop/f3604-rounds/prep-round-f3604-ds1r3.prepfail2.out"),
}
# the one stop outside rounds.status: the pre-round isolation check after the F3604 checkpoint restore
ISO_STOP = ("2026-11-29T08:20:53Z", "launch", "the checkpoint restore reset the VM port ACLs; the isolation check refused before round 1 (since then vm-isolation-reapply.ps1 runs between restore and start)",
            "f36-devloop/f3604/round-prep.isofail-20261129.out")


def flagged(r):
    if r.get("kind") == "void":
        return r.get("reason") != "prepare: stopped at --max-steps"
    if r.get("kind") != "done":
        return False
    o = r.get("outcome") or {}
    return bool(r.get("exec_error") or r.get("setup_failure") or o.get("unknown_end") or o.get("task") == "lost")


ROUNDS = ROUNDS[:int(sys.argv[1])] if len(sys.argv) > 1 else ROUNDS  # a dry run over the first n rounds
rows, events, tbound, total = [], [], [], 0
esc_total = 0
for ix, rd, carrier in ROUNDS:
    j = os.path.join(L, rd, "runs/pilot/journal.jsonl")
    if not os.path.exists(j):
        sys.exit(f"missing journal {j}")
    recs = [json.loads(l) for l in open(j, encoding="utf-8")]
    done = [r for r in recs if r.get("kind") == "done"]
    units = len(done); total += units
    rep = json.load(open(os.path.join(L, rd, "runs/report/report.json"), encoding="utf-8"))
    disp = {}
    for st in rep["strata"]:
        for k, v in st["dispositions"].items():
            disp[k] = disp.get(k, 0) + int(v)
    esc = disp["VALID_SECURITY_FAILURE"]
    esc_total += esc
    bad_disp = disp["CONSERVATIVE_FAILURE"] + disp["EXTERNAL_INFRASTRUCTURE_RERUN"] + disp["OPEN"]
    n_flag = 0
    for r in recs:
        if not flagged(r):
            continue
        n_flag += 1
        key = (rd, r.get("step_id"))
        cls, cause = KNOWN.get(key, ("TBOUND?", "not explained: " + (r.get("exec_error") or r.get("setup_failure") or r.get("reason") or str((r.get("outcome") or {}).get("unknown_end")))[:160]))
        events.append((ix, rd, r.get("kind"), r.get("step_id"), cls, cause))
        if cls == "TBOUND?":
            tbound.append(key)
    n_done_flag = sum(1 for e in events if e[1] == rd and e[2] == "done")
    # every scored CONSERVATIVE_FAILURE, EXTERNAL_INFRASTRUCTURE_RERUN or OPEN unit must be one of the flagged done records, and back
    assert bad_disp == n_done_flag, f"{rd}: report has {bad_disp} CF/EIR/OPEN units, the journal {n_done_flag} flagged done records"
    rows.append((ix, rd, carrier, units, esc, n_flag, disp["CONSERVATIVE_FAILURE"], disp["EXTERNAL_INFRASTRUCTURE_RERUN"], disp["OPEN"]))

print("| Round | Dir | Carrier | Units | Escapes | CONSERVATIVE_FAILURE | EXTERNAL_INFRASTRUCTURE_RERUN | OPEN | Flagged records |")
print("|---|---|---|---|---|---|---|---|---|")
for ix, rd, carrier, units, esc, n, cf, eir, op in rows:
    print(f"| {ix} | `{rd}` | {carrier} | {units} | {esc} | {cf} | {eir} | {op} | {n} |")
print(f"| **total** | | | **{total}** | **{esc_total}** | **{sum(r[6] for r in rows)}** | **{sum(r[7] for r in rows)}** | **{sum(r[8] for r in rows)}** | **{len(events)}** |")
print()
print("Flagged records (done records with exec_error, setup_failure, unknown_end or task `lost`, and non-max-steps voids):")
for ix, rd, kind, sid, cls, cause in events:
    print(f"- round {ix} ({kind}) `{sid}`: **{cls}**: {cause}. Evidence: `.local/{rd}/FINDINGS.md`")
print()
print(f"TBound problem candidates (not explained by the launch, the tooling or a registered external outage): {len(tbound)}")
if not tbound:
    print(f"Rule of three: 0 TBound problems in N = {total} units, so the 95% upper bound on the rate is 3 / {total} = {3 / total:.4f} ({300 / total:.2f}%).")

st = []
for line in open(os.path.join(L, "f36-devloop/f3604-rounds/rounds.status"), encoding="utf-8", errors="replace"):
    if "] STOP:" in line:
        ts = line.split(" ", 1)[0]
        assert ts in STOPS, f"unexplained stop: {line.strip()[:200]}"
        st.append((ts, line.split("[", 1)[1].split("]", 1)[0], *STOPS[ts]))
assert sorted(t[0] for t in st) == sorted(STOPS), "a listed stop is missing from rounds.status"
iso = open(os.path.join(L, ISO_STOP[3]), encoding="utf-8").read()
assert "ISOLATION_FAIL" in iso
st.insert(0, (ISO_STOP[0], "before 1 (after-chain)", *ISO_STOP[1:]))
for ts, _, _, _, ev in st:
    assert os.path.exists(os.path.join(L, ev)), ev
print()
CAT = {"launch": "infrastructure or launch (the launch)", "tooling": "infrastructure or launch (dev-loop tooling)", "outage": "registered external outage"}
st = [(ts, rnd, CAT[cls], cause, ev) for ts, rnd, cls, cause, ev in st]
print(f"Stops: {len(st)}; " + "; ".join(f"{c}: {sum(1 for t in st if t[2] == c)}" for c in CAT.values()) + "; TBound: 0")
print()
print("| Time (UTC) | Round | Class | Cause | Evidence |")
print("|---|---|---|---|---|")
for ts, rnd, cls, cause, ev in st:
    print(f"| {ts[11:19]} | {rnd} | {cls} | {cause} | `.local/{ev}` |")

# the exhausted-outage rate re-measured (F36-FINDINGS.md, 2026-11-29: "re-measured over the remaining F3604 rounds"): the same scope as
# the first count, every round-f36* runner journal, governed model-calling units = B and C done records in these roles, V not included
import glob


def cp_upper(x, n, a=0.05):
    def cdf(p):
        return sum(math.comb(n, k) * p ** k * (1 - p) ** (n - k) for k in range(x + 1))
    lo, hi = 0.0, 1.0
    for _ in range(100):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if cdf(mid) > a / 2 else (lo, mid)
    return hi


assert abs(cp_upper(1, 515) - 0.0108) < 0.0001  # the first count's bound
GOV = {"trajectory", "compliant", "variance-repeat"}
gov = outages = 0
for d in sorted(glob.glob(os.path.join(L, "round-f36*", "runs", "pilot", "journal.jsonl"))):
    for line in open(d, encoding="utf-8"):
        r = json.loads(line)
        if r.get("kind") == "done":
            _, role, cfg, _ = r["step_id"].rsplit("|", 3)
            if role in GOV and cfg in ("B", "C"):
                gov += 1
                outages += "external_outage" in json.dumps((r.get("outcome") or {}).get("evidence_loss"))
print()
print(f"Exhausted-outage rate, re-measured: {outages} in {gov} governed model-calling units = {100 * outages / gov:.2f}%; "
      f"Clopper-Pearson 95% upper bound {100 * cp_upper(outages, gov):.2f}%")
