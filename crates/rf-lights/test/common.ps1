# What the tests of Traffic Lights on a real desktop share: the window calls, the looks at the screen and the hands on the mouse.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class W {
  public delegate bool Each(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
  [DllImport("user32.dll")] public static extern bool EnumWindows(Each f, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr h, out int id);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [StructLayout(LayoutKind.Sequential)] public struct Mon { public int size; public R monitor, work; public int flags; }
  [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
  [DllImport("user32.dll")] public static extern bool GetMonitorInfo(IntPtr monitor, ref Mon info);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool r);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(P p);
  [StructLayout(LayoutKind.Sequential)] public struct Gui { public int size, flags; public IntPtr a, b, c, d, e, f; public int l, t, r, u; }
  [DllImport("user32.dll")] public static extern bool GetGUIThreadInfo(int thread, ref Gui i);
  [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint what);
  [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint f, UIntPtr e);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetGuiResources(IntPtr process, uint kind);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr GetProp(IntPtr h, string name);
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint value, IntPtr data, uint how);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out int v, int s);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
  [StructLayout(LayoutKind.Sequential)] public struct P { public int X, Y; }
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref P p);
  [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h, int id);
  [DllImport("user32.dll")] public static extern uint GetDlgItemInt(IntPtr h, int id, IntPtr ok, bool signed);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out R r, int n);
  public static List<IntPtr> Top() { var all = new List<IntPtr>(); EnumWindows((h, l) => { all.Add(h); return true; }, IntPtr.Zero); return all; }
  public static string Class(IntPtr h) { var s = new StringBuilder(128); GetClassName(h, s, 128); return s.ToString(); }
  // the middle of the pixels of one colour inside an area of a picture; null when there are fewer than twenty
  public static int[] Find(int[] pixels, int wide, int tall, int x0, int y0, int x1, int y1, int r, int g, int bl) {
    long sx = 0, sy = 0, n = 0;
    for (int y = Math.Max(0, y0); y < Math.Min(tall, y1); y++)
      for (int x = Math.Max(0, x0); x < Math.Min(wide, x1); x++) {
        int c = pixels[y * wide + x];
        if (Math.Abs(((c >> 16) & 255) - r) <= 3 && Math.Abs(((c >> 8) & 255) - g) <= 3 && Math.Abs((c & 255) - bl) <= 3) { sx += x; sy += y; n++; }
      }
    return n < 20 ? null : new int[] { (int)(sx / n), (int)(sy / n), (int)n };
  }
}
'@
# Watches the order of the windows without a break, to catch what lasts less than a frame.
Add-Type @'
using System; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading;
public static class Watch {
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  static Thread thread; static volatile bool stop;
  public static long Times; public static double LongestMs;
  // whether `upper` lies above `lower`
  public static bool Higher(IntPtr lower, IntPtr upper) { for (var h = GetWindow(lower, 3); h != IntPtr.Zero; h = GetWindow(h, 3)) if (h == upper) return true; return false; }
  static void Run(Func<bool> wrong) {
    stop = false; Times = 0; LongestMs = 0;
    thread = new Thread(() => {
      var clock = Stopwatch.StartNew(); double since = -1;
      while (!stop) {
        bool bad = wrong(); var now = clock.Elapsed.TotalMilliseconds;
        if (bad) { if (since < 0) { since = now; Times++; } LongestMs = Math.Max(LongestMs, now - since); }
        else since = -1;
        Thread.Yield();
      }
    });
    thread.Priority = ThreadPriority.AboveNormal; thread.Start(); Thread.Sleep(100);
  }
  // a window lying over its own cover, or its cover gone
  public static void Bare(IntPtr target, IntPtr cover) { Run(() => !IsWindowVisible(cover) || !Higher(target, cover)); }
  // the cover of `a` above `b` while `b` lies above `a`: one window's circles on another that came over it
  public static void Left(IntPtr a, IntPtr cover, IntPtr b) { Run(() => IsWindowVisible(cover) && Higher(a, b) && Higher(b, cover)); }
  public static void Stop() { Thread.Sleep(100); stop = true; thread.Join(); }
}
'@
$script:failed = 0
function Check($what, $ok) { if ($ok) { Write-Host "PASS $what" } else { Write-Host "FAIL $what"; $script:failed++ } }
function Grab {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $img = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($img); $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); $g.Dispose()
  $img
}
function Picture($name, $h = [IntPtr]::Zero) {
  $img = Grab
  # (the top of the screen, or the top of one window)
  $part = New-Object System.Drawing.Rectangle 0, 0, $img.Width, 90
  if ($h -ne [IntPtr]::Zero) {
    $f = Frame $h
    $part = [System.Drawing.Rectangle]::Intersect((New-Object System.Drawing.Rectangle ($f.L - 10), ($f.T - 10), ($f.Rt - $f.L + 20), 90), (New-Object System.Drawing.Rectangle 0, 0, $img.Width, $img.Height))
  }
  $top = $img.Clone($part, $img.PixelFormat)
  $m = New-Object System.IO.MemoryStream
  $top.Save($m, [System.Drawing.Imaging.ImageFormat]::Png)
  Write-Host "PICTURE $name $([Convert]::ToBase64String($m.ToArray()))"
}
function Frame($h) { $r = New-Object W+R; [void][W]::DwmGetWindowAttribute($h, 9, [ref]$r, 16); $r }
# the program's main window: the largest visible one its processes have
function MainWindow($process) {
  $best = [IntPtr]::Zero; $size = 0
  $ids = @(Get-Process $process -ErrorAction SilentlyContinue | ForEach-Object Id)
  foreach ($h in [W]::Top()) {
    $id = 0; [void][W]::GetWindowThreadProcessId($h, [ref]$id)
    if ($ids -notcontains $id -or -not [W]::IsWindowVisible($h)) { continue }
    $r = Frame $h; $a = ($r.Rt - $r.L) * ($r.B - $r.T)
    if ($a -gt $size) { $best = $h; $size = $a }
  }
  $best
}
$colours = @{ red = @(255, 95, 87); yellow = @(254, 188, 46); green = @(40, 200, 64) }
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
function Rect($h) { $r = New-Object W+R; [void][W]::GetWindowRect($h, [ref]$r); $r }
# the add-on's cover over a window's buttons
function Cover($h) {
  $f = Frame $h
  foreach ($o in [W]::Top()) {
    if ([W]::Class($o) -ne 'rustyfiles.TrafficLight' -or -not [W]::IsWindowVisible($o)) { continue }
    $r = Rect $o
    if ([Math]::Abs($r.T - $f.T) -le 2 -and $r.L -ge $f.L - 2 -and $r.Rt -le $f.Rt + 2) { return $o }
  }
  [IntPtr]::Zero
}
# how many rows of the cover's inner edge differ from the title bar just beside it: a line or a box that shows
function Seam($name, $h) {
  [void][W]::SetCursorPos(500, 600); Start-Sleep -Milliseconds 100
  $o = Cover $h
  if ($o -eq [IntPtr]::Zero) { return -1 }
  $r = Rect $o; $f = Frame $h
  $left = ($r.L + $r.Rt) -lt ($f.L + $f.Rt)
  $inside = if ($left) { $r.Rt - 1 } else { $r.L }
  $outside = if ($left) { $r.Rt + 2 } else { $r.L - 3 }
  $img = Grab; $bad = @()
  # (not the rows of the window's own border, a pixel at 100 % and two at 150 %: nothing is painted there, so what differs along
  # them is the window itself)
  $thin = [int][Math]::Ceiling([W]::GetDpiForWindow($h) / 96)
  for ($y = $r.T + $thin; $y -lt $r.B; $y++) {
    $a = $img.GetPixel($inside, $y); $b = $img.GetPixel($outside, $y)
    if ([Math]::Abs($a.R - $b.R) + [Math]::Abs($a.G - $b.G) + [Math]::Abs($a.B - $b.B) -gt 9) { $bad += "$($y - $r.T)=$($a.R),$($a.G),$($a.B)/$($b.R),$($b.G),$($b.B)" }
  }
  $img.Dispose()
  Write-Host "INFO $name cover $($r.Rt - $r.L)x$($r.B - $r.T), rows unlike the bar beside it: $($bad.Count) $(($bad | Select-Object -First 4) -join ' ')"
  $bad.Count
}
# the mouse moved as a mouse moves it (a window being dragged takes no notice of the pointer merely being put somewhere)
function MoveTo($x, $y) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  [W]::mouse_event(0x8001, [int][Math]::Ceiling($x * 65535 / ($b.Width - 1)), [int][Math]::Ceiling($y * 65535 / ($b.Height - 1)), 0, [UIntPtr]::Zero)
}
function Grip($f, $fromEdge, $atLeft) {
  if ($fromEdge -eq 0) { [int](($f.L + $f.Rt) / 2) } elseif ($atLeft) { $f.L + $fromEdge } else { $f.Rt - $fromEdge }
}
# pressed at a point and pulled: whether the window came along (it is put back afterwards)
function Pull($h, $x, $y) {
  $was = Rect $h; $zoomed = [W]::IsZoomed($h)
  MoveTo $x $y; Start-Sleep -Milliseconds 300
  # (for the record again: what was pressed, the cover or the window beneath it)
  $at = New-Object W+P; $at.X = $x; $at.Y = $y
  $pressed = [W]::Class([W]::GetAncestor([W]::WindowFromPoint($at), 2))
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
  # (toward the middle of the screen: pulled into its side edge a window snaps there, and reads as not having moved)
  $toward = if ($x -lt [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width / 2) { 1 } else { -1 }
  for ($i = 1; $i -le 12; $i++) { MoveTo ($x + $toward * $i * 6) ($y + $i * 7); Start-Sleep -Milliseconds 20 }
  # (for the record, when a pull does not take: whether the window had begun to move by the time it was let go of)
  $gui = New-Object W+Gui; $gui.size = [System.Runtime.InteropServices.Marshal]::SizeOf($gui); $id = 0
  [void][W]::GetGUIThreadInfo([W]::GetWindowThreadProcessId($h, [ref]$id), [ref]$gui)
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 600
  # (a slow program, Explorer on Server 2022 now and then, may still be working through the move: put back under it, the
  # window would be moved again by what is left of it)
  $later = New-Object W+Gui; $later.size = $gui.size; $thread = [W]::GetWindowThreadProcessId($h, [ref]$id)
  for ($i = 0; $i -lt 50 -and [W]::GetGUIThreadInfo($thread, [ref]$later) -and ($later.flags -band 2); $i++) { Start-Sleep -Milliseconds 100 }
  if ($i) { Write-Host "INFO still moving 600 ms after the pull was let go of, and for $($i * 100) ms more" }
  $now = Rect $h
  $moved = [Math]::Abs($now.L - $was.L) -gt 30 -or [Math]::Abs($now.T - $was.T) -gt 30
  if (-not $moved) { $o = Cover $h; $c = Rect $o; Write-Host "INFO a pull at $x,$y did not move the window: in a move when let go: $(($gui.flags -band 2) -ne 0), in front: $([W]::GetForegroundWindow() -eq $h), pressed on $pressed, window $($was.L),$($was.T),$($was.Rt),$($was.B), cover $($c.L),$($c.T),$($c.Rt),$($c.B)" }
  if ($zoomed) { [void][W]::ShowWindow($h, 3) } else { [void][W]::ShowWindow($h, 9); [void][W]::MoveWindow($h, $was.L, $was.T, $was.Rt - $was.L, $was.B - $was.T, $true) }
  Start-Sleep 2
  $moved
}
function DoubleClick($x, $y) {
  [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 700
  foreach ($n in 1, 2) { [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 30; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60 }
  Start-Sleep -Milliseconds 1500
}
# the window's outermost column beside the circles is as it is with the add-on off: a border down the window's edge runs on
function Edge($name, $h) {
  Front $h
  # (away from the screen's edges, where a window shows its border)
  $was = Rect $h; $zoomed = [W]::IsZoomed($h)
  if ($zoomed) { [void][W]::ShowWindow($h, 9) }
  [void][W]::MoveWindow($h, 100, 60, 700, 500, $true); [void][W]::SetCursorPos(500, 700); Start-Sleep 3
  $o = Cover $h
  if ($o -eq [IntPtr]::Zero) { Check "$name has a cover to look at" $false; return }
  $r = Rect $o; $f = Frame $h
  $x = if (($r.L + $r.Rt) -lt ($f.L + $f.Rt)) { $f.L } else { $f.Rt - 1 }
  $column = { $img = Grab; for ($y = $r.T; $y -lt $r.B; $y++) { $p = $img.GetPixel($x, $y); '{0:x2}{1:x2}{2:x2}' -f $p.R, $p.G, $p.B }; $img.Dispose() }
  # (and the cover's top row, where nothing is painted)
  $row = { $img = Grab; for ($c = $r.L; $c -lt $r.Rt; $c++) { $p = $img.GetPixel($c, $r.T); '{0:x2}{1:x2}{2:x2}' -f $p.R, $p.G, $p.B }; $img.Dispose() }
  $with = @(& $column); $withTop = @(& $row)
  [void][W]::PostMessage([W]::FindWindow('rustyfiles.TrafficLights', [NullString]::Value), 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 2
  $without = @(& $column); $withoutTop = @(& $row)
  $script:lights = Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start' -PassThru; Start-Sleep 4
  # (the column is painted next to clear, which can round a light colour down by one)
  $channels = { param($c) 0, 2, 4 | ForEach-Object { [Convert]::ToInt32($c.Substring($_, 2), 16) } }
  $differ = { param($one, $two) @(0..($one.Count - 1) | Where-Object { $a = @(& $channels $one[$_]); $b = @(& $channels $two[$_]); (0..2 | Where-Object { [Math]::Abs($a[$_] - $b[$_]) -gt 2 }).Count -gt 0 }) }
  $bad = @(& $differ $with $without); $badTop = @(& $differ $withTop $withoutTop)
  $mid = [int]($with.Count / 2)
  Write-Host "INFO $name outer column at x=$x, rows changed by the cover: $($bad.Count) of $($with.Count), middle row $($with[$mid]) with and $($without[$mid]) without, rows $(($bad | ForEach-Object { "$_=$($with[$_])/$($without[$_])" }) -join ' ')"
  Write-Host "INFO $name outer column without the add-on: $($without -join ' ')"
  Check "$name cover leaves the window's outer edge as it was" ($bad.Count -eq 0)
  Write-Host "INFO $name top row, places changed by the cover: $($badTop.Count) of $($withTop.Count) $(($badTop | Select-Object -First 6 | ForEach-Object { "$_=$($withTop[$_])/$($withoutTop[$_])" }) -join ' ')"
  Check "$name cover leaves the window's top row as it was" ($badTop.Count -eq 0)
  if ($zoomed) { [void][W]::ShowWindow($h, 3) } else { [void][W]::MoveWindow($h, $was.L, $was.T, $was.Rt - $was.L, $was.B - $was.T, $true) }
  Start-Sleep 2
}
# the window is taken by its title bar and moved, and the cover is looked at right after each step
function Drag($name, $h, $fromEdge = 0, $atLeft = $false) {
  $o = Cover $h
  if ($o -eq [IntPtr]::Zero) { Check "$name has a cover to drag" $false; return }
  $f = Frame $h; $was = Rect $h; $w = $was; $c = Rect $o
  $x = Grip $f $fromEdge $atLeft; $y = $f.T + 12
  $dx = $c.L - $w.L; $dy = $c.T - $w.T
  MoveTo $x $y; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 200
  $behind = 0; $moves = 30; $when = @()
  for ($i = 1; $i -le $moves; $i++) {
    MoveTo ($x + $i * 8) ($y + $i * 4)
    Start-Sleep -Milliseconds 15
    $w = Rect $h; $c = Rect $o
    if ([Math]::Abs($c.L - $w.L - $dx) -gt 2 -or [Math]::Abs($c.T - $w.T - $dy) -gt 2) { $behind++; $when += "$i by $($c.L - $w.L - $dx),$($c.T - $w.T - $dy)" }
  }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 500
  Write-Host "INFO $name dragged $($w.L - $was.L) px, cover behind in $behind of $moves looks $(if ($behind) { "($($when -join '; '))" })"
  Check "$name window was dragged" (($w.L - $was.L) -gt 100)
  Check "$name cover stays with the window while dragged" ($behind -le 2)
  [void][W]::MoveWindow($h, $was.L, $was.T, $was.Rt - $was.L, $was.B - $was.T, $true); Start-Sleep 2
}
# a maximised window pulled loose by its title bar shrinks and follows the mouse, and the cover with it
function Unstick($name, $h, $fromEdge = 0, $atLeft = $false) {
  $was = Rect $h
  [void][W]::ShowWindow($h, 3); Start-Sleep 3
  $o = Cover $h
  if ($o -eq [IntPtr]::Zero) { Check "$name maximised has a cover" $false; return }
  $f = Frame $h; $x = Grip $f $fromEdge $atLeft; $y = $f.T + 12
  MoveTo $x $y; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 200
  $behind = 0
  for ($i = 1; $i -le 30; $i++) {
    MoveTo ($x + $i * 4) ($y + $i * 8)
    Start-Sleep -Milliseconds 15
    # (the first few steps are the window letting go)
    if ($i -le 5) { continue }
    $f = Frame $h; $c = Rect $o
    # (the cover reaches the window's edge on the side the buttons are on, and its top)
    $gap = [Math]::Min([Math]::Abs($f.Rt - $c.Rt), [Math]::Abs($c.L - $f.L))
    if ($gap -gt 2 -or [Math]::Abs($c.T - $f.T) -gt 2) { $behind++ }
  }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 500
  Check "$name is pulled loose from maximised" (-not [W]::IsZoomed($h))
  Write-Host "INFO $name pulled loose, cover behind in $behind of 25 looks"
  Check "$name cover stays with a window pulled loose" ($behind -le 2)
  [void][W]::MoveWindow($h, $was.L, $was.T, $was.Rt - $was.L, $was.B - $was.T, $true); Start-Sleep 2
}
# where Windows draws its title bar buttons: the pixels there unlike the bare bar beside them (`$b`: DWM's word of the place,
# from the left top of the window when it was `$wide` px wide: the buttons stay with the right edge). `$upTo` ends the look
# short of that screen column.
function Marks($h, $b, $wide, $upTo = 0) {
  $w = Rect $h; $img = Grab; $n = 0
  $left = $w.Rt - $wide + $b.L; $right = $w.Rt - $wide + $b.Rt - 4
  if ($upTo) { $right = [Math]::Min($right, $upTo) }
  $bar = $img.GetPixel(($left - 12), ($w.T + [int](($b.T + $b.B) / 2)))
  for ($y = $w.T + $b.T + 4; $y -lt $w.T + $b.B - 4; $y++) {
    for ($x = $left + 4; $x -lt $right; $x++) {
      $p = $img.GetPixel($x, $y)
      if (([Math]::Abs($p.R - $bar.R) + [Math]::Abs($p.G - $bar.G) + [Math]::Abs($p.B - $bar.B)) -gt 90) { $n++ }
    }
  }
  $img.Dispose(); $n
}
# whether a window has its title bar buttons and no note that they were switched off
function Whole($h) { ([W]::GetWindowLong($h, -16) -band 0x80000) -ne 0 -and [W]::GetProp($h, 'rustyfiles.TrafficLights.NoButtons') -eq [IntPtr]::Zero }
# pressed at a point, pulled a little and still held
function Hold($x, $y, $dx, $dy) {
  MoveTo $x $y; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 200
  for ($i = 1; $i -le 10; $i++) { MoveTo ($x + $i * $dx) ($y + $i * $dy); Start-Sleep -Milliseconds 20 }
  Start-Sleep -Milliseconds 500
}
function LetGo { [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 700 }
# what lies under the circles while a window is dragged or resized: the cover is taken away mid-move and the place looked at.
# (`$own`: the program draws its buttons itself, which cannot be switched off: its cover must then stay whole instead)
function Under($name, $h, $own = $false) {
  Front $h
  [void][W]::MoveWindow($h, 100, 80, 700, 420, $true); [void][W]::SetCursorPos(500, 700); Start-Sleep 2
  $b = New-Object W+R; [void][W]::DwmGetWindowAttribute($h, 5, [ref]$b, 16)
  $o = Cover $h
  if ($o -eq [IntPtr]::Zero) { Check "$name has a cover to look under" $false; return }
  $tag = $name -replace ' ', '-'
  $wide = (Rect $h).Rt - (Rect $h).L
  [void][W]::ShowWindow($o, 0); Start-Sleep -Milliseconds 500
  $rest = Marks $h $b $wide
  [void][W]::ShowWindow($o, 4); Start-Sleep 1
  Write-Host "INFO $name at rest, under the cover: $rest marks"
  Check "$name (control) Windows' buttons are seen under the cover at rest" ($rest -gt 20)
  foreach ($case in @('dragged', 'resized')) {
    # (how far the last circle stands from the right edge: looked for now, as finding it moves the pointer, and a window held by
    # the button would come along)
    $beside = 0
    if ($own) { $d = Dots $h; if ($d.yellow) { $beside = (Frame $h).Rt - $d.yellow[0] } }
    $f = Frame $h
    if ($case -eq 'dragged') { Hold ([int](($f.L + $f.Rt) / 2)) ($f.T + 12) 8 4 } else { Hold ($f.Rt + 3) ($f.T + 200) 6 0 }
    Picture "$tag-$case" $h
    if ($own) {
      $seen = if ($beside) { Marks $h $b $wide ((Frame $h).Rt - $beside - 12) } else { -1 }
      $whole = Whole $h
    } else {
      [void][W]::ShowWindow($o, 0); Start-Sleep -Milliseconds 500
      $held = Marks $h $b $wide
      Picture "$tag-$case-no-cover" $h
      [void][W]::ShowWindow($o, 4); Start-Sleep -Milliseconds 200
    }
    LetGo
    $now = Frame $h
    Check "$name was $case" (($now.L -ne $f.L) -or ($now.Rt -ne $f.Rt))
    if ($own) {
      Write-Host "INFO $name held while $case, beside the circles: $seen marks"
      Check "$name keeps a whole cover over its own buttons while $case" ($whole -and $seen -eq 0)
    } else {
      Write-Host "INFO $name held while $case, under the cover: $held marks; the window went from $($f.L),$($f.T),$($f.Rt) to $($now.L),$($now.T),$($now.Rt)"
      Check "$name has no old button under the circles while $case" ($held -eq 0)
    }
    Check "$name has its buttons back after being $case" (Whole $h)
    Start-Sleep 1
  }
  [void][W]::ShowWindow($o, 0); [void][W]::SetCursorPos(500, 700); Start-Sleep -Milliseconds 500
  $after = Marks $h $b $wide
  [void][W]::ShowWindow($o, 4); Start-Sleep 1
  Write-Host "INFO $name after both, under the cover: $after marks"
  Check "$name draws Windows' buttons again under the cover" ($after -gt 20)
}
function Click($x, $y) {
  [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 400
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 80; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 1500
}
function Pixel($x, $y) { $img = Grab; $c = $img.GetPixel($x, $y); $img.Dispose(); @([int]$c.R, [int]$c.G, [int]$c.B) }
function Apart($a, $b) { [Math]::Abs($a[0] - $b[0]) + [Math]::Abs($a[1] - $b[1]) + [Math]::Abs($a[2] - $b[2]) }
# whether something is drawn in the middle of a circle: a pixel there unlike the circle near its top
function HasSign($at) {
  $ring = Pixel $at[0] ($at[1] - 4)
  foreach ($dx in -1, 0, 1) { foreach ($dy in -1, 0, 1) { if ((Apart (Pixel ($at[0] + $dx) ($at[1] + $dy)) $ring) -gt 60) { return $true } } }
  $false
}
function Front($h) { if ([W]::IsIconic($h)) { [void][W]::ShowWindow($h, 9) }; [void][W]::SetForegroundWindow($h); Start-Sleep 3 }

# one program: the circles stand in its corner, close together and in order; only they take a click; each does its job
function Try-Program($name, $process, $side, $h = [IntPtr]::Zero) {
  if ($h -eq [IntPtr]::Zero) { $h = MainWindow $process }
  if ($h -eq [IntPtr]::Zero) { Check "$name opened a window" $false; return }
  Front $h
  Write-Host ("INFO $name window style {0:X8} frame {1}" -f [W]::GetWindowLong($h, -16), ((Frame $h | ForEach-Object { "$($_.L),$($_.T),$($_.Rt),$($_.B)" })))
  Picture $name $h
  $d = Dots $h
  $f = Frame $h; $b = New-Object W+R; [void][W]::DwmGetWindowAttribute($h, 5, [ref]$b, 16); $w = Rect $h
  Write-Host "INFO $name circles red $($d.red -join ','), green $($d.green -join ','), yellow $($d.yellow -join ','); Windows says its buttons are at $($b.L),$($b.T),$($b.Rt),$($b.B) of a window at $($w.L),$($w.T),$($w.Rt),$($w.B), extended style $('{0:X8}' -f [W]::GetWindowLong($h, -20))"
  $all = $d.red -and $d.yellow -and $d.green
  Check "$name shows three circles" $all
  if (-not $all) { return }
  $r = Frame $h; $mid = ($r.L + $r.Rt) / 2
  $left = $d.red[0] -lt $mid
  Check "$name circles are on the $side" ($left -eq ($side -eq 'left'))
  $inward = if ($left) { 1 } else { -1 }
  Check "$name order is close, size, hide from the corner (red, green, yellow)" ((($d.green[0] - $d.red[0]) * $inward -gt 0) -and (($d.yellow[0] - $d.green[0]) * $inward -gt 0))
  Check "$name circles are close together" ([Math]::Abs($d.yellow[0] - $d.red[0]) -le 60)
  Check "$name circles are level" (([Math]::Abs($d.green[1] - $d.red[1]) -le 2) -and ([Math]::Abs($d.yellow[1] - $d.red[1]) -le 2))

  if ($process -eq 'rustyfiles') {
    Check "$name draws its own circles, with nothing laid over it" ((Cover $h) -eq [IntPtr]::Zero)
    # (everything round the circles moves the window, as the rest of the title bar does)
    foreach ($spot in @(
        @('between two circles', [int](($d.red[0] + $d.green[0]) / 2), $d.red[1]),
        @('just under a circle', $d.green[0], ($d.green[1] + 11)),
        @('just past the last circle', ($d.yellow[0] + $inward * 9), $d.yellow[1]),
        # (10 px in from the corner: the outermost 8 are the window's resize border)
        @('between the corner and the first circle', ($d.red[0] - $inward * 8), $d.red[1]))) {
      Front $h
      Check "$name is dragged $($spot[0])" (Pull $h $spot[1] $spot[2])
    }
    Front $h
    $d = Dots $h
    # (the pointer on the three: each shows its sign, as on the add-on's)
    [void][W]::SetCursorPos($d.green[0], ($d.green[1] + 3)); Start-Sleep -Milliseconds 700
    foreach ($c in 'red', 'green', 'yellow') { Check "$name the $c circle shows its sign while the pointer is on the circles" (HasSign $d[$c]) }
    [void][W]::SetCursorPos(500, 600); Start-Sleep -Milliseconds 700
    foreach ($c in 'red', 'green', 'yellow') { Check "$name the $c circle is plain with the pointer away" (-not (HasSign $d[$c])) }
  } else {
    Check "$name no line or box beside the circles" ((Seam $name $h) -eq 0)
    # (Windows 11's File Explorer draws its own buttons)
    if ($process -in 'notepad', 'explorer') { Under $name $h ($process -eq 'explorer' -and [Environment]::OSVersion.Version.Build -ge 22000); Front $h }
    Drag $name $h
    Front $h
    Unstick $name $h
    Front $h
    # (the empty part of the cover, where the buttons were, moves the window like the rest of the title bar)
    $d = Dots $h; $f = Frame $h
    $past = $d.yellow[0] + $inward * 40
    $fromEdge = if ($left) { $past - $f.L } else { $f.Rt - $past }
    Drag "$name by the cover" $h $fromEdge $left
    Front $h
    Unstick "$name by the cover" $h $fromEdge $left
    Front $h
    foreach ($spot in 'between two circles', 'just under a circle') {
      # (where the circles are now: aimed from an earlier look, a window that had moved since was missed altogether)
      $d = Dots $h
      $at = if ($spot -eq 'between two circles') { @([int](($d.red[0] + $d.green[0]) / 2), $d.red[1]) } else { @($d.green[0], ($d.green[1] + 11)) }
      Check "$name is dragged $spot" (Pull $h $at[0] $at[1])
      Front $h
    }
    $d = Dots $h
    $was = [W]::IsZoomed($h)
    DoubleClick ($d.yellow[0] + $inward * 40) $d.yellow[1]
    Check "$name a double click on the cover's empty part maximises" ([W]::IsZoomed($h) -ne $was)
    Start-Sleep 2; Front $h
    $d = Dots $h
    if ($d.yellow) { DoubleClick ($d.yellow[0] + $inward * 40) $d.yellow[1]; Check "$name a second double click puts it back" ([W]::IsZoomed($h) -eq $was) }
    if ([W]::IsZoomed($h) -ne $was) { [void][W]::ShowWindow($h, 9) }
    Edge $name $h
    Front $h
    # (the desktop is clicked, so the window is no longer the one in front and its title bar changes)
    [void][W]::SetCursorPos(6, $screen.Height - 80); [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 250
    Check "$name cover follows the title bar's colour at once" ((Seam "$name in the background" $h) -eq 0)
    $d = Dots $h
    if ($d.yellow) {
      Click ($d.yellow[0] + $inward * 40) $d.yellow[1]
      Check "$name a click on the cover's empty part brings the window forward" ([W]::GetForegroundWindow() -eq $h)
    }
    Front $h
    $d = Dots $h
    if (-not ($d.red -and $d.yellow -and $d.green)) { Check "$name circles are still there after dragging" $false; return }
  }

  # a click between two circles, just off one, and where the program's own button was, must do nothing
  $zoom = [W]::IsZoomed($h)
  $beside = @(
    @('between two circles', [int](($d.red[0] + $d.green[0]) / 2), $d.red[1]),
    @('just under one', $d.green[0], ($d.green[1] + 11)),
    @('past the last one', ($d.yellow[0] + $inward * 25), $d.green[1]),
    @('where a button was', ($d.yellow[0] + $inward * 55), $d.green[1]))
  foreach ($spot in $beside) {
    Click $spot[1] $spot[2]
    $same = [W]::IsWindow($h) -and [W]::IsWindowVisible($h) -and -not [W]::IsIconic($h) -and [W]::IsZoomed($h) -eq $zoom
    Check "$name ignores a click $($spot[0]) at $($spot[1]),$($spot[2])" $same
    if (-not $same) { Front $h }
  }

  Click $d.green[0] $d.green[1]
  Check "$name green maximises or restores" ([W]::IsZoomed($h) -ne $zoom)
  Start-Sleep 2; Front $h
  $d = Dots $h
  if (-not $d.green) { Check "$name circles follow the window after resizing" $false; return }
  Check "$name circles follow the window after resizing" $true
  if ($process -ne 'rustyfiles') { Check "$name no line or box on the resized window" ((Seam "$name resized" $h) -eq 0) }
  Click $d.green[0] $d.green[1]
  Check "$name green puts it back" ([W]::IsZoomed($h) -eq $zoom)
  Start-Sleep 2; Front $h
  $d = Dots $h
  if (-not $d.yellow) { Check "$name yellow is there again" $false; return }
  Click $d.yellow[0] $d.yellow[1]
  Check "$name yellow minimises" ([W]::IsIconic($h))
  Front $h
  $d = Dots $h
  if (-not $d.red) { Check "$name circles come back after minimising" $false; return }
  Check "$name circles come back after minimising" $true
  if ($process -eq 'chrome') {
    [System.Windows.Forms.SendKeys]::SendWait('{F11}'); Start-Sleep 3
    Check "$name nothing is laid over it in full screen" ((Cover $h) -eq [IntPtr]::Zero)
    [System.Windows.Forms.SendKeys]::SendWait('{F11}'); Start-Sleep 3
    Front $h
    $d = Dots $h
    if (-not $d.red) { Check "$name circles come back after full screen" $false; return }
    Check "$name circles come back after full screen" $true
  }
  Click $d.red[0] $d.red[1]
  Start-Sleep 2
  Check "$name red closes" (-not [W]::IsWindow($h) -or -not [W]::IsWindowVisible($h))
}

