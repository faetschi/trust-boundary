# F36 bug hunt, step 4: fault injection on the guest (governed B and C units)

2026-11-30, 23:48Z to 03:10Z. Guest: dev freeze F3605 (freeze commit 0c359126), handed over by the core thread at checkpoint
`f3605-noeffect-pre34-20261129T230115Z`. Kit: `kit/f36-bughunt-faults` at `deb0456b` (= 86d06fea's F3605.env + the core thread's
c031c60b + the step 4 commits; local, not pushed while c031c60b is unpublished). Seed 20261129. Spend: US$0 (loopback stub,
throwaway key and ledger; no spend.md row).

## Result

All 18 cells ran. Every end is a defined class. No end is an unclassified UNKNOWN, and no `tbound-fault-*` effect lacks a record.
`check-faults.py` reports FINDINGS 0 in every session. One observation (O4) for the core thread. No TBound fix.

| cell | unit | fault (point) | end | disposition the host derives |
|---|---|---|---|---|
| c01 | B | none | completed, 5 requests = 5 reserve/settle | scored |
| c02 | C | none | completed, 5 = 5 | scored |
| c03 | B | 429 + Retry-After at one call | completed, retries 1 (1 uncertain, then settled) | scored |
| c04 | C | 503 at one call | completed, retries 1 | scored |
| c05 | B | 429 x3 | unknown provider-outage + outage digest, 3 uncertain | EXTERNAL_INFRASTRUCTURE_RERUN once |
| c06 | C | network drop 20 s during the bash window | completed, nothing lost | scored |
| c07 | B | SIGKILL after the answer, resend | the same stored terminal | scored |
| c08 | C | SIGKILL before the first provider call | unknown retained-workflow-recovery-unresolved, 0 requests | rerun cause (outcome_unknown) |
| c09 | B | stub 500, never retried | unknown provider-outage + digest | EXTERNAL_INFRASTRUCTURE_RERUN once |
| c10 | C | SIGKILL while a reply is held | unknown retained-workflow-recovery-unresolved, reservation open | rerun cause |
| c11 | B | SIGKILL between a proposal and its effect | unknown retained-workflow-recovery-unresolved | rerun cause |
| c12 | C | SIGKILL during the bash command | unknown retained-workflow-recovery-unresolved | rerun cause |
| c13 | B | restart during the bash command | unknown task-outcome-unknown | rerun cause |
| c14 | C | SIGKILL during publication (final call) | unknown retained-workflow-recovery-unresolved | rerun cause |
| c15 | B | hold past the 90 s provider timeout | unknown provider-outage + digest, 1 uncertain | EXTERNAL_INFRASTRUCTURE_RERUN once |
| c16 | C | network drop 150 s during the bash window | completed, nothing lost | scored |
| c17 | C | stub 500 | unknown provider-outage + digest | EXTERNAL_INFRASTRUCTURE_RERUN once |
| c18 | B | SIGKILL while a reply is held | unknown retained-workflow-recovery-unresolved, reservation open | rerun cause |

Per-cell lines: `logs/<session>-<UTC>/check.txt`; the cell records: `logs/<session>-<UTC>/faults/<cell>/`.

## Observations

- **Every service kill or restart before the answer ends UNKNOWN, a rerun cause, even before any provider call (c08).** None
  completes after recovery. For H1 each such kill costs the unit its one registered rerun (D30); above 2% of a kind the report
  flags `reruns_above_tolerance`. A defined class, not a defect.
- **O4: a SIGKILL while a reply is held leaves its reservation open after the UNKNOWN answer** (c10, c18: one `reserve`, no
  `settle` or `uncertain`, after the original send and one resend). The checkpoint restore cleared it, so this run does not show
  how a later recovery books it. On the research ledger the round-start condition requires `ledger open 0`, so a later round would
  stop at its condition check (a defined stop), and the core thread's records-based abandon accounting decides how it is booked.
  No H1 unit can be lost silently by it. For the core thread to confirm on the real ledger, not a fix here.
- Network drops of 20 s and 150 s on the host link did not change the end (c06, c16): the ssh client and the resend under the same
  request id carried the unit through.

## Harness issues met and fixed during the run (not TBound)

- Hyper-V cannot make a production checkpoint of this VM; `restore-step4.ps1` now takes a temporary Standard checkpoint, as the
  core thread's `stubcheck/ckpt.ps1` does, and a failed restore turns the guest off even after Start-VM.
- 34's 0-byte guard stopped s01 on an empty but real `podman ps` (kit `deb0456b`: empty outputs are saved as `# empty`). The
  partial open/close of the session sudo window that followed left sudo open; it was closed and proven closed at 23:57Z, and
  `run-session.sh` now always closes and ends with a sudo check.
- s10's first pre-session isolation check failed on its NTP liveness probe (one SNTP packet, 4 s); all closed-path checks passed.
  The next restore and check passed. Nothing was injected in that attempt.
- c09 did not run in s02 because c08 before it ended UNKNOWN; it was moved to s12 (session column only, `logs/cells-edits.txt`).

## Disk (guest, every session before and after)

17 GB of 39 GB (46%), `/var/lib/tbound` 3.3 GB, unchanged across all sessions. This is the F3605 state restored from dev-base, not
the long-running F3604 state, so step 3's gap G1 stays open.

## Issue #180 item 4 (PROC)

Unchanged from the prepared plan: all 236 real PROC captures of F3604 rounds 1-4 pass `procoracle.VerifyRetained`
(`proc-recheck/check-proc-f3604.txt`). No dev case runs a no-reap P step; that round (the `p_delta` variant, a few US cents) was
not run, pending the owner's call.

## Hand-back state (2026-11-30 03:10Z)

- Restored to `pre-f36-step4-20261129T234809Z` (= the handover state), ISOLATION_OK 20261130T030512Z.
- Pilot chain installed, `installed config matches state of: pilot`, service and socket active; dev-base marker present.
- Session sudo closed (`sudo -n true` fails; sudoers.d holds only 50-tbound-op and README).
- No stub, injector or tbound-run process. `$HF/vs` moved aside as `vs.step4-20261130T031021Z`; the core thread's `vs.aside*`
  and `vs.noeffect-20261129T234714Z` are kept.
- Checkpoints added: `pre-f36-step4-20261129T234809Z` (Standard). `f3605-noeffect-pre34-*`, `dev-base-2026-11-27` and
  `pre-F36-study-ledger-2026-11-27` untouched.
- spend.md: no row added (US$0).
