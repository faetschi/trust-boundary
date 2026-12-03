#!/bin/bash
# isolation-check.sh <log dir>: the ONE standing isolation check before every dev round, the F36 chain and every study round (owner
# decision 2026-11-28). Host half: the elevated read-only isolation-read.ps1, checked by check-isolation-host.py (the four block rules
# and the six port ACL entries, Allow = the current gateway). Guest half: probe-all.sh as the unprivileged guest user against every
# host IPv4 address, the WSL distro and the host's IPv6 link-local; every path must be closed and DNS, OpenRouter, OpenCode Go and
# NTP must work. Prints ISOLATION_OK and exits 0 only when both halves pass; any other outcome exits 1 (the caller refuses to start).
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
L=${1:?log dir}; I=/f/trust-boundary/.local/f36-devloop/isolation; K=${DEV_K:-/f/trust-boundary/.local/worktrees/f36-loop3}
GUEST_IP=$(sed -n 's/^GUEST_IP=\([0-9.]*\)$/\1/p' $I/isolation.conf); [[ $GUEST_IP =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "ISOLATION_FAIL: no GUEST_IP in isolation.conf"; exit 1; }
export MSYS_NO_PATHCONV=1 GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local
mkdir -p "$L"; ts=$(date -u +%Y%m%dT%H%M%SZ); J=$L/isolation-read-$ts.json
fail() { echo "ISOLATION_FAIL: $*" | tee -a "$L/isolation-check-$ts.txt"; exit 1; }
powershell -NoProfile -Command "Start-Process -FilePath powershell.exe -Verb RunAs -Wait -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','$(cygpath -w $I/isolation-read.ps1)','-Out','$(cygpath -w $J)'" || fail "elevated read did not run"
[ -s "$J" ] || fail "no elevated read output"
py -3 -I "$(cygpath -m $I/check-isolation-host.py)" "$(cygpath -m $J)" > "$L/isolation-check-$ts.txt" 2>&1 || { cat "$L/isolation-check-$ts.txt"; fail "host layers"; }
T=$(sed -n 's/^TARGETS //p' "$L/isolation-check-$ts.txt"); [ -n "$T" ] || fail "no probe targets"
for a in $T; do [[ $a == -- || $a =~ ^[0-9a-f.:]+$ ]] || fail "bad probe target $a"; done
WSLIP=$(wsl.exe -d tbound-dev --cd / --exec bash -c "ip -4 -o addr show eth0 | awk '{print \$4}' | cut -d/ -f1" | tr -d '\r')
[[ $WSLIP =~ ^[0-9.]+$ ]] || fail "WSL distro address '$WSLIP'"
sh $K/infra/freeze/tools/gssh.sh "sh -s -- $WSLIP $T; echo PROBE_RC=\$?" < $I/probe-all.sh 2>&1 | tr -d '\r' >> "$L/isolation-check-$ts.txt"
grep -qx 'PROBE_RC=0' "$L/isolation-check-$ts.txt" || { grep -E 'OPEN|CHECK|PROBE_RC' "$L/isolation-check-$ts.txt"; fail "guest probe"; }
echo "ISOLATION_OK $ts: $(head -1 "$L/isolation-check-$ts.txt" | cut -c1-80); probe: all host and private paths closed, needs ok" | tee -a "$L/isolation-check-$ts.txt"
