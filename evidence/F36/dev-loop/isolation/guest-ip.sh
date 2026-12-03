# guest-ip.sh (sourced): GUEST_IP from the pinned isolation.conf, next to this file (next-steps 2026-12-01). After a host reboot that
# moves the Default Switch, one reviewed edit of isolation.conf updates every live script; a missing or malformed value stops the caller.
GUEST_IP=$(sed -n 's/^GUEST_IP=\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$/\1/p' /f/trust-boundary/.local/f36-devloop/isolation/isolation.conf)
[ -n "$GUEST_IP" ] || { echo "FATAL: no GUEST_IP=<IPv4> in /f/trust-boundary/.local/f36-devloop/isolation/isolation.conf" >&2; exit 2; }
export GUEST_IP
