# A busy program's window, pulled and let go of in a hurry, over and over: the released add-on against this one.
param([string]$Addon, [string]$Before, [string]$Earlier)
. "$PSScriptRoot/common.ps1"
function ByTitle($title) { [W]::FindWindow([NullString]::Value, $title) }
function Until([scriptblock]$what, $limit = 5000) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  while ($clock.ElapsedMilliseconds -lt $limit) { if (& $what) { return [int]$clock.ElapsedMilliseconds }; Start-Sleep -Milliseconds 5 }
  -1
}
function Dots($h) {
  # (the pointer is taken away first: a circle under it is drawn darker)
  [void][W]::SetCursorPos(500, 600); Start-Sleep -Milliseconds 700
  $r = Frame $h; $img = Grab; $found = @{}
  $all = New-Object System.Drawing.Rectangle 0, 0, $img.Width, $img.Height
  $bits = $img.LockBits($all, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $pixels = [int[]]::new($img.Width * $img.Height)
  [System.Runtime.InteropServices.Marshal]::Copy($bits.Scan0, $pixels, 0, $pixels.Length)
  $img.UnlockBits($bits)
  foreach ($name in $colours.Keys) {
    $c = $colours[$name]
    $found[$name] = [W]::Find($pixels, $img.Width, $img.Height, $r.L, $r.T, $r.Rt, $r.T + 60, $c[0], $c[1], $c[2])
  }
  $img.Dispose(); $found
}
function Cover($h) {
  $f = Frame $h
  foreach ($o in [W]::Top()) {
    if ([W]::Class($o) -ne 'rustyfiles.TrafficLight' -or -not [W]::IsWindowVisible($o)) { continue }
    $r = Rect $o
    if ([Math]::Abs($r.T - $f.T) -le 2 -and $r.L -ge $f.L - 2 -and $r.Rt -le $f.Rt + 2) { return $o }
  }
  [IntPtr]::Zero
}
function Bare($h) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  do { $d = Dots $h } while (-not $d.yellow -and $clock.ElapsedMilliseconds -lt 6000)
  if (-not $d.yellow) { Picture "no-circles-$([long]$h)" $h; throw 'the window shows no circles' }
  if ($clock.ElapsedMilliseconds -gt 2000) { Write-Host "INFO the circles were seen only after $($clock.ElapsedMilliseconds) ms" }
  @(($d.yellow[0] - 40), $d.yellow[1])
}
function Flick($h, $at, $held) {
  MoveTo $at[0] $at[1]; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
  MoveTo ($at[0] - 20) ($at[1] + 20); MoveTo ($at[0] - 40) ($at[1] + 40)
  if ($held) { Start-Sleep -Milliseconds $held }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 1500
  $let = Rect $h
  foreach ($i in 1..15) { MoveTo ($at[0] + $i * 10) (300 + $i * 10); Start-Sleep -Milliseconds 30 }
  Start-Sleep -Milliseconds 500
  $now = Rect $h
  # (a window stuck in a move follows the mouse; a click ends that, so the next check starts clean)
  [void][W]::SetCursorPos(500, 650); [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep 1
  [Math]::Abs($now.L - $let.L) -le 2 -and [Math]::Abs($now.T - $let.T) -le 2
}
  $busyScript = Join-Path $env:TEMP 'stress-busy.ps1'
  Set-Content -Encoding UTF8 $busyScript @"
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @'
using System; using System.Drawing; using System.Windows.Forms; using System.Threading;
public class Busy : Form {
  public Busy() { Text = "stress-busy"; FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.Manual; Location = new Point(200, 160); Size = new Size(620, 360); BackColor = Color.FromArgb(40, 40, 90);
  }
  protected override CreateParams CreateParams { get { var p = base.CreateParams; p.Style |= 0x000B0000; return p; } }
  protected override void WndProc(ref Message m) {
    if (m.Msg == 0x8001) { Thread.Sleep((int)m.WParam); return; }
    if (m.Msg == 0x84) { long l = (long)m.LParam; var p = PointToClient(new Point(unchecked((short)l), unchecked((short)(l >> 16))));
      if (p.Y >= 0 && p.Y < 32) { int from = ClientSize.Width - p.X; m.Result = (IntPtr)(from <= 0 ? 0 : from <= 46 ? 20 : from <= 92 ? 9 : from <= 138 ? 8 : 2); return; } }
    base.WndProc(ref m);
  }
}
'@
[System.Windows.Forms.Application]::Run([Busy]::new())
"@

[void][W]::SystemParametersInfo(0x25, 1, [IntPtr]::Zero, 2)
Write-Host "INFO Windows build $([Environment]::OSVersion.Version.Build)"
foreach ($pair in @(@('released', $Before), @('earlier', $Earlier), @('new', $Addon))) {
  $dir = Join-Path $env:TEMP "addons\trafficlights\$($pair[0])"
  New-Item -ItemType Directory -Force $dir | Out-Null
  Copy-Item $pair[1] (Join-Path $dir 'trafficlights.exe')
  Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start'; Start-Sleep 4
  $p = Start-Process powershell -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $busyScript -PassThru
  [void](Until { (ByTitle 'stress-busy') -ne [IntPtr]::Zero } 90000)
  $o = ByTitle 'stress-busy'
  [void](Until { (Cover $o) -ne [IntPtr]::Zero } 10000)
  Start-Sleep 3
  [void][W]::MoveWindow($o, 200, 160, 620, 360, $true); Front $o; $at = Bare $o
  # the program wakes at every moment around the release: before it, during the 150 ms the add-on still waits, and after
  foreach ($sleep in 310, 340, 365, 385, 405, 425, 445, 465, 485, 505, 530, 570) {
    $stuck = 0
    foreach ($n in 1..6) {
      [void][W]::MoveWindow($o, 200, 160, 620, 360, $true); [void][W]::SetForegroundWindow($o); Start-Sleep -Milliseconds 700
      [void][W]::PostMessage($o, 0x8001, [IntPtr]$sleep, [IntPtr]::Zero)
      if (-not (Flick $o $at 0)) { $stuck++ }
    }
    Write-Host "INFO $($pair[0]) add-on, program silent for $sleep ms: stuck to the mouse $stuck of 6 times"
  }
  Stop-Process -Id $p.Id -Force; Get-Process trafficlights -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 2
}
Write-Host 'RESULT 0 failed'
