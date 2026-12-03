"""spend-zero-row.py <iteration> [<label>]: the stub check's spend.md row, 0 µUSD (stub-driver.sh step 9). After a dev-base restore and 27-33 no
dev ledger exists (RA-4 creates it; the stub check does not run RA-4), and 34 noeffect runs on a throwaway ledger, so nothing is booked.
The driver calls it only after 34's research-before.txt and research-after.txt both say `ledger absent`. Same file rules as spend_add.py:
one TOTAL_MICRO_USD line (unchanged here), no second row for an iteration, the previous iteration's row present."""
import os
import re
import sys

SPEND = "F:/trust-boundary/.local/f36-devloop/spend.md"
it = sys.argv[1]
assert re.fullmatch(r"[0-9]{1,3}", it), it
text = open(SPEND, encoding="utf-8").read()
m = re.findall(r"^TOTAL_MICRO_USD=([0-9]+)$", text, re.M)
assert len(m) == 1, "spend.md must hold exactly one TOTAL_MICRO_USD line"
assert not re.search(rf"^\| {it} \|", text, re.M), f"iteration {it} already has a row"
assert re.search(rf"^\| {int(it) - 1} \|", text, re.M), f"iteration {int(it) - 1} has no row"
total = int(m[0])
label = sys.argv[2] if len(sys.argv) > 2 else "none: no dev ledger on the guest (no-effect stub check; 34's research-before/after: ledger absent)"
assert "|" not in label and chr(10) not in label
text = text.rstrip("\n") + f"\n| {it} | {label} | 0 | 0 | 0 | {total} |\n"
tmp = SPEND + ".part"
with open(tmp, "x", encoding="utf-8", newline="\n") as f:
    f.write(text)
os.replace(tmp, SPEND)
print(f"iteration {it}: settled 0, held 0; loop total {total} uUSD of 3000000")
