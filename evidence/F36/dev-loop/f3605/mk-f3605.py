"""mk-f3605.py: f36-devloop/f3605/ from f3604/ (next-steps 2026-11-29, option B: dev freeze F3605 at the F3604 freeze commit 0c359126,
kit 86d06fea = 3e3e2859 + freezes/F3605.env). Only the scripts the stub check needs: setup, freeze run, chain A and the 33 confirm pass.
Substitutions in order (F3604 -> F3605 before F3603 -> F3604, so no new text is changed twice); per-file counts are printed and the
outputs are checked for leftovers. Refuses existing output files."""
import os
import re

SRC = "F:/trust-boundary/.local/f36-devloop/f3604"
DST = "F:/trust-boundary/.local/f36-devloop/f3605"
FILES = [("f3604-setup.sh", "f3605-setup.sh"), ("run-f3604-freeze.sh", "run-f3605-freeze.sh"), ("run-f3604-freeze.cmd", "run-f3605-freeze.cmd"),
         ("guest-chain-f3604.sh", "guest-chain-f3605.sh"), ("run33-f3604.sh", "run33-f3605.sh")]
SUBS = [
    ("3e3e2859466676f6e1455213ee9ac6e1e7f926b5", "86d06fea932b01ee973c97fe091cb6937ae71713"),
    ("f36-loop4", "f36-loop5"),
    ("F3604", "F3605"),
    ("f3604", "f3605"),
    ("iteration 6", "iteration 7"),
    # the setup's previous-freeze check: env.sh is now the F3604 env (F=0c359126), backed up as env.f3604.sh
    ("0d30e1862428f7db4ac3110d8e5592111c1d320d", "0c359126c37d7e9f539c9cd1b9a36532e49ac9d9"),
    ("F3603", "F3604"),
    ("f3603", "f3604"),
]
os.makedirs(DST, exist_ok=True)
for a, b in FILES:
    raw = open(os.path.join(SRC, a), "rb").read()
    s = raw.decode("utf-8")
    counts = []
    for old, new in SUBS:
        counts.append(s.count(old))
        s = s.replace(old, new)
    left = re.findall(r"3e3e2859|0d30e186|f36-loop4|F3603|f3603|iteration 6", s)
    assert not left, (b, left)
    if b == "f3605-setup.sh":
        # the only F3604 text left in the setup is the previous-freeze check and its backup
        f3604 = re.findall(r"[^\n]*[Ff]3604[^\n]*", s)
        assert f3604 and all(("env.f3604.sh" in l or "F3604 env" in l or "F3604 (dev" in l) for l in f3604), f3604
    else:
        assert not re.search(r"[Ff]3604", s), (b, re.findall(r"[^\n]*[Ff]3604[^\n]*", s))
    out = os.path.join(DST, b)
    with open(out, "xb") as f:
        f.write(s.encode("utf-8"))
    print(b, dict(zip([o[:12] for o, _ in SUBS], counts)))
