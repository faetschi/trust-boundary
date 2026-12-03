#!/bin/bash
# ra-svc.sh <pass n>: RA-11 start with systemctl, then the checks: active after 10 s, the journal since this start has no
# refusal or error, diag l2 has no FAIL, no leftover container. Can be rerun with a new pass number.
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. "$(dirname "$0")/common.sh"
N=${1:?pass}; O=$LG/RA-11-pass$N
[ -e $LG/RA-3-key.txt ] && grep -q "^RA-3 OK" $LG/RA-3-key.txt && [ ! -e $O.txt ] || die "RA-11 needs RA-3 OK and a new pass number"
trap 'close_sudo RA-11-$N' EXIT
open_sudo
T0=$(GSSH 'date -u +"%Y-%m-%d %H:%M:%S"' < /dev/null)
GSSH 'sudo -n systemctl start tbound-pi.socket && sudo -n systemctl start tbound-pi.service; sleep 10; systemctl is-active tbound-pi.socket tbound-pi.service' < /dev/null > $O.txt 2>&1
GSSH "sudo -n journalctl -u tbound-pi.service --since '$T0 UTC' --no-pager" < /dev/null > $O.journal.txt 2>&1
GSSH "$OP diag l2" < /dev/null > $O.l2.txt 2>&1
GSSH "$OP diag podman-ps" < /dev/null > $O.leftover.txt 2>&1
[ "$(tr '\n' ' ' < $O.txt)" = "active active " ] || die "RA-11 not active active after 10 s (see $O.txt, $O.journal.txt)"
grep -Eqi 'refus|error|fatal|denied|exceeds|must pin' $O.journal.txt && die "RA-11 journal since start has a refusal or error (see $O.journal.txt)"
grep -Eqi 'FAIL|STOP' $O.l2.txt && die "RA-11 diag l2 (see $O.l2.txt)"
grep -Eq 'tbound-(accept|v)-' $O.leftover.txt && die "RA-11 leftover container"
echo "RA-11 OK (pass $N, start $T0 UTC)" | tee $LG/RA-11-done.txt
