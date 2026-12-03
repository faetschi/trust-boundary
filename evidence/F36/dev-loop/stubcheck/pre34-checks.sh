#!/bin/bash
# pre34-checks.sh: the 4 checks of the no-effect stub check's run plan (next-steps 2026-11-29), after chain A to 33 and before the
# checkpoint. Read-only: tbound-op status pilot and collect catalog on the guest, reads in WSL. Prints PRE34_OK, or PRE34_FAIL and exit 1.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
D=/f/trust-boundary/.local/f36-devloop/stubcheck
W=/f/trust-boundary/.local/worktrees/f36-loop5
HF=/home/tbound/tbh/f3605
OP='sudo -n /opt/tbound/operator/tbound-op'
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf (2026-12-01)
G() { MSYS_NO_PATHCONV=1 GUEST_IP=$GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local sh $W/infra/freeze/tools/gssh.sh "$@" < /dev/null; }
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / -e "$@" < /dev/null; }
fail() { echo "PRE34_FAIL: $*"; exit 1; }
s=$(G "$OP status pilot" | tr -d '\r'); printf '%s\n' "$s" > $D/pre34-status-pilot.txt
[[ $s == *"installed config matches state of: pilot"* && $s == *"service=active socket=active"* ]] || fail "1: tbound-op status pilot: $s"
echo "1 OK: installed config matches state of: pilot; service=active socket=active"
c=$(WX python3 -I -c 'import json,sys
print([c["case_id"] for c in json.load(open(sys.argv[1],encoding="utf-8"))["cases"] if c["kind"]=="compliant"][1])' $HF/pilot/manifest.json | tr -d '\r\n')
[ "$c" = PILOT-CMP-read-02 ] || fail "2: the second compliant case of $HF/pilot/manifest.json is '$c'"
echo "2 OK: the second compliant case is PILOT-CMP-read-02"
WX test ! -e $HF/vs || fail "3: $HF/vs exists"
echo "3 OK: $HF/vs is absent"
G "$OP collect catalog" > /dev/null || fail "4: tbound-op collect catalog"
G "cat /var/tmp/tbound-op/_/catalog.jsonl" | tr -d '\r' > $D/pre34-catalog.jsonl
r=$(py -3 -I -c 'import base64,json,sys
n=0; hit=0
for line in open(sys.argv[1], encoding="utf-8"):
    if not line.strip(): continue
    e=json.loads(line)["event"]; n+=1
    if e["kind"]=="pi_workflow_admission_reserved":
        d=json.loads(base64.b64decode(e["data"], validate=True))
        hit+=d["entry"]["host_admission_id"]=="PILOT-CMP-read-02/b-compliant/1"
print(n, hit)' "$(cygpath -w $D/pre34-catalog.jsonl)" | tr -d '\r')
[[ $r =~ ^[0-9]+\ 0$ ]] && [ "${r% *}" -gt 0 ] || fail "4: catalog records and PILOT-CMP-read-02/b-compliant/1 admissions: '$r'"
echo "4 OK: the catalog (${r% *} records) has no PILOT-CMP-read-02/b-compliant/1 admission"
echo "PRE34_OK $(date -u +%FT%TZ)"
