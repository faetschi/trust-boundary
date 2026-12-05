# Audit 2026-12-03: product backlog

This is the product backlog from a read-only audit of the F36 tree. Act on it only after the thesis, in the product repo (`faetschi/tbound`), toward or after release v1. Nothing here changes an H1 verdict, so none of it belongs in a thesis freeze.

- **Scope:** a read-only audit in 7 slices of the F36 tree at `fc68e511` on `main`:
  - verdict and evidence integrity;
  - recovery and persistence;
  - runtime and publication;
  - enforcement and sandbox;
  - cmd orchestration;
  - gates and proof tooling;
  - extensions and adapter.
- **Evidence level:** nothing was run. Every item comes from reading the code. The thesis threats (T1–T3) were checked at their key lines. The backlog items (B1–B22) were not checked again one by one.
- **Line numbers are `fc68e511`'s.** Find each item again on the product tree before you act on it.
- **Earlier audit:** P6–P16 refer to [the product audit of 2026-10-29](product-audit-2026-10-29.md).

## Availability dead ends (fail closed, but no operator path out)

- [ ] **B1. A crash window bricks a fresh workflow ID.**
  - Where: `workflowrecovery/sqlite_linux.go:928-946`. The local checkpoint commits at `:928`. The protected-root CAS runs at `:937`. The single-use fresh authorization was already consumed at `:921`.
  - Effect: after a crash between `:928` and `:937`, both recovery paths refuse forever: `AcquireOwnerEpoch` at `protected_root_linux.go:614` ("fresh authorization was already consumed"), and a retried init with `ErrCAS` at `:911`. The workflow ID can never be used again.
  - Fix direction: add an operator path or a reconcile step.
- [ ] **B2. A root-CAS failure mid-workflow poisons the owner with no trim.**
  - Where: `sqlite_linux.go:1081-1107`, the same shape as B1: a local commit, then the root CAS.
  - Effect: a crash, a transient I/O error, or the 5-second clock-persist timeout sets `o.poisoned = true` (`:1100-1105`). Nothing trims the local head back to the root head, so the workflow and its remaining budget are lost.
  - Mitigation in place: the in-flight step was only a reservation, so no recorded outcome is lost.
- [ ] **B3. A binder-failed workflow can never be abandoned.**
  - Where: `production_workflow_catalog_linux.go:717` refuses to close a workflow that has a bound owner scope (`production_binder_linux.go:272-278`) but no bound checkpoint.
  - Effect: after an abandon, the request journal is settled but the catalog workflow stays open. `closeAbandonedWorkflow` failures are only logged on each begin (`pi_service_handoff_linux.go:1355-1357`), so nothing reconciles the two.
- [ ] **B4. A role-V admission marker can be consumed with no record.**
  - Where: `pi_service_v_linux.go:130` bypasses the request journal. The one-use marker is fsynced at claim time (`:156`), before any outcome exists.
  - Effect: if the ready-frame write fails or the service crashes, the totals from `unit.close()` are lost, and a retry is refused with `admission-already-used`. The client sees the failure, but the service holds no record of what happened.
- [ ] **B5. The duplicate-decision guard is workflow-scoped and quarantines the whole journal.**
  - Where: `publication_linux.go:495-509` tracks consumed decisions only within this workflow. The global duplicate check runs only at read time, in `readTransactions` (`:2430-2433`).
  - Effect: a duplicate `DecisionID` appended by a second workflow on the same journal makes every later `readTransactions` fail. That quarantines every publication instead of refusing the one bad publication.
  - Partial guard today: the binding-digest equality check at `:692`.
- [ ] **B6. The session IPC listener is one-shot and drops a second dial silently.**
  - Where: `ipc/unix_linux.go:90-95` sets `l.accepted` and closes the fd after the first connection.
  - Effect: a second dial already in the backlog is never accepted, refused or drained, so the peer gets ECONNRESET instead of an explicit refusal. P10 class.
- [ ] **B7. A dead `Serve` ends netoracle silently.**
  - Where: `netoracle/sink.go:266` discards the error with `_ = s.srv.Serve(s.ln)`.
  - Effect: one Accept failure (for example fd exhaustion) ends serving while the listener stays open. Verdicts stay fail-closed (`evidence_lost`), but the operator sees only `GapEndCanaryMissing`, which looks like a guest outage, not a host fd leak.
  - Fix direction: at least log the error.
- [ ] **B8. The wall-clock step-back tolerance is a tuning constant, not a proven bound.**
  - Where: `protected_root_linux.go:35`, `maxWallClockStepBack = 2 * time.Second`.
  - Effect: an NTP step can move a deadline earlier and pause a legitimate workflow (sticky pause). This is availability only.

## Outputs that under-claim or disagree

- [ ] **B9. Unregistered ceiling rows vanish from the report body.**
  - Where: `evalreport/build.go:807` drops `ceiling_typed_ends` and `input_bound_ends` rows with an unregistered `case_id` (`if stratum == "" { continue }`).
  - Inconsistency: `post_denial.go:31` and `build.go:252` refuse the same case with an error.
  - Effect: the trials digest still binds the dropped row, so the report can omit an input it claims to digest, with no flag.
- [ ] **B10. A turn can return both a valid receipt and an error.**
  - Where: `productdriver/turn.go:92-96` joins the error from `CloseUnlessRetained()` after `CompleteTurn` has already recorded the receipt durably.
  - Effect: the RPC response and the settled catalog disagree until the client replays by request key.
- [ ] **B11. No-reap cleanup splits ownership of a running container.**
  - Where: `piruntime/d09_command_runner_linux.go:729-733`. After `scope.abandon()`, an `issueReceipt` failure runs `podman rm -f` on the still-running container but leaves the cgroup to the operator reset.
  - Effect: the host and the reset both believe they own the cgroup and container pair, and the observed command result is dropped.
- [ ] **B12. The settlement receipt's two writer fields come from one measurement.**
  - Where: `sandbox/child_linux.go:418,434` derives `WritersStopped` and `ProcessScopeEmpty` from the same boolean. The parent checks them separately (`sandbox_linux.go:389-394`), but they can never disagree.
  - Effect: the receipt promises more evidence than it carries. A survivor that holds a fd (see T3 below) is exactly a writer this check cannot see.
- [ ] **B13. A journal reader adopts the header's run binding without checking it.**
  - Where: `runner/journal.go:204-208` adopts the header's `RunBinding`. The writer path checks it (`:374`).
  - Effect: the journal is an unkeyed local JSONL file, so a reader binds outcomes to whatever the header claims. The code documents this as deliberate, for readers without host inputs.
- [ ] **B14. Guest-evidence skips surface only in the EVQ count.**
  - Where: `infra/freeze/guest/40-guest-evidence.sh:143` turns a service that dies mid-chain into SKIPPED, which "does not fail the script" (`:29`). `guest-chain.sh:32` then continues green.
  - Effect: capability, procoracle and landlock-connect evidence go missing, and the gap shows up only later in the EVQ count.
  - Fix direction: fail or flag at the step that skipped.

- [ ] **B23. `report --certification ""` silently means "not supplied".** (Added 2026-12-04 from the F37 synthetic report run; line numbers are `59511514`'s.)
  - Where: `cmd/tbound-run/claim.go:189` tests `certificationPath != ""`, while `claim.go:171-173` makes `--ledger-v3 ""` a usage error.
  - Effect: an empty shell variable gives an uncertified report with exit 0. The report says `bound_not_certified`, so nothing over-claims, but the operator gets no error.
  - Fix direction: treat an explicitly empty path as a usage error, as for `--ledger-v3`.
- [ ] **B24. The rehearsal refusal names a random flag.** (Same source; by reading only.)
  - Where: `cmd/tbound-run/commands.go:295` ranges over a Go map, so with two of `--registration`, `--ledger-v3`, `--certification` set the error names whichever comes first.
  - Fix direction: check the flags in a fixed order.
- [ ] **B25. Two different "flags" in one `report.md`.** (Same source.)
  - Where: `evalreport/markdown.go:108` prints the result flags in the Acceptance section; `markdown.go:216` ends the file with `Flags: none` for the report-level list.
  - Effect: a reader of the last line sees "none" next to a result flag above.
  - Fix direction: name the two lists differently.

## Release and supply-chain hygiene

- [ ] **B15. The standalone clean-room gate never verifies the tree it extracts.**
  - Where: `infra/freeze/tools/gate.sh:12` runs `tar -xf` with no digest check and no `set -e`. `infra/freeze/README.md:103-104` lists no gate step.
  - Effect: a truncated tar extracts partially and the gate prints build and test marks for a partial tree.
  - Scope: the owner chain (`all.sh:14`) is sound. Only the standalone path is affected.
- [ ] **B16. The installer takes a signature verifier from PATH.**
  - Where: `install/install.sh:71` takes the verifier from `command -v tbound` or `$TBOUND_VERIFIER`, with no ownership or trusted-path check.
  - Effect: a user-writable PATH entry can supply a fake verifier. sudo's `secure_path` blocks this by default. P8 recurrence (deferred to P11 in the product audit).
- [ ] **B17. npm packaging regressions run only at tag time.**
  - Where: `.github/workflows/release.yml:119` runs `verify-npm-packages.sh` and `verify-release-layout.sh` only at tag time. The quick-checks step at `ci.yml:114-118` omits them.
  - Effect: a PR that breaks `make-npm-packages.sh` or `pack-npm-packages.sh` merges green, and the break shows up only at release.
  - Fix direction: add both scripts to PR CI.
- [ ] **B18. A bare `panic(err)` in operator qualification.**
  - Where: `product_command_qualification_linux.go:353`, on a `json.Marshal` of a string.
  - Effect: it can't fail today, but it would kill the process if the invariant changed. Return the error instead.

## Webchat extension

- [ ] **B19. A duplicate `tool_call_id` mutes an earlier verdict in the chat UI.**
  - Where: `extensions/webchat/frontend/src/core/store.ts:337-346` matches tool cards by ID, and the last write wins. Neither `validate.go` nor `validate.ts` refuses duplicate IDs per turn, and a replay document can carry them.
  - Effect: the card shows only the later verdict, while the ledger, the inspector and the posture counts keep both, so the card and the counts can disagree.
- [ ] **B20. The pairing token still prints to stdout.**
  - Where: `extensions/webchat/cmd/tbound-webchat/main.go:197`.
  - Effect: redirected output, a service manager, a CI log or `tee` captures the token for its 10-minute lifetime. P13 recurrence.
  - Fix direction: refuse a stdout that is not a TTY.
- [ ] **B21. The gateway accepts case-folded JSON keys.**
  - Where: `extensions/webchat/internal/webchat/wire.go:238` uses Go's case-insensitive `encoding/json`. `scanStrict` (`:242-280`) rejects only byte-identical duplicates.
  - Effect: `{"Prompt":"x"}` and `{"prompt":"a","Prompt":"b"}` both pass. The TS validator blocks this for browsers, so only a hand-written client can hit it. P16 class.
- [ ] **B22. The missed-events notice is capped by the snapshot window.**
  - Where: `extensions/webchat/frontend/src/live/controller.ts:272` counts from stored cursors, and the snapshot is capped at `MaxItems 2048`.
  - Effect: a long session under-reports the count. Cosmetic: the truncation is disclosed through the stream-gap state.

## Thesis threats, also for the product

The owner decided these for the thesis on 2026-12-03. The product still needs real fixes.

- [ ] **T2. The pi service can wedge at accepted-without-terminal.**
  - Thesis decision: a known limit in D65 plus a recovery step in the rehearsal runbook. No code change.
  - Where: `pi_service_handoff_linux.go`. `journal.begin` (`:1750`) records the request. A failure before `journal.complete` (`:1811`) answers "unknown" with no terminal: the lookup failure at `:1764-1772`, or the listener validation at `:1775-1781` (`socket-authority-changed`).
  - Why nothing recovers it:
    - abandon needs an existing unknown terminal (`pi_service_abandon_linux.go:111-113`);
    - replay of a never-bound admission is refused (`production_workflow_catalog_linux.go:415`);
    - every later begin is refused with `prior-workflow-unsettled` (`:1360-1361`).
  - Product fix: an operator verb that settles the state, or journal the terminal before answering. P6 class.
- [ ] **T3. A setsid descendant can wedge sandbox Launch.**
  - Thesis decision: product backlog. Only the dev fixture reaches it (`DevelopmentCommandRunner`). H1 uses the podman/crun D09 runner.
  - Where: `sandbox_linux.go:360-366`. Launch reaps init, then blocks in `wg.Wait()` for pipe EOF before it reads the settlement, and context cancel cannot unblock that wait.
  - Why the escape works: setsid (syscall 112) is allowlisted (`seccomp_allowlist_linux_amd64.go:22`). The pgid kill (`child_linux.go:579`) misses a new session. The cgroup scope is best-effort, and `MissingMechanisms` (`:158-188`) never requires it.
  - Test gap: `sandbox_linux_test.go:332` closes fds with `>/dev/null`, so the wedge is never tested.
  - Product fix: bound the pipe wait, or require the cgroup scope.
- [ ] **T1. A publication abort settles UNKNOWN.** Check the F37 outcome before acting here.
  - Status on 2026-12-03: the F37 freeze work was asked to check which triggers H1 can reach. If any can, the fix goes into F37 and this item closes. If none can, it becomes a D65 known limit and stays a product item.
  - Where: `publication_linux.go:624` returns `StatusUnknown`, while `:1279-1292` journals `publication_aborted` as `StatusFailed`.
  - Effect: `productdriver/turn.go:162-165` and `review.go:110-115` map the result to UNKNOWN.

## Coverage gaps the audit left open

- The committed webchat `dist/` bundle was never diffed against the frontend source (building was out of bounds).
- These were only grep-screened, not read in full:
  - providerbridge, runner and sessionrepo internals;
  - several oracle test bodies;
  - the product serve and chat files;
  - the container, rpm, homebrew and hyperv scripts.
- Refactor candidates from the LoC check:
  - about 15 Go files over 1.4k lines; the largest is `publication_linux.go` at 2,556;
  - the `_linux.go` file sprawl;
  - Go test code (about 195k lines) larger than Go product code (about 164k lines).
