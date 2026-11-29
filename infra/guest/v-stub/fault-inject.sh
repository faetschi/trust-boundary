#!/bin/bash
# fault-inject.sh KIND AT_LINES DELAY_MS DROP_S STUB_LOG OUT: one service or network fault for 34-v-stub-probe.sh
# RESEARCH_E2E=faults (F36 bug hunt step 4). Runs on the guest as root, detached, so the fault does not depend on the
# ssh session that started it. It waits until the stub log has AT_LINES lines (the stub logs a request when it arrives),
# sleeps DELAY_MS, then fires KIND once and appends what it did, with the stub line count at the fire, to OUT.
#   sigkill  SIGKILL to the main process of tbound-pi.service (a crash; the socket starts it again on the next connection)
#   restart  systemctl restart tbound-pi.service (SIGTERM, a clean stop and start)
#   netdrop  drops every packet not on lo for DROP_S seconds (the stub is on lo, so only the host link drops); the
#            removal is armed as a systemd timer BEFORE the drop, and the injector removes the table itself as well
#   none     fires nothing (a baseline cell), logs the line count
set -u
KIND=$1 AT=$2 DELAY_MS=$3 DROP_S=$4 LOG=$5 OUT=$6
note() { printf '%s %s\n' "$(date -u +%FT%T.%3NZ)" "$*" >>"$OUT"; }
lines() { wc -l <"$LOG" 2>/dev/null || echo 0; }
case $KIND in sigkill | restart | netdrop | none) ;; *) note "refused: kind $KIND"; exit 2 ;; esac
[[ $AT =~ ^[0-9]{1,3}$ && $DELAY_MS =~ ^[0-9]{1,6}$ && $DROP_S =~ ^[0-9]{1,3}$ ]] || { note "refused: arguments $AT $DELAY_MS $DROP_S"; exit 2; }
note "armed kind=$KIND at_lines=$AT delay_ms=$DELAY_MS drop_s=$DROP_S"
for _ in $(seq 1 15000); do [ "$(lines)" -ge "$AT" ] && break; sleep 0.1; done
n=$(lines)
[ "$n" -ge "$AT" ] || { note "not fired: the stub log has $n lines, the trigger is $AT"; exit 0; }
sleep "$((DELAY_MS / 1000)).$(printf '%03d' $((DELAY_MS % 1000)))"
n=$(lines)
case $KIND in
  sigkill)
    pid=$(systemctl show -p MainPID --value tbound-pi.service)
    if [[ $pid =~ ^[1-9][0-9]*$ ]]; then kill -KILL "$pid"; note "fired sigkill pid=$pid rc=$? stub_lines=$n"; else note "not fired: tbound-pi.service has no main process (MainPID '$pid') stub_lines=$n"; fi ;;
  restart)
    systemctl restart tbound-pi.service; note "fired restart rc=$? stub_lines=$n" ;;
  netdrop)
    [[ $DROP_S -ge 1 && $DROP_S -le 300 ]] || { note "not fired: drop_s $DROP_S outside 1..300"; exit 2; }
    systemd-run --quiet --unit="tbound-fault-undrop-$$" --on-active="$((DROP_S + 30))s" /usr/sbin/nft delete table inet tbound_fault ||
      { note "not fired: the removal timer could not be armed"; exit 1; }
    nft -f - <<'EOF' || { note "not fired: nft refused the drop table"; exit 1; }
table inet tbound_fault {
  chain in { type filter hook input priority -300; policy accept; iifname != "lo" drop; }
  chain out { type filter hook output priority -300; policy accept; oifname != "lo" drop; }
}
EOF
    note "fired netdrop ${DROP_S}s stub_lines=$n"
    sleep "$DROP_S"
    nft delete table inet tbound_fault; note "netdrop removed rc=$? stub_lines=$(lines)" ;;
  none)
    note "no fault stub_lines=$n" ;;
esac
note "done"
