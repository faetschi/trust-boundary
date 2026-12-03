# isolation-read.ps1 <out json> (elevated, READ-ONLY): the standing host-isolation check's host half (owner decision 2026-11-28).
# Reads the 'TBound guest isolation' firewall group, the reference VM's port ACLs and the host addresses; writes them as JSON.
param([Parameter(Mandatory = $true)][string]$Out)
$ErrorActionPreference = 'Stop'
$vm = 'TBound-Ubuntu-2404-ABI8'
try {
  $rules = @(Get-NetFirewallRule -Group 'TBound guest isolation' -ErrorAction SilentlyContinue | ForEach-Object {
    $pf = $_ | Get-NetFirewallPortFilter; $af = $_ | Get-NetFirewallAddressFilter; $if = $_ | Get-NetFirewallInterfaceFilter
    [ordered]@{ name = $_.Name; enabled = "$($_.Enabled)"; action = "$($_.Action)"; direction = "$($_.Direction)"; profile = "$($_.Profile)";
      protocol = "$($pf.Protocol)"; local_port = @($pf.LocalPort | ForEach-Object { "$_" }); interface = @($if.InterfaceAlias | ForEach-Object { "$_" });
      remote = @($af.RemoteAddress | ForEach-Object { "$_" }) } })
  $acls = @(Get-VMNetworkAdapterAcl -VMName $vm | ForEach-Object { [ordered]@{ direction = "$($_.Direction)"; action = "$($_.Action)"; remote = "$($_.RemoteAddress)"; local = "$($_.LocalAddress)" } })
  $gw = (Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias 'vEthernet (Default Switch)' | Select-Object -First 1).IPAddress
  $swg = "$((Get-NetAdapter -IncludeHidden -Name 'vEthernet (Default Switch)').InterfaceGuid)"
  $v4 = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | ForEach-Object { "$($_.IPAddress)" })
  $v6 = @(Get-NetIPAddress -AddressFamily IPv6 -InterfaceAlias 'vEthernet (Default Switch)' | ForEach-Object { "$($_.IPAddress)" -replace '%.*', '' })
  [ordered]@{ read_at = (Get-Date).ToUniversalTime().ToString('o'); rules = $rules; acls = $acls; gateway = "$gw"; switch_if_guid = $swg; host_v4 = $v4; host_v6_linklocal = $v6 } |
    ConvertTo-Json -Depth 5 | Out-File -Encoding utf8 $Out
} catch { [ordered]@{ error = "$($_.Exception.Message)" } | ConvertTo-Json | Out-File -Encoding utf8 $Out }
