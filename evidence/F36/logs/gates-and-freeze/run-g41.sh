#!/bin/bash
# g41: the FINAL race gate on the exact tree that gets f36-freeze (f36/fold-docs-brand a11d36b6, tree f3533fb8 = 2e77c54b + the 14 docs and brand files; owner 2026-12-02) (the run-g35b.sh procedure: blob-verified git archive,
# the kf19 kit's gate.sh under the Linux-line lock, a short label for the socket-path limit). Fed to WSL as user tbound.
set -euo pipefail
cd /home/tbound
T=/home/tbound/tbound-work/g41.tar
BL=/home/tbound/tbound-work/g41-blobs.txt
L=/home/tbound/tbound-work/g41-gate.log
[ ! -e "$L" ] || { echo "FATAL: $L exists"; exit 1; }
sha256sum "$T"
V=/home/tbound/tbound-work/g41-verify
case "$V" in /home/tbound/tbound-work/g41-verify) rm -rf -- "$V";; *) exit 3;; esac
mkdir -p "$V" && tar -C "$V" -xf "$T"
bad=0; n=0
while read -r h p; do n=$((n+1)); g=$(git hash-object --no-filters -- "$V/$p"); [ "$g" = "$h" ] || { echo "MISMATCH $p"; bad=$((bad+1)); }; done < "$BL"
extra=$(( $(find "$V" -type f | wc -l) - n ))
echo "BLOBS checked=$n mismatched=$bad extra_files=$extra"; [ "$bad" -eq 0 ] && [ "$extra" -eq 0 ] || exit 4
K=/home/tbound/tbound-work/kf19/infra/freeze/tools/gate.sh
if cmp -s "$K" "$V/infra/freeze/tools/gate.sh"; then echo "GATE_TOOL kf19 == candidate tree"; else echo "GATE_TOOL differs from candidate tree:"; diff "$K" "$V/infra/freeze/tools/gate.sh" || true; fi
rm -rf -- "$V"
source /home/tbound/env.sh
echo "meta load=$(cut -d' ' -f1-3 /proc/loadavg) start=$(date -u +%FT%TZ)"
rc=0
flock -w 7200 /home/tbound/.linux-line.lock nice -n 19 env KIT_FREEZE=F18 bash "$K" "$T" g41 > "$L" 2>&1 || rc=$?
echo "GATE_RC=$rc end=$(date -u +%FT%TZ)"
tail -4 "$L"
sync
