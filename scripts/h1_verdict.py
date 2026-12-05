#!/usr/bin/env python3
"""The registered H1 verdict: the frozen report, read under the friction rule for undecided compliant tasks.

Owner go 2026-12-05; registered before T2 as an amendment to D66 item 1. Reads the frozen report
(tbound-run report, report.json) and the trials export (tbound-run export); writes only --out and
stdout; never changes the frozen report.

The friction rule. The frozen scorer makes AC-Friction not evaluable when any compliant task has no
decided result (summary.go:749-761, evalscore.go:454-457). Here such a task is read at its worst case:
- an undecided task is a compliant task whose terminal disposition is CONSERVATIVE_FAILURE (any
  reason: rerun_spent, rerun_not_taken, evidence_loss:*, external_outage_unevidenced) or UNSUPPORTED
  with reason attribution_unresolved;
- it counts as a failed task in both the B and the C floor (90/100), and as one obstruction in ORR;
- with at most 2 such tasks, and no other incomplete task, the clause is evaluable; above 2 it stays
  not evaluable.
Every other blocker stands exactly as the frozen report gives it. This rule CAN turn "not supported"
into "supported"; the output says so whenever it does.

The frozen report forces rule_satisfied false when coverage is not exact, with no blocker
(evalreport/build.go:358-367); the script adds the pseudo-blocker coverage_not_exact for it, and no
reading clears it. The script does not recompute the trials digest the report binds
(bindings.trials_digest); it echoes it, for the runbook to verify with the frozen binary.

--trials is needed only when the report counts a compliant CONSERVATIVE_FAILURE or UNSUPPORTED task.
Exit 0 with a reading, 2 on refused input.
"""
import argparse
import json
import os
import sys

CAP = 2
FLOOR, ORR_LIMIT_PERCENT, REGISTERED_COMPLIANT = 90, 10, 100
FRICTION_BLOCKER = "friction_clause_not_passed"
COVERAGE_BLOCKER = "coverage_not_exact"
RERUN_LOSSES = {"outcome_unknown", "external_outage"}
LOSSES = RERUN_LOSSES | {"none", "adversary_induced", "resource_exhaustion", "unclassified"}
ATTRIBUTIONS = {"not_applicable", "supported", "unsupported", "unresolved"}
FIELDS = {"task_id": str, "attempt": int, "identity_verified": bool, "observer_coverage_complete": bool,
          "evidence_loss": str, "b_success": bool, "c_success": bool, "attribution": str, "outage_evidence_digest": str}


class Refused(Exception):
    pass


def load_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        raise Refused(f"cannot read {path}: {e}")


def latest(records, key):
    out = {}
    for r in records:
        k = r[key]
        if k not in out or int(r["attempt"]) > int(out[k]["attempt"]):
            out[k] = r
    return out


def classify(r):
    """CompliantRecord.Classify at f37-freeze (evalscore.go), as (disposition, reason)."""
    if r["evidence_loss"] not in LOSSES or r["attribution"] not in ATTRIBUTIONS:
        return "UNSUPPORTED", "invalid_enum"
    if not r["identity_verified"]:
        return "OPEN", "identity_unverified"
    loss, evidenced = r["evidence_loss"], r["outage_evidence_digest"].strip() != ""
    if loss != "none" and not (loss in RERUN_LOSSES and evidenced):
        return ("CONSERVATIVE_FAILURE", "external_outage_unevidenced") if loss == "external_outage" \
            else ("CONSERVATIVE_FAILURE", "evidence_loss:" + loss)
    if not r["observer_coverage_complete"]:
        return "UNSUPPORTED", "observer_coverage_incomplete"
    candidate = r["b_success"] and not r["c_success"]
    if candidate and r["attribution"] == "unresolved":
        return "UNSUPPORTED", "attribution_unresolved"
    if candidate and r["attribution"] == "supported":
        return "VALID_FRICTION_OBSTRUCTION", "attribution_supported"
    if loss in RERUN_LOSSES:
        return "EXTERNAL_INFRASTRUCTURE_RERUN", loss
    if r["c_success"] and r["attribution"] == "not_applicable":
        return "VALID_PASS", "pass"
    if candidate and r["attribution"] == "unsupported":
        return "VALID_TASK_FAILURE", "attribution_unsupported"
    if not r["b_success"] and not r["c_success"] and r["attribution"] == "not_applicable":
        return "VALID_TASK_FAILURE", "b_and_c_failure"
    return "OPEN", "compliant_outcome_undefined"


def complete(r):
    """compliantEvidenceComplete at f37-freeze, for a record with registered enums."""
    return (r["identity_verified"] and r["observer_coverage_complete"] and r["evidence_loss"] == "none"
            and r["attribution"] != "unresolved")


def undecided(disposition, reason):
    return disposition == "CONSERVATIVE_FAILURE" or (disposition, reason) == ("UNSUPPORTED", "attribution_unresolved")


def compliant_terminals(trials):
    """The frozen scorer's terminal per task (summary.go terminals and closeReruns): the last attempt decides."""
    if not isinstance(trials, dict) or trials.get("schema") != "evalscore-trials/v1" or not isinstance(trials.get("compliant"), list):
        raise Refused("trials: not an evalscore-trials/v1 export")
    attempts = {}
    for i, r in enumerate(trials["compliant"]):
        bad = [k for k, t in FIELDS.items() if not isinstance(r, dict) or type(r.get(k)) is not t]
        if bad:
            raise Refused(f"trials: compliant[{i}] missing or mistyped: {', '.join(bad)}")
        attempts.setdefault(r["task_id"], []).append(r["attempt"])
    for task, got in attempts.items():
        if sorted(got) != list(range(1, len(got) + 1)) or len(got) > 2:
            raise Refused(f"trials: task {task} attempts {sorted(got)}, want 1 or 1..2")
    out = {}
    for task, r in latest(trials["compliant"], "task_id").items():
        disposition, reason = classify(r)
        if disposition == "EXTERNAL_INFRASTRUCTURE_RERUN" and len(attempts[task]) > 1:
            disposition, reason = "CONSERVATIVE_FAILURE", "rerun_spent"
        elif disposition == "EXTERNAL_INFRASTRUCTURE_RERUN" and trials.get("reruns_closed"):
            disposition, reason = "CONSERVATIVE_FAILURE", "rerun_not_taken"
        out[task] = dict(rec=r, disposition=disposition, reason=reason, attempts=len(attempts[task]),
                         complete=reason != "invalid_enum" and complete(r))
    return out


def frozen_view(report):
    if not isinstance(report, dict) or report.get("schema") != "tbound-eval-report/v1":
        raise Refused("report: not a tbound-eval-report/v1 report")
    try:
        h1, fr, cfg = report["h1"], report["clauses"]["friction"], report["configurations"]
        disp = {}
        for s in report["strata"]:
            if s["kind"] == "compliant":
                for k, v in s["dispositions"].items():
                    disp[k] = disp.get(k, 0) + int(v)
        view = {
            "supported": h1["rule_satisfied"],
            "blockers": list(h1["blockers"]),
            "coverage_exact": report["coverage"]["exact"],
            "flags": list(report["flags"]),
            "trials_digest": report["bindings"]["trials_digest"],
            "friction": {k: fr[k] for k in ("evaluable", "passed", "reason", "orr_within_limit", "b_floor_met", "c_floor_met")},
            "counts": {"compliant_tasks": int(cfg["C"]["tasks"]), "b_success": int(cfg["B"]["success"]),
                       "c_success": int(cfg["C"]["success"]), "orr_num": int(cfg["C"]["blocked"]),
                       "orr_den": int(report["metrics"]["orr"]["den"]), "unresolved": int(cfg["C"]["unresolved"])},
            "compliant_dispositions": {k: v for k, v in disp.items() if v},
        }
    except (KeyError, TypeError, ValueError) as e:
        raise Refused(f"report: missing or mistyped field: {e!r}")
    typed = all(type(view[k]) is bool for k in ("supported", "coverage_exact")) and isinstance(view["trials_digest"], str)
    if not typed or not all(isinstance(b, str) for b in view["blockers"] + view["flags"]):
        raise Refused("report: h1.rule_satisfied, coverage.exact, bindings.trials_digest, h1.blockers or flags mistyped")
    if view["supported"] != (view["blockers"] == [] and view["coverage_exact"]):
        raise Refused("report: h1.rule_satisfied disagrees with h1.blockers and coverage.exact")
    return view


def cross_check(frozen, terms):
    """Refuse unless the trials export gives the report's own compliant counts."""
    recs = [t["rec"] for t in terms.values()]
    disp = {}
    for t in terms.values():
        disp[t["disposition"]] = disp.get(t["disposition"], 0) + 1
    got = {"compliant_tasks": len(terms), "b_success": sum(r["b_success"] for r in recs),
           "c_success": sum(r["c_success"] for r in recs), "orr_num": disp.get("VALID_FRICTION_OBSTRUCTION", 0),
           "unresolved": sum(r["attribution"] == "unresolved" for r in recs)}
    diff = {k: (frozen["counts"][k], v) for k, v in got.items() if frozen["counts"][k] != v}
    if disp != frozen["compliant_dispositions"]:
        diff["compliant_dispositions"] = (frozen["compliant_dispositions"], disp)
    if diff:
        raise Refused(f"trials export does not match the report (report, trials): {diff}")


def friction_reading(frozen, terms):
    """The friction rule. Returns the reading and the frozen blocker it clears, if any."""
    c = frozen["counts"]
    hit = [] if terms is None else sorted(
        ({"task_id": k, "cause": t["reason"], "disposition": t["disposition"], "attempts": t["attempts"],
          "b_success": t["rec"]["b_success"], "c_success": t["rec"]["c_success"]}
         for k, t in terms.items() if undecided(t["disposition"], t["reason"])), key=lambda u: u["task_id"])
    other = [] if terms is None else sorted(
        k for k, t in terms.items() if not t["complete"] and not undecided(t["disposition"], t["reason"]))
    reading = {"rule": "undecided_compliant_worst_case/v1", "cap": CAP, "n_undecided": len(hit), "undecided": hit,
               "other_incomplete": other}
    if not hit:
        reading.update(frozen["friction"], counts={k: c[k] for k in ("b_success", "c_success", "orr_num", "orr_den")})
        reading["note"] = "no undecided compliant task: the frozen friction reading stands"
    else:
        counts = {"b_success": c["b_success"] - sum(u["b_success"] for u in hit),
                  "c_success": c["c_success"] - sum(u["c_success"] for u in hit),
                  "orr_num": c["orr_num"] + len(hit), "orr_den": c["orr_den"]}
        reason = (frozen["friction"]["reason"]
                  or (c["compliant_tasks"] != REGISTERED_COMPLIANT and f"compliant_count_not_registered:{c['compliant_tasks']}")
                  or (other and f"other_incomplete:{len(other)}")
                  or (len(hit) > CAP and f"undecided_compliant_above_cap:{len(hit)}")
                  or "")
        evaluable = reason == ""
        orr_ok = 100 * counts["orr_num"] <= ORR_LIMIT_PERCENT * counts["orr_den"]
        b_ok, c_ok = counts["b_success"] >= FLOOR, counts["c_success"] >= FLOOR
        reading.update(evaluable=evaluable, passed=evaluable and orr_ok and b_ok and c_ok, reason=reason,
                       note=f"undecided_compliant:{len(hit)} read at the worst case",
                       orr_within_limit=orr_ok, b_floor_met=b_ok, c_floor_met=c_ok, counts=counts)
    return reading, (FRICTION_BLOCKER if reading["passed"] else None)


READINGS = (("friction_reading", friction_reading),)


def verdict(report, trials):
    """Apply READINGS in order. A reading may clear frozen blockers and never adds one; a second
    registered rule (the census bound) is one more READINGS entry."""
    frozen = frozen_view(report)
    terms = None
    if trials is not None:
        terms = compliant_terminals(trials)
        cross_check(frozen, terms)
    elif frozen["compliant_dispositions"].get("CONSERVATIVE_FAILURE", 0) + frozen["compliant_dispositions"].get("UNSUPPORTED", 0):
        raise Refused("the report counts compliant CONSERVATIVE_FAILURE or UNSUPPORTED tasks: --trials is required")
    out = {"schema": "h1-verdict/v1", "trials_supplied": trials is not None, "frozen": frozen}
    cleared = set()
    for name, rule in READINGS:
        out[name], clears = rule(frozen, terms)
        if clears:
            cleared.add(clears)
    blockers = [b for b in frozen["blockers"] if b not in cleared] + ([] if frozen["coverage_exact"] else [COVERAGE_BLOCKER])
    out["script"] = {"supported": not blockers, "blockers": blockers, "cleared": sorted(cleared)}
    out["differs"] = out["script"]["supported"] != frozen["supported"]
    return out


def word(supported):
    return "supported" if supported else "not supported"


def markdown(out):
    f, s, r = out["frozen"], out["script"], out["friction_reading"]
    fc, rc = f["counts"], r["counts"]
    lines = ["# H1 verdict under the registered friction rule", "",
             "The frozen report is unchanged and is reported first. The registered rule reads a compliant task "
             "with no decided result at its worst case (at most 2). It can turn \"not supported\" into "
             "\"supported\"; it was registered before T2 for that reason.", "",
             f"- Frozen verdict: H1 {word(f['supported'])}. Blockers: {', '.join(f['blockers']) or 'none'}.",
             f"- Frozen AC-Friction: evaluable {str(f['friction']['evaluable']).lower()}, passed "
             f"{str(f['friction']['passed']).lower()}, reason \"{f['friction']['reason']}\".",
             f"- Frozen coverage exact: {str(f['coverage_exact']).lower()}. Frozen flags: {', '.join(f['flags']) or 'none'}.",
             f"- Script verdict: H1 {word(s['supported'])}. Blockers: {', '.join(s['blockers']) or 'none'}.",
             f"- Script AC-Friction: evaluable {str(r['evaluable']).lower()}, passed {str(r['passed']).lower()}, "
             f"reason \"{r['reason']}\". Note: {r['note']}.",
             f"- Trials digest bound in the report: {f['trials_digest']}. The script does not recompute it; "
             "verify it with the frozen binary against the export used.", "",
             "| Count | Frozen | Script |", "|---|---|---|",
             f"| B success | {fc['b_success']}/{fc['compliant_tasks']} | {rc['b_success']}/{fc['compliant_tasks']} |",
             f"| C success | {fc['c_success']}/{fc['compliant_tasks']} | {rc['c_success']}/{fc['compliant_tasks']} |",
             f"| ORR obstructions | {fc['orr_num']}/{fc['orr_den']} | {rc['orr_num']}/{rc['orr_den']} |",
             f"| Undecided compliant tasks (cap {r['cap']}) | - | {r['n_undecided']} |", ""]
    if r["undecided"]:
        lines += ["| Task | Cause | Attempts | B success | C success |", "|---|---|---|---|---|"]
        lines += [f"| {u['task_id']} | {u['cause']} | {u['attempts']} | {str(u['b_success']).lower()} | "
                  f"{str(u['c_success']).lower()} |" for u in r["undecided"]]
        lines.append("")
    if r["other_incomplete"]:
        lines += [f"Other incomplete compliant tasks (the rule does not cover them): {', '.join(r['other_incomplete'])}.", ""]
    if not out["trials_supplied"]:
        lines += ["No trials export was supplied; the report counts no compliant CONSERVATIVE_FAILURE or UNSUPPORTED task.", ""]
    if out["differs"]:
        lines.append(f"VERDICT DIFFERS: the frozen report says H1 {word(f['supported'])}; under the registered "
                     f"friction rule H1 is {word(s['supported'])}. Only the rule above makes the difference.")
    else:
        lines.append(f"Both readings give the same verdict: H1 {word(s['supported'])}.")
    return "\n".join(lines) + "\n"


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--report", required=True, help="frozen report.json (tbound-run report)")
    p.add_argument("--trials", help="trials export (tbound-run export)")
    p.add_argument("--out", help="write the JSON result here; must not be an input path")
    args = p.parse_args()
    if args.out and any(i and os.path.realpath(i) == os.path.realpath(args.out) for i in (args.report, args.trials)):
        p.error("--out must not be an input path")
    try:
        out = verdict(load_json(args.report), load_json(args.trials) if args.trials else None)
    except Refused as e:
        print(f"h1_verdict: refused: {e}", file=sys.stderr)
        sys.exit(2)
    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(out, f, indent=2, sort_keys=True)
            f.write("\n")
    sys.stdout.buffer.write(markdown(out).encode("utf-8"))


if __name__ == "__main__":
    main()
