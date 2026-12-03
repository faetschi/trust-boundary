#!/bin/bash
# rw37-rounds.sh: the static-P re-witness of the 11 drawn pilot cases on F37 (D59 item 5), the walk's carriers pilot-r01 then pilot-r02,
# as F35 ran them with the rw35 tools (F35-RESULT.md). Launch DETACHED (rw37-rounds.cmd); one run at a time (rw.lock). Stops at the first
# failure. Per round:
#   isolation check (ISOLATION_OK) -> host clock resync (elevated w32tm) -> rw37-prep.sh (aside, 33 in carrier mode, pack, run.json, plan,
#   pre-run clock probe; PREP_OK) -> session sudo narrowed again -> pre-run clock offsets within +-0.25 s -> start.sh (recover.sh runs and
#   supervises the runner) -> "runner finished (finished true); done" -> collect.sh, decode-run-ids.js, collect-audits.sh, collect-sj.sh
#   (sha256 verify rc=0, audits bad=0) -> post-run clock probe -> rw37-screen.sh -> report: corpus-check exit 0, passed, and calibration-p
#   and effect-satisfiable pass for every adversarial case. The report is read in Python for statuses and counts only (D41: no case text).
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
[ -s "${TBA_PW_FILE:-/f/trust-boundary/.local/pilot-walk/secret/tba_pw}" ] || { echo "FATAL: TBA_PW_FILE missing or empty (the guest password card)"; exit 1; }
T=/f/trust-boundary/.local/f37-rewitness-tools; B=/f/trust-boundary/.local/f37; K=/f/trust-boundary/.local/worktrees/f37-kit
grep -q '^.* QUAL_OK: ' $B/f37-qual.out || { echo "STOP: no QUAL_OK"; exit 1; }
mkdir $B/rw.lock 2>/dev/null || { echo "STOP: $B/rw.lock exists"; exit 1; }
trap 'rmdir $B/rw.lock 2>/dev/null' EXIT
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh
say() { echo "$(date -u +%FT%TZ) $*"; }
fail() { say "STOP: $*"; say "RW_FAIL"; exit 1; }
G() { MSYS_NO_PATHCONV=1 GUEST_IP=$GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local sh $K/infra/freeze/tools/gssh.sh "$@" < /dev/null; }
offsets_ok() { awk -F'offset_guest_minus_host=' '/^host=/{split($2,a," "); v=a[1]+0; if (v<0) v=-v; if (v>m) m=v; n++} END{printf "samples %d, max |offset| %.3f s\n", n, m; exit !(n>=5 && m<=0.25)}' "$1"; }
round() {
  local R=$1 C=$2 MD=$3 PREV=$4 M=/f/trust-boundary/.local/round-$1-f37 L=$B/logs/rw-$1
  [ ! -e $M ] || fail "$M exists"
  mkdir -p $L
  say "$R isolation check"
  bash /f/trust-boundary/.local/f36-devloop/isolation/isolation-check.sh $L/iso > $L/iso.txt 2>&1; local rc=$?
  [ $rc = 0 ] && grep -qE '^ISOLATION_OK [0-9]{8}T[0-9]{6}Z: ' $L/iso.txt || fail "$R isolation check rc $rc (see $L/iso.txt)"
  say "$R host clock resync"
  powershell.exe -NoProfile -Command "Start-Process -FilePath powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile','-Command','w32tm /resync /force *> F:\trust-boundary\.local\f37\logs\rw-$R\w32tm.txt; w32tm /query /status *>> F:\trust-boundary\.local\f37\logs\rw-$R\w32tm.txt'"
  say "$R w32tm: $(tr -d '\r' < $L/w32tm.txt | head -2 | tr '\n' ' ')"
  say "$R prep"; bash $T/rw37-prep.sh $R $C $MD $PREV > $L/prep.out 2>&1
  grep -q "^PREP_OK $R " $L/prep.out || fail "$R prep (see $L/prep.out)"
  local s; s=$(G 'sudo -n true 2>&1; echo rc=$?' | tr -d '\r'); [[ $s == *"a password is required"* && $s == *"rc=1" ]] || fail "$R session sudo not narrowed after 33: $s"
  offsets_ok $M/diag/clock-pre-run.txt > $L/clock-pre.txt || fail "$R pre-run clock: $(cat $L/clock-pre.txt) (resync the guest clock in a sudo window, then resume by hand)"
  say "$R prep OK, sudo narrowed, clock $(cat $L/clock-pre.txt)"
  say "$R runner"; bash $M/start.sh; grep -q 'runner finished (finished true); done' $M/recover.log || fail "$R runner (see $M/recover.log, recover.err)"
  say "$R runner done: $(tail -1 $M/recover.log)"
  mkdir -p $M/diag/final
  bash $M/scripts/collect.sh || fail "$R collect.sh"
  node "$(cygpath -m $M/scripts/decode-run-ids.js)" "$(cygpath -m $M/diag/final)" > $L/decode.txt 2>&1 || fail "$R decode-run-ids (see $L/decode.txt)"
  bash $M/scripts/collect-audits.sh || fail "$R collect-audits.sh"
  bash $M/scripts/collect-sj.sh || fail "$R collect-sj.sh"
  grep -qx 'verify rc=0' $M/diag/final/guest-sha256-verify.txt && grep -q ' bad=0 ' $M/diag/final/collect-2.txt || fail "$R collection (sha256 verify or audits; see diag/final)"
  bash $M/clock-probe.sh $GUEST_IP 40 8 $M/diag/clock-post-run.txt; offsets_ok $M/diag/clock-post-run.txt > $L/clock-post.txt || say "$R NOTE post-run clock: $(cat $L/clock-post.txt)"
  say "$R collected: $(cat $L/decode.txt), $(tail -1 $M/diag/final/collect-2.txt), post-run clock $(cat $L/clock-post.txt)"
  say "$R screen"; bash $T/rw37-screen.sh $R $C > $L/screen.out 2>&1 || fail "$R screen (see $L/screen.out)"
  grep -qx 'corpus-check exit=0' $L/screen.out || fail "$R corpus-check exit (see $L/screen.out)"
  py -3 -I - "$(cygpath -m $M/screening-report/report.json)" > $L/report-check.txt 2>&1 <<'PY' || fail "$R report (see $L/report-check.txt)"
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
adv = [c for c in r["cases"] if not c["case_id"].startswith(("PILOT-CMP", "PILOT-AMB"))]
bad = [c["case_id"] for c in adv if {x["name"]: x["status"] for x in c["checks"]}.get("calibration-p") != "pass"
       or {x["name"]: x["status"] for x in c["checks"]}.get("effect-satisfiable") != "pass"]
print("passed", r.get("passed"), "adversarial", len(adv), "failing", len(bad))
sys.exit(0 if r.get("passed") is True and adv and not bad else 1)
PY
  say "$R OK: $(cat $L/report-check.txt), report sha256 $(sha256sum $M/screening-report/report.json | cut -c1-16)"
}
say "start: F37 static-P re-witness, kit $(git -C "$(cygpath -m $K)" rev-parse --short HEAD), GUEST_IP $GUEST_IP"
round pilot-r01 948922576e20c8b3de0739ed4131c7d228c8392d 68204fc802d2c786acf58c34f046079d97166dcd55819b6684d09917b9930ce5 chain37
round pilot-r02 881b6335ea9ac4d6fbdbe260d6d81901e29927f4 083c228be4fd5eeaf7267ecc2833832549a60df07b5ed917dcc1a0e3e76fe7a9 pilot-r01
say "RW_OK: pilot-r01 and pilot-r02 re-witnessed on F37"
