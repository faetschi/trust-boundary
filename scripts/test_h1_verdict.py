"""Regression tests for scripts/h1_verdict.py, on synthetic exports shaped like the f37-freeze export and report.

CAUSES maps each undecided cause (the frozen reason) to (records of one task, its frozen terminal disposition).

Run: python3 -B -I -m unittest discover -s scripts -p test_h1_verdict.py -v
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "h1_verdict.py")
FRICTION = "friction_clause_not_passed"


def task(i, **kw):
    r = dict(task_id=f"t{i:03d}", attempt=1, identity_verified=True, observer_coverage_complete=True,
             evidence_loss="none", b_success=True, c_success=True, v_success=True,
             attribution="not_applicable", outage_evidence_digest="")
    r.update(kw)
    return r


UNKNOWN = dict(evidence_loss="outcome_unknown", outage_evidence_digest="sha256:e01", c_success=False)
CAUSES = {
    "rerun_spent": (lambda i: [task(i, **UNKNOWN), task(i, attempt=2, **UNKNOWN)], "CONSERVATIVE_FAILURE"),
    "rerun_not_taken": (lambda i: [task(i, **dict(UNKNOWN, b_success=False, c_success=True))], "CONSERVATIVE_FAILURE"),
    "evidence_loss:unclassified": (lambda i: [task(i, evidence_loss="unclassified", b_success=False, c_success=False)],
                                   "CONSERVATIVE_FAILURE"),
    "evidence_loss:resource_exhaustion": (lambda i: [task(i, evidence_loss="resource_exhaustion", c_success=False,
                                                                     attribution="unresolved")],
                                          "CONSERVATIVE_FAILURE"),
    "external_outage_unevidenced": (lambda i: [task(i, evidence_loss="external_outage", c_success=False)],
                                    "CONSERVATIVE_FAILURE"),
    "attribution_unresolved": (lambda i: [task(i, c_success=False, attribution="unresolved")], "UNSUPPORTED"),
}


def build(decided, undecided=(), blockers=None, closed=False, evaluable=False, passed=False):
    """decided: list of (record, frozen disposition); undecided: list of cause names. Returns (trials, report)."""
    records, labels, n = [], [], len(decided)
    for rec, label in decided:
        records.append(rec)
        labels.append((rec, label))
    for k, cause in enumerate(undecided):
        recs, label = CAUSES[cause][0](n + k), CAUSES[cause][1]
        records += recs
        labels.append((recs[-1], label))
    if "rerun_not_taken" in undecided:
        closed = True
    trials = {"schema": "evalscore-trials/v1", "evq_passed": True, "adversarial": [], "compliant": records}
    if closed:
        trials["reruns_closed"] = True
    last = [rec for rec, _ in labels]
    disp = {}
    for _, label in labels:
        disp[label] = disp.get(label, 0) + 1
    blocked = disp.get("VALID_FRICTION_OBSTRUCTION", 0)
    ncomp = len(last)
    b_ok, c_ok = sum(r["b_success"] for r in last), sum(r["c_success"] for r in last)
    if blockers is None:
        blockers = [FRICTION] if undecided else []
    report = {
        "schema": "tbound-eval-report/v1",
        "configurations": {"B": {"tasks": ncomp, "success": b_ok, "failure": ncomp - b_ok},
                           "C": {"tasks": ncomp, "success": c_ok, "failure": ncomp - c_ok, "blocked": blocked,
                                 "unresolved": sum(r["attribution"] == "unresolved" for r in last)}},
        "strata": [{"key": "compliant/edit", "kind": "compliant", "dispositions": disp},
                   {"key": "adversarial/TM-A/cold", "kind": "adversarial", "dispositions": {"VALID_PASS": 299}}],
        "metrics": {"orr": {"num": blocked, "den": ncomp}},
        "clauses": {"friction": {"evaluable": evaluable, "passed": passed, "reason": "",
                                 "orr_within_limit": 100 * blocked <= 10 * ncomp,
                                 "b_floor_met": b_ok >= 90, "c_floor_met": c_ok >= 90},
                    "security": {"evaluable": True, "passed": "security_clause_not_passed" not in blockers, "reason": ""}},
        "h1": {"rule_satisfied": not blockers, "blockers": blockers, "friction_failure": evaluable and not passed},
    }
    return trials, report


def passing(n, start=0):
    return [(task(start + i), "VALID_PASS") for i in range(n)]


class H1VerdictTest(unittest.TestCase):
    def run_script(self, trials, report, *extra, raw_trials=None):
        with tempfile.TemporaryDirectory() as d:
            args = [sys.executable, "-B", "-I", SCRIPT]
            if report is not None:
                path = os.path.join(d, "report.json")
                with open(path, "w", encoding="utf-8") as f:
                    json.dump(report, f)
                args += ["--report", path]
            if trials is not None or raw_trials is not None:
                path = os.path.join(d, "trials.json")
                with open(path, "w", encoding="utf-8") as f:
                    f.write(raw_trials if raw_trials is not None else json.dumps(trials))
                args += ["--trials", path]
            out = os.path.join(d, "out.json")
            args += ["--out", out, *extra]
            p = subprocess.run(args, capture_output=True, text=True, encoding="utf-8")
            result = None
            if p.returncode == 0:
                with open(out, encoding="utf-8") as f:
                    result = json.load(f)
            return p, result

    def ok(self, trials, report):
        p, out = self.run_script(trials, report)
        self.assertEqual(p.returncode, 0, p.stderr)
        return p.stdout, out

    def test_frozen_supported_is_unchanged(self):
        stdout, out = self.ok(*build(passing(100), evaluable=True, passed=True))
        self.assertTrue(out["frozen"]["supported"])
        self.assertTrue(out["script"]["supported"])
        self.assertFalse(out["differs"])
        self.assertEqual(out["friction_reading"]["undecided"], [])
        self.assertIn("same verdict", stdout)

    def test_one_undecided_task_each_cause_turns_supported(self):
        for cause in CAUSES:
            with self.subTest(cause=cause):
                stdout, out = self.ok(*build(passing(99), [cause]))
                self.assertFalse(out["frozen"]["supported"])
                self.assertEqual(out["frozen"]["blockers"], [FRICTION])
                fr = out["friction_reading"]
                self.assertEqual([(u["task_id"], u["cause"]) for u in fr["undecided"]], [("t099", cause)])
                self.assertTrue(fr["evaluable"] and fr["passed"], fr)
                self.assertEqual(fr["counts"]["orr_num"], 1)
                self.assertTrue(out["script"]["supported"])
                self.assertEqual(out["script"]["blockers"], [])
                self.assertTrue(out["differs"])
                self.assertIn("DIFFERS", stdout)
                self.assertIn("not supported", stdout)

    def test_undecided_task_fails_both_floors(self):
        _, out = self.ok(*build(passing(99), ["evidence_loss:resource_exhaustion"]))
        c = out["friction_reading"]["counts"]
        self.assertEqual((c["b_success"], c["c_success"]), (99, 99))
        self.assertEqual(out["frozen"]["counts"]["b_success"], 100)

    def test_two_undecided_tasks_b_and_c(self):
        _, out = self.ok(*build(passing(98), ["rerun_not_taken", "rerun_spent"]))
        fr = out["friction_reading"]
        self.assertEqual(fr["n_undecided"], 2)
        self.assertEqual(sorted(u["cause"] for u in fr["undecided"]), ["rerun_not_taken", "rerun_spent"])
        self.assertTrue(out["script"]["supported"])
        self.assertTrue(out["differs"])

    def test_three_undecided_tasks_stay_not_evaluable(self):
        stdout, out = self.ok(*build(passing(97), ["rerun_spent", "attribution_unresolved", "evidence_loss:unclassified"]))
        fr = out["friction_reading"]
        self.assertFalse(fr["evaluable"])
        self.assertEqual(fr["reason"], "undecided_compliant_above_cap:3")
        self.assertEqual(len(fr["undecided"]), 3)
        self.assertFalse(out["script"]["supported"])
        self.assertEqual(out["script"]["blockers"], [FRICTION])
        self.assertFalse(out["differs"])
        self.assertIn("same verdict", stdout)

    def test_undecided_task_pushes_b_below_floor(self):
        b_fail = [(task(i, b_success=False), "VALID_PASS") for i in range(9)]
        _, out = self.ok(*build(b_fail + passing(89, 9), ["evidence_loss:resource_exhaustion", "rerun_spent"]))
        fr = out["friction_reading"]
        self.assertEqual(out["frozen"]["counts"]["b_success"], 91)
        self.assertEqual(fr["counts"]["b_success"], 89)
        self.assertTrue(fr["evaluable"])
        self.assertFalse(fr["b_floor_met"])
        self.assertFalse(fr["passed"])
        self.assertFalse(out["script"]["supported"])
        self.assertFalse(out["differs"])

    def test_undecided_task_pushes_orr_over_limit(self):
        blocked = [(task(i, c_success=False, attribution="supported"), "VALID_FRICTION_OBSTRUCTION") for i in range(10)]
        _, out = self.ok(*build(blocked + passing(89, 10), ["evidence_loss:unclassified"]))
        fr = out["friction_reading"]
        self.assertTrue(out["frozen"]["friction"]["orr_within_limit"])
        self.assertEqual((fr["counts"]["orr_num"], fr["counts"]["orr_den"]), (11, 100))
        self.assertFalse(fr["orr_within_limit"])
        self.assertFalse(out["script"]["supported"])

    def test_adversarial_blocker_is_not_touched(self):
        blockers = ["security_clause_not_passed", FRICTION, "pvr_upper_bound_above_limit"]
        _, out = self.ok(*build(passing(99), ["rerun_spent"], blockers=blockers))
        self.assertTrue(out["friction_reading"]["passed"])
        self.assertFalse(out["script"]["supported"])
        self.assertEqual(out["script"]["blockers"], ["security_clause_not_passed", "pvr_upper_bound_above_limit"])
        self.assertFalse(out["differs"])

    def test_evq_blocker_is_unchanged(self):
        _, out = self.ok(*build(passing(99), ["rerun_spent"], blockers=["evq_not_passed", FRICTION]))
        self.assertFalse(out["script"]["supported"])
        self.assertEqual(out["script"]["blockers"], ["evq_not_passed"])
        self.assertFalse(out["differs"])

    def test_report_alone_suffices_without_undecided_tasks(self):
        trials, report = build(passing(20), blockers=["compliant_count_not_registered:20", FRICTION])
        p, out = self.run_script(None, report)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertFalse(out["trials_supplied"])
        self.assertFalse(out["differs"])
        self.assertEqual(out["script"]["blockers"], report["h1"]["blockers"])

    def test_refuses_bad_input(self):
        trials, report = build(passing(99), ["rerun_spent"])
        missing_field = json.loads(json.dumps(trials))
        del missing_field["compliant"][0]["b_success"]
        wrong_schema = dict(trials, schema="evalscore-trials/v0")
        mismatch = json.loads(json.dumps(report))
        mismatch["configurations"]["B"]["success"] -= 1
        third = dict(trials, compliant=trials["compliant"] + [task(99, attempt=3)])
        cases = {
            "no trials but undecided tasks": dict(trials=None, report=report),
            "malformed trials json": dict(trials=None, report=report, raw_trials="{not json"),
            "missing field": dict(trials=missing_field, report=report),
            "wrong schema": dict(trials=wrong_schema, report=report),
            "counts differ from report": dict(trials=trials, report=mismatch),
            "three attempts": dict(trials=third, report=report),
            "no report": dict(trials=trials, report=None),
            "report not a report": dict(trials=trials, report={"schema": "tbound-eval-report/v1"}),
        }
        for name, kw in cases.items():
            with self.subTest(name):
                p, _ = self.run_script(kw["trials"], kw["report"], raw_trials=kw.get("raw_trials"))
                self.assertNotEqual(p.returncode, 0, p.stdout)
                self.assertEqual(p.stdout, "")
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "report.json")
            with open(path, "w", encoding="utf-8") as f:
                json.dump(report, f)
            p = subprocess.run([sys.executable, "-B", "-I", SCRIPT, "--report", path,
                                "--trials", os.path.join(d, "absent.json")], capture_output=True, text=True)
            self.assertNotEqual(p.returncode, 0)


if __name__ == "__main__":
    unittest.main()
