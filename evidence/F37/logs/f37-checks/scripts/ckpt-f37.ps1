param([Parameter(Mandatory = $true)][ValidateSet('Make', 'Restore')][string]$Mode,
      [Parameter(Mandatory = $true)][ValidatePattern('^(f37-(noeffect|e2e)-pre34-[0-9]{8}T[0-9]{6}Z|post-F37-chain1-[0-9]{8}|post-F36-pilot-study-ledger-2026-12-03)$')][string]$Name)
$ErrorActionPreference = 'Stop'
# ckpt-f37.ps1 (elevated): the F3605 ckpt.ps1 for the two F37 34 runs (noeffect, then e2e): a checkpoint right before each, a restore right after.
# Make: a Standard checkpoint of the running guest. Restore: turn off, Restore-VMSnapshot, vm-isolation-reapply.ps1 BEFORE Start-VM,
# wait for ssh, then the standing isolation check; without ISOLATION_OK the guest is turned off and no marker is written (as iter-restore.ps1).
# The name pattern admits only the F37 34 checkpoints and, for Make only, the post-F36 pilot study checkpoint (the first step of f37-qual.sh;
# Restore of it is refused below), so it can never touch pre-F36-study-ledger-2026-11-27 or dev-base-2026-11-27.
$dir = 'F:\trust-boundary\.local\f37'
$out = Join-Path $dir "ckpt-$Mode-$Name.out"
$vm = 'TBound-Ubuntu-2404-ABI8'
$ip = @(Get-Content 'F:\trust-boundary\.local\f36-devloop\isolation\isolation.conf' | Where-Object { $_ -match '^GUEST_IP=[0-9.]+$' } | ForEach-Object { ($_ -split '=', 2)[1] })   # pinned (2026-12-01)
if ($ip.Count -ne 1) { throw 'isolation.conf must hold exactly one GUEST_IP=<IPv4>' }; $ip = $ip[0]
$study = 'post-F36-pilot-study-ledger-2026-12-03'
$study35 = 'pre-F36-study-ledger-2026-11-27'
$touched = $false
function L($t) { "$((Get-Date).ToUniversalTime().ToString('o')) $t" | Add-Content $out }
try {
  if (Test-Path $out) { throw "$out exists: one $Mode per checkpoint name" }
  "" | Out-File $out -Encoding utf8
  $mac = (Get-VMNetworkAdapter -VMName $vm).MacAddress -join ','
  L "start mode=$Mode name=$Name state=$((Get-VM -Name $vm).State) mac=$mac"
  if ($mac -ne '00155D0C4002') { throw "MAC $mac is not the reference guest; nothing done" }
  if ($Mode -eq 'Restore' -and $Name -eq $study) { throw "the study checkpoint $study is never restored; nothing done" }
  if ($Name -ne $study -and -not (Get-VMSnapshot -VMName $vm -Name $study -ErrorAction SilentlyContinue)) { throw "the study checkpoint $study is missing; nothing done" }
  if (-not (Get-VMSnapshot -VMName $vm -Name $study35 -ErrorAction SilentlyContinue)) { throw "the F35 study checkpoint $study35 is missing; nothing done" }
  if ($Mode -eq 'Make') {
    if (Get-VMSnapshot -VMName $vm -Name $Name -ErrorAction SilentlyContinue) { throw "checkpoint $Name exists; nothing done" }
    if ((Get-VM -Name $vm).State -ne 'Running') { throw "the guest is not running; nothing done" }
    $orig = (Get-VM -Name $vm).CheckpointType
    Set-VM -Name $vm -CheckpointType Standard
    try { Checkpoint-VM -Name $vm -SnapshotName $Name } finally { Set-VM -Name $vm -CheckpointType $orig }
    L "checkpoint $Name created state=$((Get-VM -Name $vm).State)"
    New-Item -ItemType File -Path (Join-Path $dir "ckpt-made-$Name") -Force | Out-Null
  } else {
    if (-not (Get-VMSnapshot -VMName $vm -Name $Name -ErrorAction SilentlyContinue)) { throw "checkpoint $Name not found; nothing done" }
    $touched = $true
    if ((Get-VM -Name $vm).State -ne 'Off') { Stop-VM -Name $vm -TurnOff -Force }
    Restore-VMSnapshot -VMName $vm -Name $Name -Confirm:$false
    L "restored $Name (the study checkpoint $study is untouched) state=$((Get-VM -Name $vm).State)"
    & 'F:\trust-boundary\.local\f36-devloop\isolation\vm-isolation-reapply.ps1' -Log $out -VMName $vm
    L "after vm-isolation-reapply: state=$((Get-VM -Name $vm).State)"
    Start-VM -Name $vm
    $end = (Get-Date).AddMinutes(10)
    while ((Get-Date) -lt $end -and -not (Test-NetConnection -ComputerName $ip -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) { Start-Sleep -Seconds 5 }
    if (-not (Test-NetConnection -ComputerName $ip -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) { throw "ssh on ${ip}:22 does not answer after the restore" }
    L "Start-VM state=$((Get-VM -Name $vm).State), ssh answers"
    $iso = Join-Path $dir "iso-$Name.txt"
    $okPattern = '^ISOLATION_OK [0-9]{8}T[0-9]{6}Z: '
    Remove-Item -LiteralPath $iso -Force -ErrorAction SilentlyContinue
    & 'C:\Program Files\Git\bin\bash.exe' -c "export DEV_K=/f/trust-boundary/.local/worktrees/f37-kit; bash /f/trust-boundary/.local/f36-devloop/isolation/isolation-check.sh /f/trust-boundary/.local/f37/logs/iso-$Name > /f/trust-boundary/.local/f37/iso-$Name.txt 2>&1"
    $rc = $LASTEXITCODE
    if (-not ($rc -eq 0 -and (Test-Path $iso) -and (Select-String -LiteralPath $iso -Pattern $okPattern -Quiet))) {
      L "isolation check after the restore FAILED (rc=$rc, see $iso): turning the guest off"
      Stop-VM -Name $vm -TurnOff -Force
      throw "the isolation check after the restore did not pass (rc=$rc): the guest is turned off"
    }
    L "isolation check after the restore: $((Select-String -LiteralPath $iso -Pattern $okPattern).Line)"
    New-Item -ItemType File -Path (Join-Path $dir "ckpt-restored-$Name") -Force | Out-Null
  }
} catch {
  L "ERROR: $($_.Exception.Message)"
  # a Restore that failed after Start-VM must not leave the guest running without a passed isolation check
  if ($touched -and $Mode -eq 'Restore' -and -not (Test-Path (Join-Path $dir "ckpt-restored-$Name")) -and (Get-VM -Name $vm).State -ne 'Off') {
    Stop-VM -Name $vm -TurnOff -Force -ErrorAction SilentlyContinue; L "guest turned off after the failed restore" }
}
Get-VMSnapshot -VMName $vm | Select-Object Name, CreationTime | Format-Table -AutoSize | Out-String | Add-Content $out
L "DONE"
