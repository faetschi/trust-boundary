#!/bin/sh
# probe-all.sh <host v4 address>... -- <host v6 link-local>: run ON THE GUEST as the unprivileged login user (no root). A TCP connect
# attempt per host address and port (2 s timeout); then the guest's own needs: DNS resolution and a TCP connect (no request) to the
# research provider's host. Prints one line per address and CHECK lines; exit 1 when any host port is OPEN or a need fails.
ports="22 80 135 139 443 445 2179 3389 5040 5357 5432 5985 5986 7680 8080 23443 49297 49299 49664 49665 49666 49667 57621"
rc=0; v4=""; v6=""
while [ $# -gt 0 ]; do [ "$1" = -- ] && { shift; v6="$*"; break; }; v4="$v4 $1"; shift; done
for ip in $v4; do
  open=""; for p in $ports; do timeout 2 bash -c "exec 3<>/dev/tcp/$ip/$p" 2>/dev/null && open="$open $p"; done
  echo "$ip OPEN:${open:- none}"; [ -z "$open" ] || rc=1
done
for ip in $v6; do
  open=""; for p in $ports; do timeout 2 bash -c "exec 3<>/dev/tcp/$ip%eth0/$p" 2>/dev/null && open="$open $p"; done
  echo "$ip%eth0 OPEN:${open:- none}"; [ -z "$open" ] || rc=1
done
if getent hosts openrouter.ai > /dev/null; then echo "CHECK dns ok"; else echo "CHECK dns FAILED"; rc=1; fi
if timeout 5 bash -c "exec 3<>/dev/tcp/openrouter.ai/443" 2>/dev/null; then echo "CHECK provider-tcp ok"; else echo "CHECK provider-tcp FAILED"; rc=1; fi
if timeout 5 bash -c "exec 3<>/dev/tcp/opencode.ai/443" 2>/dev/null; then echo "CHECK opencode-go-tcp ok"; else echo "CHECK opencode-go-tcp FAILED"; rc=1; fi
# one SNTP query (48-byte client packet) to the public pool; a reply within 4 s means NTP still works
if python3 -I -c 'import socket,sys; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); s.settimeout(4); s.sendto(b"\x1b"+47*b"\0",("pool.ntp.org",123)); d,_=s.recvfrom(512); sys.exit(0 if len(d)>=48 else 1)' 2>/dev/null; then echo "CHECK ntp ok"; else echo "CHECK ntp FAILED"; rc=1; fi
exit $rc
