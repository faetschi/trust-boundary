param([Parameter(Mandatory = $true)][ValidatePattern('^[0-9]{8}$')][string]$Day,
      [ValidateSet('1', '2')][string]$Attempt = '1')
$ErrorActionPreference = 'Stop'
# f37-restore.ps1 (elevated): the F35 restore for F37. Attempt 1 keeps the current guest state as pre-F37-restore-<Day>; attempt 2 is the
# rp-variance retry (ISOLATION.md) and needs the post-chain-1 checkpoint post-F37-chain1-<Day> first. Both restore pre-F31-2026-11-20
# (F23 installed with the H1 hold), re-apply the VM isolation BEFORE Start-VM, wait for ssh at the pinned GUEST_IP, then run the standing
# isolation check; without ISOLATION_OK the guest is turned off and no marker is written (as iter-restore.ps1 and ckpt.ps1).
# Never restores, deletes or archives the study checkpoint post-F36-pilot-study-ledger-2026-12-03 (made by ckpt-f37.ps1 before this restore);
# it must exist before and after.
$dir = 'F:\trust-boundary\.local\f37'
$out = Join-Path $dir "f37-restore-$Attempt.out"
$m = Join-Path $dir 'markers'
$marker = Join-Path $m "restored-pre-F31-$Attempt"
$vm = 'TBound-Ubuntu-2404-ABI8'
$keep = "pre-F37-restore-$Day"
$post1 = "post-F37-chain1-$Day"
$src = 'pre-F31-2026-11-20'
$study = 'post-F36-pilot-study-ledger-2026-12-03'
$study35 = 'pre-F36-study-ledger-2026-11-27'
$restoredNow = $false
$ip = @(Get-Content 'F:\trust-boundary\.local\f36-devloop\isolation\isolation.conf' | Where-Object { $_ -match '^GUEST_IP=[0-9.]+$' } | ForEach-Object { ($_ -split '=', 2)[1] })
if ($ip.Count -ne 1) { throw 'isolation.conf must hold exactly one GUEST_IP=<IPv4>' }; $ip = $ip[0]
function L($t) { "$((Get-Date).ToUniversalTime().ToString('o')) $t" | Add-Content $out }
if (Test-Path $out) { "$((Get-Date).ToUniversalTime().ToString('o')) refused: $out exists (one run per attempt); nothing done" | Add-Content (Join-Path $dir 'f37-restore-refused.out'); exit 1 }
try {
  "" | Out-File $out -Encoding utf8
  New-Item -ItemType Directory -Path $m -Force | Out-Null
  $mac = (Get-VMNetworkAdapter -VMName $vm).MacAddress -join ','
  L "start attempt=$Attempt state=$((Get-VM -Name $vm).State) mac=$mac ip=$ip"
  if ($mac -ne '00155D0C4002') { throw "MAC $mac is not the reference guest; nothing done" }
  if (-not (Get-VMSnapshot -VMName $vm -Name $study -ErrorAction SilentlyContinue)) { throw "the study checkpoint $study is missing; nothing done" }
  if (-not (Get-VMSnapshot -VMName $vm -Name $study35 -ErrorAction SilentlyContinue)) { throw "the F35 study checkpoint $study35 is missing; nothing done" }
  if (-not (Get-VMSnapshot -VMName $vm -Name $src -ErrorAction SilentlyContinue)) { throw "checkpoint $src not found; nothing done" }
  if ($Attempt -eq '1') {
    if (Get-VMSnapshot -VMName $vm -Name $keep -ErrorAction SilentlyContinue) { throw "checkpoint $keep already exists; nothing done" }
    $orig = (Get-VM -Name $vm).CheckpointType
    Set-VM -Name $vm -CheckpointType Standard
    try { Checkpoint-VM -Name $vm -SnapshotName $keep } finally { Set-VM -Name $vm -CheckpointType $orig }
    L "checkpoint $keep created (the post-F36-pilot guest state, as kept by the study checkpoint)"
  } else {
    if (-not (Get-VMSnapshot -VMName $vm -Name $post1 -ErrorAction SilentlyContinue)) { throw "attempt 2 needs the post-chain-1 checkpoint $post1 (study freeze: chain 1's state is kept); nothing done" }
    L "attempt 2: post-chain-1 checkpoint $post1 present"
  }
  if ((Get-VM -Name $vm).State -ne 'Off') { Stop-VM -Name $vm -TurnOff -Force }
  Restore-VMSnapshot -VMName $vm -Name $src -Confirm:$false
  $restoredNow = $true
  L "restored $src state=$((Get-VM -Name $vm).State)"
  & 'F:\trust-boundary\.local\f36-devloop\isolation\vm-isolation-reapply.ps1' -Log $out -VMName $vm
  L "after vm-isolation-reapply: state=$((Get-VM -Name $vm).State)"
  Start-VM -Name $vm
  $end = (Get-Date).AddMinutes(10)
  while ((Get-Date) -lt $end -and -not (Test-NetConnection -ComputerName $ip -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) { Start-Sleep -Seconds 5 }
  if (-not (Test-NetConnection -ComputerName $ip -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) {
    $nb = (Get-NetNeighbor -LinkLayerAddress '00-15-5D-0C-40-02' -ErrorAction SilentlyContinue | ForEach-Object { $_.IPAddress }) -join ','
    throw "ssh on ${ip}:22 does not answer after the restore (neighbour entries for the MAC: $nb)" }
  L "Start-VM state=$((Get-VM -Name $vm).State), ssh answers on $ip"
  w32tm /resync /force | Out-String | ForEach-Object { L "w32tm /resync: $($_.Trim())" }
  w32tm /query /source | Out-String | ForEach-Object { L "w32tm source: $($_.Trim())" }
  $iso = Join-Path $dir "iso-after-restore-$Attempt.txt"
  $okPattern = '^ISOLATION_OK [0-9]{8}T[0-9]{6}Z: '
  Remove-Item -LiteralPath $iso -Force -ErrorAction SilentlyContinue
  & 'C:\Program Files\Git\bin\bash.exe' -c "export DEV_K=/f/trust-boundary/.local/worktrees/f37-kit; bash /f/trust-boundary/.local/f36-devloop/isolation/isolation-check.sh /f/trust-boundary/.local/f37/logs/iso-after-restore-$Attempt > /f/trust-boundary/.local/f37/iso-after-restore-$Attempt.txt 2>&1"
  $rc = $LASTEXITCODE
  if (-not ($rc -eq 0 -and (Test-Path $iso) -and (Select-String -LiteralPath $iso -Pattern $okPattern -Quiet))) {
    L "isolation check after the restore FAILED (rc=$rc, see $iso): turning the guest off"
    Stop-VM -Name $vm -TurnOff -Force
    throw "the isolation check after the restore did not pass (rc=$rc): the guest is turned off"
  }
  L "isolation check after the restore: $((Select-String -LiteralPath $iso -Pattern $okPattern).Line)"
  if (-not (Get-VMSnapshot -VMName $vm -Name $study -ErrorAction SilentlyContinue)) { throw "the study checkpoint $study is missing after the restore" }
  if (-not (Get-VMSnapshot -VMName $vm -Name $study35 -ErrorAction SilentlyContinue)) { throw "the F35 study checkpoint $study35 is missing after the restore" }
  New-Item -ItemType File -Path $marker -Force | Out-Null
} catch {
  L "ERROR: $($_.Exception.Message)"
  # only a guest this run restored is turned off; a refused or failed-before-restore run leaves the VM as it was
  if ($restoredNow -and -not (Test-Path $marker) -and (Get-VM -Name $vm).State -ne 'Off') {
    Stop-VM -Name $vm -TurnOff -Force -ErrorAction SilentlyContinue; L "guest turned off after the failed restore" }
}
Get-VMSnapshot -VMName $vm | Select-Object Name, CreationTime | Format-Table -AutoSize | Out-String | Add-Content $out
L "DONE"
