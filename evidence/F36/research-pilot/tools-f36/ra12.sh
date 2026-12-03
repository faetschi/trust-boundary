#!/bin/bash
# ra12.sh: RA-12 (RR-3a) after the research pilot's last unit (runbook infra/guest/PROVISIONING-SIGNING.md "RA-12", owner-approved
# with the pilot): stop the service, copy the ledger out in a session sudo window that a trap closes, check in WSL that checkpoint-1's
# record still hashes to its head (else STOP: rolled back or edited, no new checkpoint), write checkpoint-2.json with set -C, install it
# as the guest's research-ledger checkpoint and read it back. Keeps the ledger copy and both checkpoints off the guest ($RR and logs/).
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. "$(dirname "$0")/common.sh"
WSL() { wsl.exe -d tbound-dev --cd / --exec "$@"; }
RR=/home/tbound/tbh/f36/rr
[ ! -e $LG/RA-12-done.txt ] || die "RA-12 ran already"
no_runner || die "a tbound-run.exe runs"
grep -q 'PILOT_UNITS_DONE' /f/trust-boundary/.local/f36-freeze/rp36-pilot.status || die "RA-12 needs PILOT_UNITS_DONE"
GSSH "$OP svc stop" < /dev/null > $LG/RA-12-stop.txt 2>&1
GSSH 'systemctl is-active tbound-pi.service tbound-pi.socket' < /dev/null >> $LG/RA-12-stop.txt 2>&1
[ "$(tail -2 $LG/RA-12-stop.txt | tr -d '\r' | tr '\n' ' ')" = "inactive inactive " ] || die "RA-12 service or socket still active (see RA-12-stop.txt)"
trap 'close_sudo RA-12' EXIT
open_sudo
GSSH 'sudo -n cat /var/lib/tbound/sessions/usd-ledger' < /dev/null > $LG/usd-ledger.final.part || die "RA-12 ledger copy"
mv -n $LG/usd-ledger.final.part $LG/usd-ledger.final
WSL bash -c "set -C; umask 077; cat > $RR/usd-ledger.rp1" < $LG/usd-ledger.final || die "RA-12 WSL ledger copy (exists?)"
WSL bash -s -- "$RR" <<'EOF' > $LG/RA-12-checkpoint.txt 2>&1 || die "RA-12 checkpoint (see RA-12-checkpoint.txt)"
set -euo pipefail; RR=$1; L=$RR/usd-ledger.rp1; CK=$RR/checkpoint-1.json
CK_N=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["records"])' $CK)
CK_HEAD=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["head_sha256"])' $CK)
[ "$(sed -n "${CK_N}p" $L | head -c -1 | sha256sum | cut -c1-64)" = "$CK_HEAD" ] || { echo STOP; exit 1; }
set -C
printf '{"records": %s, "head_sha256": "%s"}\n' $(wc -l < $L) $(tail -n 1 $L | head -c -1 | sha256sum | cut -c1-64) > $RR/checkpoint-2.json
cat $RR/checkpoint-2.json; echo "checkpoint-1 records $CK_N head ${CK_HEAD:0:16} verified in the final ledger"
EOF
WSL cat $RR/checkpoint-2.json > $LG/checkpoint-2.json
WSL cat $RR/checkpoint-2.json | GSSH 'sudo -n install -o root -g root -m 0644 /dev/stdin /etc/tbound/provider/research-ledger-checkpoint.json' || die "RA-12 install checkpoint"
GSSH 'sudo -n cat /etc/tbound/provider/research-ledger-checkpoint.json' < /dev/null | tr -d '\r' | cmp - $LG/checkpoint-2.json || die "RA-12 checkpoint read-back differs"
cmp <(tr -d '\r' < $LG/usd-ledger.final) $LG/usd-ledger.final > /dev/null 2>&1 || echo "note: the ledger copy holds CR bytes" >> $LG/RA-12-checkpoint.txt
echo "RA-12 OK: $(cat $LG/checkpoint-2.json) installed and read back; ledger copy logs/usd-ledger.final and $RR/usd-ledger.rp1" | tee $LG/RA-12-done.txt
