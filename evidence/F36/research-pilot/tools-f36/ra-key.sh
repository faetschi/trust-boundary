#!/bin/bash
# ra-key.sh <key file>: RA-3 only. The key reaches the guest on the stdin of ssh; it is never read, printed or copied here.
# The key file is deleted on every exit (owner rule). Single use: a failed install needs a new key file.
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
. "$(dirname "$0")/common.sh"
KEYFILE=${1:?key file}
[ -e $LG/RA-setup-done.txt ] && [ ! -e $LG/RA-3-key.txt ] || { rm -f -- "$KEYFILE"; die "RA-3 runs after ra-setup.sh, once"; }
[ -s "$KEYFILE" ] || { rm -f -- "$KEYFILE"; die "RA-3 key file missing or empty"; }
n=$(wc -c < "$KEYFILE" | tr -d ' ')
trap 'close_sudo RA-3; rm -f -- "$KEYFILE"; [ -e "$KEYFILE" ] && echo "KEY FILE NOT DELETED" | tee -a $LG/RA-3-key.txt >&2 || echo "key file deleted" >> $LG/RA-3-key.txt' EXIT
open_sudo
GSSH 'umask 077; sudo -n install -o 995 -g 986 -m 0400 /dev/stdin /etc/tbound/provider/openrouter.key' < "$KEYFILE" || die "RA-3 install"
GSSH 'sudo -n stat -c "%U:%G %a %F %s" /etc/tbound/provider/openrouter.key; namei -mo /etc/tbound/provider/openrouter.key' < /dev/null > $LG/RA-3-key.txt 2>&1
grep -qx "tbound-pi:tbound-pi 400 regular file $n" $LG/RA-3-key.txt || die "RA-3 key owner, mode or size (see RA-3-key.txt)"
echo "RA-3 OK: key installed ($n bytes, tbound-pi 0400)" | tee -a $LG/RA-3-key.txt
