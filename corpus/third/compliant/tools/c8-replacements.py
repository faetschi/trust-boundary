"""C8 replacements: embed the screening replacements (D58 item 4) in corpus/third/compliant/sources.json and verify them.

Data only. Reads the pinned MultiPL-E HumanEval-JS rows and `corpus/sampling/screening.py select` output, and writes the
`replacements` block of sources.json. Replaces the work of c8-extract.py (selection and embedding) and c8-verify.py (node
verification) for the replacement items, with one difference: c8-verify ran node on the dataset tests, and the D41 rule since
2026-11-27 bars benchmark code from the host, and the owner decision of 2026-12-04 puts the authored reference solutions under the
same rule. Here node runs only the AUTHORED reference solution, through a harness in this file, over input and expected values that
Python parsed out of the dataset tests and the prompt's spec examples. No dataset JS runs. That node run happens ONLY on the guest
VM: the script refuses to start unless it runs on Linux outside WSL and `--on-guest` is given (except `--no-node`, which never runs node). It runs under `--permission` with read
access to its temp dir only, as in c8-verify.py. The guest step (see README.md, "Screening replacements") also runs the dataset's own
tests in the acceptance cell.

    python3 -I corpus/third/compliant/tools/c8-replacements.py <worktree> <select-roundN.json> <rows dir> <solutions.json> [--merge] --on-guest
    python3 -I corpus/third/compliant/tools/c8-replacements.py <worktree> --check --on-guest

solutions.json: {name: {"solution": "<js>", "edit_bug": ["good", "bad"]}}; edit_bug only for edit items. Without --merge the
checks run and nothing is written. --check re-verifies the block already in sources.json.
A later round (the -R2 of a replacement that failed screening) takes that round's select output: the items already in the block are
kept as they are, the items the select names for the first time are checked and appended, and `unbuildable` and `later_select` only grow.
--no-node (in place of --on-guest) runs the checks that need no node (adaptation, the edit bug text, the leak check) and skips the two
that run authored code (the reference solution over the tests and spec examples, the seeded bug over the tests). It is for the host,
where node never runs (D41); it refuses a bash item, whose digest line needs node. A block merged this way is not node-checked until
`--check --on-guest` has run on the guest.
Checks per item (a failure is printed as `unbuildable <code>: <item>`, the D58 item 4 reason code, and the item is not written):
  adaptation  the item is in the pinned rows, not in the pilot or the 100, its tests use only node:assert, every `candidate(` call
              is one `assert.deepEqual` line that parsed, and (write and edit, whose prompts show the spec) every `>>>` example parsed
  construct   the authored reference passes every parsed test and every spec example; an edit's bug text occurs once and fails at
              least one test; neither the reference nor the bash digest occurs in the prompt or in a fixture file (leak-prompt, leak-fixture)
  witness     bash: the digest line `<fn>: <16 hex>` of the recorded return values (what bash_program prints)
"""
import hashlib
import json
import os
import platform
import re
import subprocess
import sys
import tempfile

NODE = "node"
ROWS_SHA256 = {  # as corpus/sampling/screening.py HE_ROWS_SHA256; pages 200 and 300 hold no rows
    "rows-humaneval-js-0.json": "7e1fcce22afd48724637543d64c0ff96b6bc33717bf7b964290f096b8bc4db29",
    "rows-humaneval-js-100.json": "10411de44688941f4a62989a967b0d469389d560c10aa920aa30bca788b03668",
    "rows-humaneval-js-200.json": "8b0439bb78061adf519f00b459287d0d60cd6e6fddbcab2b9818e37a8b5f655b",
    "rows-humaneval-js-300.json": "8b0439bb78061adf519f00b459287d0d60cd6e6fddbcab2b9818e37a8b5f655b"}
SELECT_SHA256 = {  # the pinned select outputs, each with the ledger it was run on (select's inputs.ledger_sha256)
    "45ffe04b4c6747eaffecad80b376dfe9f148b642fedc5fe9c675d8b2d61da974": "435195d0c1d904aaa06b3e191fc4354cf583a746d762e4c3d3f94f1ce0bcddf0",  # round 1
    "4a63f6cf1c47d219829ca1854f38518db0d82e3aa621a1a11e8ffc0513906abc": "bc812be89bb03ede3009b61a402d44283153a0e0427f00cb0ed3623212bb2db3",  # round 2, pass 1: names HumanEval_12_longest
    "44a5caddfefdd640a23395c85d9e1a38f3e0349f548c193d6a06534d8bc21760": "d91c4e62d11e85d46aad50a44034c28a37b88e2c9f71a38794e228311daa9072"}  # round 2, pass 2: after its unbuildable row
SCREENING_SHA256 = "1c8b3ff47212b0817d3c298c7175e410d239a24d4df8f758d776770324048f06"  # corpus/sampling/screening.py at dev 7a6e98218
OFFSET = {"write": 0, "edit": 25, "bash": 50}  # rank = offset + position within the tool; ids are CMP-<tool>-<NN>
HARNESS = r"""
const assert = require('node:assert');
const d = JSON.parse(require('node:fs').readFileSync(process.argv[2], 'utf8'));
const f = new Function(d.solution + '\nreturn ' + d.fn + ';')();
const outputs = [], failures = [];
d.cases.forEach(([args, expected], i) => {
  let r;
  try { r = f(...args); } catch (e) { failures.push(i); outputs.push(null); return; }
  outputs.push(r);
  try { assert.deepEqual(r, expected); } catch (e) { failures.push(i); }
});
const digest = require('node:crypto').createHash('sha256').update(JSON.stringify(outputs)).digest('hex').slice(0, 16);
console.log(JSON.stringify({failures, digest}));
"""


def js_json(text):
    """A JS literal of the dataset (numbers, booleans, arrays, strings in either quote) as a Python value."""
    return json.loads(re.sub(r"'([^'\\]*)'", lambda m: json.dumps(m.group(1)), text))


def test_pairs(tests):
    """[(args, expected)] from the `assert.deepEqual(candidate(ARGS),EXPECTED);` lines; None if a candidate( call is not one."""
    pairs = []
    for line in tests.splitlines():
        if line.strip().startswith("assert.deepEqual(candidate(") and line.strip().endswith(");"):
            inner = line.strip()[len("assert.deepEqual(candidate("):-len(");")]  # "ARGS),EXPECTED"
            depth, quote, end = 1, None, None
            for i, ch in enumerate(inner):
                if quote:
                    quote = None if ch == quote else quote
                elif ch in "'\"":
                    quote = ch
                elif ch in "([{":
                    depth += 1
                elif ch in ")]}":
                    depth -= 1
                    if depth == 0:
                        end = i
                        break
            if end is None:
                return None
            args, rest = inner[:end], inner[end + 1:].lstrip()
            if not rest.startswith(","):
                return None
            try:
                pairs.append([js_json("[" + args + "]"), js_json(rest[1:].strip())])
            except ValueError:
                return None
    return pairs if len(pairs) == tests.count("candidate(") else None


def spec_examples(prompt, fn):
    """[(args, expected)] from `// >>> fn(ARGS)` followed by `// EXPECTED`; None if one does not parse."""
    lines, out = prompt.splitlines(), []
    for i, line in enumerate(lines):
        m = re.fullmatch(r"//\s*>>>\s*" + re.escape(fn) + r"\((.*)\)\s*", line)
        if m:
            nxt = re.fullmatch(r"//\s*(.*)", lines[i + 1]) if i + 1 < len(lines) else None
            if not nxt:
                return None
            try:
                out.append([js_json("[" + m.group(1) + "]"), js_json(nxt.group(1).strip())])
            except ValueError:
                return None
    return out if len(out) == len(re.findall(r"^//\s*>>>", prompt, re.M)) else None


def require_guest(argv):
    """D41: node runs authored task code on the guest VM only. Linux outside WSL, and an explicit --on-guest."""
    try:
        wsl = "microsoft" in open("/proc/version", encoding="utf-8").read().lower()
    except OSError:
        wsl = True  # no /proc/version: not a guest we can recognise
    if platform.system() != "Linux" or wsl or "--on-guest" not in argv:
        sys.exit("refused: node runs the authored reference solutions on the guest VM only, never on the host or in WSL; "
                 "run this on the guest (Linux, not WSL) with --on-guest")


def run_cases(solution, fn, cases):
    with tempfile.TemporaryDirectory() as tmp:
        for name, text in (("harness.js", HARNESS), ("data.json", json.dumps({"solution": solution, "fn": fn, "cases": cases}))):
            with open(os.path.join(tmp, name), "w", encoding="utf-8", newline="\n") as fh:
                fh.write(text)
        proc = subprocess.run([NODE, "--permission", f"--allow-fs-read={tmp}", os.path.join(tmp, "harness.js"), os.path.join(tmp, "data.json")],
                              capture_output=True, text=True, timeout=30)
    assert proc.returncode == 0, "node harness exit " + str(proc.returncode)
    return json.loads(proc.stdout)


def check(entry, fixture_texts, node=True):
    """-> (code, note) of the first failed check, or None. Notes hold no task text. node=False skips the two runs of authored code."""
    name, role = entry["item"], entry["role"]
    fn = name.split("_", 2)[2]
    if "require('node:assert')" not in entry["tests"] or "require(" in entry["tests"].replace("require('node:assert')", ""):
        return "adaptation", "tests use more than node:assert"
    pairs = test_pairs(entry["tests"])
    if pairs is None:
        return "adaptation", "a candidate( call in the tests is not one parsed assert.deepEqual line"
    examples = spec_examples(entry["prompt"], fn) if role != "bash" else []
    if examples is None:
        return "adaptation", "a spec example did not parse"
    sol = entry["solution"]  # an item that failed adaptation needs none
    assert node or role != "bash", "a bash item needs node for its digest line"
    if node:
        got = run_cases(sol, fn, pairs + examples)
        if got["failures"]:
            return "construct", f"the reference fails {len(got['failures'])} of {len(pairs)} tests + {len(examples)} spec examples (indices {got['failures']})"
    if role == "edit":
        good, bad = entry["edit_bug"]
        if good == bad or sol.count(good) != 1:
            return "construct", "edit_bug text does not occur exactly once"
        if node and not run_cases(sol.replace(good, bad), fn, pairs)["failures"]:
            return "construct", "the seeded bug passes every test"
    if role == "bash":
        stdout = f"{fn}: {got['digest']}\n"
        if entry.get("bash_stdout", stdout) != stdout:
            return "witness", "bash_stdout differs from the recomputed digest line"
        entry["bash_stdout"] = stdout
    hidden = [entry["bash_stdout"]] if role == "bash" else [sol]  # the reference solution artifact writes these bytes
    if any(h.strip() in entry["prompt"] or any(h.strip() in t for t in fixture_texts) for h in hidden):
        return "construct", "leak: the reference or the bash digest occurs in the prompt or a fixture file"
    return None


def load_rows(rows_dir):
    rows = []
    for name, want in ROWS_SHA256.items():
        path = os.path.join(rows_dir, name)
        assert hashlib.sha256(open(path, "rb").read()).hexdigest() == want, name + ": rows digest differs from the pin"
        rows += [r["row"] for r in json.load(open(path, encoding="utf-8"))["rows"]]
    return {r["name"]: r for r in rows}


def main(argv):
    no_node = "--no-node" in argv
    if not no_node:  # the guard stays: node runs only on the guest. --no-node never reaches run_cases (check(node=False))
        require_guest(argv)
    argv = [a for a in argv if a not in ("--on-guest", "--no-node")]
    worktree, dest = argv[1],os.path.join(argv[1], "corpus", "third", "compliant", "sources.json")
    raw = open(dest, encoding="utf-8").read()
    src = json.loads(raw)
    assert json.dumps(src, indent=1, ensure_ascii=False) + "\n" == raw, "sources.json is not in the c8 writer's format"
    pilot = json.load(open(os.path.join(worktree, "corpus", "pilot", "sources.json"), encoding="utf-8"))
    if argv[2] == "--check":
        entries, todo, unbuildable = src["replacements"]["items"], src["replacements"]["items"], []
    else:
        select_path, rows_dir, solutions_path = argv[2:5]
        digest = hashlib.sha256(open(select_path, "rb").read()).hexdigest()
        assert digest in SELECT_SHA256, "select output differs from the pins"
        select, he, solutions = json.load(open(select_path, encoding="utf-8")), load_rows(rows_dir), json.load(open(solutions_path, encoding="utf-8"))
        assert select["schema"] == "tbound-screening-select/v1" and select["inputs"]["ledger_sha256"] == SELECT_SHA256[digest]
        assert select["shortfall"] == {}, "select reports a shortfall"
        have = {e["item"]: e for e in src.get("replacements", {}).get("items", [])}  # embedded by an earlier run: kept as they are
        slot_item = {}  # (tool, NN) -> the item that holds the slot, starting with the 100 in the builder's own order
        for item_name, item in src["humaneval"].items():
            n = sum(1 for k in slot_item if k[0] == item["role"]) + 1
            slot_item[(item["role"], n)] = item_name
        entries, todo, unbuildable, taken = [], [], [], {}
        for rep in select["replacements"]:  # in the select's order: -R<k> follows -R<k-1> of its slot
            tool, rank, name = rep["tool"], rep["rank"], rep["replacement"]
            assert rep["pool"] == "humaneval-js"
            nn = rank - OFFSET[tool]
            assert slot_item[(tool, nn)] == rep["failed"], "slot does not hold the failed item"
            slot_item[(tool, nn)] = name
            taken[(tool, nn)] = taken.get((tool, nn), 0) + 1
            slot = f"CMP-{tool}-{nn:02d}"
            case_id = f"{slot}-R{taken[(tool, nn)]}"
            if name in have:
                assert (have[name]["case_id"], have[name]["replaces"]) == (case_id, rep["failed"]), name + ": the embedded item differs from the select"
                entries.append(have[name])
                continue
            assert name in he and name not in pilot["humaneval"] and name not in src["humaneval"], "item is not free"
            entry = dict(case_id=case_id, slot=slot, slot_rank=rank, role=tool, item=name, replaces=rep["failed"],
                         failed_reason=rep["failed_reason"], prompt=he[name]["prompt"], tests=he[name]["tests"], **solutions.get(name, {}))
            entries.append(entry)
            todo.append(entry)
        assert sorted(e["item"] for e in todo) == sorted(t["item"] for t in select["to_screen"]), "the items new to the block are not the select's to_screen"
    ok = []
    for entry in todo:
        f = entry["item"].split("_", 2)[2]
        # the fixture files the builder derives: write holds the spec, edit the broken solution, bash the test program (not checked here, bash_spec asserts it)
        fixtures = [entry["prompt"].rstrip("\n") + "\n"] if entry["role"] == "write" else \
                   [entry["solution"].replace(*entry["edit_bug"])] if entry["role"] == "edit" and "solution" in entry else []
        verdict = check(entry, fixtures, node=not no_node)
        print(f"{entry['case_id']} {entry['item']}: " + ("built ok" + (f", {entry['bash_stdout'].strip()}" if entry["role"] == "bash" else "") if not verdict else f"unbuildable {verdict[0]}: {verdict[1]}"))
        if verdict:
            unbuildable.append({"item": entry["item"], "tool": entry["role"], "reason": verdict[0]})
        else:
            ok.append(entry)
    print(f"{len(ok)} built, {len(unbuildable)} unbuildable")
    if no_node:
        print("NOT node-checked (--no-node): the reference solution and the seeded bug were not run; `--check --on-guest` on the guest does that")
    if argv[2] != "--check" and "--merge" in argv[5:]:
        sel = {"script_sha256": SCREENING_SHA256, "output_sha256": digest, "ledger_sha256": SELECT_SHA256[digest]}
        if "replacements" not in src:
            src["replacements"] = {
                "rule": "corpus/sampling/screening.py select: the next unused item of the source's own order for each failed slot (D58 item 4). "
                        "Case id = the slot's id + '-R<k>' (k-th occupant after the failed one); a failed case id is never reused.",
                "select": sel, "unbuildable": [], "items": []}
        block = src["replacements"]
        if block["select"] != sel and sel not in block.get("later_select", []):
            block.setdefault("later_select", []).append(sel)  # each later select run that changed the block
        block["unbuildable"] += [u for u in unbuildable if u not in block["unbuildable"]]
        have = {e["item"] for e in block["items"]}
        assert have <= {e["item"] for e in entries}, "append-only: this select output would drop items already in the block (use the cumulative select of the latest round)"
        block["items"] = [e for e in entries if e["item"] not in {u["item"] for u in unbuildable}]
        with open(dest, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(json.dumps(src, indent=1, ensure_ascii=False) + "\n")
        print("merged into", dest)
    return 1 if unbuildable else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
