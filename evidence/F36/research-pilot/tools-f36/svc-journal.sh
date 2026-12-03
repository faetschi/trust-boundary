#!/bin/bash
# svc-journal.sh <label> <since UTC>: copy the tbound-pi service journal since a time into logs/svc-journal.<label>.txt (read only, short sudo window).
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. "$(dirname "$0")/common.sh"
LB=${1:?label}; S=${2:?since}; O=$LG/svc-journal.$LB.txt
[ ! -e "$O" ] || die "exists: $O"
trap 'close_sudo journal-$LB' EXIT
open_sudo
GSSH "sudo -n journalctl -u tbound-pi.service --since '$S UTC' --no-pager -o short-iso-precise" < /dev/null > "$O" 2>&1
