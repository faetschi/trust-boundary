#!/bin/bash
# abandon-facts.sh: read only. From the guest request journal, print per abandoned request its id, reason, provider route and
# settlement (no other fields), into logs/abandon-facts3.txt; then stop the service and socket with tbound-op (any config).
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. "$(dirname "$0")/common.sh"
O=$LG/abandon-facts3.txt; [ ! -e "$O" ] || die "exists: $O"
trap 'close_sudo abandon-facts3' EXIT
open_sudo
GSSH 'sudo -n grep pi_service_request_abandoned /var/lib/tbound/audit/serve-pi-requests.jsonl | cut -c1-2500' < /dev/null > "$O" 2>&1
GSSH 'systemctl is-active tbound-pi.socket tbound-pi.service' < /dev/null >> "$O" 2>&1
