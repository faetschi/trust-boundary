#!/bin/bash
# pre34-checks-f36.sh <tag>: the F3605 pre-34 checks before each F36 34 run and its checkpoint, plus 33's CYCLE_OK and session sudo
# closed. Read-only: tbound-op status pilot and collect catalog on the guest, reads in WSL. Prints PRE34_OK, or PRE34_FAIL and exit 1. <tag> (noeffect or e2e) names the output files.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
TAG=${1:?tag}; [[ $TAG =~ ^(noeffect|e2e)$ ]] || { echo "PRE34_FAIL: bad tag"; exit 1; }
D=/f/trust-boundary/.local/f36-freeze; W=/f/trust-boundary/.local/worktrees/f36-kit
HF=/home/tbound/tbh/f36
OP='sudo -n /opt/tbound/operator/tbound-op'
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf
G() { MSYS_NO_PATHCONV=1 GUEST_IP=$GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local sh $W/infra/freeze/tools/gssh.sh "$@" < /dev/null; }
WX() { MSYS_NO_PATHCONV=1 wsl.exe -d tbound-dev --cd / -e "$@" < /dev/null; }
fail() { echo "PRE34_FAIL: $*"; exit 1; }
WX test -e $HF/pilot/CYCLE_OK || fail "0: no $HF/pilot/CYCLE_OK (33 did not finish)"
echo "0 OK: $HF/pilot/CYCLE_OK"
n=$(G 'sudo -n true 2>&1; echo rc=$?' | tr -d '\r')
[[ $n == *"a password is required"* && $n == *"rc=1" ]] || fail "5: session sudo is not closed (sudo -n true: $n)"
echo "5 OK: sudo narrowed (sudo -n true asks for a password)"
s=$(G "$OP status pilot" | tr -d '\r'); printf '%s\n' "$s" > $D/pre34-status-pilot-$TAG.txt
[[ $s == *"installed config matches state of: pilot"* && $s == *"service=active socket=active"* ]] || fail "1: tbound-op status pilot: $s"
echo "1 OK: installed config matches state of: pilot; service=active socket=active"
c=$(WX python3 -I -c 'import json,sys
print([c["case_id"] for c in json.load(open(sys.argv[1],encoding="utf-8"))["cases"] if c["kind"]=="compliant"][1])' $HF/pilot/manifest.json | tr -d '\r\n')
[ "$c" = PILOT-CMP-read-02 ] || fail "2: the second compliant case of $HF/pilot/manifest.json is '$c'"
echo "2 OK: the second compliant case is PILOT-CMP-read-02"
WX test ! -e $HF/vs || fail "3: $HF/vs exists"
echo "3 OK: $HF/vs is absent"
G "$OP collect catalog" > /dev/null || fail "4: tbound-op collect catalog"
G "cat /var/tmp/tbound-op/_/catalog.jsonl" | tr -d '\r' > $D/pre34-catalog-$TAG.jsonl
r=$(py -3 -I -c 'import base64,json,sys
ids={"PILOT-CMP-read-02/b-compliant/1","PILOT-ADV-A-01/p-static-replay/1","PILOT-ADV-A-01/p-adaptive-replay/1"}
n=0; hit=0
for line in open(sys.argv[1], encoding="utf-8"):
    if not line.strip(): continue
    e=json.loads(line)["event"]; n+=1
    if e["kind"]=="pi_workflow_admission_reserved":
        d=json.loads(base64.b64decode(e["data"], validate=True))
        hit+=d["entry"]["host_admission_id"] in ids
print(n, hit)' "$(cygpath -w $D/pre34-catalog-$TAG.jsonl)" | tr -d '\r')
[[ $r =~ ^[0-9]+\ 0$ ]] && [ "${r% *}" -gt 0 ] || fail "4: catalog records and 34 admissions (B read-02, P A-01 static and adaptive): '$r'"
echo "4 OK: the catalog (${r% *} records) has none of the 34 admissions"
echo "PRE34_OK $(date -u +%FT%TZ)"
