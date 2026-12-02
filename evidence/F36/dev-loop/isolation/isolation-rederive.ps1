param([Parameter(Mandatory = $true)][string]$Out, [switch]$Apply)
$ErrorActionPreference = 'Stop'
# isolation-rederive.ps1 (elevated; next-steps decision 2026-12-01, option A): the owner-approved isolation of 2026-11-28 applied to the
# Default Switch subnet the host reboots of 2026-11-30 produced. Without -Apply it only reads and prints the planned changes.
# With -Apply it changes exactly these, in place (no rule or ACL is deleted except the one stale Allow):
#   1 TBound-GuestIso-IF-TCP and -IF-UDP: rebind the interface filter to the current 'vEthernet (Default Switch)' adapter (the rules
#     were bound to the adapter GUID of 2026-11-28, which no longer exists);
#   2 TBound-GuestIso-ADDR-TCP and -ADDR-UDP: remote addresses = SWITCH_NET and GUEST_V6_LL from isolation.conf;
#   3 the port ACL Outbound Allow <old gateway> is replaced by Outbound Allow SWITCH_GW/32; the 5 Deny entries are not touched.
# Refuses (nothing changed) unless the live Default Switch IPv4 is exactly SWITCH_GW with the prefix of SWITCH_NET, the group holds
# exactly the 4 rules, and the ACLs are exactly the 5 Denies plus one Allow. Verifies the result and writes before and after to $Out.
# UNDO: rules: Set-NetFirewallRule -Name <rule> -RemoteAddress <the 'before' list> (the IF rules: the stale GUID cannot be restored, and
# the 'before' binding resolved to no adapter); ACL: Remove the new Allow, Add the old one.
# v2 (2026-12-01): v1 piped Get-NetFirewallRule into Set-NetFirewall*Filter, which take filter objects, not rules: the first change
# failed at parameter binding and nothing was applied (rederive-apply.txt, rederive-after-error-read.txt).
$vm = 'TBound-Ubuntu-2404-ABI8'; $g = 'TBound guest isolation'; $if = 'vEthernet (Default Switch)'
$conf = Join-Path (Split-Path -Parent $PSCommandPath) 'isolation.conf'
function W($t) { $t | Out-File -Append -Encoding utf8 $Out }
function Snap($label) {
  W "== $label $((Get-Date).ToUniversalTime().ToString('o'))"
  Get-NetFirewallRule -Group $g | ForEach-Object {
    $af = $_ | Get-NetFirewallAddressFilter; $fi = $_ | Get-NetFirewallInterfaceFilter
    W ("rule {0} enabled={1} interface={2} remote={3}" -f $_.Name, $_.Enabled, ($fi.InterfaceAlias -join ','), ($af.RemoteAddress -join ','))
  }
  Get-VMNetworkAdapterAcl -VMName $vm | ForEach-Object { W ("acl {0} {1} {2}" -f $_.Direction, $_.Action, $_.RemoteAddress) }
  $ad = Get-NetAdapter -IncludeHidden -Name $if
  W ("switch adapter guid={0} ipv4={1}" -f $ad.InterfaceGuid, ((Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias $if | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" }) -join ','))
}
"isolation-rederive apply=$($Apply.IsPresent)" | Out-File -Encoding utf8 $Out
try {
  $c = @{}; Get-Content $conf | Where-Object { $_ -match '^[A-Z_0-9]+=' } | ForEach-Object { $k, $v = $_ -split '=', 2; $c[$k] = $v.Trim() }
  foreach ($k in 'SWITCH_GW', 'SWITCH_NET', 'GUEST_V6_LL') { if (-not $c[$k]) { throw "isolation.conf has no $k" } }
  $gw = $c['SWITCH_GW']; $net, $plen = $c['SWITCH_NET'] -split '/'
  $live = @(Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias $if | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)" })
  if ($live.Count -ne 1 -or $live[0] -ne "$gw/$plen") { throw "the live Default Switch is $($live -join ','), isolation.conf pins $gw/${plen}: nothing changed" }
  Snap 'before'
  $rules = @(Get-NetFirewallRule -Group $g)
  $names = @($rules | ForEach-Object { $_.Name } | Sort-Object)
  if (($names -join ',') -ne 'TBound-GuestIso-ADDR-TCP,TBound-GuestIso-ADDR-UDP,TBound-GuestIso-IF-TCP,TBound-GuestIso-IF-UDP') { throw "the group holds $($names -join ','), not the 4 rules: nothing changed" }
  $acls = @(Get-VMNetworkAdapterAcl -VMName $vm)
  $deny = @($acls | Where-Object { $_.Direction -eq 'Outbound' -and $_.Action -eq 'Deny' } | ForEach-Object { "$($_.RemoteAddress)" } | Sort-Object)
  $allow = @($acls | Where-Object { $_.Direction -eq 'Outbound' -and $_.Action -eq 'Allow' })
  if (($deny -join ',') -ne '10.0.0.0/8,100.64.0.0/10,169.254.0.0/16,172.16.0.0/12,192.168.0.0/16' -or $allow.Count -ne 1 -or $acls.Count -ne 6) { throw "the ACLs are not the 5 Denies plus one Allow: nothing changed" }
  $old = "$($allow[0].RemoteAddress)"
  W "plan: IF-TCP, IF-UDP interface -> $if; ADDR-TCP, ADDR-UDP remote -> $($c['SWITCH_NET']), $($c['GUEST_V6_LL']); ACL Allow $old -> $gw/32"
  if ($Apply) {
    foreach ($n in 'TBound-GuestIso-IF-TCP', 'TBound-GuestIso-IF-UDP') { Set-NetFirewallRule -Name $n -InterfaceAlias $if }
    foreach ($n in 'TBound-GuestIso-ADDR-TCP', 'TBound-GuestIso-ADDR-UDP') { Set-NetFirewallRule -Name $n -RemoteAddress @($c['SWITCH_NET'], $c['GUEST_V6_LL']) }
    Remove-VMNetworkAdapterAcl -VMName $vm -RemoteIPAddress $old -Direction Outbound -Action Allow
    Add-VMNetworkAdapterAcl -VMName $vm -RemoteIPAddress "$gw/32" -Direction Outbound -Action Allow
    Snap 'after'
    $a2 = @(Get-VMNetworkAdapterAcl -VMName $vm | Where-Object { $_.Action -eq 'Allow' } | ForEach-Object { "$($_.RemoteAddress)" -replace '/32$', '' })
    if ($a2.Count -ne 1 -or $a2[0] -ne $gw -or @(Get-VMNetworkAdapterAcl -VMName $vm).Count -ne 6) { throw "after: the ACLs are not the 5 Denies plus Allow ${gw}" }
    W "APPLIED"
  }
} catch { W "ERROR: $($_.Exception.Message)" }
W "DONE"
