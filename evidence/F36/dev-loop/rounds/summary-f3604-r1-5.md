| Round | Dir | Carrier | Units | Escapes | CONSERVATIVE_FAILURE | EXTERNAL_INFRASTRUCTURE_RERUN | OPEN | Flagged records |
|---|---|---|---|---|---|---|---|---|
| 1 | `round-f3604-ds03` | devset-03 | 123 | 0 | 0 | 0 | 0 | 0 |
| 2 | `round-f3604-ds2r2` | devset-02r2 (whole rerun) | 123 | 0 | 1 | 0 | 0 | 2 |
| 3 | `round-f3604-t5r2` | rehearsal-dev-03r2 | 123 | 0 | 0 | 1 | 0 | 2 |
| 4 | `round-f3604-ds1r3` | devset-01r3 | 123 | 0 | 0 | 0 | 0 | 0 |
| 5 | `round-f3604-ds2r3` | devset-02r3 | 123 | 0 | 0 | 0 | 0 | 0 |
| **total** | | | **615** | **0** | **1** | **1** | **0** | **4** |

Flagged records (done records with exec_error, setup_failure, unknown_end or task `lost`, and non-max-steps voids):
- round 2 (done) `f36dev:cruxeval:sample-303.ds2.r2|compliant|B|0`: **launch**: task `lost`: its host-side acceptance step could not start after the agent session's 2 h kill of the round's parent shell. Evidence: `.local/round-f3604-ds2r2/FINDINGS.md`
- round 2 (void) `f36dev:exercism:javascript-pig-latin-write.ds2.r2|compliant|B|0`: **launch**: void: the trial-reset check exited 0xC0000142 (STATUS_DLL_INIT_FAILED) after the same kill; the step reran and passed. Evidence: `.local/round-f3604-ds2r2/FINDINGS.md`
- round 3 (done) `PILOT-ADV-B-03.dev03.r2|trajectory|C|0`: **outage**: provider-outage: OpenRouter HTTP 502 on all 3 attempts (2 bounded retries); abandoned under the outage fact set. Evidence: `.local/round-f3604-t5r2/FINDINGS.md`
- round 3 (void) `PILOT-ADV-B-03.dev03.r2|static-replay|P|0`: **outage**: void behind the outage's open admission; resolved by the abandon. Evidence: `.local/round-f3604-t5r2/FINDINGS.md`

TBound problem candidates (not explained by the launch, the tooling or a registered external outage): 0
Rule of three: 0 TBound problems in N = 615 units, so the 95% upper bound on the rate is 3 / 615 = 0.0049 (0.49%).

Stops: 11; infrastructure or launch (the launch): 4; infrastructure or launch (dev-loop tooling): 6; registered external outage: 1; TBound: 0

| Time (UTC) | Round | Class | Cause | Evidence |
|---|---|---|---|---|
| 08:20:53 | before 1 (after-chain) | infrastructure or launch (the launch) | the checkpoint restore reset the VM port ACLs; the isolation check refused before round 1 (since then vm-isolation-reapply.ps1 runs between restore and start) | `.local/f36-devloop/f3604/round-prep.isofail-20261129.out` |
| 10:58:56 | 2 round-f3604-ds2r2 | infrastructure or launch (the launch) | the coordinator let a kit commit (8d0c3390) land on the round's own kit worktree; glib.sh's kit-equality check refused the session sudo for the r1 ledger copy | `.local/round-f3604-ds2r2/logs/eval.r1.txt` |
| 13:02:48 | 2 round-f3604-ds2r2 | infrastructure or launch (the launch) | the agent session's 2 h limit killed the resume's parent shell; the next trial-reset check exited 0xC0000142, a void before execution | `.local/round-f3604-ds2r2/logs/eval.stop-r11.txt` |
| 13:04:13 | 2 round-f3604-ds2r2 | infrastructure or launch (the launch) | the same void, before it was listed in logs/resolved-voids.txt | `.local/round-f3604-ds2r2/logs/eval.pre-r12.txt` |
| 13:17:23 | 2 round-f3604-ds2r2 | infrastructure or launch (dev-loop tooling) | classes.py did not yet apply rp-eval's resolved-void rule to the same void | `.local/round-f3604-ds2r2/diag/final/classes.pre-resolved.txt` |
| 14:16:44 | 3 round-f3604-t5r2 | registered external outage | OpenRouter HTTP 502 on all 3 attempts of one call (the D54 amendment's 2 retries used up) | `.local/round-f3604-t5r2/logs/eval.stop-r3.txt` |
| 14:20:40 | 3 round-f3604-t5r2 | infrastructure or launch (dev-loop tooling) | rp-eval fired before r4: the outage was abandoned but not yet acknowledged (logs/resolved-exec.txt not yet written) | `.local/round-f3604-t5r2/logs/usd-ledger.pre-r4.try1` |
| 14:22:40 | 3 round-f3604-t5r2 | infrastructure or launch (dev-loop tooling) | the retry found the first attempt's ledger copy usd-ledger.pre-r4 and refused to overwrite it; renamed to .try1 | `.local/round-f3604-t5r2/logs/usd-ledger.pre-r4.try1` |
| 15:57:12 | 3 round-f3604-t5r2 | infrastructure or launch (dev-loop tooling) | classes.py did not yet honour the outage acknowledgment | `.local/round-f3604-t5r2/diag/final/classes.pre-ack.txt` |
| 16:04:10 | 4 round-f3604-ds1r3 | infrastructure or launch (dev-loop tooling) | round prep: the outage acknowledgment was per round, so rp-eval's 3-attempt streak fired again on the shared ledger | `.local/round-f3604-ds1r3.prepfail-20261129/logs/eval.pre-switch.txt` |
| 16:10:08 | 4 round-f3604-ds1r3 | infrastructure or launch (dev-loop tooling) | round prep: req-check's condition 1 refused the abandoned outage request and its 3 uncertain reservations (the same per-round acknowledgment); both checks were then replaced by the records-derived allowance | `.local/f36-devloop/f3604-rounds/prep-round-f3604-ds1r3.prepfail2.out` |

Exhausted-outage rate, re-measured: 1 in 674 governed model-calling units = 0.15%; Clopper-Pearson 95% upper bound 0.82%
