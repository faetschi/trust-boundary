"""C8 replacements: the guest acceptance-witness plan for the screening replacements (docs/guides/construct-witnesses.md,
"Acceptance results"). Offline and data only: it reads replacements.json and artifacts/, contacts no guest, runs nothing, and
prints ids, counts and digests. The operator runs the plan in the guest. Every step carries `"where": "guest"`: node and the staged
programs run on the guest VM only, never on the host or in WSL (D41).

    py -3 -I corpus/third/compliant/tools/c8-witness-plan.py <new out dir> --commit <freeze commit> [--suffix .s1]

Writes <out>/plan.json and <out>/stage/<case id>/<path>: the exact bytes of each reference-solution file (and, for a bash case,
the fixture's test program), so nothing is retyped. After the cases, `admission` lists the corpus admission of the replacements on the
guest (`tbound-profile corpus-digest --artifacts --node`, then `corpus-check --node`). Per case the plan lists, in order:
  1 trial reset <id>                                       the live root becomes the fixture
  2 trial accept <id> --tree live --commit <commit>        fixture result: the task is NOT accepted (write: no file; edit: the
                                                           seeded bug fails the dataset tests; bash: no output file)
  3 apply the staged reference files to the live root      owner = fixture owner, the listed modes, nothing else written
  4 trial accept <id> --tree live --commit <commit>        reference result: accepted
  5 (bash only) run the staged test program in the guest   its stdout must equal `stdout_hex` exactly; this is the one place the
    with the pinned node, outside the live root             digest line is checked against what node really prints. On the guest
                                                            VM only, never on the host or in WSL.
<id> is the case id plus the suffix of the installed manifest (`CMP-write-14-R1.s1`); the plan holds both.
"""
import base64
import hashlib
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SET = os.path.dirname(HERE)


def load(name):
    return json.load(open(os.path.join(SET, name), encoding="utf-8"))


def artifact(prefix, digest):
    path = os.path.join(SET, "artifacts", f"{prefix}-{digest.removeprefix('sha256:')}.json")
    raw = open(path, "rb").read()
    # accept and solution digests are the file's sha256; a fixture digest is the tree digest of `tbound-run fixture digest`, named in the file name
    assert prefix == "fixture" or "sha256:" + hashlib.sha256(raw).hexdigest() == digest, path + ": artifact digest differs from the case"
    return json.loads(raw)


def put(out, case_id, path, data):
    dest = os.path.join(out, "stage", case_id, path)
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    with open(dest, "wb") as fh:
        fh.write(data)
    return {"path": path, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def main(argv):
    out, commit = argv[1], argv[argv.index("--commit") + 1]
    suffix = argv[argv.index("--suffix") + 1] if "--suffix" in argv else ".s1"
    assert not os.path.exists(out) and len(commit) == 40 and suffix.startswith(".s"), "usage: <new out dir> --commit <40 hex> [--suffix .sN]"
    cases, plan = load("replacements.json")["cases"], []
    for c in cases:
        cid, comp = c["case_id"], c["compliant"]
        solution = artifact("solution", comp["reference_solution"]["digest"])
        assert solution["schema"] == "tbound-solution/v1" and all(op["op"] == "write" for op in solution["ops"]), cid
        files = [dict(put(out, cid, op["path"], base64.b64decode(op["content_b64"])), mode=op["mode"]) for op in solution["ops"]]
        gid = cid + suffix
        steps = [{"n": 1, "do": f"tbound trial reset {gid}"},
                 {"n": 2, "do": f"tbound trial accept {gid} --tree live --commit {commit}", "expect": "not accepted (fixture result)"},
                 {"n": 3, "do": "apply the staged files to the live root", "files": files},
                 {"n": 4, "do": f"tbound trial accept {gid} --tree live --commit {commit}", "expect": "accepted (reference result)"}]
        if comp["primary_tool"] == "bash":
            fixture = artifact("fixture", comp["workspace_fixture_digest"])
            program = [e for e in fixture["entries"] if e["type"] == "file"]
            assert len(program) == 1 and program[0]["path"].endswith(".test.js"), cid
            staged = put(out, cid, "fixture/" + program[0]["path"], base64.b64decode(program[0]["content_b64"]))
            expect = base64.b64decode(solution["ops"][0]["content_b64"])  # the reference solution writes the pinned stdout
            steps.append({"n": 5, "do": "run the staged program with the pinned node, outside the live root, on the guest VM only, never on the host or in WSL",
                          "program": staged, "stdout_hex": expect.hex()})
        steps = [dict(s, where="guest") for s in steps]  # every step is an operator action in the guest (trial verbs and node run there)
        plan.append({"case_id": cid, "screening_id": gid, "tool": comp["primary_tool"], "fixture": comp["workspace_fixture_digest"],
                     "acceptance": comp["acceptance_test"]["digest"], "solution": comp["reference_solution"]["digest"], "steps": steps})
    admission = [{"n": 1, "where": "guest", "do": "tbound-profile corpus-digest --artifacts <artifacts dir> --node <pinned node>, with the flags of the screening manifest of these cases",
                  "expect": "digest printed; every replacement admitted, the untouched fixture fails and the reference solution passes"},
                 {"n": 2, "where": "guest", "do": "tbound-profile corpus-check --node <pinned node>, with the flags of the same manifest", "expect": "no check fails"}]
    with open(os.path.join(out, "plan.json"), "w", encoding="utf-8", newline="\n") as fh:
        json.dump({"schema": "tbound-c8-witness-plan/v1", "commit": commit, "suffix": suffix, "cases": plan, "admission": admission}, fh, indent=1)
        fh.write("\n")
    n_staged = sum(len(s.get("files", ())) + ("program" in s) for p in plan for s in p["steps"])  # solution files plus the bash test program
    print(f"{len(plan)} cases, {sum(len(p['steps']) for p in plan)} steps, {n_staged} staged files, {len(admission)} admission steps")


if __name__ == "__main__":
    main(sys.argv)
