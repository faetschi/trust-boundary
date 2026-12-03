#!/bin/bash
# abandon-facts.sh: read only. From the guest request journal, print per abandoned request its id, reason, provider route and
# settlement (no other fields), into logs/abandon-facts.txt; then stop the service and socket with tbound-op (any config).
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. "$(dirname "$0")/common.sh"
O=$LG/abandon-facts.txt; [ ! -e "$O" ] || die "exists: $O"
trap 'close_sudo abandon-facts' EXIT
open_sudo
GSSH 'f=$(sudo -n ls /var/lib/tbound/audit/ | grep -m1 "serve-pi-requests.jsonl$"); echo "journal: $f"; sudo -n cat "/var/lib/tbound/audit/$f" | grep -o "\"kind\":\"pi_service_request_[a-z_]*\"" | sort | uniq -c; sudo -n cat "/var/lib/tbound/audit/$f" | grep "pi_service_request_abandoned" | grep -o "\"request_id\":\"[^\"]*\"\|\"reason\":\"[^\"]*\"\|\"provider_route\":\"[^\"]*\"\|\"provider_settlement\":\"[^\"]*\"" | paste -sd" " | sed "s/ \"request_id\"/\n\"request_id\"/g"' < /dev/null > "$O" 2>&1
GSSH "$OP svc stop" < /dev/null >> "$O" 2>&1
GSSH 'systemctl is-active tbound-pi.socket tbound-pi.service' < /dev/null >> "$O" 2>&1
