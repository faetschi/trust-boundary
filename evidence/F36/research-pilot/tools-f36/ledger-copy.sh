#!/bin/bash
# ledger-copy.sh <label>: copy the research ledger off the guest (read only) into logs/usd-ledger.<label> (written to a temp file,
# then renamed), and the request journal into logs/requests.<label>.jsonl, in a short session sudo window that a trap closes, then
# run rp-eval.py on the journal, this copy, the request journal and the abandon proofs dir $AB.
# Only between tbound-run calls.
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. "$(dirname "$0")/common.sh"
LB=${1:?label}; O=$LG/usd-ledger.$LB; RQ=$LG/requests.$LB.jsonl
[ ! -e "$O" ] && [ ! -e "$RQ" ] || die "exists: $O or $RQ"
no_runner || die "a tbound-run.exe runs: not now"
trap 'close_sudo ledger-$LB' EXIT
open_sudo
GSSH 'sudo -n cat /var/lib/tbound/sessions/usd-ledger' < /dev/null > "$O.part" || die "ledger copy failed"
mv -n "$O.part" "$O"
# the request journal, same window: rp-eval.py derives the accounted abandons from it, the ledger copy and $AB (RP.derived.md)
GSSH 'sudo -n cat /var/lib/tbound/audit/serve-pi-requests.jsonl' < /dev/null > "$RQ.part" && mv -n "$RQ.part" "$RQ" || die "request journal copy failed"
py -3 -I "$(cygpath -m "$(dirname "$0")")/rp-eval.py" "$(cygpath -m $M/runs/pilot/journal.jsonl)" "$(cygpath -m "$O")" "$(cygpath -m "$RQ")" "$(cygpath -m "$AB")"
