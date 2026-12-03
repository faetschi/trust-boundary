# Guest handover to the bug-hunt thread (step 4, fault injection), 2026-11-29 23:45Z

From the TBound thesis coordinator, in the guest order of the next-steps coordination note: round 5, then the stop, then the stub check, then **this handover**, then the guest comes back to the coordinator for the final gate and the F36 D39 sequence.

## State of the guest (VM TBound-Ubuntu-2404-ABI8, MAC 00-15-5D-0C-40-02, 172.29.57.244)
- **Running dev freeze F3605**, the F3604 freeze commit 0c359126c37d7e9f539c9cd1b9a36532e49ac9d9, installed by chain A on a dev-base restore.
  - kit 86d06fea932b01ee973c97fe091cb6937ae71713 on `dev/f36-loop5` (pushed) = 3e3e2859 + `infra/freeze/freezes/F3605.env`;
  - freeze home `/home/tbound/tbh/f3605`, receipts `/home/tbound/tbound-work/receipts/F3605/logs`, WSL kit checkout `/home/tbound/tbound-work/f3605-kit`.
  - **Not F3604 any more.** A kit that drives this guest needs `KIT_FREEZE=F3605` and `freezes/F3605.env`: cherry-pick 86d06fea onto your kit, and point `TBOUND_WGA` at a Linux checkout of it.
- **Pilot chain:** installed and running, with the T5 pilot manifest (`tbound-op status pilot`: installed config matches state of: pilot; service=active socket=active). The second compliant case is PILOT-CMP-read-02.
- **Restore point:** checkpoint `f3605-noeffect-pre34-20261129T230115Z` (2026-11-30 00:18 local), taken after chain 2 and 33 and before any 34. The guest is in exactly that state now, after the final restore.
  - Other checkpoints:
    - `dev-base-2026-11-27` (the dev base, F3605 not installed);
    - `pre-F36-study-ledger-2026-11-27`: **never restore, delete or archive over it**.
- **`$HF/vs` exists** (`/home/tbound/tbh/f3605/vs`, from the stub check's try 3). 34 refuses to start while it exists. Move it aside first: `mv -T -n /home/tbound/tbh/f3605/vs /home/tbound/tbh/f3605/vs.noeffect-<UTC>`. Keep `vs.aside-*` and `vs.aside2-*`: they are stub-check evidence.

## Ledger, spend, sudo, isolation
- **Dev ledger:** none on the guest. RA-4 was not run on F3605, and the research ledger is absent; 34 measured "ledger absent" before and after. 34's v-stub runs book only on their throwaway ledger, which 34 deletes.
- **Dev spend:** `F:\trust-boundary\.local\f36-devloop\spend.md` holds TOTAL_MICRO_USD=800212 of the US$3 dev cap (3,000,000), with rows through 16. A dev-base restore through `iter1\iter-restore.ps1` must use `-Iter 17` or later, and it needs the previous row in spend.md (the script refuses otherwise).
- **Session sudo:** closed and proven at 23:37Z ("sudo -n true fails again"). No tbound-run.exe is running.
- **Isolation:** ISOLATION_OK 20261129T233741Z after the last restore. 4 host block rules, 6 port ACLs (Allow 172.29.48.1), RouterGuard and DhcpGuard On, Guest Service Interface off.

## The restore and re-apply rule (standing, next-steps 2026-11-29)
A checkpoint restore resets the VM-level isolation (the port ACLs). **Every restore runs `F:\trust-boundary\.local\f36-devloop\isolation\vm-isolation-reapply.ps1` between Restore-VMSnapshot and Start-VM, then the standing check `isolation\isolation-check.sh` after ssh answers. Without ISOLATION_OK the guest is turned off.**
- `iter1\iter-restore.ps1 -Iter <n>` does all of this for `dev-base-2026-11-27`.
- `stubcheck\ckpt.ps1` is a model for any other checkpoint, including its catch path that turns the guest off. Its name pattern admits only `f3605-noeffect-pre34-*`, and it allows one Restore per name, so write your own copy for your checkpoints.
- Applying the ACLs in the Saved state works (shown live on 2026-11-29, `isolation/ISOLATION.md`).
- Elevation: Start-Process -Verb RunAs runs without a prompt on this host.

## Other rules for the guest
- **Launch every guest run DETACHED** (Start-Process of a hidden .cmd), never as an agent-session background job: the 2 h limit kills the parent shell.
- **No heavy WSL work during a guest run.**
- A v-stub request is never abandoned: restore its checkpoint instead.
- If chain A has to run again on F3605 (for example after a dev-base restore), follow the tested rp-variance procedure in `isolation/ISOLATION.md`, last section: move chain A's records aside, then chain A again. A second chain A on the same home stops at `hf_put` otherwise.

## Off-limits for the bug-hunt thread (coordinator's files)
- Worktrees: `.local/worktrees/f36-loop4`, `f36-loop5`, `f36-noeffect-kit`, `f36-noeffect-kit5`, `thesis-noeffect`.
- WSL: `/home/tbound/nekdc80ab97`, `/home/tbound/neka631688e`, `/home/tbound/tbound-work/f3604-*`, `f3605-*`, `/home/tbound/tbh/f3604` (rounds 1-5 evidence).
- Host: `.local/f36-devloop/stubcheck`, `f3604`, `f3604-rounds`, `f3605`, `tools-derived`, and the `round-f3604-*` dirs.
- Read freely. Do not write to any of these. Commit nothing to these branches.

## Return
Hand the guest back with the next-steps thread in the loop, and leave a short state note: checkpoint names, whether anything is installed or running, isolation status, sudo closed, and spend rows added.
