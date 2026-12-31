# Does a click inside a window ever leave its cover behind it, even for a moment?
param([string]$Addon)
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
Get-Process notepad, trafficlights -ErrorAction SilentlyContinue | Stop-Process -Force
Write-Host "RESULT $script:failed failed"
