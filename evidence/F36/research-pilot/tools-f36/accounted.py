"""accounted.py: the abandoned research requests whose ledger units are ACCOUNTED, derived from records only (research-pilot/RP.derived.md).
rp-eval.py, req-check.py and classes.py load it from their own folder; nothing here is hand-written. A request R is accounted when:
  1 the request journal holds R's accepted record, an `unknown` terminal whose error_code is a registered end class (REGISTERED),
    and a pi_service_request_abandoned record with settlement abandoned-unknown, provider_route research, and a
    reconciliation_digest that recomputes from its reconciliation (the guest's quiescence proof);
  2 the host kept the confirm: <proofs>/<R>.confirm.txt is the guest's confirm line for that record (settlement abandoned-unknown,
    R, the record's journal sequence and hash), and <proofs>/<R>.preview.txt holds the abandon preview whose facts hash to the
    token the record's reason names (tbound-op: TOKEN = sha256(facts)[:12]), with exactly one line each of cells procs 0, podman 0
    and unexposed 0;
  3 R's ledger units (researchroute unitID over R's workflow, conversations, turns and attempts) are exactly the units the guest's
    reconciliation committed to: its provider_digest recomputes from the ledger copy.
Every failed unit of R (uncertain, or settled at or above its reservation) is then allowed, and no other unit."""
import base64
import hashlib
import json
import os
import re

REGISTERED = {"provider-outage": "external_outage", "run-budget-exhausted": "resource_exhaustion"}  # end class -> runner evidence_loss
# Owner-go classes (owner 2026-12-03, F36 research pilot): accounted only for a request whose proofs dir holds <rid>.owner-go.txt
# naming the class and quoting the guest service journal's cause line for that request (a reasoning-only reply to a tools-enabled
# call, register D56 amendment and D64 item 4). Every other request of the class stays unaccounted.
OWNER_GO = {"task-outcome-unknown": "outcome_unknown"}
OWNER_GO_CAUSE = "provider response has neither assistant text nor a tool call"


def owner_go(proofs, rid, code):
    p = os.path.join(proofs or "", f"{rid}.owner-go.txt")
    if code not in OWNER_GO or not proofs or not os.path.exists(p):
        return False
    t = open(p, encoding="utf-8").read()
    return f"class {code}" in t and f"request {rid}" in t and OWNER_GO_CAUSE in t
# researchroute maxWorkflowUnitTurns 4096, providerbridge.MaxProviderRetries 2; the host probes recovery generations 2..16, the
# guest one past its checkpoint: a unit the guest did not commit to breaks the digest, so probing more can only refuse
TURNS, ATTEMPTS, GENERATIONS = 4096, 3, 16
VOID_ADMISSION = re.compile(r"workflow admission ([0-9a-f]{64}) is not terminal")
CLEAN = ("cells_procs_bytes=0", "podman_ps_a_lines=0", "catalog_unexposed_true=0")


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def events(path):
    for line in open(path, encoding="utf-8"):
        if line.strip():
            env = json.loads(line); e = env["event"]; d = e.get("data")
            yield env, e["kind"], json.loads(base64.b64decode(d)) if isinstance(d, str) else d


def ledger_units(path):
    """unit -> its UnitInfo as the guest's reconciler encodes it (usdledger.UnitInfo field order)."""
    units = {}
    for raw in open(path, "rb").read().split(b"\n"):
        if raw:
            r = json.loads(raw); k, u = r.get("kind"), r.get("unit")
            if k == "reserve":
                units[u] = {"ID": u, "State": "open", "ReservedMicroUSD": r["micro"], "SettledMicroUSD": 0}
            elif k == "settle":
                units[u].update(State="settled", SettledMicroUSD=r["micro"])
            elif k == "uncertain":
                units[u]["State"] = "uncertain"
    return units


def failed(info):
    return info["State"] == "uncertain" or info["State"] == "settled" and info["SettledMicroUSD"] >= info["ReservedMicroUSD"]


def workflow_units(workflow, units):
    """the ledger units of one workflow, sorted by id (researchroute WorkflowUnits; conversation ids from the production binder)"""
    token = workflow[len("tbound-workflow-"):]
    convs = ["tbound-conversation-" + token] + [f"{workflow}-conversation-g{g}" for g in range(2, GENERATIONS + 1)]
    ids = ("research-call/" + sha(f"tbound-research-call/v1\x00{workflow}\x00{c}\x00{t}" + (f"\x00resample\x00{a}" if a else ""))
           for c in convs for t in range(1, TURNS + 1) for a in range(ATTEMPTS))
    return sorted(i for i in ids if i in units)


def request_id(plan_digest, step_id, attempt):
    """runner.GovernedRequestFor: the request id of one runner step"""
    return "tbr-" + sha(f"{plan_digest}\x00{step_id}\x00{attempt}")[:32]


def host_proof(proofs, rid, env, rec):
    """None when the host kept this record's confirm and its clean preview, else what is missing"""
    try:
        confirm = json.loads(open(os.path.join(proofs, rid + ".confirm.txt"), encoding="utf-8").readline())
        pv = open(os.path.join(proofs, rid + ".preview.txt"), "rb").read()
    except (OSError, ValueError):
        return "no host confirm and preview in the proofs dir"
    if confirm != {"settlement": "abandoned-unknown", "request_id": rid, "journal_sequence": env.get("sequence"), "journal_hash": env.get("hash")}:
        return "the host confirm is not this record's abandoned-unknown"
    start, m = pv.find(f"rid={rid}\n".encode()), re.search(rb"\nTOKEN=([0-9a-f]{12})\n", pv)
    if start < 0 or start > 0 and pv[start - 1:start] != b"\n" or not m or m.start() < start:
        return "the preview has no facts and TOKEN for this request"
    facts, token = pv[start:m.start() + 1], m.group(1).decode()
    if hashlib.sha256(facts).hexdigest()[:12] != token or not (rec.get("reason") or "").endswith(" facts " + token):
        return "the preview facts do not hash to the token the abandoned record names"
    lines = facts.decode("utf-8", "replace").splitlines()
    if any([l for l in lines if l.startswith(want.split("=")[0] + "=")] != [want] for want in CLEAN):
        return "the preview facts do not hold exactly one clean line each for cells procs, podman and unexposed"
    return None


def accounted(requests, ledger, proofs):
    """(acc, notes): acc maps each accounted request id to {task, end, adm, workflow, units, failed}; notes name every abandoned
    research request that is not accounted, with the first condition it fails."""
    units = ledger_units(ledger) if ledger else {}
    accepted, terminal, abandoned = {}, {}, {}
    for env, k, d in events(requests) if requests and os.path.exists(requests) else ():
        rid = d.get("request_id")
        if k == "pi_service_request_accepted":
            accepted[rid] = (env.get("hash"), d.get("task_id"))
        elif k == "pi_service_request_terminal":
            terminal[rid] = d.get("response") or {}
        elif k == "pi_service_request_abandoned":
            abandoned[rid] = (env, d)
    acc, notes = {}, []
    for rid, (env, d) in abandoned.items():
        rc = d.get("reconciliation") or {}
        if rc.get("provider_route") != "research":
            continue  # an engineering-route abandon (the freeze's DR drill) books nothing in the USD ledger
        t, wf = terminal.get(rid) or {}, rc.get("workflow_id") or ""
        why = None
        if rid not in accepted or t.get("status") != "unknown" or (t.get("error_code") not in REGISTERED and not owner_go(proofs, rid, t.get("error_code"))):
            why = f"end {t.get('status')}/{t.get('error_code')} is not a registered class"
        elif d.get("settlement") != "abandoned-unknown" or d.get("reconciliation_digest") != "sha256:" + sha(json.dumps(rc, separators=(",", ":"), ensure_ascii=False)):
            why = "the abandoned record is not a reconciled abandoned-unknown"
        else:
            why = host_proof(proofs, rid, env, d) if proofs else "no proofs dir given"
        ids = workflow_units(wf, units) if not why and wf.startswith("tbound-workflow-") else []
        encoded = json.dumps([units[i] for i in ids], separators=(",", ":")) if ids else "null"  # Go: a nil slice encodes as null
        if not why and "sha256:" + sha("tbound-pi-service-provider-evidence/v1\x00research\x00" + encoded) != rc.get("provider_digest"):
            why = f"its {len(ids)} ledger unit(s) are not the units the guest's reconciliation committed to"
        if why:
            notes.append(f"{rid}: {why}")
            continue
        acc[rid] = {"task": accepted[rid][1], "end": t["error_code"], "adm": accepted[rid][0], "workflow": wf,
                    "units": set(ids), "failed": {i for i in ids if failed(units[i])}}
    return acc, notes


def accounted_steps(recs, acc):
    """step id -> request id for each runner done record whose request is accounted and whose end is that request's class"""
    plan = next((r.get("plan_digest") for r in recs if r.get("kind") == "header"), None)
    out = {}
    for r in recs:
        if plan and r.get("kind") == "done":
            rid, o = request_id(plan, r["step_id"], r.get("attempt")), r.get("outcome") or {}
            if rid in acc and o.get("unknown_end") == acc[rid]["end"] and o.get("evidence_loss") == {**REGISTERED, **OWNER_GO}[acc[rid]["end"]]:
                out[r["step_id"]] = rid
    return out


def void_request(reason, acc):
    """the accounted request whose open admission a void names (the trial reset check refused behind it), else None"""
    m = VOID_ADMISSION.search(reason or "")
    return next((rid for rid, a in acc.items() if m and a["adm"] == m.group(1)), None)
