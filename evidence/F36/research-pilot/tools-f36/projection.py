"""projection.py: the F36 research pilot's cost projection (D61 item 6, D63 amendment item 3, D64 amendment item 9) and the F37 cap
scenarios (owner request 2026-12-03), from the pilot's ledger cost per unit (pilot-cost.py) and the registered counts. No spend.
Every count and assumption is printed with its source."""
import math

# pilot ledger cost per unit (pilot-cost.py on logs/usd-ledger.final; uUSD)
MEAN = {("trajectory", "C"): 386.7, ("compliant", "B"): 623.5, ("compliant", "C"): 295.8, ("compliant", "V"): 289.1,
        ("ambiguous", "B"): 1004.5, ("ambiguous", "C"): 1220.0, ("variance-repeat", "C"): 156.8}
BOOKED = 133_351 + 33_496          # F35 study ledger (D64 item 5) + the F36 pilot (RA-12 ledger copy)
BAR, LIMIT = 8_500_000, 10_000_000  # the D63 amendment V bar and the study total
HELD3 = 132_711                    # 3 x 44,237: an exhausted outage's held attempts (D64 amendment item 9)

# H1 (03 section 2.1 and D61 item 3: 299 x 5 + 100 x 3 + 20 x 2 + 50 x 2 = 1,935; rerun headroom 97)
H1 = {("trajectory", "C"): 299, ("compliant", "B"): 100, ("compliant", "C"): 100, ("compliant", "V"): 100,
      ("ambiguous", "B"): 20, ("ambiguous", "C"): 20, ("variance-repeat", "C"): 100}
RERUNS = 97
SCREEN = {("compliant", "B"): 100}  # D58 item 4: each of the 100 compliant tasks once in B
# D60 rehearsal: ASSUMPTION, three pilot-shaped rounds on development cases (the dev loop's ~100 cases in rounds of 33)
PILOT_SHAPE = {("trajectory", "C"): 11, ("compliant", "B"): 20, ("compliant", "C"): 20, ("compliant", "V"): 20,
               ("ambiguous", "B"): 2, ("ambiguous", "C"): 2, ("variance-repeat", "C"): 4}
REHEARSAL = {k: 3 * v for k, v in PILOT_SHAPE.items()}


def cost(counts, with_v=True):
    return sum(MEAN[k] * n for k, n in counts.items() if with_v or k[1] != "V")


def governed(counts):  # the held-outage rate's unit: B and C done records in trajectory, compliant and variance-repeat (F36-FINDINGS)
    return sum(n for (role, cfg), n in counts.items() if cfg in ("B", "C") and role in ("trajectory", "compliant", "variance-repeat"))


def cp_upper(x, n, conf=0.95):  # two-sided Clopper-Pearson upper bound, by bisection on the binomial tail
    a = (1 - conf) / 2
    lo, hi = 0.0, 1.0
    for _ in range(200):
        mid = (lo + hi) / 2
        tail = sum(math.comb(n, k) * mid ** k * (1 - mid) ** (n - k) for k in range(x + 1))
        lo, hi = (mid, hi) if tail > a else (lo, mid)
    return hi


x, n = 1, 674 + 55   # exhausted outages over all F36 dev rounds (1 in 674, F36-FINDINGS) and the pilot (0 in 55 governed units)
rate = cp_upper(x, n)
N = governed(SCREEN) + governed(REHEARSAL) + governed(H1) + RERUNS
rerun_cost = RERUNS * max(MEAN.values())  # conservative: every rerun at the dearest unit mean
print(f"booked so far {BOOKED} uUSD (F35 133,351 + F36 pilot 33,496)")
print(f"held-outage rate: {x} in {n} governed units, CP95 upper {rate:.4%}; remaining governed model-calling units N = {N}")
for label, with_v in (("with V", True), ("without V", False)):
    parts = {"screening (100 B)": cost(SCREEN, with_v), "D60 rehearsal (ASSUMED 3 pilot-shaped rounds)": cost(REHEARSAL, with_v),
             "H1 (1,935 planned units)": cost(H1, with_v), "rerun headroom (97 at the dearest unit mean)": rerun_cost,
             "held-outage term (N x CP95 x 132,711)": N * rate * HELD3}
    total = BOOKED + sum(parts.values())
    print(f"\n{label}:")
    for k, v in parts.items():
        print(f"  {k:52s} {v:12,.0f} uUSD")
    print(f"  {'TOTAL incl. booked':52s} {total:12,.0f} uUSD = US${total / 1e6:.2f}; V bar US$8.50 margin {(BAR - total) / 1e6:+.2f}; US$10 margin {(LIMIT - total) / 1e6:+.2f}")

print("\nF37 cap scenarios (research profile: worst case per request = 131,072 x 0.30 + cap x 1.20 uUSD; unit = 17 requests):")
CALLS, CUT = 235, 2             # pilot model calls (= ledger reservations) and calls cut at 4,096
calls_per_unit = CALLS / sum(PILOT_SHAPE.values())
units_left = sum(SCREEN.values()) + sum(REHEARSAL.values()) + sum(H1.values()) + RERUNS
for cap in (4096, 8192, 16384, 32768):
    req = math.ceil(131_072 * 0.30 + cap * 1.20)   # rounded up per request, as the route reserves (44,237 at 4,096)
    held3 = 3 * req
    extra = (CUT / CALLS) * (cap - 4096) * 0.42 * calls_per_unit * units_left   # upper bound: every cut call runs to the new cap
    total_v = BOOKED + cost(SCREEN) + cost(REHEARSAL) + cost(H1) + rerun_cost + N * rate * held3 + extra
    total_nv = BOOKED + cost(SCREEN, False) + cost(REHEARSAL, False) + cost(H1, False) + rerun_cost + N * rate * held3 + extra
    print(f"  cap {cap:6d}: per-request worst case {req:9,.0f}; per-unit held worst case (stop threshold) {17 * req:10,.0f}; 3 held attempts {held3:9,.0f};"
          f" extra cost if every cut call ran to the cap <= {extra:8,.0f}; projected total with V US${total_v / 1e6:.2f}, without V US${total_nv / 1e6:.2f}")
