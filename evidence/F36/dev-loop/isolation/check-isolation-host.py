"""check-isolation-host.py <isolation-read json>: the host half of the standing isolation check (owner decision 2026-11-28).
PASS only when the 'TBound guest isolation' group holds exactly the four applied block rules, enabled, the two interface rules are
bound to the current Default Switch adapter, the two address rules name SWITCH_NET and GUEST_V6_LL, the VM's port ACLs are exactly
Deny outbound 10/8, 172.16/12, 192.168/16, 100.64/10, 169.254/16 plus Allow outbound SWITCH_GW, and the live Default Switch address
is SWITCH_GW. The values come from isolation.conf next to this script, pinned, never derived live (next-steps 2026-12-01): a reboot
that moves the subnet fails here until a reviewed edit of that file. Prints the probe targets (host IPv4 list and the Default Switch
IPv6 link-local) on a TARGETS line for the guest probe. Exit 1 otherwise."""
import ipaddress
import json
import os
import sys

conf = {}
for line in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "isolation.conf"), encoding="utf-8"):
    if "=" in line and not line.startswith("#"):
        k, v = line.split("=", 1)
        conf[k.strip()] = v.strip()
SWITCH_GW, SWITCH_NET, GUEST_V6_LL = conf["SWITCH_GW"], ipaddress.ip_network(conf["SWITCH_NET"]), conf["GUEST_V6_LL"]
d = json.load(open(sys.argv[1], encoding="utf-8-sig"))
problems = []
if "error" in d:
    print("FAIL: the elevated read failed:", d["error"]); sys.exit(1)
want_rules = {
    "TBound-GuestIso-IF-TCP": ("TCP", ["1-52", "54-65535"]),
    "TBound-GuestIso-IF-UDP": ("UDP", ["1-52", "54-66", "68-65535"]),
    "TBound-GuestIso-ADDR-TCP": ("TCP", ["1-52", "54-65535"]),
    "TBound-GuestIso-ADDR-UDP": ("UDP", ["1-52", "54-66", "68-65535"]),
}
rules = {r["name"]: r for r in d.get("rules") or []}
if set(rules) != set(want_rules):
    problems.append(f"firewall group rules {sorted(rules)} are not the four applied rules")
for name, (proto, ports) in want_rules.items():
    r = rules.get(name)
    if r and not (r["enabled"] == "True" and r["action"] == "Block" and r["direction"] == "Inbound" and r["protocol"] == proto and r["local_port"] == ports):
        problems.append(f"rule {name} is not an enabled inbound {proto} block on ports {ports}: {r}")
# the interface filter reads back as the alias only while it resolves to an existing adapter of that name; a stale binding (the
# Default Switch recreated at a host reboot) reads back as a GUID and fails here (the real after-read of 2026-12-01)
switch_if = "vEthernet (Default Switch)"
for name in ("TBound-GuestIso-IF-TCP", "TBound-GuestIso-IF-UDP"):
    r = rules.get(name)
    if r and (r.get("interface") or []) != [switch_if]:
        problems.append(f"rule {name} is bound to {r.get('interface')}, not the live {switch_if!r} adapter (a stale binding reads back as a GUID)")
want_remote = sorted([f"{SWITCH_NET.network_address}/{SWITCH_NET.netmask}", GUEST_V6_LL])
for name in ("TBound-GuestIso-ADDR-TCP", "TBound-GuestIso-ADDR-UDP"):
    r = rules.get(name)
    if r and sorted(r.get("remote") or []) != want_remote:
        problems.append(f"rule {name} blocks {r.get('remote')}, not the pinned {want_remote}")
gw = d.get("gateway") or ""
if gw != SWITCH_GW:
    problems.append(f"the live Default Switch address {gw!r} is not the pinned SWITCH_GW {SWITCH_GW} (a reviewed edit of isolation.conf is needed)")
want_acls = {("Outbound", "Deny", p) for p in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10", "169.254.0.0/16")}
want_acls.add(("Outbound", "Allow", SWITCH_GW))
have_acls = {(a["direction"], a["action"], a["remote"]) for a in d.get("acls") or []}
if have_acls != want_acls or len(d.get("acls") or []) != 6:
    problems.append(f"VM port ACLs {sorted(have_acls)} are not exactly {sorted(want_acls)} (a restore can revert ACLs; a new Default Switch subnet needs the Allow updated)")
if not gw or gw not in (d.get("host_v4") or []):
    problems.append(f"the Default Switch gateway {gw!r} is not among the host IPv4 addresses")
if problems:
    print("FAIL:"); [print("  -", p) for p in problems]; sys.exit(1)
print("PASS host layers: 4 block rules (interface", switch_if + ", remote", ", ".join(want_remote) + "), 6 ACL entries (Allow", SWITCH_GW + ")")
print("TARGETS", " ".join(d["host_v4"]), "--", " ".join(d.get("host_v6_linklocal") or []))
