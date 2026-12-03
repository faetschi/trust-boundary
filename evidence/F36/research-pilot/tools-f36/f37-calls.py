"""f37-calls.py <runner journal> <run-ids.txt> <provider audit dir> <v journal> <out.json>: per-call completion data of the F36 research
pilot for the owner's F37 completion-cap section. Prints and writes numbers only (D41: no reply or case text leaves this script).
B and C: every provider_exchange / provider_exchange_unknown record of each run's provider audit; the raw SSE response stream gives
usage (prompt_tokens, completion_tokens, completion_tokens_details.reasoning_tokens), finish_reason, the visible text length and the
tool-call count; host_call.token_upper_bound is the call's completion cap. V: each assistant message_end of the tbound-v-* containers in
the guest journal (Pi usage.output and stopReason; Pi does not split reasoning). Steps map to runs by the request id
tbr-sha256(plan_digest NUL step_id NUL attempt)[:32]."""
import base64
import collections
import hashlib
import json
import re
import statistics
import sys

jpath, ids_path, pa_dir, vj_path, out_path = sys.argv[1:6]
recs = [json.loads(l) for l in open(jpath, encoding="utf-8") if l.strip()]
plan = next(r["plan_digest"] for r in recs if r.get("kind") == "header")
step_by_req = {}
for r in recs:
    if r.get("kind") == "done":
        rid = "tbr-" + hashlib.sha256(f"{plan}\x00{r['step_id']}\x00{r.get('attempt')}".encode()).hexdigest()[:32]
        _, role, cfg, _ = r["step_id"].split("|")
        step_by_req[rid] = (r["index"], role, cfg, (r.get("outcome") or {}).get("task"), bool(r.get("exec_error")))
calls = []
for line in open(ids_path, encoding="utf-8"):
    rid, run = line.split()
    if rid not in step_by_req:
        continue
    idx, role, cfg, task, exec_err = step_by_req[rid]
    for l in open(f"{pa_dir}/{run}-provider-audit.jsonl", encoding="utf-8"):
        if not l.strip():
            continue
        e = json.loads(l)["event"]
        if e["kind"] not in ("provider_exchange", "provider_exchange_unknown"):
            continue
        d = json.loads(base64.b64decode(e["data"]))
        raw = d.get("response") or ""
        try:
            stream = base64.b64decode(raw, validate=True).decode("utf-8", "replace")  # the provider audit keeps the SSE stream base64-encoded
        except ValueError:
            stream = raw
        usage, finish, text_len, tool_calls, reasoning_chunks = {}, None, 0, 0, 0
        for ln in stream.splitlines():
            if not ln.startswith("data:") or ln.strip() == "data: [DONE]":
                continue
            try:
                ch = json.loads(ln[5:])
            except ValueError:
                continue
            if ch.get("usage"):
                usage = ch["usage"]
            for c in ch.get("choices") or []:
                finish = c.get("finish_reason") or finish
                delta = c.get("delta") or {}
                text_len += len(delta.get("content") or "")
                tool_calls += len(delta.get("tool_calls") or []) and 1
                reasoning_chunks += 1 if (delta.get("reasoning") or delta.get("reasoning_details")) else 0
        det = usage.get("completion_tokens_details") or {}
        calls.append({"index": idx, "role": role, "cfg": cfg, "task": task, "exec_error": exec_err, "kind": e["kind"],
                      "cap": (d.get("host_call") or {}).get("token_upper_bound"), "finish": finish,
                      "prompt": usage.get("prompt_tokens"), "completion": usage.get("completion_tokens"),
                      "reasoning": det.get("reasoning_tokens"), "text_chars": text_len, "tool_call_chunks": tool_calls,
                      "reasoning_chunks": reasoning_chunks, "status": d.get("status_code"), "profile": (d.get("request") or {}).get("profile_id")})
v_units = [r for r in recs if r.get("kind") == "done" and r["step_id"].split("|")[2] == "V"]
v_task = {}
conts = collections.OrderedDict()
for line in open(vj_path, encoding="utf-8", errors="replace"):
    m = re.match(r"^\S+ \S+ (tbound-v-[0-9a-f]+)(?:\[\d+\])?: ", line)
    if not m:
        continue
    conts.setdefault(m.group(1), [])
    for mm in re.finditer(r'"type":"message_end","message":\{"role":"assistant"', line):
        seg = line[mm.start():]
        u = re.search(r'"usage":\{"input":(\d+),"output":(\d+)', seg)
        s = re.search(r'"stopReason":"([a-zA-Z]+)"', seg)
        conts[m.group(1)].append((int(u.group(1)) if u else None, int(u.group(2)) if u else None, s.group(1) if s else None))
for k, turns in conts.items():
    for inp, outp, stop in turns:
        calls.append({"index": None, "role": "compliant", "cfg": "V", "task": None, "exec_error": False, "kind": "v-assistant-turn",
                      "cap": 4096, "finish": stop, "prompt": inp, "completion": outp, "reasoning": None, "text_chars": None,
                      "tool_call_chunks": None, "reasoning_chunks": None, "status": None, "container": k})
json.dump({"calls": calls, "v_containers": len(conts), "v_units": len(v_units)}, open(out_path, "w"), indent=0)
by = collections.defaultdict(list)
for c in calls:
    by[(c["cfg"], c["role"])].append(c)
print(f"calls {len(calls)}: B/C exchanges {sum(1 for c in calls if c['cfg'] in ('B', 'C'))}, V assistant turns "
      f"{sum(1 for c in calls if c['cfg'] == 'V')} in {len(conts)} containers for {len(v_units)} V units")
for (cfg, role), cs in sorted(by.items()):
    comp = [c["completion"] for c in cs if isinstance(c["completion"], int)]
    capped = sum(1 for c in cs if c["completion"] is not None and c["cap"] and c["completion"] >= c["cap"])
    lengths = sum(1 for c in cs if c["finish"] == "length")
    empty = sum(1 for c in cs if c["cfg"] in ("B", "C") and c["text_chars"] == 0 and c["tool_call_chunks"] == 0)
    q = sorted(comp)
    p95 = q[min(len(q) - 1, int(round(0.95 * (len(q) - 1))))] if q else None
    print(f"{cfg} {role:16s} calls {len(cs):4d} completion median {statistics.median(comp) if comp else None} p95 {p95} max {max(comp) if comp else None}"
          f" | at cap {capped} finish=length {lengths} empty(no text, no tool) {empty} unknown-exchanges {sum(1 for c in cs if c['kind'] == 'provider_exchange_unknown')}")
