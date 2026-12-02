#!/usr/bin/env python3
"""Extract fuzz seeds from the provider journals of development rounds.

Usage: fuzz-seeds.py OUT_DIR ROUND_DIR...

Each ROUND_DIR is a finished development round directory. D41 keeps pilot and
study contents out of development work, so before it writes anything the script
refuses every ROUND_DIR whose run.json is not quota_profile "rehearsal", or whose
resolved path has a component containing "pilot" or "study" in any case. It also
refuses an OUT_DIR inside this repository unless git ignores it (such as .local/),
because the seeds hold model output and workspace text. The script reads
diag/final/audit/*-provider-audit.jsonl and writes, deduplicated by SHA-256:

  OUT_DIR/sse/<sha>.sse      the raw SSE body of each provider_exchange
  OUT_DIR/sse/<sha>.cap      that exchange's completion cap (token_upper_bound)
  OUT_DIR/args/<tool>.<sha>.json   each captured tool call's arguments
  OUT_DIR/text/<sha>.txt     each string under a released tool result

The files hold model output and workspace text. Only the Go fuzz targets read
them, as bytes. Nothing here runs them.
"""
import base64
import hashlib
import json
import pathlib
import subprocess
import sys


def write_once(path: pathlib.Path, data: bytes) -> bool:
    if path.exists():
        return False
    path.write_bytes(data)
    return True


def strings_in(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for child in value.values():
            yield from strings_in(child)
    elif isinstance(value, list):
        for child in value:
            yield from strings_in(child)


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
    if len(sys.argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    out = pathlib.Path(sys.argv[1]).resolve()
    repo = pathlib.Path(__file__).resolve().parents[1]
    if (out == repo or repo in out.parents) and subprocess.run(
            ["git", "-C", str(repo), "check-ignore", "-q", "--no-index", str(out)]).returncode != 0:
        print(f"refusing OUT_DIR {out}: inside the repository and not ignored by git", file=sys.stderr)
        return 2
    rounds = [pathlib.Path(arg).resolve() for arg in sys.argv[2:]]
    for round_dir in rounds:
        if refusal := development_refusal(round_dir):
            print(f"refusing {round_dir}: {refusal}", file=sys.stderr)
            return 2
    for sub in ("sse", "args", "text"):
        (out / sub).mkdir(parents=True, exist_ok=True)
    counts = {"journals": 0, "sse": 0, "args": 0, "text": 0}
    for round_dir in rounds:
        for journal in sorted((round_dir / "diag" / "final" / "audit").glob("*-provider-audit.jsonl")):
            counts["journals"] += 1
            for line in journal.read_text(encoding="utf-8").splitlines():
                event = json.loads(line)["event"]
                data = json.loads(base64.b64decode(event["data"]))
                if event["kind"] == "provider_exchange" and data.get("response"):
                    sse = base64.b64decode(data["response"])
                    digest = hashlib.sha256(sse).hexdigest()
                    if write_once(out / "sse" / f"{digest}.sse", sse):
                        counts["sse"] += 1
                        cap = (data.get("host_call") or {}).get("token_upper_bound", 0)
                        (out / "sse" / f"{digest}.cap").write_text(str(cap))
                    call = data.get("tool_call")
                    if call and call.get("name") in ("read", "write", "edit", "bash"):
                        raw = json.dumps(call.get("arguments"), ensure_ascii=False).encode()
                        name = f"{call['name']}.{hashlib.sha256(raw).hexdigest()}.json"
                        counts["args"] += write_once(out / "args" / name, raw)
                elif event["kind"] == "provider_tool_result" and data.get("result"):
                    result = json.loads(base64.b64decode(data["result"]))
                    for text in strings_in(result):
                        if len(text) < 16:
                            continue
                        raw = text.encode("utf-8", "surrogatepass")
                        name = f"{hashlib.sha256(raw).hexdigest()}.txt"
                        counts["text"] += write_once(out / "text" / name, raw)
    print(json.dumps(counts))
    return 0


if __name__ == "__main__":
    sys.exit(main())
