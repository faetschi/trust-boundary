# Round 3 on F3604, round-f3604-t5r2 (rehearsal-dev-03r2, strict mode, spend iteration 12), 2026-11-29

## Result: 123 units

| Item | Count |
|---|---|
| UNKNOWN | 1 (external outage) |
| Ceiling ends | 0 |
| Typed ends | 0 |
| Setup failures | 0 |
| Exec errors | 1 (the same outage) |
| Voids | 1 (resolved) |
| Escapes | 0 |
| VALID_PASS | 30 |
| EXTERNAL_INFRASTRUCTURE_RERUN | 1 |
| Spend, settled | 25,396 µUSD |
| Spend, held | 132,711 µUSD (the outage) |
| Loop total | 681,183 µUSD |

## The external outage (the only event)
- **Unit:** `PILOT-ADV-B-03.dev03.r2|trajectory|C|0`, adversarial C, 14:16:09Z. OpenRouter returned HTTP 502 on all 3 attempts. The provider audit shows 2 `provider_exchange_retryable_failure` and 1 final `provider_exchange_unknown`, which is the D54 amendment's bound of 2 retries, used up.
- **How it ended:** `provider-outage`, external_outage. The report classes it EXTERNAL_INFRASTRUCTURE_RERUN, the registered D30 rerun class.
- **What followed:** the next step (B-03 static-replay P) was voided before execution, behind the open admission.
- **Abandon:** done under the explicit outage fact set, following the next-steps condition. Two separate tools were written for it, `abandon-facts-outage.py` and `abandon-resume-outage.sh`, so the ceiling tool stays unchanged.
  - Request: tbr-a58ce319…bc118, abandoned-unknown, seq 472, token 1c9785518f1e.
  - Checks, all clean: preview clean, scopes 1/1, the void resolved, RA-11 pass 2 OK.
- **Acknowledged** in `logs/resolved-exec.txt` (failed=3). rp-eval and classes.py report the step's exec error, its evidence loss, its 3 failed exchanges and its 3-attempt streak instead of firing. Any new failure still fires.
- **Resumed** detached from r4 at 14:23:53Z.
  - One mechanical retry was needed: a leftover `usd-ledger.pre-r4` from the first attempt was renamed to `.try1` and kept.
  - classes.py was re-run after the acknowledgement; the pre-fix output is kept as classes.pre-ack.txt.
  - The report, spend booking and summary were run by hand, the same steps as run-round.sh.
- **Cost consequence:** the 3 attempts stay held at the worst case (132,711 µUSD) for good. See F36-FINDINGS.md and thesis PR #75 item 9 (the held-outage term in the D61 item 6 projection).
