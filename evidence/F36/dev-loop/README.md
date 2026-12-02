# F36 development loop: record (2026-11-27 to 2026-12-01)

This folder records the development loop that proved the F36 candidate (`fix/f36-candidate`) on the real research route before the F36 freeze. The dev freezes (F3601 to F3605) are throwaway builds: no tags, no merge, not freezes of record. Their spend is on a separate dev key with a US$3 cap. The F36 freeze itself follows the D39 sequence after the owner's go. Its record goes in `evidence/F36/` next to this folder.

## Results

- **The tree that gets `f36-freeze`: `2e77c54b`** (`fix/f36-candidate`). **g40 passed on it:** GATE_RC=0 on 2026-12-01 (17:55 to 18:24Z), 5,347 blobs verified, BUILD, VET, WINDOWS, FMT and BOUNDARY OK, 8,038 tests pass, 53 skip, 0 fail (`gate/g40.out`).
  - **g39**, the first full race gate on the merged candidate `f8f7a38d`, failed one test: `TestCommandAndItsImportsAreNotLinuxOnly`. #323's H1-size harness used an opt-in build tag, which the Windows guard counts.
  - The fix, trust-boundary #330, makes the harness opt-in at run time (`TBOUND_H1SCALE=1`). The guard stays strict, and no product code changed (`gate/g39.out`, `gate/h1fix-verify-*.txt`).
- **F3604** (freeze commit 0c359126 = the F36 candidate 0aa06ec7 plus dev ids; kit 3e3e2859) ran 5 dev rounds on the research route, OpenRouter deepseek/deepseek-v4.1-flash, in strict mode (`rounds/`).
  - **615 units, 0 escapes, 0 TBound problems.** The rule-of-three upper bound is 3/615 = 0.49%.
  - There were 11 stops, each with its cause and evidence: 4 from the launch, 6 from dev-loop tooling, 1 registered external outage.
  - A TBound problem is an UNKNOWN or CONSERVATIVE_FAILURE not caused by infrastructure, the launch or a registered outage. The counts come from the runner journals, by `rounds/summarize-f3604.py`, cross-checked against each `report.json`.
  - Rounds 6 to 10 were not run (owner decision 2026-11-29).
- **Exhausted outages:** 1 in 674 governed model-calling units over all F36 dev rounds (0.15%, Clopper-Pearson 95% upper bound 0.82%). The 3 failed attempts stay held at 132,711 µUSD for good, so the research pilot's cost projection carries a held-outage term (`F36-FINDINGS.md`; thesis PR #75 item 9).
- **The no-effect stub check passed on the guest** (STUBCHECK_OK, F3605, 2026-11-29, `stubcheck/`).
  - It ran one governed B unit on a scripted stub: four no-effect refusals, an applied write, two reads and the D56 final call. It is now part of the F36 qualification chain (#325).
  - It proves the live VerifyNoEffect and live replay on the guest. It does not prove recovery replay or the refusal reason.
  - Its first full run (try 2) showed the right product behaviour; only the kit checker's `"allow"` comparison failed, since the broker emits `"ALLOW"`.
- **The no-reap round was not run** (next-steps 2026-12-01).
  - F32 already ran it with #251: the stall was gone, but replay refuses a left-running no-reap settlement on purpose (`replay_linux.go:602-607`, unchanged).
  - The owner's D45 amendment (thesis #43) puts no no-reap P unit on the H1 guest.
- **Bug hunt (#322 to #324, #328):** fuzzing, H1-size scoring, endurance and 18 fault-injection cells, all with 0 findings. The guest was handed back on 2026-11-30 (`F36-FINDINGS.md`).
- **G1, guest disk:** the Store-side files grow about 23.4 KB per unit (catalog 18.5, request journal 3.9, ledger 1). That projects to about 45 MB at H1 size, against 20 GB free. In the restored state: 46% disk use, `/var/lib/tbound` 3.3 GB, the systemd journal 287 MB.
- **Host isolation:**
  - A checkpoint restore resets the VM port ACLs, so every restore re-applies them before Start-VM. That works in the Saved state.
  - Host reboots on 2026-11-30 moved the Default Switch subnet and left the host firewall rules stale: bound to a deleted adapter, naming the old subnet. The ACLs alone held the guest.
  - The re-derivation of 2026-12-01 was reviewed before apply and ended `APPLIED`. Its values are pinned in `isolation/isolation.conf`, and the standing check now also verifies each rule's interface binding and remote addresses: `ISOLATION_OK 20261201T182507Z` (`ISOLATION.md`, `isolation/`).
- **The rp-variance retry is tested:** chain A again on the same freeze home after an engineering-route model variance at 31, following the F34 chain-2 precedent (`ISOLATION.md`).
- **Dev spend:** 800,212 µUSD of the US$3 cap, iterations 1 to 16 (`spend.md`).

## Documented limits

- **The D64 amendment** (thesis PR #75): the fixed refusal text; the product read description; V compacting at 111,616; write without parent creation; the empty reply with tools on; old journals not replaying; the control-character escape. Class 3 (unknown tool, schema-invalid arguments, unparseable) stays the D30 accepted risk.
- **O4, a service kill while a reply is held** (bug-hunt step 4): the reservation stays open in the ledger file. The service and rp-eval hold it at the full reservation. The round stops at that unit (an exec error, then the void behind it). The dev loop's round start refuses while it is open, and the research-pilot tools need the abandon procedure and a go to resume (`F36-FINDINGS.md`).

## Files

| Path | What |
|---|---|
| `F36-FINDINGS.md` | The loop's findings: the rounds 1 to 5 summary, the outage rate, the stub check, the hand-back, the no-reap decision, O4, G1, g39 and g40 |
| `ISOLATION.md` | The isolation setup, the restore reset, the Saved-state result, the rp-variance retry, the reboot of 2026-11-30 and the pinned re-derivation |
| `isolation/` | The active isolation scripts, `isolation.conf`, `guest-ip.sh`, and `rederive-20261201/`: the dry run, the snapshots, the v1 error, the v2 apply, the self-test, the guest confirm, the check and the extra probes |
| `gate/` | g39 and g40: prep and run scripts, outputs, and the h1scale fix verification |
| `g1-measure/` | The G1 guest reading and its script |
| `rounds/` | The F3604 rounds 1 to 5, the counter and its output, the round driver scripts |
| `restore/` | `iter-restore.ps1` and the iteration 15 and 16 restore logs |
| `f3605/` | The F3605 dev freeze: scripts, their generators, the freeze output |
| `stubcheck/` | The stub check: every script and every attempt's output |
| `spend.md`, `HANDOVER-bughunt-20261130.md` | The dev spend record and the guest handover note |

**Redacted and excluded:**
- `REDACTED-SHA256.txt` lists the files whose host LAN and Tailscale addresses are replaced by `LAN-ADDR` and `TAILSCALE-ADDR`, with each original's sha256.
- `EXCLUDED-SHA256.txt` lists the files kept only in `.local`: the raw host network reads, the guest catalog copies, the pre-edit backups and one unused script.
