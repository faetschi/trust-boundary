#!/bin/bash
# g1-measure.sh: bug-hunt step 3's gap G1, one read-only guest measurement (next-steps 2026-12-01): disk and inode use, /var/lib/tbound,
# the session Store, the workflow catalog and root.db, the request journal and the systemd journal. Run with DEV_M=<this dir>
# DEV_K=<f36-loop5> DEV_FREEZE=F3605 DEV_KITDIR=f3605-kit. A short session sudo window for du and the root-owned listings, closed and
# proven after (common.sh). Writes logs/g1-guest.txt and logs/g1-collect.txt. Changes nothing on the guest beyond tbound-op's collect copies.
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. /f/trust-boundary/.local/f36-devloop/tools-derived/common.sh
O=$LG/g1-guest.txt; C=$LG/g1-collect.txt
[ ! -e "$O" ] && [ ! -e "$C" ] || die "exists: $O or $C"
no_runner || die "a tbound-run.exe runs: not now"
dev_guest
trap 'close_sudo g1 || exit 5' EXIT
open_sudo
GSSH 'date -u +%FT%TZ; df -h /; df -i /; sudo -n du -sh /var/lib/tbound /var/lib/tbound/sessions /var/lib/tbound/private-admin /var/log/journal 2>&1;
  sudo -n ls -l /var/lib/tbound/private-admin/workflow-recovery; sudo -n journalctl --disk-usage' < /dev/null > "$O.part" 2>&1 || die "guest read failed (see $O.part)"
mv -n "$O.part" "$O"
close_sudo g1 || die "session sudo not proven closed after the read"
trap - EXIT
{ GSSH "$OP collect requests" < /dev/null > /dev/null 2>&1 && GSSH "$OP collect catalog" < /dev/null > /dev/null 2>&1 && GSSH 'stat -c "%s %n" /var/tmp/tbound-op/_/serve-pi-requests.jsonl /var/tmp/tbound-op/_/catalog.jsonl' < /dev/null; } > "$C" 2>&1 || die "collect failed (see $C)"
echo "G1_OK"; cat "$O" "$C"
