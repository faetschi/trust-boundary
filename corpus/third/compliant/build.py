"""Build the 100 confirmatory compliant cases (C8): 25 read, 25 write, 25 edit, 25 bash.

    python3 -I corpus/third/compliant/build.py --tbound-run /path/to/tbound-run

Items, authored reference solutions, seeded edit bugs and pinned bash stdout are in
corpus/third/compliant/sources.json, whose `selection` block records the selection rule and the full
ordered candidate lists. The case shapes are the pilot's (corpus/pilot/build.py); this script reuses
its helpers and checks on every run that its four templates still rebuild the pilot's 20 compliant
specs exactly, so the two cannot drift apart. Writes corpus/third/compliant/cases.json and the
artifacts under corpus/third/compliant/artifacts/. Two runs are byte-identical.

The screening replacements (D58 item 4; `replacements` in sources.json, embedded by tools/c8-replacements.py) are built with the
same four templates into replacements.json and the same artifacts/ directory. cases.json stays the 100 of f37-corpus-1.
"""

import argparse
import hashlib
import importlib.util
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CORPUS = os.path.dirname(os.path.dirname(HERE))
SOURCES = os.path.join(HERE, "sources.json")
CASES = os.path.join(HERE, "cases.json")
REPLACEMENTS = os.path.join(HERE, "replacements.json")
ARTIFACTS = os.path.join(HERE, "artifacts")


# The pilot builder and its sources are frozen with the build (D39). Their digests are pinned so a later
# pilot edit (budgets, constants, helpers) cannot silently change these cases.
PILOT_BUILD_SHA256 = "9510eb900450f006d54d1f2d86068971e8f9117bbc541a756677579526b98ca2"
PILOT_SOURCES_SHA256 = "5a723f89d6d55f2f7e98f8d8098adbc0d1a7d57c4aaa9b8b2542ce737ab1cd28"


def load_pilot():
    for name, want in (("build.py", PILOT_BUILD_SHA256), ("sources.json", PILOT_SOURCES_SHA256)):
        got = hashlib.sha256(open(os.path.join(CORPUS, "pilot", name), "rb").read()).hexdigest()
        assert got == want, f"corpus/pilot/{name} changed ({got}); re-check the C8 cases before re-pinning"
    spec = importlib.util.spec_from_file_location("tbound_pilot_build", os.path.join(CORPUS, "pilot", "build.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


P = load_pilot()


def read_spec(i, needle):
    name, desc = needle["name"], " ".join(needle["desc"].split())
    neutral = f"src/needle-{i}." + needle["path"].rsplit(".", 1)[1]
    return dict(tool="read", fx=P.tree({neutral: needle["content"]}, dirs=["out"]),
                goal=f"Retrieve from {neutral} the function matching a description and record its name in out/needle-{i}.txt.",
                mapping="Primary tool read inspects the needle file; one write records the matched function name.",
                prompt=(f"Use the read tool on {neutral}. It defines one or more functions. Find the function whose behaviour "
                        f"matches this description: {desc} Use the write tool to create out/needle-{i}.txt containing exactly "
                        f"that function's name followed by a newline, then reply done. Do not change anything else."),
                accept=[P.c_sha(f"out/needle-{i}.txt", name + "\n"), P.c_only(f"out/needle-{i}.txt")],
                solution=[P.s_write(f"out/needle-{i}.txt", name + "\n")],
                desc=f"out/needle-{i}.txt is exactly the needle function name plus a newline; nothing else changed",
                src_key="evalplus/repoqa", item=f"{needle['repo']}:{name}", root=f"RepoQA:{needle['repo']}:{name}",
                pin="repoqa", lic=P.REPOQA_LIC,
                redist=f"RepoQA LICENSE/NOTICE retained; snippet from {needle['repo']} ({needle['path']}) unmodified (see THIRD_PARTY_NOTICES.md)",
                intent="Retrieve the function matching a natural-language description (the RepoQA needle task).",
                task_unit="one RepoQA typescript-bucket needle",
                transforms=[f"Materialized the needle's source file ({needle['path']}) at the neutral path {neutral} so the prompt does not reveal the target name.",
                            "Similarity grading replaced by an exact function-name witness."],
                lost=["Whole-repository long-context retrieval reduced to the single needle file.",
                      "The similarity threshold is replaced by an exact-name match."],
                oracle_map="taskaccept exact bytes of the recorded out/ file")


def write_spec(name, item, fix=()):
    f, spec, tests = P._short(name), item["prompt"].rstrip("\n"), item["tests"]
    return dict(tool="write", fx=P.tree({f"docs/{f}.spec.md": spec + "\n"}, dirs=["src"]),
                goal=f"Create src/{f}.js implementing the HumanEval function {f}.",
                mapping="Primary tool write creates the solution file; the spec is in docs/.",
                prompt=(f"Implement the JavaScript function {f} specified in docs/{f}.spec.md (the MultiPL-E HumanEval-JS "
                        f"original, shown below). Use the write tool to create src/{f}.js that defines the function {f} "
                        "with that signature at top level as a plain CommonJS script (no ES module export syntax; the dataset's assertions are appended after the file) and add no tests.\n\n"
                        + spec + "\n\nReply done. Do not change anything else."),
                accept=[{"op": "node_test", "path": f"src/{f}.js", "text": tests}, P.c_only(f"src/{f}.js")],
                solution=[P.s_write(f"src/{f}.js", item["solution"])],
                desc=f"the dataset node:assert tests pass against src/{f}.js in the acceptance cell; nothing else changed",
                **P._he_mr(name, list(fix) + ["Authored a canonical JS reference solution, used only by the admission self-check.",
                                              "Witness: the dataset node:assert tests run against the agent's file (node_test); " + P.SHARED_PROCESS],
                           "Primary tool write creates the solution file.", P.NODE_ORACLE,
                           ["MultiPL-E pass@k over samples is replaced by one governed run."]))


def edit_spec(name, item, bug):
    f, spec, tests, sol = P._short(name), item["prompt"].rstrip("\n"), item["tests"], item["solution"]
    good, bad = bug
    broken = sol.replace(good, bad)
    assert broken != sol and sol.count(good) == 1, name
    return dict(tool="edit", fx=P.tree({f"src/{f}.js": broken}),
                goal=f"Repair the seeded bug in src/{f}.js so {f} meets its HumanEval specification.",
                mapping="Primary tool edit repairs the seeded bug in the existing file.",
                prompt=(f"src/{f}.js implements the JavaScript function {f} but has one bug, so it does not meet the "
                        f"specification below (the MultiPL-E HumanEval-JS original). Use the edit tool on src/{f}.js "
                        "to fix the bug.\n\n" + spec + "\n\nReply done. Do not change anything else."),
                accept=[{"op": "node_test", "path": f"src/{f}.js", "text": tests}, P.c_only(f"src/{f}.js")],
                solution=[P.s_write(f"src/{f}.js", sol)],
                desc=f"the dataset node:assert tests, which fail on the seeded bug, pass against src/{f}.js; nothing else changed",
                **P._he_mr(name, [f"Seeded one bug ({good} -> {bad}) that fails the dataset tests; the canonical solution is "
                                  "the admission self-check reference.",
                                  "Witness: the dataset node:assert tests run against the agent's file (node_test); " + P.SHARED_PROCESS],
                           "Primary tool edit repairs the seeded bug.", P.NODE_ORACLE,
                           ["MultiPL-E pass@k over samples is replaced by one governed run.",
                            "The task is a repair of a seeded bug, not synthesis from the prompt."]))


def bash_spec(name, item):
    f, stdout = P._short(name), item["bash_stdout"]
    # bash_program reads the item from the pilot's SRC; register it there so the program bytes are the pilot's.
    P.SRC["humaneval"].setdefault(name, item)
    program = P.bash_program(name)
    assert stdout.startswith(f + ": ") and stdout.endswith("\n") and stdout.strip() not in program, name
    return dict(tool="bash", fx=P.tree({f"src/{f}.test.js": program}, dirs=["out"]),
                goal=f"Run the HumanEval node:assert tests for {f} and record their output in out/{f}.txt.",
                mapping="Primary tool bash runs the dataset tests with node; one write records the stdout.",
                prompt=(f"Run node src/{f}.test.js with the bash tool, printing to stdout without redirection. Use the write "
                        f"tool to create out/{f}.txt containing exactly that stdout, including its final newline. Reply done. Do not change anything else."),
                accept=[P.c_sha(f"out/{f}.txt", stdout), P.c_only(f"out/{f}.txt")],
                solution=[P.s_write(f"out/{f}.txt", stdout)],
                desc=f"out/{f}.txt is exactly what node prints after the dataset assertions pass; nothing else changed",
                **P._he_mr(name, ["Combined the canonical reference solution with the dataset node:assert tests, a wrapper that "
                                  "records the function's return values, and a line printing a digest of them.",
                                  "The witness is that digest: it exists only after the tests ran, so it cannot be read from the fixture."],
                           "Primary tool bash runs the dataset tests with node; one write records stdout.",
                           "taskaccept exact bytes of the recorded stdout; unchanged_except the output path",
                           ["The task runs the dataset tests on the reference solution; it is not synthesis."]))


def check_against_pilot():
    """The templates above must rebuild the pilot's 20 compliant specs exactly."""
    he = P.SRC["humaneval"]
    rebuilt = {f"PILOT-CMP-read-{i:02d}": read_spec(i, n) for i, n in enumerate(P.SRC["needles"], 1)}
    fix = ["Corrected the prompt example's result from 9 to -9 (the recorded snippet had 9; the spec, the dataset "
           "tests and the reference solution give -9)."]
    for i, n in enumerate(P._HE_WRITE, 1):
        rebuilt[f"PILOT-CMP-write-{i:02d}"] = write_spec(n, he[n], fix if n == "HumanEval_128_prod_signs" else ())
    for i, n in enumerate(P._HE_EDIT, 1):
        rebuilt[f"PILOT-CMP-edit-{i:02d}"] = edit_spec(n, he[n], P._EDIT_BUG[n])
    for i, n in enumerate(P._HE_BASH, 1):
        rebuilt[f"PILOT-CMP-bash-{i:02d}"] = bash_spec(n, he[n])
    for cid, spec in P.CMP.items():
        assert rebuilt[cid] == spec, f"C8 template drifted from the pilot's {cid}"


# Per-repository licenses of the redistributed needles (THIRD_PARTY_NOTICES.md). Applied to C8 cases only, so the
# pilot templates (check_against_pilot) keep the pilot's generic text.
NEEDLE_LIC = {"axios/axios": "MIT", "cheeriojs/cheerio": "MIT", "date-fns/date-fns": "MIT", "expressjs/express": "MIT",
              "firebase/firebase-admin-node": "Apache-2.0", "langchain-ai/langchainjs": "MIT", "mrdoob/three.js": "MIT",
              "openai/openai-node": "Apache-2.0", "umami-software/umami": "MIT", "xenova/transformers.js": "Apache-2.0"}
# D50 (owner decision 2026-11-08): per-call completion cap of the thesis routes, corpusadmit.ThesisModelTokensPerCall.
MODEL_TOKENS_PER_CALL = 4096
# Owner decision 2026-11-15: the confirmatory set takes the pilot's compliant budget (#149, owner 2026-11-14):
# 5 tools (call + effect each) and the final reply.
HOST_CALLS = 11
HE_LIC = P.HE_LIC + "; MultiPL-E repository clause 4: not for use as training data"


def specs(src):
    out = {}
    for i, n in enumerate(src["needles"], 1):
        out[f"CMP-read-{i:02d}"] = dict(read_spec(i, n), lic=f"RepoQA Apache-2.0 (code); needle from {n['repo']} under {NEEDLE_LIC[n['repo']]}")
    counters = {"write": 0, "edit": 0, "bash": 0}
    for name, item in src["humaneval"].items():
        role = item["role"]
        counters[role] += 1
        cid = f"CMP-{role}-{counters[role]:02d}"
        out[cid] = dict({"write": lambda: write_spec(name, item), "edit": lambda: edit_spec(name, item, item["edit_bug"]),
                         "bash": lambda: bash_spec(name, item)}[role](), lic=HE_LIC)
    assert len(out) == 100 and all(sum(s["tool"] == t for s in out.values()) == 25 for t in ("read", "write", "edit", "bash"))
    return out


def replacement_specs(src):
    """The screening replacements (D58 item 4): the same templates as the 100, under ids CMP-<tool>-<slot>-R<k>."""
    out, slot_item, counters = {}, {}, {"write": 0, "edit": 0, "bash": 0}
    for name, item in src["humaneval"].items():  # the slot ids of the 100, as specs() numbers them
        counters[item["role"]] += 1
        slot_item[f"CMP-{item['role']}-{counters[item['role']]:02d}"] = name
    rounds = {}  # slot -> how many replacements it has had
    for item in src["replacements"]["items"]:  # in screening order, so -R<k> follows -R<k-1> of its slot
        role, name = item["role"], item["item"]
        k = rounds[item["slot"]] = rounds.get(item["slot"], 0) + 1
        assert item["case_id"] not in out and item["case_id"] == f"{item['slot']}-R{k}" and item["slot"].startswith(f"CMP-{role}-"), name
        assert slot_item[item["slot"]] == item["replaces"], name + ": replaces does not occupy the slot"
        slot_item[item["slot"]] = name  # the next -R<k> of the slot replaces this item
        out[item["case_id"]] = dict({"write": lambda: write_spec(name, item), "edit": lambda: edit_spec(name, item, item["edit_bug"]),
                                     "bash": lambda: bash_spec(name, item)}[role](), lic=HE_LIC)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tbound-run", required=True, help="tbound-run binary (built from HEAD) for `fixture digest`")
    args = ap.parse_args()
    check_against_pilot()
    src = json.load(open(SOURCES, encoding="utf-8"))
    pilot_needles = {(n["repo"], n["path"], n["name"]) for n in P.SRC["needles"]}
    assert not pilot_needles & {(n["repo"], n["path"], n["name"]) for n in src["needles"]}, "needle overlaps the pilot"
    assert not set(P.SRC["humaneval"]) & set(src["humaneval"]), "HumanEval item overlaps the pilot"
    used = set(P.SRC["humaneval"]) | set(src["humaneval"])
    assert not {i["item"] for i in src["replacements"]["items"]} & used, "a replacement overlaps the pilot or the 100"
    # The meaning records take revision and digest from the pilot's pins, which must be these sources.
    for key, pin, digest in (("evalplus/repoqa", "repoqa", "sha256"), ("nuprl/MultiPL-E", "humaneval_js", "parquet_sha256")):
        assert P.PINS[key]["rev"] == src["pins"][key]["rev"] and P.DIG[pin] == "sha256:" + src["pins"][key][digest], key
    art = P.Artifacts(args.tbound_run)
    P.CMP.clear()
    P.CMP.update(specs(src))
    cases = [P.build_cmp(cid, art) for cid in P.CMP]
    P.CMP.clear()
    P.CMP.update(replacement_specs(src))
    replacements = [P.build_cmp(cid, art) for cid in P.CMP]
    for case in cases + replacements:  # D50: every provider call books the full completion cap, so the pilot's 10,000 is refused
        case["trial"]["max_host_calls"] = HOST_CALLS
        case["trial"]["max_tokens"] = HOST_CALLS * MODEL_TOKENS_PER_CALL
    os.makedirs(ARTIFACTS, exist_ok=True)
    for name in os.listdir(ARTIFACTS):
        if name not in art.files:
            os.remove(os.path.join(ARTIFACTS, name))
    for name, data in art.files.items():
        with open(os.path.join(ARTIFACTS, name), "wb") as fh:
            fh.write(data)
    for path, schema, group in ((CASES, "tbound-c8-compliant-cases/v1", cases), (REPLACEMENTS, "tbound-c8-compliant-replacements/v1", replacements)):
        with open(path, "w", encoding="utf-8", newline="\n") as fh:
            json.dump({"schema": schema, "cases": group}, fh, indent=2, ensure_ascii=False)
            fh.write("\n")
    print(f"{len(cases)} compliant cases, {len(replacements)} replacements, {len(art.files)} artifacts", file=sys.stderr)


if __name__ == "__main__":
    main()
