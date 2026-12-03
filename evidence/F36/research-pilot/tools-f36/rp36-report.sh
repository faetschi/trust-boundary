#!/bin/bash
# rp36-report.sh <ledger copy label> <out name>: `tbound-run report` of the F36 research pilot WITH its ledger object, run in WSL with the
# frozen Linux tbound-run ($W/bin/tbound-run, TBOUND_RUN_DIGEST): usdledger.Verify needs a Linux flock (ledger_other.go fails closed on
# Windows). Copies run.json, inputs/, vals/ and runs/pilot/ of the round dir and the ledger copy into /home/tbound/f36-pilot-report/<out>,
# rewrites every path to that Linux dir (the ssh key paths are never opened by report; ssh.path is a placeholder), adds the ledger object
# (ledgersetting.go: path, ledger_id, cap, min per unit, checkpoint = checkpoint-1, final = the copy's last record), runs report, and
# copies the report back to <round dir>/report-<out>/. Read only on the round dir; no guest contact. Spends nothing.
set -euo pipefail
LB=${1:?ledger copy label}; OUT=${2:?out name}
M=/f/trust-boundary/.local/round-research-pilot-rp1-f36; LG=$M/logs; D=/home/tbound/f36-pilot-report/$OUT
[ -s $LG/usd-ledger.$LB ] && [ -s $LG/checkpoint-1.json ] || { echo "FATAL: no ledger copy $LB or checkpoint-1"; exit 1; }
[ ! -e $M/report-$OUT ] || { echo "FATAL: $M/report-$OUT exists"; exit 1; }
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / --exec "$@"; }
WX test ! -e $D || { echo "FATAL: $D exists in WSL"; exit 1; }
cp $LG/usd-ledger.$LB $M/diag/usd-ledger.for-report.$OUT
tar -C $M -cf - run.json known_hosts inputs vals runs/pilot logs/checkpoint-1.json diag/usd-ledger.for-report.$OUT | WX bash -c "mkdir -p $D && tar -x -C $D"
WX python3 -I - "$D" "$(cygpath -m $M)" "$OUT" <<'PY'
import hashlib, json, sys
D, WIN, OUT = sys.argv[1:4]
cfg = json.load(open(f"{D}/run.json"))
def fix(o):
    if isinstance(o, dict): return {k: fix(v) for k, v in o.items()}
    if isinstance(o, list): return [fix(v) for v in o]
    if isinstance(o, str) and o.startswith(WIN): return D + o[len(WIN):]
    return o
cfg = fix(cfg)
for k in ("client", "evidence", "trial"):
    cfg["ssh"][k]["key"] = f"{D}/not-opened-{k}.key"
cfg["ssh"]["path"] = "/usr/bin/ssh"
lines = [l for l in open(f"{D}/diag/usd-ledger.for-report.{OUT}", "rb").read().split(b"\n") if l.strip()]
ck = json.load(open(f"{D}/logs/checkpoint-1.json"))
cfg["ledger"] = {"path": f"{D}/diag/usd-ledger.for-report.{OUT}", "ledger_id": "tbound-h1-research", "cap_micro_usd": 9866649,
                 "min_per_unit_worst_case_micro_usd": 752029, "checkpoint": {"records": ck["records"], "head_sha256": ck["head_sha256"]},
                 "final": {"records": len(lines), "head_sha256": hashlib.sha256(lines[-1]).hexdigest()}}
left = [p for p in json.dumps(cfg).split('"') if p.startswith(("F:", "C:"))]
assert not left, left
json.dump(cfg, open(f"{D}/run.report.json", "w"), indent=2)
print("run.report.json: ledger final records", len(lines), "checkpoint records", ck["records"])
PY
WX bash -c "source /home/tbound/env.sh; . /home/tbound/tbound-work/env.sh; RUN=\$W/bin/tbound-run; [ \"sha256:\$(sha256sum \$RUN | cut -d' ' -f1)\" = \"\$(cat /home/tbound/tbh/f36/TBOUND_RUN_DIGEST)\" ] || { echo FATAL tbound-run digest; exit 1; }; cd $D && \$RUN report --config run.report.json --out $D/report > $D/report.txt 2>&1; echo report rc=\$?; tail -25 $D/report.txt"
mkdir -p $M/report-$OUT && WX bash -c "tar -C $D -cf - report report.txt run.report.json" | tar -x -C $M/report-$OUT
echo "copied to $M/report-$OUT: $(ls $M/report-$OUT/report 2>/dev/null | tr '\n' ' ')"
