#!/bin/bash
# round-prep.sh <carrier> <manifest sha256> <round dir> (f3604-rounds, the dev rounds on F3604 after round 1; from iter6 round-prep.sh): iteration 3 (D64 item 4, next-steps go 2026-11-27): a devset carrier on the CURRENT F3604 guest, no restore,
# no re-freeze, the dev ledger continuing. Steps (stops at the first failure):
#   1 guest: narrowed, dev marker; the devset carriers checkout in WSL at the carrier commit (manifest digest, no CR)
#   2 condition 1 (before the switch): requests, catalog and a ledger copy show no open or abandoned research-route request,
#     0 open and 0 uncertain reservations (req-check.py); the copy is the pre-switch ledger (its head is checked again at RA-1)
#   3 aside of $HF/pilot (the previous carrier's install), then 33 in carrier mode with devset-<N> (its 3b pilot-reset and phase 4
#     cycle switch the guest back to the engineering pilot config; no unit runs); sudo closed after
#   4 pack, known_hosts, the provisional plan (engineering pins, quota_profile rehearsal)
set -euo pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
R=${1:?carrier}; MD=${2:?manifest sha256}; RD=${3:?round dir name}
[[ $R =~ ^[a-z0-9-]+$ && $MD =~ ^[0-9a-f]{64}$ && $RD =~ ^round-f3604-[a-z0-9-]+$ ]] || { echo "usage: round-prep.sh <carrier> <manifest sha256> <round-f3604-...>"; exit 2; }
M=/f/trust-boundary/.local/$RD; I=/f/trust-boundary/.local/f36-devloop/f3604; T3=/f/trust-boundary/.local/f36-devloop/tools-derived
K=/f/trust-boundary/.local/worktrees/f36-loop4; KC=3e3e2859466676f6e1455213ee9ac6e1e7f926b5
C=daabb553cc0782e88a9d7eac1ab4d0f6b6862701   # dev/f36-devset-rep head: devset-03, the devset and rehearsal carriers and their fresh-id repeats
RR_ITER2=$(head -1 /f/trust-boundary/.local/f36-devloop/f3604-rounds/research-configs.txt)   # the F3604 devset-03 research config (round 1, ra-setup-dev.sh RA-5; run-round.sh records it)
[[ $RR_ITER2 =~ ^[0-9a-f]{64}$ ]] || { echo "FATAL: research-configs.txt has no first research config (run round 1 first)"; exit 2; }
export MSYS_NO_PATHCONV=1 GUEST_IP=172.29.57.244 TBOUND_LOCAL=/f/trust-boundary/.local DEV_M=$M
export DEV_K=/f/trust-boundary/.local/worktrees/f36-loop4 DEV_FREEZE=F3604 DEV_KITDIR=f3604-kit DEV_NO_ABANDON=1
G() { sh $K/infra/freeze/tools/gssh.sh "$@" < /dev/null; }
OP='sudo -n /opt/tbound/operator/tbound-op'
[ ! -e $M ] || { echo "FATAL: $M exists"; exit 2; }
[ "$(git -C "$(cygpath -m $K)" rev-parse HEAD)" = $KC ] || { echo "FATAL: kit not 3e3e2859"; exit 2; }
[ "$(tasklist /FI "IMAGENAME eq tbound-run.exe" | grep -c tbound-run.exe || true)" = 0 ] || { echo "FATAL: a tbound-run.exe is running"; exit 2; }
mkdir -p $M/logs $M/runs $M/diag
cp -n /f/trust-boundary/.local/round-f3604-ds03/logs/genesis.json $M/logs/genesis.json   # the ledger continues: the same genesis
# the acknowledged external outages of this ledger chain (rp-eval.py's logs/resolved-exec.txt) follow the ledger into every later round:
# their failed attempts stay held in the shared ledger, and only they are allowed in the failure rules (next-steps 2026-11-29)
[ ! -s /f/trust-boundary/.local/f36-devloop/f3604-rounds/ledger-acks.txt ] || cp -n /f/trust-boundary/.local/f36-devloop/f3604-rounds/ledger-acks.txt $M/logs/resolved-exec.txt
# the standing isolation check (owner decision 2026-11-28): refuse to start unless both host layers and the guest probe pass
bash /f/trust-boundary/.local/f36-devloop/isolation/isolation-check.sh $M/logs > $M/logs/isolation-check.console.txt 2>&1 || { tail -5 $M/logs/isolation-check.console.txt; echo "FATAL: isolation check"; exit 2; }
grep -q '^ISOLATION_OK' $M/logs/isolation-check.console.txt || { echo "FATAL: no ISOLATION_OK"; exit 2; }
# spend projection (next-steps 2026-11-28): stop with a report if the loop total would pass about US$2 with one more round
t=$(sed -n 's/^TOTAL_MICRO_USD=\([0-9][0-9]*\)$/\1/p' /f/trust-boundary/.local/f36-devloop/spend.md)
[ -n "$t" ] && [ $((t + 150000)) -le 2000000 ] || { echo "FATAL: spend projection: loop total ${t:-?} + 150000 uUSD would pass US\$2"; exit 6; }

echo "== 1 guest and carriers checkout"
G 'id -un; sudo -n true && echo BROAD-SUDO || echo narrowed; cat ~/.tbound-devloop-base' | tr -d '\r' | tee $M/logs/guest-pre.txt
grep -qx narrowed $M/logs/guest-pre.txt && grep -qx dev-base-2026-11-27 $M/logs/guest-pre.txt || { echo "FATAL: guest not narrowed or not a dev-base state"; exit 2; }
wsl.exe -d tbound-dev --cd / --exec bash -s -- "$C" "$R" "$MD" <<'EOF' | tr -d '\r' | tee $M/logs/carrier.txt
set -eu; D=/home/tbound/tbound-work/devset-carriers; C=$1; R=$2; MD=$3; U=https://github.com/faetschi/trust-boundary.git
if [ ! -d $D/.git ]; then git -c core.autocrlf=false init -q $D; git -C $D config core.autocrlf false; git -C $D config core.eol lf; fi
git -C $D -c core.autocrlf=false cat-file -e "$C^{commit}" 2>/dev/null || git -C $D -c core.autocrlf=false fetch -q $U dev/f36-devset-rep
git -C $D -c core.autocrlf=false checkout -q --detach $C
[ "$(git -C $D rev-parse HEAD)" = "$C" ] && [ "$(git -C $D status --porcelain | wc -l)" = 0 ] || { echo "FATAL: carrier checkout"; exit 1; }
[ "$(sha256sum $D/corpus/sampling/carriers/$R/manifest.draft.json | cut -d' ' -f1)" = "$MD" ] || { echo "FATAL: manifest digest"; exit 1; }
[ "$(grep -rlI $'\r' $D/corpus/sampling/carriers/$R | wc -l)" = 0 ] || { echo "FATAL: CR in carrier"; exit 1; }
echo "carrier $R at $C, manifest $MD, no CR"
EOF
grep -q '^carrier ' $M/logs/carrier.txt || { echo "FATAL: carrier check"; exit 3; }

echo "== 2 condition 1 before the switch"
G "$OP collect requests" > $M/logs/pre-collect.txt 2>&1; G "$OP collect catalog" >> $M/logs/pre-collect.txt 2>&1
G 'cat /var/tmp/tbound-op/_/serve-pi-requests.jsonl' > $M/logs/pre-requests.jsonl
G 'cat /var/tmp/tbound-op/_/catalog.jsonl' > $M/logs/pre-catalog.jsonl
bash $T3/ledger-copy.sh pre-switch > $M/logs/eval.pre-switch.txt 2>&1 || { echo "FATAL: ledger copy or rp-eval (see logs/eval.pre-switch.txt)"; exit 3; }
py -3 -I "$(cygpath -m $T3/req-check.py)" "$(cygpath -m $M/logs/pre-requests.jsonl)" "$(cygpath -m $M/logs/pre-catalog.jsonl)" \
  "$(cygpath -m $M/logs/usd-ledger.pre-switch)" "$(cygpath -m $M/logs/condition1-pre.json)" $RR_ITER2 ${EXTRA_RR:-} --abandons=$(cygpath -m /f/trust-boundary/.local/f36-devloop/f3604-rounds/abandons) | tee $M/logs/condition1-pre.txt \
  || { echo "FATAL: condition 1 before the switch"; exit 3; }

echo "== 3 aside of \$HF/pilot and 33 in carrier mode"
wsl.exe -d tbound-dev --cd / --exec bash -s <<'EOS' | tr -d '\r' | tee $M/logs/aside.txt
set -eu
H=/home/tbound/tbh/f3604; u=$(date -u +%Y%m%dT%H%M%SZ)
[ -d $H/pilot ] || { echo "no $H/pilot"; exit 0; }
cat $H/pilot/CARRIER 2>/dev/null || echo "no CARRIER record"
mv -T -n -- $H/pilot $H/pilot.prev-$u
ls -d $H/pilot*
EOS
L=//wsl.localhost/tbound-dev/home/tbound/tbound-work/receipts/F3604/logs/33-corpus-pilot.log; a=$(wc -l < $L)
(
  export KIT_FREEZE=F3604 TBOUND_WGA=/home/tbound/tbound-work/f3604-kit/infra/freeze/guest
  export TBOUND_TRIAL_KEY=F:/trust-boundary/.local/secrets/abi8-forced/tr.key TBOUND_CLIENT_KEY=F:/trust-boundary/.local/secrets/abi8-forced/cl.key TBOUND_EVIDENCE_KEY=F:/trust-boundary/.local/secrets/abi8-forced/ev.key
  export CARRIER_DIR=/home/tbound/tbound-work/devset-carriers/corpus/sampling/carriers/$R CARRIER_COMMIT=$C CARRIER_MANIFEST_DIGEST=sha256:$MD
  TBA_PW=$(cat /f/trust-boundary/.local/pilot-walk/secret/tba_pw); export TBA_PW
  cd $K/infra/freeze/guest && bash 33-corpus-pilot.sh < /dev/null
) > $M/logs/33-pass1.console.txt 2>&1 || true
tail -n +$((a+1)) $L > $M/logs/33-pass1.log
if G 'sudo -n true' > /dev/null 2>&1; then echo "FATAL: SUDO OPEN after 33: run 00-session-sudo.sh close"; exit 3; fi
[ "$(grep -c 'CYCLE_OK = ok' $M/logs/33-pass1.console.txt)" = 1 ] || { echo "FATAL: no CYCLE_OK in 33 pass 1"; grep -n 'FATAL\|STOP\|refused' $M/logs/33-pass1.console.txt | head; exit 3; }

echo "== 4 pack and the provisional plan"
wsl.exe -d tbound-dev --cd / --exec bash -s > $M/logs/pack.tar 2> $M/logs/pack.err <<'EOF'
set -eu
H=/home/tbound/tbh/f3604; W=$(sed -n "s/^W=//p" /home/tbound/tbound-work/env.sh | head -1); [ -n "$W" ] || exit 2
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p $T/bin $T/inputs $T/vals
cp $W/bin/tbound-run.exe $T/bin/; cp $H/pilot/manifest.json $H/evq-report/evq_results.json $H/evq-report/route_report.json $T/inputs/
cp -r $H/pilot/carrier/artifacts $T/inputs/artifacts
cp $H/evq/ga-run.json $T/vals/
for f in FROZEN-COMMIT TBOUND_DIGEST TBOUND_RUN_EXE_DIGEST SRC_DIGEST BUNDLE_DIGEST IMGDIGEST BASE_TD ADMIN_PUB_DIGEST pilot/PROFILE_DIGEST pilot/TD pilot/CORPUS_DIGEST pilot/CARRIER; do echo "$f=$(cat $H/$f)"; done > $T/vals/values.txt
tail -4 $H/evq-report/evq.stdout >> $T/vals/values.txt; tail -2 $H/evq-report/route-report.stdout >> $T/vals/values.txt
( cd $T && find bin inputs vals -type f | sort | xargs sha256sum ) > $T/SUMS
tar -C $T -cf - bin inputs vals SUMS
EOF
tar -C $M -xf $M/logs/pack.tar && (cd $M && sha256sum -c --quiet SUMS && echo sums-ok)
cp /f/trust-boundary/.local/round-rehearsal-dev-02-f30/known_hosts $M/known_hosts
grep -qx "pilot/CARRIER=$R $C sha256:$MD" $M/vals/values.txt || { echo "FATAL: CARRIER record"; grep pilot/CARRIER $M/vals/values.txt; exit 4; }
grep -Eqx "TBOUND_RUN_EXE_DIGEST=(sha256:)?$(sha256sum < $M/bin/tbound-run.exe | cut -c1-64)" $M/vals/values.txt || { echo "FATAL: tbound-run.exe digest"; exit 4; }
py -3 -I "$(cygpath -m $I/dev-mkrun.py)" "$(cygpath -m $M)" run.provisional.json pilot pilot pilot
rc=0; (cd $M && ./bin/tbound-run.exe plan --config run.provisional.json > logs/plan-provisional.txt 2> logs/plan-provisional.err) || rc=$?; echo "plan rc=$rc"
head -20 $M/logs/plan-provisional.txt; cat $M/logs/plan-provisional.err
[ $rc = 0 ] || { echo "FATAL: provisional plan rc $rc"; exit 5; }
echo "PREP_OK $R $(date -u +%FT%TZ)"
