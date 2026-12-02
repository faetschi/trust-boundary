#!/bin/bash
# hold-check-f36.sh <kit worktree> <postrestore1|postrestore2|end>: the F35 hold post-check, read-only, as the unprivileged guest user over the pinned key.
# postrestore<attempt> runs right after the pre-F31 restore; end runs after the last 34 restore (the H1 hold must hold at the end too).
# Writes f36-h1-hold-<name>.txt and prints HOLD_OK, or HOLD_FAIL and exits 1: kernel 7.0.0-38 held, sudo narrowed (session sudo closed),
# only opencode-go.key in /etc/tbound/provider, the pilot service and socket active, and not a development base state.
# The ledger line cannot see the research ledger (/var/lib/tbound/sessions is tbound-pi 0700); 34's research-before/after reads are the
# real ledger check. The line is kept for the same shape as F35's record.
set -u
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
K=${1:?kit worktree}; NAME=${2:?postrestore1, postrestore2 or end}; [[ $NAME =~ ^(postrestore[12]|end)$ ]] || { echo "HOLD_FAIL: bad name"; exit 1; }
B=/f/trust-boundary/.local/f36-freeze; O=$B/f36-h1-hold-$NAME.txt
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh
[ ! -e $O ] || { echo "HOLD_FAIL: $O exists (move it aside to repeat the check)"; exit 1; }
MSYS_NO_PATHCONV=1 GUEST_IP=$GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local sh $K/infra/freeze/tools/gssh.sh 'echo "# F36 hold check ('$NAME', read-only)"; date -u +%FT%TZ; uptime -s; uname -r
echo "== holds"; apt-mark showhold
echo "== sudo narrowed"; sudo -n true 2>&1
echo "== provider dir"; ls -l /etc/tbound/provider 2>&1
echo "== research ledger"; test -e /var/lib/tbound/sessions/usd-ledger && echo PRESENT || echo "absent (or unreadable)"; ls -ld /var/lib/tbound/sessions
echo "== dev base marker"; test -e ~/.tbound-devloop-base && echo "PRESENT $(cat ~/.tbound-devloop-base)" || echo absent
echo "== service"; systemctl is-active tbound-pi.service tbound-pi.socket' < /dev/null | tr -d '\r' > $O
fail() { echo "HOLD_FAIL: $*"; exit 1; }
sec() { awk -v s="== $1" '$0==s{f=1;next} /^== /{f=0} f' $O; }
[ "$(sed -n 4p $O)" = 7.0.0-38-generic ] || fail "kernel $(sed -n 4p $O)"
sec holds | grep -qx 'linux-image-7.0.0-38-generic' && sec holds | grep -qx 'linux-generic-hwe-24.04' || fail "kernel holds"
[ "$(sec 'sudo narrowed')" = "sudo: a password is required" ] || fail "sudo: $(sec 'sudo narrowed')"
p=$(sec 'provider dir' | grep -v '^total '); [ "$(echo "$p" | wc -l)" = 1 ] && [[ $p == *" opencode-go.key" ]] || fail "provider dir: $p"
[ "$(sec 'dev base marker')" = absent ] || fail "development base marker: $(sec 'dev base marker')"
[ "$(sec service | tr '\n' ' ')" = "active active " ] || fail "service: $(sec service | tr '\n' ' ')"
echo "HOLD_OK $NAME $(date -u +%FT%TZ)"
