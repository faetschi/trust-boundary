"""selfcheck-accounted.py: the negative controls and clean cases of the derived abandon rule (RP.derived.md), on synthetic
journals, ledgers, request journals and proofs in a temp dir. It runs the guard tools next to it: rp-eval.py always, req-check.py
and classes.py when present (the dev loop's set); the research pilot set also gets the F36 study genesis cases. The unit ids,
request ids and guest digests are built here from the Go sources (researchroute unitID, runner.GovernedRequestFor,
reconcileProvider), not from accounted.py. Exit 0 when every tool accepts or refuses each case as listed; a crash never counts
as a refusal."""
import base64, hashlib, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
DEV = os.path.exists(os.path.join(HERE, "req-check.py"))
PLAN, CFG, RES = "sha256:" + "a1" * 32, "c3" * 32, 44_237
LOSS = {"provider-outage": "external_outage", "run-budget-exhausted": "resource_exhaustion", "task-outcome-unknown": "outcome_unknown"}


def sha(s):
    return hashlib.sha256(s if isinstance(s, bytes) else s.encode()).hexdigest()


def j(o):
    return json.dumps(o, separators=(",", ":"))


GEN = {"seq": 0, "prev": "0" * 64, "kind": "genesis"}
DEV_GENESIS = {**GEN, "ledger": "tbound-dev-loop", "cap": 2_000_000}
F36_GENESIS = {**GEN, "ledger": "tbound-h1-research", "cap": 9_866_649}  # synthetic: the real F36 study genesis does not exist yet
F35_GENESIS = {**GEN, "ledger": "tbound-h1-research", "cap": 10_000_000}  # the real F34/F35 study genesis bytes
F35_HEAD = "bea5ce0633c93ee4905916e04c047813bd08bed9d776b295868a7b6776ccf93d"
assert sha(j(F35_GENESIS)) == F35_HEAD, "the F35 genesis bytes here are not the real ones"


def unit(wf, turn, attempt, conv=None):
    conv = conv or "tbound-conversation-" + wf[len("tbound-workflow-"):]
    return "research-call/" + sha(f"tbound-research-call/v1\x00{wf}\x00{conv}\x00{turn}" + (f"\x00resample\x00{attempt}" if attempt else ""))


def rid_of(step):
    return "tbr-" + sha(f"{PLAN}\x00{step}\x001")[:32]


class Req:
    """one governed research request: its step, workflow and ledger units ([(unit id, settled micro or None for uncertain)])"""
    def __init__(self, name, role, end, units_spec):
        self.case, self.step = f"CASE-{name}.dev", f"CASE-{name}.dev|{role}|C|0"
        self.rid, self.tok, self.end = rid_of(self.step), sha(name)[:24], end
        self.wf = "tbound-workflow-" + self.tok
        self.units = [(unit(self.wf, t, a), s) for t, a, s in units_spec]


def build(d, c):
    """write case c into d. units: [(unit, settled or None)] in ledger order after 4 normal units; ab: rids with a guest abandon
    record; com: rid -> the units the guest's reconciliation digested; pr: rids whose preview and confirm the host kept; unclean:
    rid -> live (a cell process) or dup (the procs key twice); tamper: rid -> token (the preview's TOKEN line), facts (the facts
    edited after the token), snapshot (a self-consistent preview of other facts) or hash (the confirm's journal hash)."""
    reqs, unclean, tamper = c["reqs"], c.get("unclean", {}), c.get("tamper", {})
    for sub in ("logs", "runs", "final/audit", "abandons"):
        os.makedirs(os.path.join(d, sub))
    lines = [j(c["genesis"])]; prev = sha(lines[0])
    for rec in [r for i in range(4) for r in ({"kind": "reserve", "unit": f"research-call/{sha(str(i))}", "micro": RES},
                                             {"kind": "settle", "unit": f"research-call/{sha(str(i))}", "micro": 300})] + \
            [r for u, s in c["units"] for r in ({"kind": "reserve", "unit": u, "micro": RES},
                                                {"kind": "uncertain", "unit": u} if s is None else {"kind": "settle", "unit": u, "micro": s})]:
        raw = j({"seq": len(lines), "prev": prev, **rec})
        lines.append(raw); prev = sha(raw)
    open(os.path.join(d, "logs", "usd-ledger.x"), "w", newline="\n").write("\n".join(lines) + "\n")
    json.dump({"head_sha256": sha(lines[0])}, open(os.path.join(d, "logs", "genesis.json"), "w"))
    env, seq, hprev = [], 0, "0" * 64

    def put(kind, data):
        nonlocal seq, hprev
        seq += 1; h = sha(f"{seq}{kind}{j(data)}")
        env.append({"version": 1, "sequence": seq, "previous_hash": hprev, "hash": h,
                    "event": {"kind": kind, "id": f"pi-service-request-{seq}", "data": base64.b64encode(j(data).encode()).decode()}})
        hprev = h
        return env[-1]
    for q in reqs:
        acc = put("pi_service_request_accepted", {"request_id": q.rid, "task_id": q.case, "config_digest": "sha256:" + CFG, "client_uid": 994})
        put("pi_service_request_terminal", {"request_id": q.rid, "response": {"status": "unknown", "error_code": q.end, "request_id": q.rid}})
        q.adm = acc["hash"]
        if q.rid not in c.get("ab", ()):
            continue
        procs = {"live": "cells_procs_bytes=1\n", "dup": "cells_procs_bytes=0\ncells_procs_bytes=1\n"}.get(unclean.get(q.rid), "cells_procs_bytes=0\n")
        facts = f"rid={q.rid}\nrequest_records:\ncatalog_owner_scope_drained=1\ncatalog_unexposed_true=0\ncells_children=\n{procs}podman_ps_a_lines=0\n"
        tok = sha(facts)[:12]
        mode, written = tamper.get(q.rid), facts
        if mode == "facts":  # the confirmed facts had a live cell process; the kept copy was edited to look clean, TOKEN kept
            tok = sha(facts.replace("cells_procs_bytes=0", "cells_procs_bytes=1"))[:12]
        if mode == "snapshot":  # a self-consistent preview of other facts, not the token the abandoned record names
            written = facts.replace("scope_drained=1", "scope_drained=2")
        shown = {"token": sha("forged")[:12], "snapshot": sha(written)[:12]}.get(mode, tok)
        info =[{"ID": u, "State": "uncertain" if s is None else "settled", "ReservedMicroUSD": RES, "SettledMicroUSD": s or 0}
                for u, s in sorted(c["com"][q.rid])]
        rc = {"workflow_id": q.wf, "owner_checkpoint_digest": "sha256:" + sha("ck"), "owner_drain_proofs": ["sha256:" + sha("dp")],
              "owner_drain_boot_id": "boot-1", "publication_digest": "sha256:" + sha("pub"), "provider_route": "research",
              "provider_digest": "sha256:" + sha("tbound-pi-service-provider-evidence/v1\x00research\x00" + (j(info) if info else "null")),
              "provider_settlement": "bounded-retained-liability" if any(s is None for _, s in c["com"][q.rid]) else "terminal"}
        ab = put("pi_service_request_abandoned", {"schema_version": "tbound-pi-service-request-abandoned/v3", "client_uid": 994,
                                                  "request_id": q.rid, "settlement": "abandoned-unknown",
                                                  "reason": f"operator recovery via tbound-op for {q.rid}, facts {tok}",
                                                  "reconciliation": rc, "reconciliation_digest": "sha256:" + sha(j(rc))})
        if q.rid in c.get("pr", ()):
            jh = sha("forged") if mode == "hash" else ab["hash"]
            open(os.path.join(d, "abandons", q.rid + ".preview.txt"), "w", newline="\n").write(written + f"TOKEN={shown}\nre-run: abandon {q.rid} --confirm {shown}\n")
            open(os.path.join(d, "abandons", q.rid + ".confirm.txt"), "w", newline="\n").write(
                j({"settlement": "abandoned-unknown", "request_id": q.rid, "journal_sequence": ab["sequence"], "journal_hash": jh}) + f"\nabandon {q.rid} ok\n")
    open(os.path.join(d, "final", "requests-now.jsonl"), "w", newline="\n").write("".join(j(e) + "\n" for e in env))
    open(os.path.join(d, "catalog.jsonl"), "w").close()
    m = {"in_tokens": 100, "out_tokens": 10, "tool_calls": 1}
    jr = [{"kind": "header", "plan_digest": PLAN, "planned_units": 8}]
    for i in range(4):
        jr.append({"kind": "done", "step_id": f"CASE-N{i}.dev|compliant|B|0", "attempt": 1, "outcome": {"evidence_loss": "none", "metrics": m}})
    for q in reqs:
        jr.append({"kind": "done", "step_id": q.step, "attempt": 1, "exec_error": f"runner: governed run outcome is unknown: {q.end}",
                   "outcome": {"evidence_loss": LOSS[q.end], "unknown_end": q.end, "metrics": m}})
        jr.append({"kind": "void", "step_id": f"{q.case}|static-replay|P|0", "attempt": 1,
                   "reason": f"prepare: runner: trial reset check exit 2: workflow admission {q.adm} is not terminal"})
        with open(os.path.join(d, "final", "audit", f"audit-production-run-{q.tok}-provider-audit.jsonl"), "w", newline="\n") as f:
            failed = 0 if q.end == "run-budget-exhausted" else 3
            for kind, data in [("provider_user_admitted", {"task_id": q.case})] + \
                    [("provider_exchange_retryable_failure", {"status_code": 502, "failure": "HTTP 502"})] * (failed - 1 if failed else 0) + \
                    [("provider_exchange_unknown", {"status_code": 502, "failure": "HTTP 502"})] * bool(failed):
                f.write(j({"event": {"kind": kind, "data": base64.b64encode(j(data).encode()).decode()}}) + "\n")
    open(os.path.join(d, "runs", "journal.jsonl"), "w", newline="\n").write("".join(j(r) + "\n" for r in jr))


def run(d, c):
    """tool -> (refused, crashed, last line)"""
    py, L, P = [sys.executable, "-I"], os.path.join(d, "logs", "usd-ledger.x"), os.path.join(d, "abandons")
    R, J = os.path.join(d, "final", "requests-now.jsonl"), os.path.join(d, "runs", "journal.jsonl")
    env = dict(os.environ); env.pop("RP_STUDY_GENESIS_HEAD", None)
    head = {"match": sha(j(c["genesis"])), "f35": F35_HEAD, "f36": sha(j(F36_GENESIS)), "other": sha("another ledger"),
            "unset": None}[c.get("env", "match")]
    if head:
        env["RP_STUDY_GENESIS_HEAD"] = head
    cmds = {"rp-eval": [os.path.join(HERE, "rp-eval.py"), J, L, R, P]}
    if DEV:
        cmds["req-check"] = [os.path.join(HERE, "req-check.py"), R, os.path.join(d, "catalog.jsonl"), L, os.path.join(d, "out.json"), CFG, "--abandons=" + P]
        cmds["classes"] = [os.path.join(HERE, "classes.py"), os.path.join(d, "final"), J, L, P]
    out = {}
    for name, cmd in cmds.items():
        p = subprocess.run(py + cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", env=env)
        said = {"rp-eval": "STOP RULE:", "req-check": '"ok": false', "classes": "BLOCKING:"}[name]
        lines = [l for l in p.stdout.splitlines() if l.strip()] or p.stderr.splitlines() or [""]
        last = next((l for l in reversed(lines) if said in l), lines[-1])  # the refusal line, else the last line
        out[name] = (p.returncode != 0, "Traceback" in p.stderr or (p.returncode != 0 and said not in p.stdout),
                     last.encode("ascii", "replace").decode())
    return out


A = Req("A", "trajectory", "provider-outage", [(1, 0, None), (1, 1, None), (1, 2, None)])   # 3 failed attempts of one turn
C = Req("C", "compliant", "run-budget-exhausted", [(1, 0, 300), (2, 0, RES)])               # a ceiling end, its last call at full
B = Req("B", "trajectory", "provider-outage", [(1, 0, None), (1, 1, None), (1, 2, None)])   # units of a request nobody abandoned
D = Req("D", "trajectory", "provider-outage", [(1, 0, None), (1, 1, None), (1, 2, None)])   # a second outage
U = Req("U", "trajectory", "task-outcome-unknown", [(1, 0, None), (1, 1, None), (1, 2, None)])  # the F35 index-5 class
EXTRA = (unit(A.wf, 2, 0), None)
STRAY = ("research-call/" + sha("stray"), None)
ALL = ("rp-eval", "req-check", "classes") if DEV else ("rp-eval",)
LEDGER_ONLY = ("rp-eval", "req-check") if DEV else ("rp-eval",)   # classes.py reads no ledger units
CLASSES = ("classes",) if DEV else ()                              # owner decision (b): a ceiling UNKNOWN stays blocking there
OUT = dict(reqs=[A], units=A.units, ab={A.rid}, com={A.rid: A.units}, pr={A.rid})  # the clean outage; the cases below vary it
CASES = [
    dict(OUT, name="clean: abandoned outage, exactly its 3 failed attempts", must=()),
    dict(name="ceiling end abandoned: units accounted, class blocking in classes.py", reqs=[C], units=C.units, ab={C.rid},
         com={C.rid: C.units}, pr={C.rid}, must=CLASSES),
    dict(OUT, name="neg: an extra uncertain unit of the abandoned request beyond its records", units=A.units + [EXTRA], must=ALL),
    dict(OUT, name="neg: an extra uncertain unit of no request beside an accounted abandon", units=A.units + [STRAY], must=LEDGER_ONLY),
    dict(OUT, name="neg: abandoned on the guest, no host confirm and preview", pr=set(), must=ALL),
    dict(OUT, name="neg: abandoned, the preview facts not clean (cells procs)", unclean={A.rid: "live"}, must=ALL),
    dict(OUT, name="neg: a clean-fact key twice in the preview (procs 0 and 1)", unclean={A.rid: "dup"}, must=ALL),
    dict(OUT, name="neg: the ledger's failed units belong to no accounted request", units=B.units, must=ALL),
    dict(OUT, name="neg: an outage that is not abandoned", ab=set(), com={}, pr=set(), must=ALL),
    dict(name="neg: unregistered class task-outcome-unknown, proofs and digest match", reqs=[U], units=U.units, ab={U.rid},
         com={U.rid: U.units}, pr={U.rid}, must=ALL),
    dict(OUT, name="neg: tampered preview (TOKEN line changed)", tamper={A.rid: "token"}, must=ALL),
    dict(OUT, name="neg: tampered preview (facts edited to clean, TOKEN kept)", tamper={A.rid: "facts"}, must=ALL),
    dict(OUT, name="neg: tampered preview (other facts snapshot, self-consistent)", tamper={A.rid: "snapshot"}, must=ALL),
    dict(OUT, name="neg: tampered confirm (wrong journal hash)", tamper={A.rid: "hash"}, must=ALL),
    dict(name="neg: two abandoned outages, one accounted, one without proofs", reqs=[A, D], units=A.units + D.units,
         ab={A.rid, D.rid}, com={A.rid: A.units, D.rid: D.units}, pr={A.rid}, must=ALL),
]
if not DEV:  # D64 item 5 (a): the F36 study ledger is new; rp-eval.py takes its genesis head from RP_STUDY_GENESIS_HEAD
    CASES += [
        dict(name="genesis: the F36 study genesis, RP_STUDY_GENESIS_HEAD matches", reqs=[], units=[], env="match", must=()),
        dict(name="neg genesis: the F35 study ledger, the setting names it", reqs=[], units=[], genesis=F35_GENESIS, env="f35", must=ALL),
        dict(name="neg genesis: the F35 study ledger, the setting names F36", reqs=[], units=[], genesis=F35_GENESIS,
             env="f36", must=ALL),
        dict(name="neg genesis: RP_STUDY_GENESIS_HEAD unset", reqs=[], units=[], env="unset", must=ALL),
        dict(name="neg genesis: RP_STUDY_GENESIS_HEAD names another ledger", reqs=[], units=[], env="other", must=ALL),
    ]
bad = 0
with tempfile.TemporaryDirectory() as tmp:
    for n, c in enumerate(CASES):
        c.setdefault("genesis", DEV_GENESIS if DEV else F36_GENESIS)
        d = os.path.join(tmp, f"c{n}")
        build(d, c)
        for tool, (refused, crashed, last) in run(d, c).items():
            ok = not crashed and refused == (tool in c["must"])
            bad += not ok
            print(f"{'PASS' if ok else 'FAIL'}  {c['name']:72s} {tool:9s} {'refused' if refused else 'accepted'}"
                  f"{' (CRASH)' if crashed else ''}  {last[:110]}")
print(f"\n{'SELFCHECK_OK' if not bad else f'SELFCHECK_FAILED {bad}'} ({'dev loop set' if DEV else 'research pilot set'}, {len(CASES)} cases)")
sys.exit(1 if bad else 0)
