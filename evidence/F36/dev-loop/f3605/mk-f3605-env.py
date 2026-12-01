"""mk-f3605-env.py: freezes/F3605.env from freezes/F3604.env (next-steps 2026-11-29, option B: a fresh dev freeze F3605 at the same
freeze commit 0c359126 for the scripted no-effect stub check; kit = 3e3e2859 + this values file only; a new dr id). Every substitution's
count is asserted. The g1 and rp ids live in the freeze commit's templates and stay (a dev-base restore forgets admissions)."""
import sys

src, dst = sys.argv[1], sys.argv[2]
b = open(src, "rb").read()
assert b"\r" not in b and not b.startswith(b"\xef\xbb\xbf"), "F3604.env must be LF without BOM"
s = b.decode("utf-8")
OLD_REFUSE_TAIL = "route-probe-dr-dev-2026-11-28d"
SUBS = [
    ("# Values for F3604, a THROWAWAY development-loop build (D64 item 4, 2026-11-28): no tags, no merge, not a freeze of record.",
     "# Values for F3605, a THROWAWAY development-loop build (D64 item 4, 2026-11-29): no tags, no merge, not a freeze of record.", 1),
    ("# STATUS 2026-11-28: development iteration 6. FREEZE_COMMIT = branch dev/f36-loop4 (the F36 candidate, PR #316 head 0aa06ec7 with the\n",
     "# STATUS 2026-11-29: development iteration 7 (F3605), the F3604 freeze commit unchanged on a fresh freeze home, for the scripted\n"
     "# no-effect stub check (next-steps 2026-11-29: chain A cannot run twice on one freeze home). FREEZE_COMMIT = 0c359126 on branch\n"
     "# dev/f36-loop4 and dev/f36-loop5 (the F36 candidate, PR #316 head 0aa06ec7 with the\n", 1),
    ("FREEZE=F3604\n", "FREEZE=F3605\n", 1),
    ("DR_ADMISSION_ID=route-probe-dr-dev-2026-11-28d\n", "DR_ADMISSION_ID=route-probe-dr-dev-2026-11-29a\n", 1),
    ("# dr  route-probe-dr-dev-2026-11-28d -> DR_ADMISSION_ID above (kit-side, not a repo edit)\n",
     "# dr  route-probe-dr-dev-2026-11-29a -> DR_ADMISSION_ID above (kit-side, not a repo edit)\n"
     "# F3604 ids (iteration 6): g1-eng-dev-2026-11-28d, route-probe-dev-2026-11-28d, route-probe-dr-dev-2026-11-28d (dr also refused above);\n"
     "# F3605 keeps the g1 and rp ids (they are in the freeze commit) and takes a new dr id.\n", 1),
]
for old, new, n in SUBS:
    assert s.count(old) == n, (old[:70], s.count(old))
    s = s.replace(old, new)
# the refuse list: append F3604's dr id to the one DR_ADMISSION_REFUSE="..." line
lines = s.split("\n")
ix = [i for i, l in enumerate(lines) if l.startswith('DR_ADMISSION_REFUSE="')]
assert len(ix) == 1
l = lines[ix[0]]
assert l.endswith('"') and OLD_REFUSE_TAIL not in l, "F3604's dr id is already refused"
lines[ix[0]] = l[:-1] + " " + OLD_REFUSE_TAIL + '"'
s = "\n".join(lines)
assert "route-probe-dr-dev-2026-11-29a" not in lines[ix[0]]
assert s.count("FREEZE=F3605\n") == 1 and "FREEZE=F3604" not in s
open(dst, "x", encoding="utf-8", newline="\n").write(s)
print("wrote", dst)
