param([Parameter(Mandatory = $true)][string]$Log, [string]$VMName = 'TBound-Ubuntu-2404-ABI8')
$ErrorActionPreference = 'Stop'
# vm-isolation-reapply.ps1 (elevated). iter-restore.ps1 and every study restore or qualification script call it right after
# Restore-VMSnapshot and BEFORE Start-VM. A checkpoint restore brings back the checkpoint's VM configuration, so the VM-level
# isolation of 2026-11-28 must be set again before the guest runs (next-steps decision 2026-11-29, after the F3604 restore reset the
# port ACLs): the 6 port ACLs of vm-acl-apply.ps1, RouterGuard and DhcpGuard On (vm-guards-apply.ps1), and the Guest Service Interface
# off. Idempotent: no ACLs gets the 6 added; exactly the 6 is left as is; any other set throws (nothing is removed). Throws on any
# mismatch afterwards, so the caller never starts the guest without them.
# UNDO, the same as the two apply scripts:
#   Get-VMNetworkAdapterAcl -VMName TBound-Ubuntu-2404-ABI8 | Remove-VMNetworkAdapterAcl
#   Set-VMNetworkAdapter -VMName TBound-Ubuntu-2404-ABI8 -RouterGuard Off -DhcpGuard Off
function L($t) { "$((Get-Date).ToUniversalTime().ToString('o')) vm-isolation-reapply $t" | Add-Content $Log }
$deny = '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '100.64.0.0/10', '169.254.0.0/16'
$conf = Join-Path (Split-Path -Parent $PSCommandPath) 'isolation.conf'   # the pinned values (next-steps 2026-12-01), never derived live
$gw = @(Get-Content $conf | Where-Object { $_ -match '^SWITCH_GW=' } | ForEach-Object { ($_ -split '=', 2)[1].Trim() })
if ($gw.Count -ne 1 -or $gw[0] -notmatch '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$') { throw "isolation.conf must hold exactly one SWITCH_GW=<IPv4> (nothing changed)" }
$gw = $gw[0]
$want = @(($deny | ForEach-Object { "Outbound|Deny|$_" }) + "Outbound|Allow|$gw" | Sort-Object)
function Cur { @(Get-VMNetworkAdapterAcl -VMName $VMName | ForEach-Object { "$($_.Direction)|$($_.Action)|$("$($_.RemoteAddress)" -replace '/32$', '')" } | Sort-Object) }
$hostGw = @(Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias 'vEthernet (Default Switch)' -ErrorAction Stop | ForEach-Object { "$($_.IPAddress)" })
if ($hostGw -notcontains $gw) { throw "the Default Switch address is now $($hostGw -join ', '), not ${gw}: the Allow ACL and the check need updating (nothing changed)" }
$c = @(Cur)
if ($c.Count -eq 0) {
  foreach ($p in $deny) { Add-VMNetworkAdapterAcl -VMName $VMName -RemoteIPAddress $p -Direction Outbound -Action Deny }
  Add-VMNetworkAdapterAcl -VMName $VMName -RemoteIPAddress "$gw/32" -Direction Outbound -Action Allow
  L "ACLs: none after the restore, the 6 added"
} elseif (Compare-Object $c $want) {
  throw "unexpected port ACL set after the restore (nothing changed): $($c -join ', ')"
} else { L "ACLs: already exactly the 6" }
$c = @(Cur)
if (Compare-Object $c $want) { throw "port ACLs are not exactly the 6 after the re-apply: $($c -join ', ')" }
Set-VMNetworkAdapter -VMName $VMName -RouterGuard On -DhcpGuard On
$a = Get-VMNetworkAdapter -VMName $VMName
if ("$($a.RouterGuard)" -ne 'On' -or "$($a.DhcpGuard)" -ne 'On') { throw "RouterGuard=$($a.RouterGuard) DhcpGuard=$($a.DhcpGuard) after the re-apply" }
$gsi = @(Get-VMIntegrationService -VMName $VMName | Where-Object { $_.Name -in 'Guest Service Interface', 'Gastdienstschnittstelle' })
if ($gsi.Count -ne 1) { throw "the Guest Service Interface was not found (names: $((Get-VMIntegrationService -VMName $VMName).Name -join ', '))" }
if ($gsi[0].Enabled) { Disable-VMIntegrationService -VMName $VMName -Name $gsi[0].Name; L "Guest Service Interface: was on, now off" }
if ((Get-VMIntegrationService -VMName $VMName -Name $gsi[0].Name).Enabled) { throw "the Guest Service Interface is still enabled" }
L "OK: 6 port ACLs exact, RouterGuard On, DhcpGuard On, Guest Service Interface off"
