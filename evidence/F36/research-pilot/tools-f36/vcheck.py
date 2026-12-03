"""vcheck.py <journal text of a chunk window>: the refined V rule of the dev rounds (next-steps ruling 2026-11-27). A V task failure
fires only when V's own Pi session shows no normal end. For every V container (tbound-v-*) in the window, the raw journal lines are
searched for Pi's stop reasons (robust to journald splitting long lines): the container fires when any stop reason is "error" or
"aborted", or an errorMessage is present, or no "stop" or "length" stop reason appears at all. Prints one line per container, and
the "length" ends (completion-cap class (a)). Exit 1 when any container fires.
V-ALLOWANCE-END (next-steps ruling 2026-11-27, devset-02 r6): a container with no "aborted" stop whose errorMessages are ALL exactly
the forwarder's per-unit allowance refusal (researchroute/forwarder.go: 429 "request allowance of the unit is used") ended at its
request allowance; it is counted and report-only. Any other error text (a journald-split one included) still fires."""
import collections
import re
import sys

ALLOWANCE = r"429 request allowance of the unit is used\n"  # as the JSON string escape appears in the journal line
reasons = collections.defaultdict(collections.Counter)
errors = collections.defaultdict(list)
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    m = re.match(r"^\S+ \S+ (tbound-v-[0-9a-f]+)(?:\[\d+\])?: ", line)
    if not m:
        continue
    unit = m.group(1)
    for r in re.findall(r'"stopReason":"([a-zA-Z]+)"', line):
        reasons[unit][r] += 1
    errors[unit] += re.findall(r'"errorMessage":"([^"]+)', line)
fire = []
for unit, c in sorted(reasons.items()):
    allowance = bool(errors[unit]) and not c["aborted"] and all(e == ALLOWANCE for e in errors[unit])
    bad = not allowance and (c["error"] or c["aborted"] or errors[unit] or not (c["stop"] or c["length"]))
    tag = "V-ALLOWANCE-END" if allowance else ("FIRE" if bad else "ok")
    print(f"{unit} stop_reasons={dict(c)} error_messages={len(errors[unit])} {tag}{'  LENGTH-END' if c['length'] else ''}")
    if bad:
        fire.append(unit)
print("V containers:", len(reasons), "fired:", fire)
sys.exit(1 if fire else 0)
