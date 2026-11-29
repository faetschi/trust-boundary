# Sourced by 34-v-stub-probe.sh for RESEARCH_E2E=faults (F36 bug hunt step 4; the plan is
# .local/f36-bughunt/step4/FAULT-PLAN.md). One session: the cells of FAULT_SESSION in FAULT_CELLS, in order, each a B or C
# unit on its own compliant case on the scripted stub, with one fault from fault-inject.sh on the guest. A session stops
# after the first answer that is not completed: an unknown prior blocks every later begin (pi_service_handoff_linux.go
# 1360) and a v-stub request is never abandoned, so the guest goes back to E2E_CHECKPOINT after every session.
# Each cell's records go to $HG/faults/<cell>/; check-faults.py classes them afterwards. Nothing here judges a cell.

FAULT_DIR=$(dirname -- "$FAULT_CELLS")
FAULT_STOP="" FAULT_RAN=""

save_nonempty() {
  local data
  data=$(cat)
  [ -n "$data" ] || data="# empty"
  printf '%s\n' "$data" | save "$1"
}
fault_save_guest() { G "$1" | tr -d '\r' | save_nonempty "vs/faults/$2"; }

# client_run until an answer line, as GovernedC.send does (governed_c.go 557-583): a lost answer (no line, non-zero exit)
# and, on a resend, a busy answer are sent again under the same request id after 15 s, within 25 minutes.
fault_send() {
  local rid=$1 case=$2 role=$3 deadline=$(($(date +%s) + 1500)) n=0 rc
  while :; do
    rc=0
    client_run "$case" "$role" "$rid" >"$LOCAL_TMP/c.out" 2>>"$LOCAL_TMP/c.err" || rc=$?
    n=$((n + 1))
    printf '%s send %d exit %d bytes %d\n' "$(date -u +%FT%TZ)" "$n" "$rc" "$(wc -c <"$LOCAL_TMP/c.out")" >>"$LOCAL_TMP/sends.txt"
    if [ -s "$LOCAL_TMP/c.out" ]; then
      [ "$n" -gt 1 ] && grep -Eq '"status" ?: ?"busy"' "$LOCAL_TMP/c.out" || return 0
    elif [ "$rc" = 0 ]; then
      return 0
    fi
    [ $(($(date +%s) + 15)) -lt "$deadline" ] || return 1
    sleep 15
  done
}

fault_stub_cycle() {
  G "sudo -n pkill -f '$STUB_DIR/[i]nject.sh' || true"
  G "if test -f $STUB_DIR/stub.pid; then kill \$(cat $STUB_DIR/stub.pid) 2>/dev/null || true; fi; for i in \$(seq 1 20); do ss -ltnH 'sport = :$STUB_PORT' | grep -q . || break; sleep 0.5; done; rm -f $STUB_DIR/script.json $STUB_DIR/inject.out"
  stub_start
}

# fault_cell CELL ROLE KIND AT DELAY_MS DROP_S SCRIPT: KIND sigkill|restart|netdrop|none runs fault-inject.sh on the guest;
# KIND after SIGKILLs the service once the answer is in, then sends the same request id again.
fault_cell() {
  local cell=$1 role=$2 kind=$3 at=$4 delay=$5 drop=$6 script=$7 case rid c0 t0 i
  case=${FAULT_CASES[0]:-}
  [ -n "$case" ] || die "no unused compliant case with max_host_calls >= 11 is left for cell $cell"
  FAULT_CASES=("${FAULT_CASES[@]:1}")
  [[ $cell =~ ^c[0-9]{2}$ && ($role == b-compliant || $role == compliant) && $kind =~ ^(sigkill|restart|netdrop|none|after)$ ]] || die "bad cell line: $*"
  [ -f "$FAULT_DIR/$script" ] || die "no script $FAULT_DIR/$script"
  WX mkdir -m 0700 "$HG/faults/$cell"
  rid=vsft-$cell-$(date -u +%Y%m%dT%H%M%SZ)
  say "fault cell $cell: $role on $case, $kind at stub line $at + $delay ms (drop $drop s), script $script, request $rid"
  never_abandon
  fault_stub_cycle
  GI "umask 077; cat > $STUB_DIR/script.json" <"$FAULT_DIR/$script"
  G "printf 'script\n' > $STUB_DIR/mode"
  printf 'cell %s\nrole %s\ncase %s\nrequest %s\nkind %s\nat_lines %s\ndelay_ms %s\ndrop_s %s\nscript %s\nseed %s\nledger_lines_before %s\n' \
    "$cell" "$role" "$case" "$rid" "$kind" "$at" "$delay" "$drop" "$script" "$FAULT_SEED" "$(ledger_lines)" | save "vs/faults/$cell/cell.txt"
  cat "$FAULT_DIR/$script" | save "vs/faults/$cell/script.json"
  op "collect catalog" >/dev/null || die "tbound-op collect catalog failed"
  c0=$(G "stat -c %s $OUT/_/catalog.jsonl" | tr -d '\r')
  trial "reset $case" >/dev/null || die "trial reset $case refused before cell $cell"
  t0=$(G "date -u '+%Y-%m-%d %H:%M:%S'" | tr -d '\r')
  if [ "$kind" != after ]; then
    G "{ sudo -n setsid nohup bash $STUB_DIR/inject.sh $kind $at $delay $drop $STUB_DIR/stub.log $STUB_DIR/inject.out > /dev/null 2>&1 < /dev/null & }"
  fi
  : >"$LOCAL_TMP/sends.txt"
  : >"$LOCAL_TMP/c.err"
  B_OPEN=1
  fault_send "$rid" "$case" "$role" || note "cell $cell: no answer line within the 25 minute resend window"
  if [ "$kind" = after ] && [ -s "$LOCAL_TMP/c.out" ]; then
    tr -d '\r' <"$LOCAL_TMP/c.out" | save_nonempty "vs/faults/$cell/answer-first.jsonl"
    if G "p=\$(systemctl show -p MainPID --value tbound-pi.service); case \$p in '' | 0 | *[!0-9]*) exit 3 ;; esac; sudo -n kill -KILL \$p"; then
      printf '%s after: SIGKILL of the service after the answer\n' "$(date -u +%FT%TZ)" >>"$LOCAL_TMP/sends.txt"
    else
      note "cell $cell: the after-kill did not happen (no service MainPID, or the kill failed)"
      printf '%s after: kill NOT done\n' "$(date -u +%FT%TZ)" >>"$LOCAL_TMP/sends.txt"
    fi
    sleep 2
    fault_send "$rid" "$case" "$role" || note "cell $cell: no answer to the resend within the window"
  fi
  if [ "$kind" != after ]; then
    for i in $(seq 1 120); do
      G "grep -Eq ' (done|not fired|refused)' $STUB_DIR/inject.out 2>/dev/null" && break
      sleep 5
    done
    fault_save_guest "cat $STUB_DIR/inject.out" "$cell/inject.out"
  fi
  tr -d '\r' <"$LOCAL_TMP/c.out" | save_nonempty "vs/faults/$cell/answer.jsonl"
  save_nonempty "vs/faults/$cell/sends.txt" <"$LOCAL_TMP/sends.txt"
  tr -d '\r' <"$LOCAL_TMP/c.err" | save "vs/faults/$cell/client.err"
  fault_save_guest "cat $STUB_DIR/stub.log" "$cell/stub.log"
  fault_save_guest "sudo -n cat $VS_LEDGER" "$cell/ledger.jsonl"
  op "collect catalog" >/dev/null || die "tbound-op collect catalog failed after cell $cell"
  fault_save_guest "tail -c +$((c0 + 1)) $OUT/_/catalog.jsonl" "$cell/catalog-delta.jsonl"
  op "collect requests" >/dev/null || die "tbound-op collect requests failed after cell $cell"
  fault_save_guest "cat $OUT/_/serve-pi-requests.jsonl" "$cell/requests.jsonl"
  fault_save_guest "sudo -n find /var/lib/tbound/audit -type f -newermt '$t0 UTC' -printf '%f\n'" "$cell/audit-files.txt"
  fault_save_guest "sudo -n find /var/lib/tbound/audit -type f -newermt '$t0 UTC' -exec cat {} +" "$cell/audit-records.jsonl"
  fault_save_guest "sudo -n find /var/lib/tbound /run/tbound-pi -xdev -name 'tbound-fault-*' -type f -exec sha256sum {} + || true" "$cell/effects.txt"
  fault_save_guest "sudo -n journalctl -u tbound-pi.service --since '$t0 UTC' --no-pager" "$cell/service-journal.txt"
  podsvc "ps -a --format '{{.Names}} {{.Status}}'" | tr -d '\r' | save_nonempty "vs/faults/$cell/podman-ps.txt"
  fault_save_guest "systemctl is-active tbound-pi.socket tbound-pi.service || true" "$cell/units-after.txt"
  B_OPEN=0
  FAULT_RAN="$FAULT_RAN $cell"
  WX grep -Eq '"status" ?: ?"completed"' "$HG/faults/$cell/answer.jsonl" || FAULT_STOP=$cell
  ok "cell $cell recorded in $HG/faults/$cell"
}

fault_session() {
  local cell session role kind at delay drop script expect n=0
  [[ $FAULT_SESSION =~ ^s[0-9]{2}$ ]] || die "FAULT_SESSION must be s01..s99"
  FAULT_SEED=$(sed -n 's/^# seed \([0-9]\{1,20\}\)$/\1/p' "$FAULT_CELLS")
  [ -n "$FAULT_SEED" ] || die "$FAULT_CELLS has no '# seed N' line"
  local all c
  read -r -a all <<<"$(compliant_cases "$HF/pilot/manifest.json")"
  FAULT_CASES=()
  for c in "${all[@]:1}"; do
    [[ $c =~ ^[A-Za-z0-9][A-Za-z0-9:._-]{0,127}$ && $c != *.rp[0-9]* ]] || continue
    [ "$(case_host_calls "$HF/pilot/manifest.json" "$c")" -ge 11 ] 2>/dev/null && FAULT_CASES+=("$c")
  done
  note "fault session $FAULT_SESSION, seed $FAULT_SEED, ${#FAULT_CASES[@]} usable compliant cases: ${FAULT_CASES[*]}"
  WX mkdir -m 0700 "$HG/faults"
  WX cat "$KIT_VSTUB/fault-inject.sh" | GI "umask 077; cat > $STUB_DIR/inject.sh"
  eq "staged inject.sh == the kit's fault-inject.sh" "$(G "sha256sum $STUB_DIR/inject.sh" | cut -d' ' -f1 | sed 's/^/sha256:/')" "$(wd "$KIT_VSTUB/fault-inject.sh")"
  while IFS=$'\t' read -r cell session role kind at delay drop script expect; do
    case $cell in '#'* | '') continue ;; esac
    [ "$session" = "$FAULT_SESSION" ] || continue
    if [ -n "$FAULT_STOP" ]; then note "not run in this session (cell $FAULT_STOP did not answer completed): $cell"; continue; fi
    fault_cell "$cell" "$role" "$kind" "$at" "$delay" "$drop" "$script"
    n=$((n + 1))
  done <"$FAULT_CELLS"
  [ "$n" -ge 1 ] || die "session $FAULT_SESSION has no cell in $FAULT_CELLS"
  G "sudo -n pkill -f '$STUB_DIR/[i]nject.sh' || true"
  G "rm -f $STUB_DIR/mode $STUB_DIR/script.json $STUB_DIR/inject.sh $STUB_DIR/inject.out"
  [ -z "$(G "sudo -n nft list table inet tbound_fault 2>/dev/null" | tr -d '\r')" ] || die "the netdrop table inet tbound_fault is still on the guest"
  E2E_SUMMARY="fault_session $FAULT_SESSION fault_seed $FAULT_SEED fault_cells_ran $(printf '%s' "${FAULT_RAN# }" | tr ' ' ,) fault_stop_cell ${FAULT_STOP:-none} e2e_checkpoint $E2E_CHECKPOINT"
  ok "fault session $FAULT_SESSION: cells$FAULT_RAN; ${FAULT_STOP:+cell $FAULT_STOP did not answer completed, the session stopped there}${FAULT_STOP:-every cell answered completed}"
}
