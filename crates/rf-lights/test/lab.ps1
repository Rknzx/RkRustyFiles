# Does a click inside a window ever leave its cover behind it, even for a moment?
param([string]$Addon, [string]$Rustyfiles)
. "$PSScriptRoot/common.ps1"
Add-Type @'
using System; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading;
public static class Watch {
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
  [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
  [DllImport("gdi32.dll")] static extern uint GetPixel(IntPtr dc, int x, int y);
  static Thread order, look; static volatile bool stop;
  public static double OverMs; public static long OverTimes; static Thread over;
  // the cover of `a` above `b` while `b` lies above `a`: the circles of a window shown on the one that came over it
  public static void StartOver(IntPtr a, IntPtr cover, IntPtr b) {
    stop = false; OverMs = 0; OverTimes = 0;
    over = new Thread(() => {
      var clock = Stopwatch.StartNew(); double since = -1;
      while (!stop) {
        bool bad = IsWindowVisible(cover) && Above(a, b) && Above(b, cover);
        var now = clock.Elapsed.TotalMilliseconds;
        if (bad) { if (since < 0) { since = now; OverTimes++; } OverMs = Math.Max(OverMs, now - since); }
        else since = -1;
        Thread.Yield();
      }
    });
    over.Start();
  }
  public static void StopOver() { stop = true; over.Join(); }
  public static bool Higher(IntPtr lower, IntPtr upper) { return Above(lower, upper); }
  public static long Samples, Under, Hidden, Looks, Bare; public static double LongestMs, Times;
  static bool Above(IntPtr target, IntPtr cover) { for (var h = GetWindow(target, 3); h != IntPtr.Zero; h = GetWindow(h, 3)) if (h == cover) return true; return false; }
  public static void Start(IntPtr target, IntPtr cover, int x, int y) {
    stop = false; Samples = Under = Hidden = Looks = Bare = 0; LongestMs = 0; Times = 0;
    order = new Thread(() => {
      var clock = Stopwatch.StartNew(); double since = -1;
      while (!stop) {
        bool above = Above(target, cover), shown = IsWindowVisible(cover);
        Samples++; if (!above) Under++; if (!shown) Hidden++;
        var now = clock.Elapsed.TotalMilliseconds;
        if (!above || !shown) { if (since < 0) { since = now; Times++; } }
        else if (since >= 0) { LongestMs = Math.Max(LongestMs, now - since); since = -1; }
        Thread.Yield();
      }
    });
    look = new Thread(() => {
      var dc = GetDC(IntPtr.Zero); uint first = GetPixel(dc, x, y);
      while (!stop) { Looks++; if (GetPixel(dc, x, y) != first) Bare++; }
      ReleaseDC(IntPtr.Zero, dc);
    });
    order.Priority = ThreadPriority.AboveNormal; order.Start(); look.Start();
  }
  public static void Stop() { stop = true; order.Join(); look.Join(); }
}
'@
$dir = Join-Path $env:TEMP 'addons\trafficlights\lab'
New-Item -ItemType Directory -Force $dir | Out-Null
Copy-Item $Addon (Join-Path $dir 'trafficlights.exe')
[void][W]::SystemParametersInfo(0x25, 1, [IntPtr]::Zero, 2)
Write-Host "INFO Windows build $([Environment]::OSVersion.Version.Build)"
Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start'; Start-Sleep 4

$buttons = @{ left = @(2, 4); middle = @(0x20, 0x40); right = @(8, 16) }
function Click($which) {
  [W]::mouse_event($buttons[$which][0], 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 70
  [W]::mouse_event($buttons[$which][1], 0, 0, 0, [UIntPtr]::Zero)
}
# clicks at a point of a window, watching its cover all the while
function Try-Clicks($name, $h, $x, $y, $which, $times = 12, [scriptblock]$between = {}) {
  [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 700
  $o = Cover $h
  if ($o -eq [IntPtr]::Zero) { Check "$name has a cover" $false; return }
  $r = Rect $o; $d = Dots $h
  [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 500
  if (-not $d.red) { Check "$name shows a red circle" $false; return }
  [Watch]::Start($h, $o, $d.red[0], $d.red[1])
  Start-Sleep -Milliseconds 200
  foreach ($n in 1..$times) { Click $which; Start-Sleep -Milliseconds 250; & $between; Start-Sleep -Milliseconds 250 }
  [Watch]::Stop()
  Write-Host "INFO $name, $times $which clicks: cover behind its window or hidden $([Watch]::Times) times (longest $([Math]::Round([Watch]::LongestMs, 1)) ms), $([Watch]::Under)+$([Watch]::Hidden) of $([Watch]::Samples) looks at the order; circle not on screen in $([Watch]::Bare) of $([Watch]::Looks) looks at the pixel; same cover after: $((Cover $h) -eq $o)"
  Check "$name, $which clicks: the cover never leaves the top of its window" ([Watch]::Under -eq 0 -and [Watch]::Hidden -eq 0 -and [Watch]::Bare -eq 0)
}

$n = Start-Process notepad -PassThru; Start-Sleep 4
$note = MainWindow 'notepad'
[void][W]::MoveWindow($note, 100, 80, 700, 500, $true); Front $note; Start-Sleep 2
foreach ($which in 'left', 'middle') { Try-Clicks 'notepad' $note 400 400 $which }
Try-Clicks 'notepad, right clicks' $note 400 400 'right' 6 { [W]::keybd_event(27, 0, 0, [UIntPtr]::Zero); [W]::keybd_event(27, 0, 2, [UIntPtr]::Zero) }
[void][W]::ShowWindow($note, 3); Start-Sleep 2
foreach ($which in 'left', 'middle') { Try-Clicks 'notepad maximised' $note 400 400 $which }
[void][W]::ShowWindow($note, 6); Start-Sleep 1

$chrome = "${env:ProgramFiles}\Google\Chrome\Application\chrome.exe"
if (Test-Path $chrome) {
  $profile = Join-Path $env:TEMP 'chrome-lab'
  Start-Process $chrome -ArgumentList "--user-data-dir=$profile", '--no-first-run', '--no-default-browser-check', '--lang=he', '--start-maximized', 'data:text/html,<body style="margin:0;background:%23111"><a href="about:blank" style="display:block;height:100vh"></a>'
  for ($i = 0; $i -lt 60 -and (MainWindow 'chrome') -eq [IntPtr]::Zero; $i++) { Start-Sleep 1 }
  Start-Sleep 8
  $c = MainWindow 'chrome'; Front $c; Start-Sleep 3
  Picture 'chrome-before' $c
  Try-Clicks 'chrome maximised' $c 700 500 'middle' 8
  Try-Clicks 'chrome maximised' $c 700 500 'left' 4
  Get-Process chrome -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 2
} else { Write-Host 'INFO no Chrome here' }

# a click that brings a window forward from behind another
[void][W]::ShowWindow($note, 9); [void][W]::MoveWindow($note, 100, 80, 600, 450, $true)
$n2 = Start-Process notepad -PassThru; Start-Sleep 4
$other = [IntPtr]::Zero
foreach ($o in [W]::Top()) { $id = 0; [void][W]::GetWindowThreadProcessId($o, [ref]$id); if ($id -eq $n2.Id -and [W]::IsWindowVisible($o) -and [W]::Class($o) -eq 'Notepad') { $other = $o } }
[void][W]::MoveWindow($other, 420, 160, 600, 450, $true); Start-Sleep 2
foreach ($pair in @(@($note, 'first', 130, 420, 900, 300), @($other, 'second', 900, 300, 130, 420))) {
  $h = $pair[0]
  # (the other window is clicked first, so that this one lies behind it)
  [void][W]::SetCursorPos($pair[4], $pair[5]); Start-Sleep -Milliseconds 300; Click 'left'; Start-Sleep 2
  Try-Clicks "the $($pair[1]) notepad, brought forward by the click" $h $pair[2] $pair[3] 'left' 1
}
# ---- what a lifted cover must not do ----
function Down { [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 70; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero) }
function Place($h, $x, $y, $w, $ht) { [void][W]::MoveWindow($h, $x, $y, $w, $ht, $true) }
function Move-Pointer($x, $y) { [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 600 }
$NOSIZE_NOMOVE_NOACTIVATE = 0x13
$a = $note; $b = $other
function Arrange {
  [void][W]::SetWindowPos($b, [IntPtr](-2), 0, 0, 0, 0, $NOSIZE_NOMOVE_NOACTIVATE)
  Place $a 100 100 600 450; Place $b 480 60 480 450
  Front $b; Front $a
}
# B reaches over A's buttons, not A over B's; a point on A clear of B, and one on B clear of A
$onA = @(200, 300); $onB = @(850, 300)

Arrange; Move-Pointer $onA[0] $onA[1]
$ca = Cover $a
Check 'the window in front has its cover above all under the pointer' (([W]::GetWindowLong($ca, -20) -band 8) -ne 0)

# the pointer goes over the window behind, then a click raises it over the first one's buttons
[void][W]::SetCursorPos($onB[0], $onB[1]); Start-Sleep -Milliseconds 400
[Watch]::StartOver($a, $ca, $b); Start-Sleep -Milliseconds 100; Down; Start-Sleep 1; [Watch]::StopOver()
Write-Host "INFO a click on the window behind: the first one's circles stayed on it $([Watch]::OverTimes) times (longest $([Math]::Round([Watch]::OverMs, 1)) ms)"
Check "clicked forward, a window is not left with the other one's circles on it" ([Watch]::OverMs -le 1)
Check 'and the circles it covers are under it' ([Watch]::Higher($ca, $b))

# switched to from outside, as by Alt+Tab or the Dock, with the pointer still on the first
foreach ($n in 1..4) {
  Arrange; Move-Pointer $onA[0] $onA[1]; $ca = Cover $a
  [Watch]::StartOver($a, $ca, $b); Start-Sleep -Milliseconds 100; [void][W]::SetForegroundWindow($b); Start-Sleep 1; [Watch]::StopOver()
  Write-Host "INFO switch $n from outside: the first one's circles stayed on the new window $([Watch]::OverTimes) times (longest $([Math]::Round([Watch]::OverMs, 1)) ms); B now on top: $([Watch]::Higher($a, $b))"
  Check "switched to from outside ($n), the first one's circles leave it within 50 ms" ([Watch]::Higher($a, $b) -and [Watch]::OverMs -le 50)
}
# and switched to with the pointer off both, onto a window whose buttons the other one covered
foreach ($n in 1..4) {
  Arrange; Front $b; Move-Pointer 990 700
  $ca = Cover $a
  [Watch]::Start($a, $ca, 2, 2); Start-Sleep -Milliseconds 100; [void][W]::SetForegroundWindow($a); Start-Sleep 1; [Watch]::Stop()
  Write-Host "INFO switch $n to a covered window: it lay over its own cover $([Watch]::Times) times (longest $([Math]::Round([Watch]::LongestMs, 1)) ms)"
  Check "a covered window switched to ($n) does not lie over its cover for a frame" ([Watch]::LongestMs -le 16 -and [Watch]::Higher($a, $ca))
}

# an always-on-top window over the buttons, shown without taking the focus
Arrange; Move-Pointer $onA[0] $onA[1]; $ca = Cover $a
[Watch]::StartOver($a, $ca, $b); Start-Sleep -Milliseconds 100
[void][W]::SetWindowPos($b, [IntPtr](-1), 0, 0, 0, 0, $NOSIZE_NOMOVE_NOACTIVATE); Start-Sleep 1; [Watch]::StopOver()
Write-Host "INFO an always-on-top window put over the buttons: circles above it $([Watch]::OverTimes) times (longest $([Math]::Round([Watch]::OverMs, 1)) ms)"
Check 'an always-on-top window over the buttons is over the circles' ([Watch]::Higher($ca, $b) -and [Watch]::OverMs -le 50)
Move-Pointer $onB[0] $onB[1]; Move-Pointer $onA[0] $onA[1]
Check 'and stays over them when the pointer comes and goes' ([Watch]::Higher($ca, $b))
[void][W]::SetWindowPos($b, [IntPtr](-2), 0, 0, 0, 0, $NOSIZE_NOMOVE_NOACTIVATE)

# the window's own dialog over its buttons
Arrange; Place $b 500 500 300 200; Front $a
[W]::keybd_event(0x11, 0, 0, [UIntPtr]::Zero); [W]::keybd_event(0x4F, 0, 0, [UIntPtr]::Zero); [W]::keybd_event(0x4F, 0, 2, [UIntPtr]::Zero); [W]::keybd_event(0x11, 0, 2, [UIntPtr]::Zero)
Start-Sleep 3
$dialog = [W]::GetForegroundWindow()
if ($dialog -ne $a -and [W]::Class($dialog) -eq '#32770') {
  Place $dialog 300 80 500 380; Start-Sleep -Milliseconds 500
  $ca = Cover $a
  foreach ($at in @(@(550, 300), @(150, 300), @(550, 300))) {
    Move-Pointer $at[0] $at[1]
    Check "its own dialog stays over the circles (pointer at $($at[0]),$($at[1]))" ($ca -eq [IntPtr]::Zero -or [Watch]::Higher($ca, $dialog))
  }
  [W]::keybd_event(27, 0, 0, [UIntPtr]::Zero); [W]::keybd_event(27, 0, 2, [UIntPtr]::Zero); Start-Sleep 1
} else { Check 'the dialog opened' $false }

# a window that is always on top, clicked
Arrange; [void][W]::SetWindowPos($a, [IntPtr](-1), 0, 0, 0, 0, $NOSIZE_NOMOVE_NOACTIVATE); Start-Sleep 1
foreach ($which in 'left', 'middle') { Try-Clicks 'notepad always on top' $a $onA[0] $onA[1] $which 8 }
[void][W]::SetWindowPos($a, [IntPtr](-2), 0, 0, 0, 0, $NOSIZE_NOMOVE_NOACTIVATE)

# the pointer gone elsewhere, the cover is an ordinary window again, right above its own
Arrange; Move-Pointer 990 700; $ca = Cover $a
Check 'the pointer gone, the cover is an ordinary window right above its own' (([W]::GetWindowLong($ca, -20) -band 8) -eq 0 -and [Watch]::Higher($a, $ca))
Get-Process notepad -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 2

# ---- with rustyfiles and its Dock running ----
if ($Rustyfiles) {
  $rf = Start-Process $Rustyfiles -PassThru; Start-Sleep 25
  $img = Grab; $m = New-Object System.IO.MemoryStream; $img.Save($m, [System.Drawing.Imaging.ImageFormat]::Png); Write-Host "PICTURE with-rustyfiles $([Convert]::ToBase64String($m.ToArray()))"
  $ids = @(Get-Process rustyfiles* -ErrorAction SilentlyContinue | ForEach-Object Id)
  foreach ($h in [W]::Top()) {
    $id = 0; [void][W]::GetWindowThreadProcessId($h, [ref]$id)
    if ($ids -notcontains $id -or -not [W]::IsWindowVisible($h)) { continue }
    $r = Rect $h
    Write-Host "INFO rustyfiles window $([W]::Class($h)) $($r.L),$($r.T) $($r.Rt - $r.L)x$($r.B - $r.T) exstyle $('{0:x8}' -f [W]::GetWindowLong($h, -20))"
  }
  $p = Start-Process notepad -PassThru; Start-Sleep 4; $note = MainWindow 'notepad'
  [void][W]::ShowWindow($note, 3); Front $note; Start-Sleep 2
  foreach ($which in 'left', 'middle') { Try-Clicks 'with the Dock, notepad maximised' $note 400 400 $which 6 }
  [void][W]::ShowWindow($note, 6)
  if (Test-Path $chrome) {
    Start-Process $chrome -ArgumentList "--user-data-dir=$profile", '--no-first-run', '--no-default-browser-check', '--lang=he', '--start-maximized', 'data:text/html,<body style="margin:0;background:%23111"><a href="about:blank" style="display:block;height:100vh"></a>'
    for ($i = 0; $i -lt 60 -and (MainWindow 'chrome') -eq [IntPtr]::Zero; $i++) { Start-Sleep 1 }
    Start-Sleep 8
    $c = MainWindow 'chrome'; Front $c; Start-Sleep 3
    Try-Clicks 'with the Dock, chrome maximised' $c 700 500 'middle' 8
    Try-Clicks 'with the Dock, chrome maximised' $c 700 500 'left' 4
  }
  Get-Process chrome, notepad, rustyfiles* -ErrorAction SilentlyContinue | Stop-Process -Force
}
Get-Process notepad, trafficlights -ErrorAction SilentlyContinue | Stop-Process -Force
Write-Host "RESULT $script:failed failed"
