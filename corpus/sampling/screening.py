"""F37 compliant-task screening: the replacement rule of thesis D58 item 4 as code, fixed before the first screening run
(design: docs/design/compliant-screening.md, decisions 1 and 2 and component 4). Development tooling at a pinned commit,
not an H1 input. Only `select` exists; `build` and `record` are not written. Stdlib only.

    py -3 -I corpus/sampling/screening.py select --selection <compliant sources.json> --repoqa <repoqa release .json.gz> \\
        --humaneval <dir with rows-humaneval-js-*.json> --pilot corpus/pilot/sources.json [--ledger L.jsonl] \\
        [--reserve read=N,humaneval-js=M] --out OUT.json
    py -3 -I corpus/sampling/screening.py --self-check

The rule. A failed task is replaced by the next unused eligible item of its pool, in the source's own item order. A failed
item is never used again. A pool that runs out is a named shortfall.
  read: the RepoQA typescript needles, in the release file's order (repos, then needles).
  write, edit, bash: one HumanEval-JS pool, in HumanEval index order (the rows export's row_idx order, checked to be the
    ascending number in the name). Failures are processed in compliant-set rank order (ranks 1-25 write, 26-50 edit,
    51-75 bash); each takes the first unused pool item that is not recorded as unbuildable for its tool, so the
    replacement is set up for that tool.
  Skipped: pilot items, items already used (the 100 slots and every named replacement), screened, failed, unbuildable.
A replacement that fails is replaced again by the next item, for the same slot and tool. The replay runs in passes over
the ledger, each pass in rank order, so a pass is one screening round.

Inputs. The selection record is the `selection` part of the compliant set's sources.json, whose shape comes from the
C8 builder (c8-extract.py): read and humaneval each hold `order` (the eligible ids in key order, pilot items excluded),
`n`, `n_eligible` and `inadmissible` (id -> reason); humaneval also holds `unbuildable`. The 100 slots are rebuilt as
the builder did: the first n of `order`, an inadmissible or unbuildable one replaced by the next spare of `order[n:]` at the
same rank; humaneval ranks 1-25 write, 26-50 edit, 51-75 bash. Nothing else of that file is read or kept.
The ledger is JSONL, one row per fact, `{"item": id, "end": "passed" | "failed" | "unbuildable", "reason": code, "tool": t}`:
reason is a short code (required unless passed), tool (read, write, edit, bash) only on an unbuildable row that holds for
that tool alone. An item is screened once; a row for an item the rule did not name is refused.

Output (a new JSON file, never overwritten, same inputs give the same bytes) holds input digests, counts, the ordered
replacements, `to_screen` (the named replacements with no end yet), the reserve and the shortfall. Ids, ranks and counts
only: no task text is printed, logged or written (D41), and the ledger may hold only ids and short codes.
Exit 0; 2 when a shortfall is named (the output is still written); 1 when an input is refused.
"""
import argparse
import collections
import contextlib
import gzip
import hashlib
import io
import json
import os
import re
import sys
import tempfile

SCHEMA = "tbound-screening-select/v1"
PER_TOOL = 25  # the compliant plan: 25 each of read, write, edit, bash (D58 item 4); --per-tool overrides it for the self-check
TOOLS = ("read", "write", "edit", "bash")
HE_TOOLS = TOOLS[1:]  # humaneval ranks: the first per-tool slots write, the next edit, the last bash
POOLS = ("read", "humaneval-js")
POOL_OF = {"read": "read", "write": "humaneval-js", "edit": "humaneval-js", "bash": "humaneval-js"}
ENDS = ("passed", "failed", "unbuildable")
CODE_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9:._-]{0,63}")
HE_ROWS_RE = re.compile(r"rows-humaneval-js-[0-9]+\.json")
HE_NAME_RE = re.compile(r"HumanEval_([0-9]+)_")
SENTINEL = "TASKTEXT-D41"  # the self-check plants it in every task-text field; it must never reach an output

Slot = collections.namedtuple("Slot", "pool tool rank item")


class Refused(Exception):
    """An input breaks the rule or the record's shape. The message names ids, ranks and counts, never a value."""


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_json(path, opener=open):
    try:
        with opener(path, "rt", encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError) as exc:
        raise Refused(f"{os.path.basename(path)}: cannot be read as JSON ({type(exc).__name__})")


def repoqa_order(path):
    """The typescript needle ids in the release's own order. Only ids leave this function."""
    data = read_json(path, gzip.open)
    try:
        ids = [f"{repo['repo']}:{needle['path']}:{needle['name']}" for repo in data["typescript"] for needle in repo["needles"]]
    except (KeyError, TypeError):
        raise Refused("repoqa release: expected typescript repos with needles that have path and name")
    return ids


def humaneval_order(directory):
    """The HumanEval-JS names in row_idx order. Only names leave this function."""
    files = sorted(name for name in os.listdir(directory) if HE_ROWS_RE.fullmatch(name))
    if not files:
        raise Refused("humaneval: no rows-humaneval-js-*.json file")
    try:
        rows = sorted((row["row_idx"], row["row"]["name"])
                      for name in files for row in read_json(os.path.join(directory, name))["rows"])
        names = [name for _, name in rows]
        numbers = [int(HE_NAME_RE.match(name).group(1)) for name in names]
    except (AttributeError, KeyError, TypeError):
        raise Refused("humaneval: expected rows with row_idx and a row.name of the form HumanEval_<number>_<name>")
    if [idx for idx, _ in rows] != list(range(len(rows))) or len(set(names)) != len(names):
        raise Refused("humaneval: row_idx must run 0..n-1 over unique names")
    if numbers != sorted(numbers):
        raise Refused("humaneval: the rows export is not in HumanEval index order")
    return names


def pilot_ids(path):
    data = read_json(path)
    try:
        needles = {f"{x['repo']}:{x['path']}:{x['name']}" for x in data["needles"]}
        return {"read": needles, "humaneval-js": set(data["humaneval"])}
    except (KeyError, TypeError):
        raise Refused("pilot sources: expected needles (repo, path, name) and humaneval names")


def record_slots(record, per_tool):
    """The compliant slots in rank order, each pool's eligible ids and the record's skips, from `selection` alone."""
    try:
        sel = record["selection"]
        spec = {"read": (sel["read"], per_tool, set(sel["read"]["inadmissible"])),
                "humaneval-js": (sel["humaneval"], per_tool * len(HE_TOOLS),
                                 set(sel["humaneval"]["inadmissible"]) | set(sel["humaneval"]["unbuildable"]))}
        shapes = {pool: (part["order"], part["n"], part["n_eligible"]) for pool, (part, _, _) in spec.items()}
    except (KeyError, TypeError):
        raise Refused("selection record: expected selection.read and selection.humaneval with order, n, n_eligible, "
                      "inadmissible (and unbuildable for humaneval)")
    slots, eligible, skip = [], {}, set()
    for pool, (order, n, n_eligible) in shapes.items():
        want = spec[pool][1]
        if not isinstance(order, list) or not all(isinstance(i, str) for i in order) or len(set(order)) != len(order) \
                or n != want or n_eligible != len(order) or len(order) < n:
            raise Refused(f"selection record: {pool} needs n {want} and n_eligible equal to the count of its unique string ids in order")
        bad = spec[pool][2]
        spare = iter(i for i in order[n:] if i not in bad)
        for rank, item in enumerate(order[:n], 1):
            if item in bad:
                item = next(spare, None)
                if item is None:
                    raise Refused(f"selection record: {pool} has no spare item for rank {rank}")
            tool = "read" if pool == "read" else HE_TOOLS[(rank - 1) // per_tool]
            slots.append(Slot(pool, tool, rank, item))
        eligible[pool], skip = set(order), skip | bad
    return slots, eligible, skip


def build_pools(eligible, orders, pilot):
    pools = {}
    for pool in POOLS:
        if len(set(orders[pool])) != len(orders[pool]):
            raise Refused(f"{pool}: the source order repeats an id")
        if not eligible[pool] <= set(orders[pool]):
            raise Refused(f"{pool}: {len(eligible[pool] - set(orders[pool]))} eligible ids of the record are not in the source dataset")
        if eligible[pool] & pilot[pool]:
            raise Refused(f"{pool}: {len(eligible[pool] & pilot[pool])} pilot items are eligible in the record")
        pools[pool] = [i for i in orders[pool] if i in eligible[pool] and i not in pilot[pool]]
    return pools


def ledger_problem(row, pool_of):
    if not isinstance(row, dict) or not {"item", "end"} <= set(row) or set(row) - {"item", "end", "reason", "tool"}:
        return "expected an object with item, end, reason and (unbuildable only) tool"
    if not isinstance(row["item"], str) or row["item"] not in pool_of:
        return "item is not a source item"
    if row["end"] not in ENDS:
        return "end must be passed, failed or unbuildable"
    if "reason" in row and not (isinstance(row["reason"], str) and CODE_RE.fullmatch(row["reason"])):
        return "reason must be a short code, not text"
    if "reason" not in row and row["end"] != "passed":
        return "a failed or unbuildable row needs a reason"
    if "tool" in row and (row["end"] != "unbuildable" or row["tool"] not in TOOLS or POOL_OF[row["tool"]] != pool_of[row["item"]]):
        return "tool belongs on an unbuildable row of its own pool"
    return None


def read_ledger(path, pool_of):
    """screened item -> (end, reason); items unbuildable for every tool; items unbuildable per tool."""
    screened, bad_all, bad_tool = {}, set(), {tool: set() for tool in TOOLS}
    if path is None:
        return screened, bad_all, bad_tool
    with open(path, encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    for number, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            row = json.loads(line)
        except ValueError:
            raise Refused(f"ledger line {number}: not JSON")
        problem = ledger_problem(row, pool_of)
        if problem:
            raise Refused(f"ledger line {number}: {problem}")
        if row["end"] == "unbuildable":
            (bad_tool[row["tool"]] if "tool" in row else bad_all).add(row["item"])
        elif row["item"] in screened:
            raise Refused(f"ledger line {number}: the item is screened twice")
        else:
            screened[row["item"]] = (row["end"], row.get("reason"))
    unbuildable = bad_all.union(*bad_tool.values())
    if set(screened) & unbuildable:
        raise Refused(f"ledger: {len(set(screened) & unbuildable)} item(s) are both screened and unbuildable")
    return screened, bad_all, bad_tool


def replay(slots, pools, skip_all, bad_tool, ends):
    """Name a replacement for every failed occupant, in passes, each pass in rank order."""
    occupant = [slot.item for slot in slots]
    used, short, replacements = set(occupant), set(), []
    while True:
        todo = [k for k in range(len(slots)) if k not in short and ends.get(occupant[k], ("",))[0] == "failed"]
        if not todo:
            return occupant, used, short, replacements
        for k in todo:
            pool, tool = slots[k].pool, slots[k].tool
            new = next((i for i in pools[pool] if i not in used and i not in skip_all and i not in bad_tool[tool]), None)
            if new is None:
                short.add(k)
            else:
                replacements.append((k, occupant[k], new))
                used.add(new)
                occupant[k] = new


def select(selection_path, repoqa_path, humaneval_dir, pilot_path, ledger_path, reserve, per_tool):
    slots, eligible, record_skip = record_slots(read_json(selection_path), per_tool)
    orders = {"read": repoqa_order(repoqa_path), "humaneval-js": humaneval_order(humaneval_dir)}
    pools = build_pools(eligible, orders, pilot_ids(pilot_path))
    pool_of = {item: pool for pool in POOLS for item in orders[pool]}
    if len(pool_of) != sum(len(orders[pool]) for pool in POOLS):
        raise Refused("the two source datasets share an id")
    ends, bad_all, bad_tool = read_ledger(ledger_path, pool_of)
    skip_all = record_skip | bad_all
    occupant, used, short, replacements = replay(slots, pools, skip_all, bad_tool, ends)
    stray = sorted(item for item in ends if item not in used)
    if stray:
        raise Refused(f"ledger: {len(stray)} screened item(s) were not named by the rule, e.g. " + ", ".join(stray[:3]))

    counts = {tool: {"slots": 0, "passed": 0, "pending": 0, "shortfall": 0, "replacements": 0, "unused": 0} for tool in TOOLS}
    for k, slot in enumerate(slots):
        counts[slot.tool]["slots"] += 1
        state = "shortfall" if k in short else "passed" if ends.get(occupant[k], ("",))[0] == "passed" else "pending"
        counts[slot.tool][state] += 1
    for k, _, _ in replacements:
        counts[slots[k].tool]["replacements"] += 1
    for tool in TOOLS:
        counts[tool]["unused"] = sum(1 for i in pools[POOL_OF[tool]] if i not in used and i not in skip_all and i not in bad_tool[tool])

    shortfall = {}
    for tool in TOOLS:
        ranks = [slots[k].rank for k in sorted(short) if slots[k].tool == tool]
        if ranks:
            shortfall.setdefault("slots", {})[tool] = ranks
    left = {pool: [i for i in pools[pool] if i not in used and i not in skip_all] for pool in POOLS}
    for pool, want in sorted(reserve.items()):
        if len(left[pool]) < want:
            shortfall.setdefault("reserve", {})[pool] = want - len(left[pool])
    out = {
        "schema": SCHEMA,
        "inputs": {"selection_sha256": sha256_of(selection_path), "repoqa_sha256": sha256_of(repoqa_path), "pilot_sha256": sha256_of(pilot_path),
                   "ledger_sha256": None if ledger_path is None else sha256_of(ledger_path),
                   "humaneval_sha256": {name: sha256_of(os.path.join(humaneval_dir, name))
                                        for name in sorted(os.listdir(humaneval_dir)) if HE_ROWS_RE.fullmatch(name)}},
        "counts": counts,
        "replacements": [{"pool": slots[k].pool, "tool": slots[k].tool, "rank": slots[k].rank, "failed": old,
                          "failed_reason": ends[old][1], "replacement": new} for k, old, new in replacements],
        "to_screen": [new for _, _, new in replacements if new not in ends],
        "shortfall": shortfall,
    }
    if reserve:
        out["reserve"] = {pool: left[pool][:want] for pool, want in sorted(reserve.items())}
    return out, shortfall


def parse_reserve(text):
    reserve = {}
    for part in filter(None, text.split(",")):
        pool, _, number = part.partition("=")
        if pool not in POOLS or not number.isdigit() or pool in reserve:
            raise Refused("--reserve expects read=N,humaneval-js=M")
        reserve[pool] = int(number)
    return reserve


def summary(out, shortfall, path):
    lines = [f"screening select (D58 item 4): wrote {os.path.basename(path)}"]
    for tool, c in sorted(out["counts"].items()):
        lines.append(f"{tool}: " + ", ".join(f"{key} {value}" for key, value in c.items()))
    lines.append(f"replacements named {len(out['replacements'])}, to screen {len(out['to_screen'])}")
    for pool, ids in out.get("reserve", {}).items():
        lines.append(f"reserve {pool}: {len(ids)}")
    for tool, ranks in shortfall.get("slots", {}).items():
        lines.append(f"SHORTFALL {tool}: {len(ranks)} slot(s) without a replacement, ranks " + ", ".join(map(str, ranks)))
    for pool, missing in shortfall.get("reserve", {}).items():
        lines.append(f"SHORTFALL reserve {pool}: {missing} item(s) short")
    return "\n".join(lines)


def cmd_select(args):
    if os.path.exists(args.out):
        raise Refused(f"{os.path.basename(args.out)} exists; this tool never overwrites")
    out, shortfall = select(args.selection, args.repoqa, args.humaneval, args.pilot, args.ledger, parse_reserve(args.reserve), args.per_tool)
    data = (json.dumps(out, indent=1, sort_keys=True) + "\n").encode("ascii")
    with open(args.out, "xb") as fh:
        fh.write(data)
    print(summary(out, shortfall, args.out))
    print("output sha256", hashlib.sha256(data).hexdigest())
    return 2 if shortfall else 0


def self_check():
    """Synthetic data in a scratch directory; every task-text field holds SENTINEL, which no output may carry."""
    passed = []

    def check(ok, what, quiet=False):
        if not ok:
            raise AssertionError(what)
        passed.append(what)
        if not quiet:
            print("ok:", what)

    def write(path, text):
        with open(path, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(text)

    with tempfile.TemporaryDirectory() as tmp:
        he_dir = os.path.join(tmp, "he")
        os.mkdir(he_dir)
        he_src = [f"HumanEval_{i}_f{i}" for i in range(20)]  # index order f0..f19; f0 and f1 pilot
        with gzip.open(os.path.join(tmp, "repoqa.json.gz"), "wt", encoding="utf-8") as fh:
            json.dump({"typescript": [{"repo": "R", "content": SENTINEL, "needles": [  # source order r01..r10; r01 pilot, r02 and r08 oversize
                {"path": "p.ts", "name": f"r{i:02d}", "description": SENTINEL} for i in range(1, 11)]}]}, fh)
        for page, (start, stop) in {"100": (0, 10), "0": (10, 20)}.items():  # page files out of order: row_idx decides
            rows = [{"row_idx": i, "row": {"name": he_src[i], "prompt": SENTINEL, "tests": SENTINEL}} for i in range(start, stop)]
            write(os.path.join(he_dir, f"rows-humaneval-js-{page}.json"), json.dumps({"rows": rows}))
        write(os.path.join(tmp, "pilot.json"), json.dumps({"needles": [{"repo": "R", "path": "p.ts", "name": "r01", "content": SENTINEL}],
                                                         "humaneval": {he_src[0]: {"prompt": SENTINEL}, he_src[1]: {"prompt": SENTINEL}}}))
        def r(*nums):
            return [f"R:p.ts:r{n:02d}" for n in nums]

        def f(*nums):
            return [f"HumanEval_{n}_f{n}" for n in nums]

        he_order = f(12, 5, 3, 17, 9, 2, 15, 8, 18, 6, 4, 19, 7, 10, 11, 13, 14, 16)  # key order; f5 unbuildable, f8 inadmissible
        write(os.path.join(tmp, "sources.json"), json.dumps({
            "needles": [{"content": SENTINEL}], "humaneval": {"x": {"prompt": SENTINEL, "tests": SENTINEL}},
            "selection": {"read": {"order": r(7, 3, 9, 5, 4, 10, 6), "n": 2, "n_eligible": 7, "inadmissible": {r(7)[0]: "x"}},
                          "humaneval": {"order": he_order, "n": 6, "n_eligible": 18, "inadmissible": {f(8)[0]: "x"},
                                        "unbuildable": {f(5)[0]: "x"}}}}))
        # slots: read rank 1 r09 (r07 inadmissible, first spare), rank 2 r03; humaneval 1 f12 and 2 f15 write (f5 unbuildable ->
        # first spare f15), 3 f3 and 4 f17 edit, 5 f9 and 6 f2 bash. Unused read pool in source order: r04 r05 r06 r10.
        # Unused humaneval pool in index order: f4 f6 f7 f10 f11 f13 f14 f16 f18 f19.
        counter = [0]

        def run(rows, reserve=None, expect=0):
            counter[0] += 1
            ledger = os.path.join(tmp, f"ledger{counter[0]}.jsonl")
            write(ledger, "".join(json.dumps(row) + "\n" for row in rows))
            out = os.path.join(tmp, f"out{counter[0]}.json")
            argv = ["select", "--selection", os.path.join(tmp, "sources.json"), "--repoqa", os.path.join(tmp, "repoqa.json.gz"),
                    "--humaneval", he_dir, "--pilot", os.path.join(tmp, "pilot.json"), "--ledger", ledger, "--out", out, "--per-tool", "2"]
            if reserve:
                argv += ["--reserve", reserve]
            captured, errors = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(captured), contextlib.redirect_stderr(errors):
                code = main(argv)
            check(code == expect, f"exit {code} == {expect} for ledger {counter[0]}", quiet=True)
            check(SENTINEL not in captured.getvalue() + errors.getvalue(), f"no task text on stdout or stderr (ledger {counter[0]})", quiet=True)
            if not os.path.exists(out):
                return None, errors.getvalue()
            with open(out, "rb") as fh:
                data = fh.read()
            check(SENTINEL.encode() not in data, f"no task text in the output file (ledger {counter[0]})", quiet=True)
            return json.loads(data), data

        def row(item, end, reason=None, tool=None):
            return {k: v for k, v in (("item", item), ("end", end), ("reason", reason), ("tool", tool)) if v}

        fails = [row(f(15)[0], "failed", "failed-acceptance"), row(f(17)[0], "failed", "unknown:E01"), row(f(9)[0], "failed", "budget-end")]
        out, _ = run([])
        check(out["replacements"] == [] and out["counts"]["write"]["slots"] == 2 and out["counts"]["bash"]["slots"] == 2
              and out["counts"]["read"]["slots"] == 2, "no failures: slots 2 per tool, no replacement")
        out, _ = run([], reserve="read=2,humaneval-js=3")
        check(out["reserve"] == {"read": r(4, 5), "humaneval-js": f(4, 6, 7)}, "the reserve is the next unused items in source order; the pilot, "
              "used, unbuildable and inadmissible items are skipped")
        out, _ = run(fails)
        check([(x["rank"], x["tool"], x["replacement"]) for x in out["replacements"]] == [(2, "write", f(4)[0]), (4, "edit", f(6)[0]), (5, "bash", f(7)[0])],
              "round 1: failures in rank order take the next items of the one shared pool, whatever their tool")
        check(out["to_screen"] == f(4, 6, 7) and out["replacements"][1]["failed_reason"] == "unknown:E01", "to_screen lists the named replacements; the reason is kept")
        out, _ = run(fails + [row(f(4)[0], "unbuildable", "no-edit-bug", "write")])
        check([x["replacement"] for x in out["replacements"]] == f(6, 4, 7), "an item unbuildable for write alone is skipped for the write task and goes to the edit task")
        out, _ = run(fails + [row(f(4)[0], "failed", "failed-acceptance"), row(f(6)[0], "passed", "admitted"), row(f(7)[0], "failed", "unknown:E02")])
        check([(x["rank"], x["failed"], x["replacement"]) for x in out["replacements"]] == [
            (2, f(15)[0], f(4)[0]), (4, f(17)[0], f(6)[0]), (5, f(9)[0], f(7)[0]), (2, f(4)[0], f(10)[0]), (5, f(7)[0], f(11)[0])],
            "a failed replacement is replaced again by the next item, for its own slot")
        check(out["to_screen"] == f(10, 11) and out["counts"]["edit"]["passed"] == 1 and out["counts"]["write"]["pending"] == 2,
              "only the unscreened replacements remain to screen; a passed replacement is final")
        out, _ = run([row(r(9)[0], "failed", "failed-acceptance"), row(r(3)[0], "failed", "budget-end"), row(r(4)[0], "failed", "failed-acceptance"),
                      row(r(5)[0], "passed", "admitted"), row(r(6)[0], "unbuildable", "no-witness")])
        check([(x["rank"], x["failed"], x["replacement"]) for x in out["replacements"]] == [
            (1, r(9)[0], r(4)[0]), (2, r(3)[0], r(5)[0]), (1, r(4)[0], r(10)[0])], "read: the same rule in the RepoQA order, an unbuildable item skipped")
        stop = [row(r(9)[0], "failed", "e"), row(r(3)[0], "failed", "e"), row(r(4)[0], "failed", "e"), row(r(5)[0], "failed", "e"),
                row(r(10)[0], "failed", "e"), row(r(6)[0], "failed", "e")]
        out, _ = run(stop, expect=2)
        check(out["shortfall"] == {"slots": {"read": [1, 2]}} and out["counts"]["read"]["shortfall"] == 2 and out["counts"]["read"]["unused"] == 0,
              "a pool that runs out is a named shortfall (exit 2) and keeps the failed items out of use")
        no_edit = [row(i, "unbuildable", "no-bug", "edit") for i in f(4, 6, 7, 10, 11, 13, 14, 16, 18, 19)]
        out, _ = run(fails + no_edit, expect=2)
        check(out["shortfall"] == {"slots": {"edit": [4]}} and out["replacements"][0]["tool"] == "write",
              "the shared pool runs out per tool: edit is short while write and bash still get items")
        out, _ = run([], reserve="humaneval-js=11", expect=2)
        check(out["shortfall"] == {"reserve": {"humaneval-js": 1}}, "a reserve larger than the pool is a named shortfall")
        first, again = run(fails)[1], run(fails)[1]
        check(first == again, "the same inputs give the same bytes")
        for name, bad in {"a screened item twice": fails + [row(f(15)[0], "passed")],
                          "a row for an item the rule did not name": [row(f(16)[0], "passed")],
                          "an id outside both datasets": [row("not-a-source-item", "failed", "e")],
                          "free text as a reason": [row(f(15)[0], "failed", "the model said TASKTEXT-D41 here")],
                          "an extra field": [dict(row(f(15)[0], "failed", "e"), prompt=SENTINEL)],
                          "an item both screened and unbuildable": [row(f(15)[0], "failed", "e"), row(f(15)[0], "unbuildable", "e")]}.items():
            _, message = run(bad, expect=1)
            check(isinstance(message, str) and "ledger" in message and SENTINEL not in message, f"refused: {name}")
    return len(passed)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--self-check", action="store_true", help="assert the rule on synthetic inputs and exit")
    sub = parser.add_subparsers(dest="command")
    cmd = sub.add_parser("select", help="name the reserve and the replacements")
    for flag in ("selection", "repoqa", "humaneval", "pilot", "out"):
        cmd.add_argument(f"--{flag}", required=True)
    cmd.add_argument("--ledger")
    cmd.add_argument("--reserve", default="", help="read=N,humaneval-js=M: also name the next N and M unused items")
    cmd.add_argument("--per-tool", type=int, default=PER_TOOL, help="self-check only; the registered value is 25")
    cmd.set_defaults(handler=cmd_select)
    args = parser.parse_args(argv)
    if args.self_check:
        print(f"self-check passed: {self_check()} checks (each run also asserts its exit code and that no task text reached stdout, stderr or the output)")
        return 0
    if args.command is None:
        parser.error("a command (select) or --self-check is required")
    try:
        return args.handler(args)
    except Refused as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    except OSError as exc:
        print(f"error: {type(exc).__name__} on {os.path.basename(str(exc.filename))}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
