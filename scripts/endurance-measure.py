#!/usr/bin/env python3
"""Measure an endurance series of development rounds, read-only, from their host-side round directories.

Usage: endurance-measure.py ROUNDS_TXT LOCAL_DIR OUT_JSON

ROUNDS_TXT lists the rounds in order ("index carrier manifest round_dir ..."). Each round directory under LOCAL_DIR
holds runs/pilot/journal.jsonl (the runner journal) and logs/condition1-{pre,post}.json (the guest's request, catalog
and ledger counts). The script reads only those, the round's run.json, its byte sizes and its rounds.status lines. A torn last
journal line of a round still running is skipped. It prints one table and writes OUT_JSON.

It never reads case text: step ids are split into role and configuration, and the case id is dropped. OUT_JSON does
carry runner-written text: void reasons and the round's last rounds.status line. Like fuzz-seeds.py it refuses a round
whose run.json is not quota_profile "rehearsal" or whose path names a pilot or study (D41).
"""
import collections
import json
import pathlib
import statistics
import sys


def dir_bytes(path: pathlib.Path) -> int:
    return sum(f.stat().st_size for f in path.rglob("*") if f.is_file()) if path.exists() else 0


def percentile(values, q):
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, max(0, round(q * (len(ordered) - 1))))] if ordered else None


def journal_stats(path: pathlib.Path) -> dict:
    kinds, voids, loss = collections.Counter(), collections.Counter(), collections.Counter()
    elapsed, by_config, metrics = [], collections.defaultdict(list), collections.Counter()
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    for number, line in enumerate(lines):
        try:
            entry = json.loads(line)
        except ValueError:
            if number == len(lines) - 1:
                break
            raise
        kinds[entry["kind"]] += 1
        if entry["kind"] == "void":
            voids[entry.get("reason", "")] += 1
        if entry["kind"] != "done":
            continue
        _, role, config, _ = entry["step_id"].rsplit("|", 3)
        elapsed.append(entry.get("elapsed_ms", 0))
        by_config[f"{config}/{role}"].append(entry.get("elapsed_ms", 0))
        outcome = entry.get("outcome") or {}
        loss[outcome.get("evidence_loss", "missing-outcome")] += 1
        if outcome.get("unknown_end"):
            metrics["unknown_end"] += 1
        if outcome.get("partial"):
            metrics["partial"] += 1
        for key in ("ceiling_typed_ends", "input_bound_ends", "dropped_tool_calls", "retries", "tools_disabled_calls"):
            metrics[key] += (outcome.get("metrics") or {}).get(key, 0)
    return {
        "entries": dict(kinds), "voids": dict(voids), "evidence_loss": dict(loss), "counters": dict(metrics),
        "unit_s": {"n": len(elapsed), "median": statistics.median(elapsed) / 1000 if elapsed else None,
                   "p95": percentile(elapsed, 0.95) / 1000 if elapsed else None,
                   "max": max(elapsed) / 1000 if elapsed else None, "sum_h": sum(elapsed) / 3.6e6},
        "unit_median_s_by_config_role": {k: statistics.median(v) / 1000 for k, v in sorted(by_config.items())},
    }


def condition(path: pathlib.Path) -> dict:
    if not path.exists():
        return {}
    d = json.loads(path.read_text(encoding="utf-8"))
    r, c, l = d.get("requests", {}), d.get("catalog", {}), d.get("ledger", {})
    return {"requests_accepted": r.get("accepted"), "requests_abandoned": r.get("abandoned"),
            "known_abandoned_ok": len(r.get("known_abandoned_ok", [])), "requests_open": len(r.get("open", [])),
            "catalog_reserved": c.get("reserved"), "catalog_terminal": c.get("terminal"),
            "catalog_open": len(c.get("open_admissions", [])), "catalog_undrained": len(c.get("undrained_scopes", [])),
            "ledger_records": l.get("records"), "ledger_open": l.get("open"), "ledger_uncertain": l.get("uncertain"),
            "ledger_settled": l.get("settled"), "ok": d.get("ok")}


def development_refusal(round_dir: pathlib.Path) -> str:
    if any("pilot" in part.lower() or "study" in part.lower() for part in round_dir.parts):
        return "a path component names a pilot or study"
    try:
        profile = json.loads((round_dir / "run.json").read_text(encoding="utf-8")).get("quota_profile")
    except (OSError, ValueError) as error:
        return f"no readable run.json ({error})"
    if profile != "rehearsal":
        return f"quota_profile {profile!r} is not rehearsal"
    return ""


def main() -> int:
    if len(sys.argv) != 4:
        print(__doc__, file=sys.stderr)
        return 2
    rounds_txt, local, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    status = (rounds_txt.parent / "rounds.status").read_text(encoding="utf-8", errors="replace")
    rows = []
    for line in rounds_txt.read_text(encoding="utf-8").splitlines():
        fields = line.split()
        if len(fields) < 4:
            continue
        index, carrier, name = fields[0], fields[1], fields[3]
        round_dir = (local / name).resolve()
        journal = round_dir / "runs" / "pilot" / "journal.jsonl"
        lines = [l for l in status.splitlines() if f"[{index} {name}]" in l]
        if not journal.exists() or not lines:
            continue
        if refusal := development_refusal(round_dir):
            print(f"refusing {round_dir}: {refusal}", file=sys.stderr)
            return 2
        stops = sum(" STOP: " in l for l in lines)
        rows.append({"index": int(index), "round": name, "carrier": carrier, "end": lines[-1].split("] ", 1)[-1][:300],
                     "stops": stops, "resumes": sum(" resume: " in l for l in lines),
                     "journal_bytes": journal.stat().st_size, "runs_bytes": dir_bytes(round_dir / "runs"),
                     "diag_bytes": dir_bytes(round_dir / "diag"), "logs_bytes": dir_bytes(round_dir / "logs"),
                     "journal": journal_stats(journal), "pre": condition(round_dir / "logs" / "condition1-pre.json"),
                     "post": condition(round_dir / "logs" / "condition1-post.json")})
    out.write_text(json.dumps(rows, indent=2))
    print("round  units  median_s  p95_s  max_s  unit_h  journal_MB  diag_MB  ledger_post  catalog_post  req_abandoned  uncertain")
    for r in rows:
        u, p = r["journal"]["unit_s"], r["post"]
        print(f"{r['index']:>5}  {u['n']:>5}  {u['median']:>8.1f}  {u['p95']:>5.1f}  {u['max']:>5.1f}  {u['sum_h']:>6.2f}  "
              f"{r['journal_bytes'] / 1e6:>10.2f}  {r['diag_bytes'] / 1e6:>7.1f}  {p.get('ledger_records')!s:>11}  "
              f"{p.get('catalog_reserved')!s:>12}  {p.get('requests_abandoned')!s:>13}  {p.get('ledger_uncertain')!s:>9}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
