#!/bin/bash
# aside-chain1-f37.sh <UTC stamp> <freeze end, UTC ISO> (runs in WSL through bash -s): the tested F3605 aside (ISOLATION.md, "The
# rp-variance retry"; F34's chain-2 precedent) for F37, used only if chain A stops at 31 on rp model variance. Nothing is deleted.
#  - $HF entries that chain 1 created (statx birth after the F37 freeze ended, run-f37-freeze.out 'freeze end') -> $HF/chain1-<stamp>/; the set must equal the
#    entries of F34's explicit list that exist here;
#  - receipts/F37/logs -> logs.chain1-<stamp>, a new logs/ with the freeze steps' logs copied back (as F34);
#  - the 30 freeze entries are snapshotted (name, type, birth, mtime, size, sha256 of every file) before and after: must be identical.
# Prints ASIDE_OK or exits 1.
set -euo pipefail
TS=${1:?stamp}; [[ $TS =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || { echo "ASIDE_FAIL: bad stamp"; exit 1; }
FE=${2:?freeze end}; [[ $FE =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || { echo "ASIDE_FAIL: bad freeze end"; exit 1; }
H=/home/tbound/tbh/f37; R=/home/tbound/tbound-work/receipts/F37; u=chain1-$TS; A=$H/$u
[ ! -e "$A" ] && [ ! -e "$R/logs.$u" ] || { echo "ASIDE_FAIL: $A or $R/logs.$u exists"; exit 1; }
cut=$(date -u -d $FE +%s)
F34LIST="g1-prior CONTAINERS_CONF_DIGEST STORAGE_CONF_DIGEST xattr-measure-runtime.json XATTR_MOPT XATTR_MAGIC LANDLOCK_DIGEST XATTR_VIS_DIGEST CGROUP_ROOT_DIGEST d09-cell.base.json BASE_TD d09-xattr-enumeration-calibration-readonly.json d09-xattr-enumeration-calibration-readonly.ed25519 CAL_RO_DIGEST d09-xattr-enumeration-calibration.json d09-xattr-enumeration-calibration.ed25519 CAL_RW_DIGEST cal-ro.unsigned.json cal-rw.unsigned.json R1-MODE g1 rp dr evq evq-report pilot"
shopt -s dotglob nullglob
born_after() { for e in "$H"/*; do if [ "$(stat -c %W -- "$e")" -gt "$cut" ]; then echo "${e##*/}"; fi; done | sort; }
freeze_snap() {
  for e in "$H"/*; do
    n=${e##*/}; b=$(stat -c %W -- "$e"); if [ "$b" -gt "$cut" ]; then continue; fi
    if [ -d "$e" ]; then h=$(cd "$e" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum | sha256sum | cut -c1-64); t=d; else h=$(sha256sum -- "$e" | cut -c1-64); t=f; fi
    echo "$n $t $b $(stat -c '%Y %s' -- "$e") $h"
  done | sort
}
echo "== before: $H ($(ls -A "$H" | wc -l) entries)"; ls -A "$H"
echo "== before: $R"; ls -A "$R"; echo "-- $R/logs"; ls -A "$R/logs"
S1=$(freeze_snap); [ "$(printf '%s\n' "$S1" | grep -c .)" = 30 ] || { echo "ASIDE_FAIL: expected 30 freeze entries, got $(printf '%s\n' "$S1" | grep -c .)"; exit 1; }
want=$(for f in $F34LIST; do if [ -e "$H/$f" ]; then echo "$f"; fi; done | sort)
got=$(born_after)
[ "$got" = "$want" ] || { echo "ASIDE_FAIL: the born-after set differs from F34's list"; diff <(echo "$want") <(echo "$got") || true; exit 1; }
echo "== the $(echo "$got" | grep -c .) chain-1 entries (born after $FE) equal F34's list as present here"
mkdir -m 700 "$A"
for f in $got; do mv -n -- "$H/$f" "$A/"; [ ! -e "$H/$f" ] && [ -e "$A/$f" ] || { echo "ASIDE_FAIL: not moved: $f"; exit 1; }; done
left=$(born_after | grep -vx "$u" || true); [ -z "$left" ] || { echo "ASIDE_FAIL: chain-1 entries left: $left"; exit 1; }
mv -n -- "$R/logs" "$R/logs.$u"; mkdir -m 700 "$R/logs"
for f in "$R/logs.$u"/console-* "$R/logs.$u"/10-freeze.log "$R/logs.$u"/20-p1.log "$R/logs.$u"/25-p2-rebuild.log "$R/logs.$u"/30-p3.log "$R/logs.$u"/35-evq-capture.log "$R/logs.$u"/40-sign.log "$R/logs.$u"/session-env.log; do
  [ -e "$f" ] || { echo "ASIDE_FAIL: missing freeze log $f"; exit 1; }; cp -p -- "$f" "$R/logs/"
done
S2=$(freeze_snap); [ "$S2" = "$S1" ] || { echo "ASIDE_FAIL: the freeze entries changed"; diff <(echo "$S1") <(echo "$S2") || true; exit 1; }
echo "== after: $H ($(ls -A "$H" | wc -l) entries)"; ls -A "$H"; echo "-- $A ($(ls -A "$A" | wc -l))"; ls -A "$A"
echo "== after: $R"; ls -A "$R"; echo "-- $R/logs ($(ls -A "$R/logs" | wc -l))"; ls -A "$R/logs"
echo "== freeze snapshot (identical before and after)"; printf '%s\n' "$S1"
echo "ASIDE_OK $(date -u +%FT%TZ): $A, $R/logs.$u"
