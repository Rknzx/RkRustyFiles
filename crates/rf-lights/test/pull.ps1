# Dragging a dialog from beside its one circle, over and over: the released add-on against this one.
param([string]$Addon, [string]$Before)
. "$PSScriptRoot/common.ps1"
# a quick pull: the pointer is out of the cover at its first step
function Flick($h, $x, $y) {
  $was = Rect $h
  MoveTo $x $y; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
  for ($i = 1; $i -le 6; $i++) { MoveTo ($x - $i * 40) ($y + $i * 45); Start-Sleep -Milliseconds 20 }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 800
  $now = Rect $h
  [void][W]::MoveWindow($h, $was.L, $was.T, $was.Rt - $was.L, $was.B - $was.T, $true); Start-Sleep 1
  [Math]::Abs($now.L - $was.L) -gt 30 -or [Math]::Abs($now.T - $was.T) -gt 30
}
$formScript = Join-Path $env:TEMP 'pull-form.ps1'
Set-Content -Encoding UTF8 $formScript @'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$f = New-Object System.Windows.Forms.Form; $f.Text = 'pull-dialog'; $f.StartPosition = 'Manual'; $f.Location = New-Object System.Drawing.Point 160, 120; $f.Size = New-Object System.Drawing.Size 640, 420
$f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
[System.Windows.Forms.Application]::Run($f)
'@
[void][W]::SystemParametersInfo(0x25, 1, [IntPtr]::Zero, 2)
Write-Host "INFO Windows build $([Environment]::OSVersion.Version.Build)"
foreach ($round in 1, 2) {
  foreach ($pair in @(@('released', $Before), @('new', $Addon))) {
    $dir = Join-Path $env:TEMP "addons\trafficlights\$($pair[0])$round"
    New-Item -ItemType Directory -Force $dir | Out-Null
    Copy-Item $pair[1] (Join-Path $dir 'trafficlights.exe')
    Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start'; Start-Sleep 4
    $p = Start-Process powershell -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $formScript -PassThru
    $h = [IntPtr]::Zero
    for ($i = 0; $i -lt 60 -and $h -eq [IntPtr]::Zero; $i++) { Start-Sleep 1; $h = [W]::FindWindow([NullString]::Value, 'pull-dialog') }
    Start-Sleep 3; Front $h
    if ($h -eq [IntPtr]::Zero) { Write-Host 'INFO the dialog never opened'; Write-Host 'RESULT 1 failed'; exit 1 }
    $took = 0
    foreach ($n in 1..25) { $f = Frame $h; if (Pull $h ($f.Rt - 36) ($f.T + 12)) { $took++ } }
    Write-Host "INFO $($pair[0]) add-on, round $round`: $took of 25 pulls moved the dialog"
    $took = 0
    foreach ($n in 1..10) { $f = Frame $h; if (Flick $h ($f.Rt - 36) ($f.T + 12)) { $took++ } }
    Write-Host "INFO $($pair[0]) add-on, round $round`: $took of 10 quick pulls moved the dialog"
    Stop-Process -Id $p.Id -Force; Get-Process trafficlights -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 2
  }
}
Write-Host 'RESULT 0 failed'
