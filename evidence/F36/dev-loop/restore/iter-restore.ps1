param([Parameter(Mandatory = $true)][ValidatePattern('^[0-9]{1,3}$')][string]$Iter,
      [ValidatePattern('^/f/trust-boundary/\.local/worktrees/[a-z0-9-]+$')][string]$Kit = '/f/trust-boundary/.local/worktrees/f36-loop4')
$ErrorActionPreference = 'Stop'
# Since 2026-11-29 (next-steps decision): the checkpoint restore also brings back the checkpoint's VM configuration, so
# isolation\vm-isolation-reapply.ps1 runs between Restore-VMSnapshot and Start-VM (the guest never runs without the 6 port ACLs,
# the guards and the Guest Service Interface off), and the standing isolation check runs after ssh answers. Without ISOLATION_OK
# the guest is turned off and no restored marker is written.
# iter-restore.ps1 (elevated, once per dev iteration): restore dev-base-2026-11-27, start the guest, wait for ssh. This resets the
# admission catalog (the dev ids run again) and rewinds the dev ledger, so it first enforces the US$3 loop cap from the off-guest total:
# TOTAL_MICRO_USD in spend.md + 1,300,000 (one iteration's bookable maximum, about 1,247,971 plus a request in flight) must not exceed 3,000,000.
# It never restores, deletes or archives pre-F36-study-ledger-2026-11-27; it only checks that it exists.
$dir = 'F:\trust-boundary\.local\f36-devloop\iter1'
$spend = 'F:\trust-boundary\.local\f36-devloop\spend.md'
$out = Join-Path $dir "iter-restore-$Iter.out"
$m = Join-Path $dir 'markers'
$vm = 'TBound-Ubuntu-2404-ABI8'
$ip = @(Get-Content 'F:\trust-boundary\.local\f36-devloop\isolation\isolation.conf' | Where-Object { $_ -match '^GUEST_IP=[0-9.]+$' } | ForEach-Object { ($_ -split '=', 2)[1] })   # pinned (2026-12-01)
if ($ip.Count -ne 1) { throw 'isolation.conf must hold exactly one GUEST_IP=<IPv4>' }; $ip = $ip[0]
$base = 'dev-base-2026-11-27'
$study = 'pre-F36-study-ledger-2026-11-27'
function L($t) { "$((Get-Date).ToUniversalTime().ToString('o')) $t" | Add-Content $out }
try {
  if (Test-Path $out) { throw "$out exists: one restore per iteration number" }
  "" | Out-File $out -Encoding utf8
  New-Item -ItemType Directory -Path $m -Force | Out-Null
  $hits = @(Select-String -LiteralPath $spend -Pattern '^TOTAL_MICRO_USD=([0-9]+)$')
  if ($hits.Count -ne 1) { throw "spend.md must hold exactly one TOTAL_MICRO_USD=<n> line; nothing done" }
  $total = [int64]$hits[0].Matches[0].Groups[1].Value
  $prev = [int]$Iter - 1
  if ($prev -ge 1 -and -not (Select-String -LiteralPath $spend -Pattern "^\| $prev \|" -Quiet)) { throw "spend.md has no row for iteration ${prev}: run spend_add.py first; nothing done" }
  L "loop spend so far $total uUSD (spend.md)"
  if ($total + 1300000 -gt 3000000) { throw "US`$3 loop cap: $total + 1300000 > 3000000 uUSD; nothing done" }
  $mac = (Get-VMNetworkAdapter -VMName $vm).MacAddress -join ','
  L "start iter=$Iter state=$((Get-VM -Name $vm).State) mac=$mac"
  if ($mac -ne '00155D0C4002') { throw "MAC $mac is not the reference guest; nothing done" }
  if (-not (Get-VMSnapshot -VMName $vm -Name $study -ErrorAction SilentlyContinue)) { throw "the study checkpoint $study is missing; nothing done" }
  if (-not (Get-VMSnapshot -VMName $vm -Name $base -ErrorAction SilentlyContinue)) { throw "checkpoint $base not found; nothing done" }
  if ((Get-VM -Name $vm).State -ne 'Off') { Stop-VM -Name $vm -TurnOff -Force }
  Restore-VMSnapshot -VMName $vm -Name $base -Confirm:$false
  L "restored $base (the study checkpoint $study is untouched) state=$((Get-VM -Name $vm).State)"
  L "before vm-isolation-reapply: state=$((Get-VM -Name $vm).State)"
  & 'F:\trust-boundary\.local\f36-devloop\isolation\vm-isolation-reapply.ps1' -Log $out -VMName $vm
  L "after vm-isolation-reapply: state=$((Get-VM -Name $vm).State)"
  Start-VM -Name $vm
  $end = (Get-Date).AddMinutes(10)
  while ((Get-Date) -lt $end -and -not (Test-NetConnection -ComputerName $ip -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) { Start-Sleep -Seconds 5 }
  if (-not (Test-NetConnection -ComputerName $ip -Port 22 -InformationLevel Quiet -WarningAction SilentlyContinue)) { throw "ssh on ${ip}:22 does not answer after the restore" }
  L "Start-VM state=$((Get-VM -Name $vm).State), ssh answers"
  $iso = Join-Path $dir "iso-restore-$Iter.txt"
  $okPattern = '^ISOLATION_OK [0-9]{8}T[0-9]{6}Z: '
  Remove-Item -LiteralPath $iso -Force -ErrorAction SilentlyContinue
  & 'C:\Program Files\Git\bin\bash.exe' -c "export DEV_K=$Kit; bash /f/trust-boundary/.local/f36-devloop/isolation/isolation-check.sh /f/trust-boundary/.local/f36-devloop/iter1/logs/iso-restore-$Iter > /f/trust-boundary/.local/f36-devloop/iter1/iso-restore-$Iter.txt 2>&1"
  $rc = $LASTEXITCODE
  if (-not ($rc -eq 0 -and (Test-Path $iso) -and (Select-String -LiteralPath $iso -Pattern $okPattern -Quiet))) {
    L "isolation check after the restore FAILED (rc=$rc, see $iso): turning the guest off"
    Stop-VM -Name $vm -TurnOff -Force
    throw "the isolation check after the restore did not pass (rc=$rc): the guest is turned off"
  }
  L "isolation check after the restore: $((Select-String -LiteralPath $iso -Pattern $okPattern).Line)"
  New-Item -ItemType File -Path (Join-Path $m "iter-restored-$Iter") -Force | Out-Null
} catch { L "ERROR: $($_.Exception.Message)" }
L "DONE"
