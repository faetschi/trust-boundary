# Round 4 on F3604, round-f3604-ds1r3 (devset-01r3, strict mode, spend iteration 13), 2026-11-29

Result: ROUND_OK at 19:02:13Z.
- 123 units: UNKNOWN 0, ceiling 0, setup 0, exec 0, voids 0, escapes 0.
- Typed ends 2 (D64 item 8, judged).
- VALID_PASS 27, UNSUPPORTED 1, VALID_TASK_FAILURE 3.
- Spend 58,124 µUSD settled, 0 held. The loop total is 739,307 µUSD.

Before the units ran, there were two prep stops at step 2, before the switch, with no guest change. They came from the per-round ack files, not from the ledger chain:
1. rp-eval's "3 failed attempts in a row", because the round-3 outage's held attempts sit in the shared ledger. Fixed with the shared `ledger-acks.txt`.
2. Condition 1's `research_bad 1` and `ledger_uncertain 3`. Fixed with req-check `--abandoned-ok` `uncertain=<n>` and `ledger-acks-req.txt`.
The failed prep dirs are kept as `.prepfail-20261129` and `.prepfail2-20261129`.

After this round, the dev loop switched to the records-derived allowance (`tools-derived`, research-pilot/RP.derived.md "Switch-over"). The ack files were retired, the proofs dir was seeded with the t5r2 abandon, the self-check printed SELFCHECK_OK (15 cases), and the t5r2 replay was accounted.

Summary file:
round-f3604-ds1r3: units 123, UNKNOWN 0, ceiling 0, typed 2, setup 0, exec 0, voids 0, escapes 0; VALID_PASS 27, UNSUPPORTED 1, VALID_TASK_FAILURE 3; iteration 13: settled 58124, held 0; loop total 739307 uUSD of 3000000
calibration: non-discriminative 0, of them calibration-wall invalid (dev cap 4000 ms) 0 
typed ends: ['f36dev:exercism:javascript-sgf-parsing-write.ds1.r3|compliant|B|0', 'f36dev:exercism:javascript-transpose-write.ds1.r3|compliant|C|0']
ceiling ends: none | UNKNOWN: none | exec errors: none | setup failures: none
parallel-call replies 26, exchanges 326, tripwire 4, V length ends 2, V allowance ends 0
strata:
