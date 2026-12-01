"""selftest-check.py <before json> <after json>: negative controls for the active check-isolation-host.py (isolation/, which reads
isolation/isolation.conf). The planned-state PASS fixture is the REAL after-read of 2026-12-01 (iso-read-after-apply.json, after
isolation-rederive.ps1 v2 -Apply). The live read before the apply (stale state) must FAIL; each single defect built from the real
after-read must FAIL with its own message. Writes fixtures to a temp dir only."""
import copy
import json
import os
import subprocess
import sys
import tempfile

CHECK = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "check-isolation-host.py")
before = json.load(open(sys.argv[1], encoding="utf-8-sig"))
after = json.load(open(sys.argv[2], encoding="utf-8-sig"))


def run(d):
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as f:
        json.dump(d, f)
    r = subprocess.run([sys.executable, "-I", CHECK, f.name], capture_output=True, text=True)
    os.unlink(f.name)
    return r.returncode, r.stdout


def variant(fn):
    d = copy.deepcopy(after)
    fn(d)
    return d


def rule(d, suffix):
    return next(r for r in d["rules"] if r["name"].endswith(suffix))


cases = [
    ("the stale state before the apply", before, 1, "a stale binding reads back as a GUID"),
    ("the real after-read (planned state)", after, 0, "PASS host layers"),
    ("an interface rule on the old adapter GUID", variant(lambda d: rule(d, "IF-TCP").update(interface=["c623d3ef-e151-41a5-8045-e436100bf7cc"])), 1, "a stale binding reads back as a GUID"),
    ("an interface rule on another alias", variant(lambda d: rule(d, "IF-UDP").update(interface=["vEthernet (WSL)"])), 1, "not the live"),
    ("an address rule on the old subnet", variant(lambda d: rule(d, "ADDR-TCP").update(remote=["172.29.48.0/255.255.240.0", "fe80::215:5dff:fe0c:4002"])), 1, "not the pinned"),
    ("a moved Default Switch", variant(lambda d: d.update(gateway="172.30.0.1", host_v4=d["host_v4"] + ["172.30.0.1"])), 1, "not the pinned SWITCH_GW"),
    ("the old Allow ACL", variant(lambda d: [a.update(remote="172.29.48.1") for a in d["acls"] if a["action"] == "Allow"]), 1, "VM port ACLs"),
    ("an extra ACL", variant(lambda d: d["acls"].append({"direction": "Outbound", "action": "Allow", "remote": "0.0.0.0/0", "local": ""})), 1, "VM port ACLs"),
    ("a disabled rule", variant(lambda d: rule(d, "ADDR-UDP").update(enabled="False")), 1, "not an enabled inbound"),
]
fails = 0
for label, d, want_rc, want_text in cases:
    rc, out = run(d)
    ok = rc == want_rc and want_text in out
    fails += not ok
    first = next((l.strip() for l in out.splitlines() if l.strip() and l.strip() != "FAIL:"), "")
    print(("OK  " if ok else "BAD ") + f"{label}: rc {rc}, {first[:150]}")
print("SELFTEST_OK" if not fails else f"SELFTEST_FAIL {fails}")
sys.exit(1 if fails else 0)
