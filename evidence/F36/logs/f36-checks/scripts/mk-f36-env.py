"""mk-f36-env.py <F35.env> <out F36.env> <FREEZE_COMMIT> <freeze PR number> <dev commit after #316> <UTC date>

Derives F36.env from F35.env: the header and STATUS lines, FREEZE, FREEZE_COMMIT, GUEST_IP, DR_ADMISSION_ID, the refuse list,
the id block and the measurer audit. Every PREV_* value keeps F35's value, and each cited evidence/F23 line is re-read here:
the script refuses unless every cited line contains its value (run from a checkout that has evidence/F23/logs).
"""
import re
import subprocess
import sys

src, out, fc, pr, dev, day = sys.argv[1:7]
assert re.fullmatch(r"[0-9a-f]{40}", fc) and re.fullmatch(r"[0-9a-f]{40}", dev) and pr.isdigit(), "args"
t = open(src, encoding="utf-8", newline="").read()
assert "\r" not in t and not t.startswith("﻿"), "F35.env must be LF without BOM"
vals = dict(re.findall(r"^([A-Z0-9_]+)=(.*)$", t, re.M))


def show(path):
    return subprocess.run(["git", "show", f"{fc}:{path}"], capture_output=True, text=True, check=True).stdout.splitlines()


# Re-read every "NAME file:line" citation of a PREV_* value against FREEZE_COMMIT's evidence/F23/logs.
checked = 0
for name, f, ln in re.findall(r"(PREV_[A-Z0-9_]+)\s+(?:evidence/F23/logs/)?([\w.\-]+\.(?:txt|json)):(\d+)", t):
    if name not in vals:
        continue
    v = vals[name].strip('"')
    lines = show(f"evidence/F23/logs/{f}")
    assert v in lines[int(ln) - 1], f"{name}: {f}:{ln} does not contain {v}"
    checked += 1
assert checked >= 20, f"only {checked} citations checked"


def sub(pattern, repl, count=1):
    global t
    t, n = re.subn(pattern, repl, t, count=count, flags=re.M)
    assert n == count, pattern


sub(r"^# Freeze values for F35 \(2026-11-26\)\. PREV_\* are the F23 records, the same as F24\.env to F34\.env\.$",
    f"# Freeze values for F36 ({day}). PREV_* are the F23 records, the same as F24.env to F35.env.")
sub(r"^(# F35 replaces F34 as the final freeze, F-H1)", "# F35 (main 9165c436, tags f35-freeze/f35-corpus-1): qualified 2026-11-26/27 (EVQ 22/22, routes 4/4, re-witness 11/11 twice); its research\n"
    "# pilot ran only up to its sixth unit and one V unit (thesis D64); ids spent (G1, rp and its dr id route-probe-dr-2026-11-26a).\n"
    "# The development loop's freezes F3601 to F3605 (D64 item 4) ran on development guest states with development dr ids (route-probe-dr-dev-*).\n"
    r"\1")
sub(r"^(# with the H1 hold\), so F23 \(main 13ed1193\) is the installed and qualified previous freeze\.)$",
    r"\1" "\n# F36 replaces F35 as the final freeze, F-H1 (owner go 2026-12-02, thesis D64 and its amendment #75): F35 plus D64 items 1 to 3, 7 and 8,\n"
    "# the amendment's fixes and fresh ids (#327). The guest is restored to the pre-F31-2026-11-20 checkpoint again (= F23 installed\n"
    "# with the H1 hold), so F23 (main 13ed1193) stays the installed and qualified previous freeze.")
sub(r"^# STATUS 2026-11-26: .*\n# g35b gate tree\); admission ids committed \(PR #308\); the \(13ed1193, F35\) measurer pair lands in this kit commit before 05\.$",
    f"# STATUS {day}: commit chosen (owner-authorized dev-to-main merge, PR #{pr}, tree f3533fb8 identical to dev {dev[:8]} and to the\n"
    "# g41 gate tree); admission ids committed (PR #327); the (13ed1193, F36) measurer pair lands in this kit commit before 05.")
sub(r"Re-checked for F25 to F35 on every cited line \(24 of 24\)\.", f"Re-checked for F25 to F36 on every cited line ({checked} of {checked}, mk-f36-env.py).")
sub(r"^FREEZE=F35$", "FREEZE=F36")
sub(r"^FREEZE_COMMIT=9165c43657951f7b3db972cfe228b68249312a7e$", f"FREEZE_COMMIT={fc}")
sub(r"^# 2026-11-24: 172\.29\.57\.244 .*\nGUEST_IP=172\.29\.57\.244$",
    "# 2026-12-02: 172.21.218.195 for that MAC after the boot moved the Default Switch to 172.21.208.1/20 (pinned in the isolation config).\n"
    "GUEST_IP=172.21.218.195")
sub(r"^# dr admission id \(kit-only, 32-reg-dr\.sh; not in the repo\)\. Unspent on 2026-11-26:", f"# dr admission id (kit-only, 32-reg-dr.sh; not in the repo). Unspent on {day}:")
sub(r"rp template id \(route-probe-2026-11-26a,", "rp template id (route-probe-2026-11-30a,")
sub(r"^DR_ADMISSION_ID=route-probe-dr-2026-11-26a$", "DR_ADMISSION_ID=route-probe-dr-2026-11-30a")
sub(r"^(# \(spent by F34's dr probe in both guest chains, abandoned-unknown in 33, evidence/F34/logs/guest-32-reg-dr\.sh\.txt; retired with F34\))\.$",
    r"\1, and F35's route-probe-dr-2026-11-26a" "\n"
    "# (spent by F35's dr probe, abandoned-unknown in 33, evidence/F35/logs/guest-32-reg-dr.sh.txt; retired with F35), and the development\n"
    "# loop's dr ids of F3601 to F3605 (route-probe-dr-dev-2026-11-27a, -27b, -27c, -28d, -29a; development guest states; refused for safety).")
refuse = vals["DR_ADMISSION_REFUSE"].strip('"').split()
assert refuse[-1] == "route-probe-dr-2026-11-24a"
refuse += ["route-probe-dr-2026-11-26a", "route-probe-dr-dev-2026-11-27a", "route-probe-dr-dev-2026-11-27b",
           "route-probe-dr-dev-2026-11-27c", "route-probe-dr-dev-2026-11-28d", "route-probe-dr-dev-2026-11-29a"]
sub(r'^DR_ADMISSION_REFUSE=".*"$', 'DR_ADMISSION_REFUSE="' + " ".join(refuse) + '"')
sub(r"^# --- the two repo-side admission ids F35 spends \(repo values, not env keys; committed by PR #308 at FREEZE_COMMIT\) ---\n"
    r"# G1  g1-eng-2026-11-26a         -> infra/guest/serve-pi-service\.g1\.json:6\n"
    r"# rp  route-probe-2026-11-26a    -> infra/guest/serve-pi-service\.route-probe\.json:6\n"
    r"# dr  route-probe-dr-2026-11-26a -> DR_ADMISSION_ID above \(kit-side, not a repo edit\)$",
    "# --- the two repo-side admission ids F36 spends (repo values, not env keys; committed by PR #327 at FREEZE_COMMIT) ---\n"
    "# G1  g1-eng-2026-11-30a         -> infra/guest/serve-pi-service.g1.json:6\n"
    "# rp  route-probe-2026-11-30a    -> infra/guest/serve-pi-service.route-probe.json:6\n"
    "# dr  route-probe-dr-2026-11-30a -> DR_ADMISSION_ID above (kit-side, not a repo edit)\n"
    "# F35 ids, spent: g1-eng-2026-11-26a, route-probe-2026-11-26a, route-probe-dr-2026-11-26a.")
sub(r"^# --- measurer audit \(13ed1193\.\.9165c43657951f7b3db972cfe228b68249312a7e, 2026-11-26\) ---$",
    f"# --- measurer audit (13ed1193..{fc}, {day}) ---\n"
    "# F36 = F35 plus the F36 fixes (PR #316 with #318, #320, #322-#325 and #327-#330; thesis D64 and its amendment), the docs and brand\n"
    "# fold #332, and the kit, evidence and docs merges since F35. launcher_linux.go, host.go and profile_tooling_linux.go\n"
    f"# (supervisor/internal/piruntime/) are unchanged in 13ed1193..{fc[:8]} (git diff --quiet rc=0 each). cmd/tbound-profile/main_linux.go\n"
    "# changed in one commit since F23, a1bd208e (D64 item 7): two lines of its usage text name the quota profiles screening and\n"
    "# rehearsal. runRuntimeBundleDigest and every other line of the file are byte-identical, so the change is off the\n"
    "# runtime-bundle-digest path, as the F18 line of infra/freeze/README.md records for its deletions. The development freezes F3604\n"
    "# and F3605 (0c359126, which contains a1bd208e) ran 05 with the same pinned F23 measurer. packaging/ and cmd/tbound-cell-entrypoint\n"
    f"# are unchanged in 9165c436..{fc[:8]}; adapter/ changed (d587333c, no compaction in B and C), so BUNDLE is new for F36.\n"
    "# Earlier audit (13ed1193..9165c43657951f7b3db972cfe228b68249312a7e, 2026-11-26):")
assert "FREEZE=F35\n" not in t and "=9165c43657951f7b3db972cfe228b68249312a7e\n" not in t
open(out, "x", encoding="utf-8", newline="\n").write(t)
print(f"wrote {out}; {checked} PREV citations re-read; refuse list {len(refuse)} ids")
