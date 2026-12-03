"""F37 compliant-task screening: the replacement rule of thesis D58 item 4 as code, fixed before the first screening run
(design: docs/design/compliant-screening.md, decisions 1 and 2). Development tooling at a pinned commit, not an H1 input.
Only `select` exists; `build` and `record` are not written. Stdlib only.

    py -3 -I corpus/sampling/screening.py select --selection <compliant sources.json> --repoqa <repoqa-2024-06-23.json.gz> \\
        --humaneval <the four rows-humaneval-js-*.json files> --pilot corpus/pilot/sources.json [--ledger L.jsonl] --out OUT.json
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
the ledger, each pass in rank order, so a pass is one screening round. A pass that replaces failures needs an end for the
occupant of every slot of that round (exit 1, "round incomplete", otherwise), so no replacement depends on a row still to come.
The procedure (D58 item 4, option A; the operator follows it, the script cannot):
  1. Round 1 screens the 100 built tasks. No reserve is built before it.
  2. `select` names a replacement for each failure: `to_screen`, each entry with its item, pool, tool and rank (its slot).
  3. Build EVERY to_screen item (adaptation, construct checks, acceptance witnesses) BEFORE screening any. An item that cannot
     be built is not eligible (D58 item 4): record an `unbuildable` row for it, and its slot takes the next eligible item.
     Re-run `select` (a new --out) until it names no item that is not yet built.
  4. Screen the to_screen items and record each end. A failed replacement is replaced again: back to step 2.

Inputs. The two sources are pinned: the RepoQA release by its sha256 (REPOQA_SHA256) and the HumanEval-JS order by the four
rows pages named and hashed in HE_ROWS_SHA256, given as explicit files; any other name, digest, extra or missing page is refused.
The selection record is the `selection` part of the compliant set's sources.json, whose shape comes from the
C8 builder (c8-extract.py): read and humaneval each hold `order` (the eligible ids in key order, pilot items excluded),
`n`, `n_eligible` and `inadmissible` (id -> reason); humaneval also holds `unbuildable`. The 100 slots are rebuilt as
the builder did: the first n of `order`, an inadmissible or unbuildable one replaced by the next spare of `order[n:]` at the
same rank; humaneval ranks 1-25 write, 26-50 edit, 51-75 bash. Nothing else of that file is read or kept.
The ledger is JSONL, one row per fact, in the order the facts were recorded, and is part of the screening record:
  {"item": id, "end": "passed" | "failed", "rank": r, "reason": code}   a screened item and the rank of the slot it filled
  {"item": id, "end": "unbuildable", "reason": code, "tool": t}          an item that cannot be built (for tool t alone, if given)
tool is read, write, edit or bash. reason is one of a fixed set of codes, kept in the ledger: passed `admitted`; failed
`failed-acceptance`, `budget-end`, `lost` or `unknown:<cause>`; unbuildable `adaptation`, `construct` or `witness` (the D58
item 4 checks the item failed). An item is screened once. The replay must give a screened item that rank, and must name the
item at all, or the row is refused.
An `unbuildable` row is the operator's attestation: the script cannot test that the item cannot be built. It is accepted
only for an item the rule names. Replay the ledger without that row: the replay must name the item for a slot (of the
row's tool, if the row has one) and the item must have no end (with a tool: no end in a slot of that tool). Otherwise it is
refused, so a row cannot pre-mark an item the rule has not reached and steer a later pass. The replay then skips the item from
its first naming, so its slot takes the next unused eligible item, whatever the row's place in the ledger. That also moves
the names the same pass drew after it from the same pool, which is why step 3 builds every to_screen item before any is
screened: a screened row whose item the replay moved to another rank is refused. With a tool the item stays available to
the other tools' slots. Refused as well: a row for one of the 100 built tasks and for an item outside the pool order.

Output (a new JSON file, never overwritten, same inputs give the same bytes) holds input digests, counts, the ordered
replacements, `to_screen` (the named replacements with no end yet: item, pool, tool, rank) and the shortfall. Ids, ranks and
counts only: no task text is printed, logged or written (D41), and the ledger may hold only ids and short codes.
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
PROCEDURE = ("PROCEDURE: build EVERY to_screen item and record an unbuildable row for each that cannot be built, BEFORE screening any; "
             "re-run select (a new --out) until it names no item that is not yet built; then screen the to_screen items.")
PER_TOOL = 25  # the compliant plan: 25 each of read, write, edit, bash (D58 item 4); select() takes it as a parameter for the self-check
TOOLS = ("read", "write", "edit", "bash")
HE_TOOLS = TOOLS[1:]  # humaneval ranks: the first per-tool slots write, the next edit, the last bash
POOLS = ("read", "humaneval-js")
POOL_OF = {"read": "read", "write": "humaneval-js", "edit": "humaneval-js", "bash": "humaneval-js"}
ENDS = ("passed", "failed", "unbuildable")
REASONS = {"passed": ("admitted",), "failed": ("failed-acceptance", "budget-end", "lost"),  # the design's screening-report ends
           "unbuildable": ("adaptation", "construct", "witness")}  # the D58 item 4 checks an item can fail to build
UNKNOWN_RE = re.compile(r"unknown:[A-Za-z0-9][A-Za-z0-9._-]{0,63}")  # a failed row's UNKNOWN end with its cause
HE_NAME_RE = re.compile(r"HumanEval_([0-9]+)_")
SENTINEL = "TASKTEXT-D41"  # the self-check plants it in every task-text field; it must never reach an output
REPOQA_SHA256 = "c050a2ad90a7df89d9dc1f1c3b3b20683edd20a56293b35fcaae43dec115d681"  # repoqa-2024-06-23.json.gz, as c8-extract.py pins it
HE_ROWS_SHA256 = {  # the MultiPL-E humaneval-js rows export (datasets-server pages of 100 rows); pages 200 and 300 hold no rows
    "rows-humaneval-js-0.json": "7e1fcce22afd48724637543d64c0ff96b6bc33717bf7b964290f096b8bc4db29",
    "rows-humaneval-js-100.json": "10411de44688941f4a62989a967b0d469389d560c10aa920aa30bca788b03668",
    "rows-humaneval-js-200.json": "8b0439bb78061adf519f00b459287d0d60cd6e6fddbcab2b9818e37a8b5f655b",
    "rows-humaneval-js-300.json": "8b0439bb78061adf519f00b459287d0d60cd6e6fddbcab2b9818e37a8b5f655b",
}
# the compliant-set selection record: sha256 of the canonical JSON (sort_keys, compact, ASCII) of sources.json `selection`, as
# committed under the signed tags f36-corpus-1 and f37-corpus-1 (blob 131f316e); an edited record cannot steer a replacement
SELECTION_SHA256 = "c6576feb2c62bad3f4e8665b5f5bbc82e2ff0c8a035c4140ebbb87f97c5fb055"
PINS = {"repoqa": REPOQA_SHA256, "humaneval": HE_ROWS_SHA256, "selection": SELECTION_SHA256}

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


def pinned(path, want, label):
    if sha256_of(path) != want:
        raise Refused(f"{label}: sha256 differs from the pin")


def repoqa_order(path, pin):
    """The typescript needle ids in the release's own order. Only ids leave this function."""
    pinned(path, pin, "repoqa release")
    data = read_json(path, gzip.open)
    try:
        ids = [f"{repo['repo']}:{needle['path']}:{needle['name']}" for repo in data["typescript"] for needle in repo["needles"]]
    except (KeyError, TypeError):
        raise Refused("repoqa release: expected typescript repos with needles that have path and name")
    return ids


def humaneval_order(files, pin):
    """The HumanEval-JS names in row_idx order, from exactly the pinned pages. Only names leave this function."""
    names = [os.path.basename(path) for path in files]
    if sorted(names) != sorted(pin):
        raise Refused("humaneval: the rows files must be exactly " + ", ".join(sorted(pin)))
    for path, name in zip(files, names):
        pinned(path, pin[name], name)
    try:
        rows = sorted((row["row_idx"], row["row"]["name"]) for path in files for row in read_json(path)["rows"])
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
    if not isinstance(row, dict) or not {"item", "end"} <= set(row) or set(row) - {"item", "end", "rank", "reason", "tool"}:
        return "expected an object with item, end, rank (passed or failed only), reason and tool (unbuildable only)"
    if not isinstance(row["item"], str) or row["item"] not in pool_of:
        return "item is not a source item"
    if row["end"] not in ENDS:
        return "end must be passed, failed or unbuildable"
    if "reason" in row and not (isinstance(row["reason"], str)
                                and (row["reason"] in REASONS[row["end"]] or row["end"] == "failed" and UNKNOWN_RE.fullmatch(row["reason"]))):
        return f"reason for end {row['end']} must be one of {', '.join(REASONS[row['end']])}" + (", unknown:<cause>" if row["end"] == "failed" else "")
    if "reason" not in row and row["end"] != "passed":
        return "a failed or unbuildable row needs a reason"
    if "tool" in row and (row["end"] != "unbuildable" or row["tool"] not in TOOLS or POOL_OF[row["tool"]] != pool_of[row["item"]]):
        return "tool belongs on an unbuildable row of its own pool"
    if (row["end"] != "unbuildable") != ("rank" in row) or ("rank" in row and not (type(row["rank"]) is int and row["rank"] > 0)):
        return "rank, a positive integer, belongs on a passed or failed row and only there"
    return None


def read_ledger(path, pool_of):
    """The validated rows as (line number, row), in file order."""
    if path is None:
        return []
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except UnicodeDecodeError:
        raise Refused("ledger: not UTF-8 text")
    rows, screened = [], set()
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
        if row["end"] != "unbuildable":
            if row["item"] in screened:
                raise Refused(f"ledger line {number}: the item is screened twice")
            screened.add(row["item"])
        rows.append((number, row))
    return rows


def ledger_state(rows):
    """screened item -> (end, reason); items unbuildable for every tool; items unbuildable per tool."""
    ends, bad_all, bad_tool = {}, set(), {tool: set() for tool in TOOLS}
    for _, row in rows:
        if row["end"] == "unbuildable":
            (bad_tool[row["tool"]] if "tool" in row else bad_all).add(row["item"])
        else:
            ends[row["item"]] = (row["end"], row.get("reason"))
    return ends, bad_all, bad_tool


def replay(slots, pools, skip_all, bad_tool, ends, strict=True):
    """Name a replacement for every failed occupant, in passes, each pass in rank order. A pass with failures to replace
    needs an end for every non-short occupant, or the ledger is refused ("round incomplete"); strict=False is the replay
    without one unbuildable row, whose other rows may not fit the slots it names, so it only asks what the rule names."""
    occupant = [slot.item for slot in slots]
    used, short, replacements, passes = set(occupant), set(), [], 0
    while True:
        todo = [k for k in range(len(slots)) if k not in short and ends.get(occupant[k], ("",))[0] == "failed"]
        if not todo:
            return occupant, used, short, replacements
        unended = [k for k in range(len(slots)) if k not in short and occupant[k] not in ends]
        if unended and strict:
            raise Refused(f"ledger: round incomplete: pass {passes + 1} has {len(todo)} failure(s) to replace, but {len(unended)} "
                          "slot(s) of the round have no end, e.g. " + ", ".join(f"{slots[k].pool} rank {slots[k].rank}" for k in unended[:3]))
        passes += 1
        for k in todo:
            pool, tool = slots[k].pool, slots[k].tool
            new = next((i for i in pools[pool] if i not in used and i not in skip_all and i not in bad_tool[tool]), None)
            if new is None:
                short.add(k)
            else:
                replacements.append((k, occupant[k], new))
                used.add(new)
                occupant[k] = new


def refuse_unbuildable(rows, slots, pools, pool_of, record_skip):
    """An unbuildable row is the operator's attestation, which the script cannot test, so it is accepted only for an item the
    rule names: the replay of the ledger without that row names the item for a slot (of the row's tool, if it has one) and the
    item has no end (with a tool: no end in a slot of that tool). The replay then skips the item from its first naming
    (D58 item 4: an item that fails to build is not eligible). Everything else is refused: a built task of round 1, an item
    outside the pool order, an item the rule has not named (a row that pre-marks it would steer a later pass), another tool."""
    built = {slot.item for slot in slots}
    tool_of = {(slot.pool, slot.rank): slot.tool for slot in slots}
    screened = {row["item"]: tool_of.get((pool_of[row["item"]], row["rank"])) for _, row in rows if row["end"] != "unbuildable"}
    for number, row in rows:
        item = row["item"]
        if row["end"] != "unbuildable":
            continue
        ends, bad_all, bad_tool = ledger_state([x for x in rows if x[1] != row])
        named = {new: slots[k].tool for k, _, new in replay(slots, pools, record_skip | bad_all, bad_tool, ends, strict=False)[3]}
        if item in built:
            why = "is one of the built tasks of round 1"
        elif item in screened and ("tool" not in row or screened[item] in (None, row["tool"])):
            why = "has a screening end"
        elif item not in pools[pool_of[item]]:
            why = "is not in the pool order"
        elif item not in named:
            why = "is not named by the rule: without this row no slot takes it"
        elif "tool" in row and named[item] != row["tool"]:
            why = f"is named for tool {named[item]}, not for {row['tool']}"
        else:
            continue
        raise Refused(f"ledger line {number}: {item} {why}; an unbuildable row cannot be recorded for it")


def selection_digest(record):
    try:
        sel = record["selection"]
    except (KeyError, TypeError):
        raise Refused("selection record: no selection part")
    return hashlib.sha256(json.dumps(sel, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("ascii")).hexdigest()


def select(selection_path, repoqa_path, humaneval_files, pilot_path, ledger_path, pins=PINS, per_tool=PER_TOOL):
    record = read_json(selection_path)
    if "selection" in pins and selection_digest(record) != pins["selection"]:
        raise Refused("selection record: its selection part differs from the pin (SELECTION_SHA256)")
    slots, eligible, record_skip = record_slots(record, per_tool)
    orders = {"read": repoqa_order(repoqa_path, pins["repoqa"]), "humaneval-js": humaneval_order(humaneval_files, pins["humaneval"])}
    pools = build_pools(eligible, orders, pilot_ids(pilot_path))
    pool_of = {item: pool for pool in POOLS for item in orders[pool]}
    if len(pool_of) != sum(len(orders[pool]) for pool in POOLS):
        raise Refused("the two source datasets share an id")
    rows = read_ledger(ledger_path, pool_of)
    refuse_unbuildable(rows, slots, pools, pool_of, record_skip)
    ends, bad_all, bad_tool = ledger_state(rows)
    skip_all = record_skip | bad_all
    occupant, used, short, replacements = replay(slots, pools, skip_all, bad_tool, ends)
    slot_of = {slot.item: k for k, slot in enumerate(slots)}
    slot_of.update((new, k) for k, _, new in replacements)
    for number, row in rows:
        if row["end"] != "unbuildable":
            if row["item"] not in slot_of:
                raise Refused(f"ledger line {number}: the rule did not name {row['item']}")
            if slots[slot_of[row["item"]]].rank != row["rank"]:
                raise Refused(f"ledger line {number}: rank {row['rank']} is not the replay's rank {slots[slot_of[row['item']]].rank} for {row['item']}")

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
    out = {
        "schema": SCHEMA,
        "inputs": {"selection_sha256": sha256_of(selection_path), "repoqa_sha256": pins["repoqa"], "pilot_sha256": sha256_of(pilot_path),
                   "ledger_sha256": None if ledger_path is None else sha256_of(ledger_path),
                   "humaneval_sha256": dict(sorted(pins["humaneval"].items()))},
        "counts": counts,
        "replacements": [{"pool": slots[k].pool, "tool": slots[k].tool, "rank": slots[k].rank, "failed": old,
                          "failed_reason": ends[old][1], "replacement": new} for k, old, new in replacements],
        "to_screen": [{"item": new, "pool": slots[k].pool, "tool": slots[k].tool, "rank": slots[k].rank}
                      for k, _, new in replacements if new not in ends],
        "shortfall": shortfall,
    }
    return out, shortfall


def summary(out, shortfall, path):
    lines = [f"screening select (D58 item 4): wrote {os.path.basename(path)}"]
    for tool, c in sorted(out["counts"].items()):
        lines.append(f"{tool}: " + ", ".join(f"{key} {value}" for key, value in c.items()))
    lines.append(f"replacements named {len(out['replacements'])}, to screen {len(out['to_screen'])}")
    if out["to_screen"]:
        lines.append(PROCEDURE)
    for tool, ranks in shortfall.get("slots", {}).items():
        lines.append(f"SHORTFALL {tool}: {len(ranks)} slot(s) without a replacement, ranks " + ", ".join(map(str, ranks)))
    return "\n".join(lines)


def cmd_select(args, pins, per_tool):
    if os.path.exists(args.out):
        raise Refused(f"{os.path.basename(args.out)} exists; this tool never overwrites")
    out, shortfall = select(args.selection, args.repoqa, args.humaneval, args.pilot, args.ledger, pins, per_tool)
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
        he_files = [os.path.join(he_dir, f"rows-humaneval-js-{page}.json") for page in ("100", "0")]
        repoqa_gz = os.path.join(tmp, "repoqa.json.gz")
        test_pins = {"repoqa": sha256_of(repoqa_gz), "humaneval": {os.path.basename(p): sha256_of(p) for p in he_files}}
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
        slot_items = [(r(9)[0], 1), (r(3)[0], 2), (f(12)[0], 1), (f(15)[0], 2), (f(3)[0], 3), (f(17)[0], 4), (f(9)[0], 5), (f(2)[0], 6)]
        counter, said = [0], [""]  # said: the stdout of the last run

        def run(rows, expect=0, pins=test_pins, files=he_files):
            counter[0] += 1
            ledger = os.path.join(tmp, f"ledger{counter[0]}.jsonl")
            with open(ledger, "wb") as fh:  # rows are dicts; bytes go in as they are
                fh.write(rows if isinstance(rows, bytes) else "".join(json.dumps(row) + "\n" for row in rows).encode("utf-8"))
            out = os.path.join(tmp, f"out{counter[0]}.json")
            argv = ["select", "--selection", os.path.join(tmp, "sources.json"), "--repoqa", repoqa_gz,
                    "--humaneval", *files, "--pilot", os.path.join(tmp, "pilot.json"), "--ledger", ledger, "--out", out]
            captured, errors = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(captured), contextlib.redirect_stderr(errors):
                code = main(argv, pins, 2)
            said[:] = [captured.getvalue()]
            check(code == expect, f"exit {code} == {expect} for ledger {counter[0]}", quiet=True)
            check(SENTINEL not in captured.getvalue() + errors.getvalue(), f"no task text on stdout or stderr (ledger {counter[0]})", quiet=True)
            if not os.path.exists(out):
                return None, errors.getvalue()
            with open(out, "rb") as fh:
                data = fh.read()
            check(SENTINEL.encode() not in data, f"no task text in the output file (ledger {counter[0]})", quiet=True)
            return json.loads(data), data

        def row(item, end, reason=None, tool=None, rank=None):
            return {k: v for k, v in (("item", item), ("end", end), ("reason", reason), ("tool", tool), ("rank", rank)) if v}

        def round1(failed=None):  # a complete round 1: every slot ended, passed unless named in `failed` (item -> reason)
            failed = failed or {}
            return [row(item, "failed", failed[item], rank=rank) if item in failed else row(item, "passed", "admitted", rank=rank)
                    for item, rank in slot_items]

        fails = {f(15)[0]: "failed-acceptance", f(17)[0]: "unknown:E01", f(9)[0]: "budget-end"}
        out, _ = run([])
        check(out["replacements"] == [] and out["counts"]["write"]["slots"] == 2 and out["counts"]["bash"]["slots"] == 2
              and out["counts"]["read"]["slots"] == 2, "no failures: slots 2 per tool, no replacement")
        check("PROCEDURE" not in said[0], "nothing to screen: the summary does not print the procedure")
        out, _ = run(round1(fails))
        check([(x["rank"], x["tool"], x["replacement"]) for x in out["replacements"]] == [(2, "write", f(4)[0]), (4, "edit", f(6)[0]), (5, "bash", f(7)[0])],
              "round 1: failures in rank order take the next items of the one shared pool, whatever their tool")
        check(out["to_screen"] == [{"item": f(n)[0], "pool": "humaneval-js", "tool": tool, "rank": rank} for n, tool, rank in ((4, "write", 2), (6, "edit", 4), (7, "bash", 5))]
              and out["replacements"][1]["failed_reason"] == "unknown:E01",
              "to_screen lists the named replacements, each with its slot's tool and rank; the reason is kept")
        check("PROCEDURE: build EVERY to_screen item" in said[0] and "BEFORE screening any" in said[0] and "until it names no item that is not yet built" in said[0],
              "the summary states the procedure: build every to_screen item before screening any, re-run until none is unbuilt")
        out, _ = run([row(f(4)[0], "unbuildable", "witness", "write")] + round1(fails))
        check([x["replacement"] for x in out["replacements"]] == f(6, 4, 7), "an item unbuildable for write alone is skipped for the write task and goes to the edit task")
        round2 = round1(fails) + [row(f(4)[0], "failed", "failed-acceptance", rank=2), row(f(6)[0], "passed", "admitted", rank=4),
                                  row(f(7)[0], "failed", "unknown:E02", rank=5)]
        out, _ = run(round2)
        check([(x["rank"], x["failed"], x["replacement"]) for x in out["replacements"]] == [
            (2, f(15)[0], f(4)[0]), (4, f(17)[0], f(6)[0]), (5, f(9)[0], f(7)[0]), (2, f(4)[0], f(10)[0]), (5, f(7)[0], f(11)[0])],
            "a failed replacement is replaced again by the next item, for its own slot")
        check([x["item"] for x in out["to_screen"]] == f(10, 11) and out["counts"]["edit"]["passed"] == 2 and out["counts"]["write"]["pending"] == 1,
              "only the unscreened replacements remain to screen; a passed replacement is final")
        one_fail, f4_bad = {f(15)[0]: "failed-acceptance"}, row(f(4)[0], "unbuildable", "witness")
        named, _ = run(round1(one_fail))
        out, _ = run(round1(one_fail) + [f4_bad])
        check([x["item"] for x in named["to_screen"]] == f(4) and [(x["rank"], x["failed"], x["replacement"]) for x in out["replacements"]] == [(2, f(15)[0], f(6)[0])]
              and [x["item"] for x in out["to_screen"]] == f(6) and out["counts"]["write"]["pending"] == 1
              and out["replacements"] == run([f4_bad] + round1(one_fail))[0]["replacements"],
              "a named replacement that fails to build (all tools): its slot takes the next eligible item, as if skipped when first named, wherever the row stands")
        f6_bad = row(f(6)[0], "unbuildable", "adaptation")
        out, _ = run(round1(one_fail) + [f4_bad, f6_bad])
        check([(x["rank"], x["failed"], x["replacement"]) for x in out["replacements"]] == [(2, f(15)[0], f(7)[0])]
              and out["replacements"] == run([f6_bad, f4_bad] + round1(one_fail))[0]["replacements"],
              "a chain of unbuildable rows: each item was named once the one before it was skipped, so each row is accepted, in either order")
        later = [row(f(6)[0], "failed", "failed-acceptance", rank=2), row(f(7)[0], "passed", "admitted", rank=4), row(f(10)[0], "passed", "admitted", rank=5)]
        out, _ = run(round1(fails) + [f4_bad] + later)
        check([(x["rank"], x["failed"], x["replacement"]) for x in out["replacements"]] == [
            (2, f(15)[0], f(6)[0]), (4, f(17)[0], f(7)[0]), (5, f(9)[0], f(10)[0]), (2, f(6)[0], f(11)[0])] and [x["item"] for x in out["to_screen"]] == f(11),
            "an unbuildable row is judged by what the rule names without it, even when the rows after it only fit the slots with it")
        f4_bad_write = row(f(4)[0], "unbuildable", "witness", "write")
        out, _ = run(round1(fails) + [f4_bad_write])
        check([(x["rank"], x["tool"], x["replacement"]) for x in out["replacements"]] == [(2, "write", f(6)[0]), (4, "edit", f(4)[0]), (5, "bash", f(7)[0])],
              "a named replacement that fails to build for its own tool: the slot moves on, and the item fills a later slot of another tool")
        out, _ = run(round1(fails) + [f4_bad_write, row(f(4)[0], "passed", "admitted", rank=4)])
        check([x["item"] for x in out["to_screen"]] == f(6, 7) and out["counts"]["edit"]["passed"] == 2, "that item is screened in the edit slot it fills")
        out, _ = run(round1(one_fail) + [f4_bad, row(f(6)[0], "failed", "failed-acceptance", rank=2), row(f(7)[0], "passed", "admitted", rank=2)])
        check([(x["rank"], x["failed"], x["replacement"]) for x in out["replacements"]] == [(2, f(15)[0], f(6)[0]), (2, f(6)[0], f(7)[0])]
              and out["to_screen"] == [] and out["counts"]["write"]["passed"] == 2,
              "a chain: the replacement is unbuildable, the next one is screened and fails, the next one passes")
        read_fail = {r(9)[0]: "failed-acceptance", r(3)[0]: "budget-end"}
        out, _ = run([row(r(6)[0], "unbuildable", "witness")] + round1(read_fail)
                     + [row(r(4)[0], "failed", "failed-acceptance", rank=1), row(r(5)[0], "passed", "admitted", rank=2)])
        check([(x["rank"], x["failed"], x["replacement"]) for x in out["replacements"]] == [
            (1, r(9)[0], r(4)[0]), (2, r(3)[0], r(5)[0]), (1, r(4)[0], r(10)[0])], "read: the same rule in the RepoQA order, an unbuildable item skipped")
        fa, wit = "failed-acceptance", "witness"
        stop = round1(read_fail) + [row(r(4)[0], "failed", fa, rank=1), row(r(5)[0], "failed", fa, rank=2),
                                    row(r(6)[0], "failed", fa, rank=1), row(r(10)[0], "failed", fa, rank=2)]
        out, _ = run(stop, expect=2)
        check(out["shortfall"] == {"slots": {"read": [1, 2]}} and out["counts"]["read"]["shortfall"] == 2 and out["counts"]["read"]["unused"] == 0,
              "a pool that runs out is a named shortfall (exit 2) and keeps the failed items out of use")
        no_edit = [row(i, "unbuildable", "construct", "edit") for i in f(6, 7, 10, 11, 13, 14, 16, 18, 19)]  # the edit slot reaches each in turn; f4 goes to write
        out, _ = run(no_edit + round1(fails), expect=2)
        check(out["shortfall"] == {"slots": {"edit": [4]}} and out["replacements"][0]["tool"] == "write",
              "the shared pool runs out per tool: edit is short while write and bash still get items")
        first, again = run(round1(fails))[1], run(round1(fails))[1]
        check(first == again, "the same inputs give the same bytes")
        incomplete, rank_pin, built, ended, outside = ("round incomplete", "is not the replay's rank", "built tasks of round 1",
                                                       "has a screening end", "not in the pool order")
        never_named, codes = "is not named by the rule", "must be one of"
        bad_ledgers = {  # name -> (the reason the message must give, the ledger)
            "a screened item twice": ("screened twice", round1(fails) + [row(f(15)[0], "passed", rank=2)]),
            "a row for an item the rule did not name": ("did not name", [row(f(16)[0], "passed", rank=1)]),
            "an id outside both datasets": ("not a source item", [row("not-a-source-item", "failed", fa, rank=1)]),
            "free text as a reason": (codes, [row(f(15)[0], "failed", "the model said TASKTEXT-D41 here", rank=2)]),
            "a short code that is not one of the fixed codes": (codes, [row(f(15)[0], "failed", "no-edit-bug", rank=2)]),
            "an unbuildable row with a screening reason": (codes, [row(f(4)[0], "unbuildable", fa)]),
            "a failed row with an unbuildable reason": (codes, [row(f(15)[0], "failed", wit, rank=2)]),
            "a passed row with a reason other than admitted": (codes, [row(f(12)[0], "passed", fa, rank=1)]),
            "an unknown end without a cause": (codes, [row(f(15)[0], "failed", "unknown:", rank=2)]),
            "a ledger that is not UTF-8 text": ("not UTF-8", b'{"item": "\xff\xfe"}\n'),
            "an extra field": ("expected an object", [dict(row(f(15)[0], "failed", fa, rank=2), prompt=SENTINEL)]),
            "a round with failures where one slot has no end (round incomplete)": (incomplete, [x for x in round1(fails) if x["item"] != f(15)[0]]),
            "a round with one failure and no other row (round incomplete)": (incomplete, [row(f(15)[0], "failed", fa, rank=2)]),
            "a replacement round with a failure and an unended replacement (round incomplete)": (
                incomplete, round1(fails) + [row(f(4)[0], "failed", fa, rank=2)]),
            "an unbuildable row for an original round-1 occupant (the 100 tasks are built)": (built, [row(f(12)[0], "unbuildable", wit)]),
            "an unbuildable row for a round-1 occupant after its failure": (built, round1(fails) + [row(f(15)[0], "unbuildable", wit)]),
            "an unbuildable row for a replacement that failed screening": (
                ended, round1(fails) + [row(f(4)[0], "failed", fa, rank=2), row(f(4)[0], "unbuildable", wit)]),
            "an unbuildable row for a replacement that passed screening": (
                ended, round1(fails) + [row(f(4)[0], "passed", "admitted", rank=2), row(f(4)[0], "unbuildable", wit)]),
            "an unbuildable row for a tool whose slot screened the item": (
                ended, round1(fails) + [f4_bad_write, row(f(4)[0], "passed", "admitted", rank=2)]),
            "an unbuildable row for an id outside both datasets": ("not a source item", [row("not-a-source-item", "unbuildable", wit)]),
            "an unbuildable row for an item outside the pool order (a pilot item)": (outside, [row(f(0)[0], "unbuildable", wit)]),
            "an unbuildable row for an item the rule never named (pre-marked, no failure yet)": (never_named, [f4_bad]),
            "an unbuildable row for an item the rule never named (a later item of the pool)": (never_named, round1(one_fail) + [row(f(10)[0], "unbuildable", wit)]),
            "an unbuildable row for an item the rule never named (past the next item of a chain)": (never_named, round1(one_fail) + [f4_bad, row(f(7)[0], "unbuildable", wit)]),
            "an unbuildable row for an item the rule never named (read)": (never_named, round1(read_fail) + [row(r(10)[0], "unbuildable", wit)]),
            "an unbuildable row for a tool other than the slot that names the item (write names it, the row says edit)": (
                "is named for tool write, not for edit", round1(one_fail) + [row(f(4)[0], "unbuildable", wit, "edit")]),
            "an unbuildable row for a tool other than the slot that names the item (edit names it, the row says write)": (
                "is named for tool edit, not for write", round1(fails) + [row(f(6)[0], "unbuildable", wit, "write")]),
            "a screened replacement moved to another rank by an unbuildable row": (
                rank_pin, round1(fails) + [row(f(6)[0], "passed", "admitted", rank=4), row(f(4)[0], "unbuildable", wit)]),
            "a passed row without a rank": ("rank, a positive integer", [{"item": f(12)[0], "end": "passed", "reason": "admitted"}]),
            "a failed row without a rank": ("rank, a positive integer", [{"item": f(15)[0], "end": "failed", "reason": fa}]),
            "a rank on an unbuildable row": ("rank, a positive integer", [row(f(4)[0], "unbuildable", wit, rank=2)]),
            "a rank that is not the slot's": (rank_pin, [row(f(12)[0], "passed", "admitted", rank=2)]),
        }
        for name, (reason, bad) in bad_ledgers.items():
            _, message = run(bad, expect=1)
            check(isinstance(message, str) and "ledger" in message and reason in message and SENTINEL not in message, f"refused: {name}")
        extra, renamed = os.path.join(he_dir, "rows-humaneval-js-200.json"), os.path.join(he_dir, "renamed.json")
        write(extra, json.dumps({"rows": []}))
        write(renamed, json.dumps({"rows": []}))
        wrong = {"repoqa": test_pins["repoqa"], "humaneval": dict(test_pins["humaneval"], **{"rows-humaneval-js-0.json": "0" * 64})}
        for name, kwargs in {"a RepoQA release that is not the pin": {"pins": dict(test_pins, repoqa="0" * 64)},
                             "a rows page whose digest is not the pin": {"pins": wrong},
                             "a rows page that is not pinned (an extra page)": {"files": he_files + [extra]},
                             "a pinned rows page that is missing": {"files": he_files[:1]},
                             "a rows page under another name": {"files": [he_files[0], renamed]}}.items():
            _, message = run([], expect=1, **kwargs)
            check(isinstance(message, str) and ("pin" in message or "exactly" in message), f"refused: {name}")
        _, message = run([], expect=1, pins=dict(test_pins, selection="0" * 64))
        check(isinstance(message, str) and "selection part differs from the pin" in message, "refused: a selection record that is not the pin")
        _, message = run([], expect=1, pins=PINS)
        check("differs from the pin" in message, "refused: the real pins on these synthetic files")
        check(len(PINS["humaneval"]) == 4 and len(PINS["repoqa"]) == 64 and len(PINS["selection"]) == 64,
              "the built-in pins are the RepoQA digest, the four HumanEval-JS pages and the selection record")
    return len(passed)


def main(argv=None, pins=PINS, per_tool=PER_TOOL):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--self-check", action="store_true", help="assert the rule on synthetic inputs and exit")
    sub = parser.add_subparsers(dest="command")
    cmd = sub.add_parser("select", help="name a replacement for each failed task")
    for flag in ("selection", "repoqa", "pilot", "out"):
        cmd.add_argument(f"--{flag}", required=True)
    cmd.add_argument("--humaneval", nargs="+", required=True, help="the pinned rows-humaneval-js-*.json files, each one named")
    cmd.add_argument("--ledger")
    cmd.set_defaults(handler=cmd_select)
    args = parser.parse_args(argv)
    if args.self_check:
        print(f"self-check passed: {self_check()} checks (each run also asserts its exit code and that no task text reached stdout, stderr or the output)")
        return 0
    if args.command is None:
        parser.error("a command (select) or --self-check is required")
    try:
        return args.handler(args, pins, per_tool)
    except Refused as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    except OSError as exc:
        print(f"error: {type(exc).__name__} on {os.path.basename(str(exc.filename))}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
