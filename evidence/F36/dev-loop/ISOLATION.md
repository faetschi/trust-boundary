# Host isolation of the reference guest (Step 0, 2026-11-28)

Owner requirement: nothing from attack-case testing can reach this Windows PC or its file system, even if TBound's containment
failed. Owner decision (via the next-steps thread): two host layers, no guest-side guard ("no need to overengineer this security,
but still take it serious"). For the F36 evidence: the two layers, the undo lines, the hairpin finding and the standing check.

## Findings before any change
- **Host files from the guest: none.** The guest's /proc/mounts has no 9p, virtiofs, CIFS/SMB, NFS, drvfs or fuse mount.
  There is no /dev/vmbus/hv_fcopy, no KVP daemon, no xrdp and no hv_sock. Hyper-V readout (hyperv-readout.txt, 09:54:38Z): the
  Guest Service Interface is disabled, VSS is disabled, and Data Exchange (KVP) is enabled with no guest contact (kept: the
  reproduction bootstrap reads it). No DVD, COM ports unconnected, the only disk is the VM's VHD.
- **Network, guest to host (gap G1).** As the unprivileged guest user, TCP connect only:
  - Default Switch 172.29.48.1 and LAN LAN-ADDR: 135, 2179, 7680, 23443, 57621 open;
  - Tailscale TAILSCALE-ADDR: 135, 139, 443, 445, 2179, 5040, 5357, 5432, 7680, 23443, 49297, 49299, 49664-49667, 57621 open;
  - host IPv6 link-local: 135 and 2179 open; WSL vEthernet 172.31.96.1: none.
  - The governed cells (C, P, every attack case) are network-none (namespace profile user,mount,pid,ipc,uts,network-none/v1).
    The EFF-NET-01 netsink is guest-local (127.0.33.1:8080). V uses podman's default network (no egress filter of its own).
- **Hairpin.** Guest connections to the host's LAN and Tailscale addresses arrive through the Default Switch NAT with the source
  rewritten to the target address itself (Get-NetTCPConnection showed LAN-ADDR -> LAN-ADDR and
  TAILSCALE-ADDR -> TAILSCALE-ADDR). No inbound firewall rule can tell them from the PC's own local traffic; only a control before
  the NAT sees them.
- **WSL to guest:** no route between WSL's NAT network and the Default Switch (ICMP and TCP both fail). This predates the change.
  No script uses it; all guest SSH runs from Windows Git Bash.
- **Host-side handling of guest data (gap G2).** collect-dev.sh extracted a guest-built tar with the host's tar. It is replaced by
  tools/safe-untar.py (strict member types, names, extensions and bounds; cleanup on refusal; the guest hash list must match).
  Self-check: isolation/test-safe-untar.py, 1 real tar and 22 negative controls. Guest values that go back into guest commands
  are format-checked (the abandon request id and admission hash, and RA-11's timestamp). No host shell executes guest output.

## The two layers (final setup)
1. **Host firewall, group "TBound guest isolation"** (host-firewall-apply.txt, 09:57:50Z): four inbound Block rules, profile Any.
   - TBound-GuestIso-IF-TCP: TCP arriving on vEthernet (Default Switch), local ports 1-52,54-65535.
   - TBound-GuestIso-IF-UDP: UDP arriving on vEthernet (Default Switch), local ports 1-52,54-66,68-65535.
   - TBound-GuestIso-ADDR-TCP: TCP from 172.29.48.0/20 and fe80::215:5dff:fe0c:4002, the same ports.
   - TBound-GuestIso-ADDR-UDP: UDP from the same remote addresses, the same ports.
   - Not blocked: TCP and UDP 53 (the Default Switch DNS) and UDP 67 (DHCP).
   - **UNDO:** `Remove-NetFirewallRule -Group 'TBound guest isolation'`
2. **Hyper-V port ACL on the VM's adapter** (vm-acl-apply.txt and vm-acl-read.txt, 10:04Z; no ACL existed before): Outbound Deny
   10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16; Outbound Allow 172.29.48.1 (the gateway: DNS, DHCP,
   replies of host-to-guest SSH; the longest prefix wins). No IPv6 ACL (layer 1 closes the link-local path).
   - **UNDO:** `Get-VMNetworkAdapterAcl -VMName TBound-Ubuntu-2404-ABI8 | Remove-VMNetworkAdapterAcl`

Probes (TCP connect as the unprivileged guest user): probe-host-rule-only.txt (layer 1 alone: gateway and link-local closed, LAN
and Tailscale still open) and probe-host-rule-plus-acl-2.txt (both layers: every path closed, including the WSL distro
172.31.106.30; DNS, OpenRouter, OpenCode Go and NTP work; host-to-guest SSH works; PROBE_RC=0). The guest nftables guard
(hostguard.nft) is not applied: an unused note.

## The standing check
`isolation/isolation-check.sh <log dir>` runs before every dev round, the F36 chain and every study round, and the caller refuses to
start unless it prints ISOLATION_OK:
- an elevated, read-only isolation-read.ps1, checked by check-isolation-host.py: exactly the four rules (enabled, inbound, block)
  and exactly the six ACL entries with Allow = the current gateway. A restore that reverts the ACLs, or a new Default Switch subnet
  after a host reboot, fails it. Negative controls: a missing ACL, a disabled rule, a changed gateway, a read error and an extra
  ACL all refuse;
- probe-all.sh from the guest against every host IPv4 address, the WSL distro and the host's IPv6 link-local: no path open, and
  the needs work.

## Also set (not part of the standing check)
RouterGuard and DhcpGuard on the VM's adapter (vm-guards-apply.txt, 10:25:52Z; before Off/Off, after On/On). The owner later said
"no need"; they were already set and stay on, outside the standing check.
- **UNDO:** `Set-VMNetworkAdapter -VMName TBound-Ubuntu-2404-ABI8 -RouterGuard Off -DhcpGuard Off`

## Residual (owner to know)
- A port the home router forwards to this PC (UPnP or a manual port sharing) would be reachable from the guest through the public
  address, since public destinations stay open. Check the router's port sharing list.
- Hyper-V's own channels (heartbeat, shutdown, time sync, KVP) are not IP and stay enabled; none carries files.

## Checkpoint restores reset the VM-level isolation (2026-11-29)
- **Finding:** the F3604 dev restore (`iter-restore.ps1 -Iter 10`, 2026-11-28T22:55Z) restored dev-base-2026-11-27. A Hyper-V checkpoint restore also brings back the checkpoint's VM configuration, so the port ACLs were gone (`[]`) and RouterGuard/DhcpGuard were back to Off/Off. The Guest Service Interface stayed off; the host firewall group is host-level and was unaffected.
- **Detection:** the standing check in after-chain's round-prep (2026-11-29T08:20:53Z, `round-f3604-ds03.isofail-20261129/logs`) printed ISOLATION_FAIL: host layers and refused to start the round. No research request had been sent.
- **Re-applied** with the same scripts and the same changes: vm-acl-apply.txt (08:24:32Z, 0 before, 6 applied) and vm-guards-apply.txt (08:24:42Z, Off/Off → On/On). The 2026-11-28 records are kept as `*-20261128.txt`.
- **Structural rule** (next-steps decision 2026-11-29): `vm-isolation-reapply.ps1` sets the 6 ACLs, the guards and GSI off, idempotently. It refuses an unexpected ACL set and throws on any mismatch afterwards. It runs between `Restore-VMSnapshot` and `Start-VM`, so the guest never runs without them.
  - `iter1/iter-restore.ps1` calls it there, then runs the standing isolation check after ssh answers. Without ISOLATION_OK the guest is turned off and no restored marker is written.
  - Every F36 study restore or qualification script, generated from f35-restore.ps1 and similar, must call it in the same place.
  - Self-test on the configured VM: `vm-isolation-reapply-selftest-20261129.txt` ("already exactly the 6 … OK").
- **Which runs had which state:**
  - The F3603 acceptance reruns (devset-01 and devset-02, 2026-11-28 before 10:04Z) ran WITHOUT the port ACLs. That was before the gap was known; the host firewall rule group was not in place yet either (it was applied at 09:57:50Z).
  - The F3603 extra rounds 1-3 (10:34Z, 13:08Z and 16:11Z) ran with the ACLs. They were applied at 10:04Z to the running VM, and each round's standing check passed.
  - Every F3604 round and every study round has them, by script.
- **Sonnet read of the two scripts (2026-11-29):** "the never-start-without-isolation guarantee holds". Its fixes are applied:
  - iter-restore clears a stale check output, requires the check's exit code 0, and anchors the OK line to `^ISOLATION_OK <ts>: `, so a guest-printed line cannot count;
  - iter-restore logs the VM state before and after the helper;
  - the helper uses `@(Cur)` and refuses if the Default Switch address is no longer 172.29.48.1.
  Parse: 0 errors. Self-test again OK.
- **Applying the ACLs while the VM is in the Saved state** (the normal state right after Restore-VMSnapshot): **works**, first shown live by iter-restore 15 on 2026-11-29 (`iter1/iter-restore-15.out`):
  - 22:43:01Z restored dev-base-2026-11-27, state=Saved;
  - 22:43:03Z "ACLs: none after the restore, the 6 added", then "6 port ACLs exact, RouterGuard On, DhcpGuard On, Guest Service Interface off", still state=Saved;
  - 22:43:19Z Start-VM, ssh answers;
  - 22:48:08Z ISOLATION_OK 20261129T224319Z.
- The standing check does not read RouterGuard or DhcpGuard; the helper is their only enforcer.

## The rp-variance retry: chain A again on the same freeze home (tested 2026-11-29 on F3605)
The procedure for when chain A stops at `31-reg-rp.sh` on engineering-route model variance (`receipt.tool_sequence (4 bash calls) mismatch`, the class of F27 and F34 chain 1). It follows the F34 chain-2 precedent (`evidence/F34/F34-RESULT.md:24-36`, `evidence/F34/logs/f34-checks/scripts/aside-chain1-f34.sh`), and the F36 qualification can use it. A fresh freeze is only the fallback. Do not loop: if rp varies again in chain 2, stop and report.
1. **Check that it is rp variance**, not a TBound defect. The receipt has status completed, turn_completed, settlement STOPPED, descendants_settled, publication NO_DIFF and claim_bearing false, and only `tool_sequence` is short. F3605 chain 1 gave `['bash']` with provider_turns 2 (`$HF/chain1-20261129T225949Z/rp/response.txt`).
2. **Study freezes only, before the restore:** collect chain 1's guest evidence (F34: `C1/guest/ATTEMPT-1.md`, files hashed on the guest and verified on the host), and keep chain 1's guest state as a checkpoint (F34: `post-F34-chain1-2026-11-24`). The F3605 dev run did neither (next-steps 2026-11-29).
3. **Move chain 1's host-side records aside, deleting nothing** (`f36-devloop/stubcheck/aside-chain1-f3605.sh <UTC>`):
   - every `$HF` entry born (statx) after the freeze ended goes to `$HF/chain1-<UTC>/`, and the script asserts that this set equals F34's explicit list as present;
   - `receipts/<F>/logs` goes to `logs.chain1-<UTC>`, and a fresh `logs/` gets the freeze steps' logs back (`cp -p` of console-*, 10-freeze, 20-p1, 25-p2-rebuild, 30-p3, 35-evq-capture, 40-sign, session-env);
   - the freeze entries are snapshotted (name, type, birth, mtime, size, sha256 of every file) before and after, and the two snapshots must be identical.
   - F3605: 23 entries moved, 30 freeze entries unchanged, 14 logs copied back (`stubcheck/logs/aside-chain1-20261129T225949Z.out`).
   - Guard for any script like this: under `set -euo pipefail`, a loop that ends in `[ ] && echo` makes the pipeline fail. Use `if`. The first F3605 run stopped there before any change (`logs/aside-chain1-try1-nochange.out`).
4. **Restore the base checkpoint with the isolation re-applied before Start-VM** (`iter1/iter-restore.ps1 -Iter <n>`). The restore removes chain 1's admissions, so nothing is deleted on the guest by hand. F3605: iter-restore 16, ISOLATION_OK 20261129T230150Z.
5. **Chain A again with the same ids**, then 33 with its abandon token. F3605 chain 2: rp made 4 bash calls (`receipts/F3605/logs/guest-31-reg-rp.sh.txt:298`), dr passed (`guest-32-reg-dr.sh.txt:454`), 33 stopped at the token as designed (2f82ae23cc92) and passed on the rerun.

## 2026-12-01: host reboots moved the Default Switch; the isolation is re-derived, and its values are pinned
- **What happened** (System log, read-only):
  - 2026-11-30 18:50Z an unexpected shutdown (6008), then a restart without a clean shutdown (41), with a boot at 19:05Z;
  - 2026-11-30 19:58:51Z a user power-off from the Start menu (1074, "other reason, not planned");
  - 2026-12-01 16:17Z the next boot. Not Windows Update.
  - Windows gave the Default Switch a new subnet: **172.21.32.1/20** (it was 172.29.48.1/20). The VM auto-started.
  - Nothing ran on the guest after the bug-hunt hand-back (2026-11-30 03:12Z).
- **What the reboot did to the two layers:**
  - **Port ACLs:** still present: 5 Denies plus `Allow 172.29.48.1`. The new gateway falls in the denied 172.16/12, so the guest could reach neither the host nor any private range (fail-closed), and the host could not ssh in.
  - **Host firewall:** the two interface rules were bound to the **old adapter GUID** `c623d3ef-…`, which did not survive the reboot (the switch adapter is now `{85DF3B42-…}`). So they blocked nothing. The two address rules named the old subnet 172.29.48.0/20.
  - So between the 11-30 reboots and the re-derivation, **the isolation rested on the ACLs alone**.
  - The old standing check would not have caught the stale firewall rules: it compared the rules' names, ports and enabled state, but not their interface binding or their remote addresses.
- **Re-derived** (next-steps decision 2026-12-01, option A: the owner-approved design applied to the new subnet; review before apply). Files in `rederive-20261201/`.
  - `isolation-rederive.ps1` v2 `-Apply`, 17:57Z, ended `APPLIED`:
    - the IF rules were rebound to the live `vEthernet (Default Switch)`;
    - the ADDR rules now name 172.21.32.0/20 plus the guest link-local;
    - the ACL `Allow 172.29.48.1` became `Allow 172.21.32.1`. The 5 Denies are untouched.
  - The UNDO record is in the folder: the dry run, the before and after snapshots, v1's run (failed at parameter binding, nothing applied) and the read after that error.
- **The pinned-value rule (next-steps 2026-12-01):** `isolation/isolation.conf` holds the one pinned set: `SWITCH_GW`, `SWITCH_NET`, `GUEST_V6_LL` and `GUEST_IP`. These values are never derived live.
  - `vm-isolation-reapply.ps1` reads `SWITCH_GW` from it, and refuses unless the live switch has that address.
  - `check-isolation-host.py` reads all of it, and also checks:
    - (a) the live gateway equals the pinned `SWITCH_GW`;
    - (b) the IF rules are bound to exactly `vEthernet (Default Switch)` (a stale binding reads back as a GUID);
    - (c) the ADDR rules name exactly `SWITCH_NET` (mask form) and `GUEST_V6_LL`;
    - and the ACL Allow is the pinned `SWITCH_GW`.
  - `isolation-read.ps1` also reads the switch adapter's GUID (read-only).
  - So a later reboot that moves the subnet fails closed until a deliberate, reviewed edit of `isolation.conf`.
  - Self-test (`rederive-20261201/selftest-check.py`, real reads before and after the apply): 9 of 9. The real after-read passes. The stale before-read, an old GUID, another alias, the old subnet, a moved switch, the old Allow, an extra ACL and a disabled rule all fail.
- **GUEST_IP:** every live script reads it from `isolation.conf`: the shell scripts through `isolation/guest-ip.sh`, which exits 2 if it is missing or malformed, and the PowerShell and Python scripts directly. The old iter1–5 and f3604 scripts keep their literal as records.
  - `F3605.env` keeps its old `GUEST_IP` (next-steps 2026-12-01): `glib.sh:60,73` and `guest-chain.sh:21-22` take `GUEST_IP` from the environment before the values file, and every live script exports it from `isolation.conf`. So the file's value is an unused fallback.
  - A stale fallback still fails closed: the old subnet no longer exists, and the pinned host key (`HostKeyAlias 172.18.155.19`, `StrictHostKeyChecking=yes`) refuses any other machine.
  - F36.env gets the confirmed address in the D39 kit step.
- **Confirmed after the apply:**
  - **Guest** (`rederive-20261201/guest-confirm.txt`), reached only through the pinned host key (`gssh.sh`: `StrictHostKeyChecking=yes`, `HostKeyAlgorithms=ssh-ed25519`, `HostKeyAlias=172.18.155.19`): hostname `tbound-abi8-seed`, `eth0 172.21.32.112/20`, `~/.tbound-devloop-base` = `dev-base-2026-11-27`, user `tboundadmin`, sudo narrowed. `GUEST_IP=172.21.32.112` in `isolation.conf` is confirmed.
  - **The standing check:** `ISOLATION_OK 20261201T182507Z` (`rederive-20261201/check-logs/`).
    - Host half: 4 block rules (interface `vEthernet (Default Switch)`, remote 172.21.32.0/255.255.240.0 plus the guest link-local) and 6 ACL entries (Allow 172.21.32.1).
    - Guest probe: `OPEN: none` on 172.21.32.1, LAN-ADDR, TAILSCALE-ADDR, both WSL addresses (172.31.96.1, 172.31.106.30) and the host's IPv6 link-local. DNS, the provider route, OpenCode Go and NTP work.
  - **Extra probes from the guest** (`rederive-20261201/extra-probes.txt`, 18:30:42Z):
    - the host's 172.21.32.1 on TCP 445, 22 and 3389: denied (timeout, the host firewall's IF rule);
    - 172.21.32.50 (RFC1918, inside the new subnet) on TCP 22 and 80: denied (the port ACL).
