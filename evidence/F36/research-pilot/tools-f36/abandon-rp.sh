#!/bin/bash
# abandon-rp.sh <rid>: the RA-11 recovery of one UNKNOWN research request (RP.md "Any UNKNOWN unit"), fail-closed, in the steps of
# the dev loop's abandon-resume.sh: the abandon preview must show cells procs 0, podman 0 and catalog unexposed 0 with a TOKEN, then
# the confirm with that token must settle abandoned-unknown. The preview and the confirm go verbatim into $AB/<rid>.preview.txt and
# <rid>.confirm.txt: a confirm runs once, and rp-eval.py accounts the request only from these files, the request journal and the
# ledger (accounted.py, RP.derived.md). Anything else: STOP, nothing confirmed. RA-11 after it: tools/ra-svc.sh <next pass>.
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. "$(dirname "$0")/common.sh"
RID=${1:?rid}; [[ $RID =~ ^tbr-[0-9a-f]{32}$ ]] || die "bad request id"
D=$M/diag; mkdir -p $D; ts=$(date -u +%Y%m%dT%H%M%SZ); P=$D/abandon-$ts
no_runner || die "a tbound-run.exe runs"
[ ! -e "$AB/$RID.preview.txt" ] && [ ! -e "$AB/$RID.confirm.txt" ] && mkdir -p "$AB" || die "abandon proofs for $RID already in $AB, or $AB cannot be made"
G() { GSSH "$@" < /dev/null; }
G "$OP abandon $RID" > $P-preview.txt 2>&1
TOKEN=$(sed -n 's/^TOKEN=\([0-9a-f]*\)$/\1/p' $P-preview.txt | tail -1)
grep -qx 'cells_procs_bytes=0' $P-preview.txt && grep -qx 'podman_ps_a_lines=0' $P-preview.txt && grep -qx 'catalog_unexposed_true=0' $P-preview.txt && [ -n "$TOKEN" ] || die "abandon preview facts not clean (see $P-preview.txt)"
G "$OP abandon $RID --confirm $TOKEN" > $P-confirm.txt 2>&1 || die "abandon confirm (see $P-confirm.txt)"
grep -q '"settlement":"abandoned-unknown"' $P-confirm.txt || die "no abandoned-unknown settlement (see $P-confirm.txt)"
cp $P-preview.txt "$AB/$RID.preview.txt" && cp $P-confirm.txt "$AB/$RID.confirm.txt" || die "abandon proofs not kept in $AB (the request IS abandoned: copy $P-preview.txt and $P-confirm.txt there as $RID.preview.txt and $RID.confirm.txt)"
echo "ABANDON $RID: abandoned-unknown, token $TOKEN, proofs in $AB; next RA-11 (tools/ra-svc.sh <next pass>), then ledger-copy.sh" | tee -a $LG/reports.txt
