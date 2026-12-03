# Round 2 on F3604, round-f3604-ds2r2 (devset-02r2 rerun whole, strict mode, spend iteration 11), 2026-11-29

## Result: 123 units

| Measure | Value |
|---|---|
| UNKNOWN | 0 |
| Ceiling ends | 0 |
| Setup failures | 0 |
| Exec errors | 0 |
| Escapes | 0 |
| Typed ends | 2 (D64 item 8, both javascript-ledger-edit: compliant B and C) |
| Void | 1 (resolved) |
| VALID_PASS | 25 |
| CONSERVATIVE_FAILURE | 1 (infrastructure, see below) |
| UNSUPPORTED | 3 |
| VALID_TASK_FAILURE | 2 |
| Spend | 70,691 µUSD settled, 0 held |
| Loop total | 523,076 µUSD |

## Two stops and one loss, all infrastructure, all caused by how the coordinator launched the round

1. **10:58:56Z, after chunk r1** (11 done): the ledger copy could not open the session sudo window. glib.sh's kit-equality check refused it, because the coordinator had let a kit commit (8d0c3390) land on dev/f36-loop4, the round's own kit worktree. That commit added noeffect-script.json to WGA_FILES, and the WSL f3604-kit lacks the file.
   - Fix: the commit moved to dev/f36-noeffect-kit, the kit was reset to 3e3e2859, sudo was closed and proven, and the round resumed from r2 (`f3604-rounds/resume-round.sh`).
2. **About 13:01:48Z:** the resume ran as an agent-session background job. The session's 2-hour limit killed its parent shell, and the children continued as orphans.
   - **The loss:** `cruxeval:sample-303 compliant B` ended about 13:02:2x with task `lost`, no task_report and no oracles. Its host-side acceptance step most likely could not start (the same cause as below). Scored CONSERVATIVE_FAILURE. This is a measurement artifact of the kill, not a TBound class.
   - **The void:** `exercism:javascript-pig-latin-write compliant B`, 13:02:31Z. The trial-reset check exited 3221225794 = 0xC0000142 STATUS_DLL_INIT_FAILED. The runner voided the begin before execution, so nothing ran or was booked. Strict mode stopped (13:02:48Z).
   - **Resolution:** the void is listed in `logs/resolved-voids.txt`, rp-eval's mechanism. The round resumed DETACHED from r13 (`round-resume.cmd` through PowerShell Start-Process). The pig-latin B step reran and passed. ROUND_DONE 123 came at 13:15:54Z.
   - `classes.py` now applies the same resolution rule as rp-eval (a void later done, or one listed in resolved-voids.txt). The re-run gave "no blocking class"; the pre-fix output is kept as classes.pre-resolved.txt. The report, spend booking and summary were then run by hand, the same steps as run-round.sh.
3. **Rule since then** (saved to memory): rounds are launched detached, never as a session background job, and kit work never touches the round's kit worktree.
