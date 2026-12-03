#!/bin/bash
# g42b: the FINAL race gate on the exact tree that gets f37-freeze (fix/f37-empty-reply head; the run-g41.sh procedure: blob-verified git archive,
# the kf19 kit's gate.sh under the Linux-line lock, a short label for the socket-path limit). Fed to WSL as user tbound.
set -euo pipefail
cd /home/tbound
T=/home/tbound/tbound-work/g42b.tar
BL=/home/tbound/tbound-work/g42b-blobs.txt
L=/home/tbound/tbound-work/g42b-gate.log
[ ! -e "$L" ] || { echo "FATAL: $L exists"; exit 1; }
sha256sum "$T"
V=/home/tbound/tbound-work/g42b-verify
case "$V" in /home/tbound/tbound-work/g42b-verify) rm -rf -- "$V";; *) exit 3;; esac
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
flock -w 7200 /home/tbound/.linux-line.lock nice -n 19 env KIT_FREEZE=F18 bash "$K" "$T" g42b > "$L" 2>&1 || rc=$?
echo "GATE_RC=$rc end=$(date -u +%FT%TZ)"
tail -4 "$L"
sync
