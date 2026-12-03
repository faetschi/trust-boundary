"""mk-f37-env.py <F36.env> <out F37.env> <FREEZE_COMMIT> <freeze PR number> <dev commit the freeze merge was built from> <UTC date>

Derives F37.env from F36.env: the header, history and STATUS lines, FREEZE, FREEZE_COMMIT, DR_ADMISSION_ID, the refuse list, the id block
and the measurer audit. GUEST_IP and every PREV_* value keep F36's value (F23 stays the installed previous freeze), and each cited
evidence/F23 line is re-read here: the script refuses unless every cited line contains its value (run from a checkout that has
evidence/F23/logs). It also refuses unless FREEZE_COMMIT's tree carries the two repo-side admission ids at line 6 of their files, and
unless the measurer, runtime-bundle-input and package claims written below hold between F23/F36 and FREEZE_COMMIT.
"""
import re
import subprocess
import sys

src, out, fc, pr, dev, day = sys.argv[1:7]
assert re.fullmatch(r"[0-9a-f]{40}", fc) and re.fullmatch(r"[0-9a-f]{40}", dev) and pr.isdigit(), "args"
OLD_FC = "3a2da8a46bd1ac1df5f38298de479d91f3a70695"  # F36 FREEZE_COMMIT (main 3a2da8a4)
t = open(src, encoding="utf-8", newline="").read()
assert "\r" not in t and not t.startswith("﻿"), "F36.env must be LF without BOM"
vals = dict(re.findall(r"^([A-Z0-9_]+)=(.*)$", t, re.M))
assert vals["FREEZE"] == "F36" and vals["FREEZE_COMMIT"] == OLD_FC, "source is not F36.env"


def git(*a, check=True):
    return subprocess.run(["git", *a], capture_output=True, text=True, check=check)


def show(path):
    return git("show", f"{fc}:{path}").stdout.splitlines()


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

# The F37 ids are repo values at FREEZE_COMMIT (infra/guest/serve-pi-service.*.json:6): read them, as the id block below cites them.
G1_ID, RP_ID, DR_ID = "g1-eng-2026-12-03a", "route-probe-2026-12-03a", "route-probe-dr-2026-12-03a"
assert G1_ID in show("infra/guest/serve-pi-service.g1.json")[5], "g1 id is not at line 6 of serve-pi-service.g1.json"
assert RP_ID in show("infra/guest/serve-pi-service.route-probe.json")[5], "rp id is not at line 6 of serve-pi-service.route-probe.json"
assert git("log", "--all", "-G", DR_ID, "--oneline").stdout.strip() == "", "the dr id is in the history"
# The audit text below: the measurer files (git diff --quiet rc 0 each, except main_linux.go, unchanged since F36's audit), and the bundle
# inputs and package files unchanged since F36's FREEZE_COMMIT.
for f in ("launcher_linux.go", "host.go", "profile_tooling_linux.go"):
    assert git("diff", "--quiet", "13ed1193", fc, "--", f"supervisor/internal/piruntime/{f}", check=False).returncode == 0, f
assert git("diff", "--quiet", OLD_FC, fc, "--", "supervisor/cmd/tbound-profile/main_linux.go", check=False).returncode == 0, "main_linux.go"
for p in ("packaging", "adapter", "supervisor/cmd/tbound-cell-entrypoint"):
    assert git("diff", "--quiet", OLD_FC, fc, "--", p, check=False).returncode == 0, p
assert git("diff", "--name-only", OLD_FC, fc, "--", "*package.json", "*package-lock.json").stdout.strip() == "", "package files changed"


def sub(pattern, repl, count=1):
    global t
    t, n = re.subn(pattern, repl, t, count=count, flags=re.M)
    assert n == count, pattern


sub(r"^# Freeze values for F36 \(2026-12-02\)\. PREV_\* are the F23 records, the same as F24\.env to F35\.env\.$",
    f"# Freeze values for F37 ({day}). PREV_* are the F23 records, the same as F24.env to F36.env.")
sub(r"^(# F35 replaces F34 as the final freeze, F-H1)",
    "# F36 (main 3a2da8a4): verified 2026-12-02, EVQ 22/22, routes 4/4, research pilot rp1 123/123 (evidence/F36); ids spent (G1, rp and its dr id\n"
    "# route-probe-dr-2026-11-30a).\n"
    r"\1")
sub(r"^(# with the H1 hold\), so F23 \(main 13ed1193\) stays the installed and qualified previous freeze\.)$",
    r"\1" "\n# F37 replaces F36 as the final freeze, F-H1 (owner go 2026-12-03, thesis D65): F36 plus the empty-reply fix and fresh ids (f37/fresh-ids).\n"
    "# The guest is restored to the pre-F31-2026-11-20 checkpoint again (= F23 installed with the H1 hold), so F23 (main 13ed1193) stays the\n"
    "# installed and qualified previous freeze.")
sub(r"^# STATUS 2026-12-02: .*\n# g41 gate tree\); admission ids committed \(PR #327\); the \(13ed1193, F36\) measurer pair lands in this kit commit before 05\.$",
    f"# STATUS {day}: commit chosen (owner-authorized dev-to-main merge, PR #{pr}, tree {git('rev-parse', fc + '^{tree}').stdout.strip()[:8]} identical to dev {dev[:8]} and to the\n"
    "# g42 gate tree); admission ids committed (f37/fresh-ids, in the freeze tree); the (13ed1193, F37) measurer pair lands in this kit commit before 05.")
sub(r"Re-checked for F25 to F36 on every cited line \(\d+ of \d+, mk-f36-env\.py\)\.", f"Re-checked for F25 to F37 on every cited line ({checked} of {checked}, mk-f37-env.py).")
sub(r"^FREEZE=F36$", "FREEZE=F37")
sub(rf"^FREEZE_COMMIT={OLD_FC}$", f"FREEZE_COMMIT={fc}")
sub(r"^# dr admission id \(kit-only, 32-reg-dr\.sh; not in the repo\)\. Unspent on 2026-12-02:", f"# dr admission id (kit-only, 32-reg-dr.sh; not in the repo). Unspent on {day}:")
sub(r"rp template id \(route-probe-2026-11-30a,", f"rp template id ({RP_ID},")
sub(r"^DR_ADMISSION_ID=route-probe-dr-2026-11-30a$", f"DR_ADMISSION_ID={DR_ID}")
sub(r"(retired with F35\), and the development)\n(# loop's dr ids of F3601)",
    "retired with F35), and F36's route-probe-dr-2026-11-30a\n"
    "# (spent by F36's dr probe, abandoned-unknown in 33, evidence/F36/logs/guest-32-reg-dr.sh.txt; retired with F36), and the development\n"
    r"\2")
refuse = vals["DR_ADMISSION_REFUSE"].strip('"').split()
assert refuse[-1] == "route-probe-dr-dev-2026-11-29a" and DR_ID not in refuse
refuse += ["route-probe-dr-2026-11-30a"]
sub(r'^DR_ADMISSION_REFUSE=".*"$', 'DR_ADMISSION_REFUSE="' + " ".join(refuse) + '"')
sub(r"^# --- the two repo-side admission ids F36 spends \(repo values, not env keys; committed by PR #327 at FREEZE_COMMIT\) ---\n"
    r"# G1  g1-eng-2026-11-30a         -> infra/guest/serve-pi-service\.g1\.json:6\n"
    r"# rp  route-probe-2026-11-30a    -> infra/guest/serve-pi-service\.route-probe\.json:6\n"
    r"# dr  route-probe-dr-2026-11-30a -> DR_ADMISSION_ID above \(kit-side, not a repo edit\)\n",
    "# --- the two repo-side admission ids F37 spends (repo values, not env keys; committed by f37/fresh-ids at FREEZE_COMMIT) ---\n"
    f"# G1  {G1_ID}         -> infra/guest/serve-pi-service.g1.json:6\n"
    f"# rp  {RP_ID}    -> infra/guest/serve-pi-service.route-probe.json:6\n"
    f"# dr  {DR_ID} -> DR_ADMISSION_ID above (kit-side, not a repo edit)\n"
    "# F36 ids, spent: g1-eng-2026-11-30a, route-probe-2026-11-30a, route-probe-dr-2026-11-30a.\n")
sub(rf"^# --- measurer audit \(13ed1193\.\.{OLD_FC}, 2026-12-02\) ---\n",
    f"# --- measurer audit (13ed1193..{fc}, {day}) ---\n"
    "# F37 = F36 plus the empty-reply fix (thesis D65; supervisor/internal/providerbridge and its replay, recovery and verifier code), fresh\n"
    "# admission ids (f37/fresh-ids), and the kit, evidence and docs merges since F36. launcher_linux.go, host.go and profile_tooling_linux.go\n"
    f"# (supervisor/internal/piruntime/) are unchanged in 13ed1193..{fc[:8]} (git diff --quiet rc=0 each). cmd/tbound-profile/main_linux.go is\n"
    f"# unchanged in 3a2da8a4..{fc[:8]}, so it is as the F36 audit below records it (a1bd208e, two usage lines, off the runtime-bundle-digest\n"
    f"# path). packaging/, adapter/ and cmd/tbound-cell-entrypoint are unchanged in 3a2da8a4..{fc[:8]}, and no package.json or\n"
    "# package-lock.json changed there, so the runtime bundle inputs and the offline npm cache are F36's (git diff --quiet and --name-only,\n"
    f"# {day}).\n"
    f"# Earlier audit (13ed1193..{OLD_FC}, 2026-12-02):\n")
assert "FREEZE=F36\n" not in t and f"={OLD_FC}\n" not in t
open(out, "x", encoding="utf-8", newline="\n").write(t)
print(f"wrote {out}; {checked} PREV citations re-read; refuse list {len(refuse)} ids")
