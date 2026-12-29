# Traffic Lights tried on a real Windows desktop, as a person would use it: the circles are found by their colour on screen, the
# pointer is moved to them and the button pressed, and the window is asked what happened. Pictures go into the log as text.
param([string]$App = 'publish/rustyfiles.exe', [string]$Addon = 'addon/trafficlights.exe')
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
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool r);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint value, IntPtr data, uint how);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
  [StructLayout(LayoutKind.Sequential)] public struct P { public int X, Y; }
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref P p);
  [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h, int id);
  [DllImport("user32.dll")] public static extern uint GetDlgItemInt(IntPtr h, int id, IntPtr ok, bool signed);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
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
$script:failed = 0
function Check($what, $ok) { if ($ok) { Write-Host "PASS $what" } else { Write-Host "FAIL $what"; $script:failed++ } }
function Grab {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $img = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($img); $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); $g.Dispose()
  $img
}
function Picture($name) {
  $img = Grab
  $top = $img.Clone((New-Object System.Drawing.Rectangle 0, 0, $img.Width, 90), $img.PixelFormat)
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
  for ($y = $r.T; $y -lt $r.B; $y++) {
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
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
  for ($i = 1; $i -le 12; $i++) { MoveTo ($x - $i * 6) ($y + $i * 7); Start-Sleep -Milliseconds 20 }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 600
  $now = Rect $h
  $moved = [Math]::Abs($now.L - $was.L) -gt 30 -or [Math]::Abs($now.T - $was.T) -gt 30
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
  $with = @(& $column)
  [void][W]::PostMessage([W]::FindWindow('rustyfiles.TrafficLights', [NullString]::Value), 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 2
  $without = @(& $column)
  $script:lights = Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start' -PassThru; Start-Sleep 4
  # (the column is painted next to clear, which can round a light colour down by one)
  $channels = { param($c) 0, 2, 4 | ForEach-Object { [Convert]::ToInt32($c.Substring($_, 2), 16) } }
  $bad = @(0..($with.Count - 1) | Where-Object { $a = @(& $channels $with[$_]); $b = @(& $channels $without[$_]); (0..2 | Where-Object { [Math]::Abs($a[$_] - $b[$_]) -gt 2 }).Count -gt 0 })
  $mid = [int]($with.Count / 2)
  Write-Host "INFO $name outer column at x=$x, rows changed by the cover: $($bad.Count) of $($with.Count), middle row $($with[$mid]) with and $($without[$mid]) without, rows $(($bad | ForEach-Object { "$_=$($with[$_])/$($without[$_])" }) -join ' ')"
  Write-Host "INFO $name outer column without the add-on: $($without -join ' ')"
  Check "$name cover leaves the window's outer edge as it was" ($bad.Count -eq 0)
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
  $behind = 0; $moves = 30
  for ($i = 1; $i -le $moves; $i++) {
    MoveTo ($x + $i * 8) ($y + $i * 4)
    Start-Sleep -Milliseconds 15
    $w = Rect $h; $c = Rect $o
    if ([Math]::Abs($c.L - $w.L - $dx) -gt 2 -or [Math]::Abs($c.T - $w.T - $dy) -gt 2) { $behind++ }
  }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 500
  Write-Host "INFO $name dragged $($w.L - $was.L) px, cover behind in $behind of $moves looks"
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
function Click($x, $y) {
  [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 400
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 80; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 1500
}
function Front($h) { if ([W]::IsIconic($h)) { [void][W]::ShowWindow($h, 9) }; [void][W]::SetForegroundWindow($h); Start-Sleep 3 }

# one program: the circles stand in its corner, close together and in order; only they take a click; each does its job
function Try-Program($name, $process, $side) {
  $h = MainWindow $process
  if ($h -eq [IntPtr]::Zero) { Check "$name opened a window" $false; return }
  Front $h
  Write-Host ("INFO $name window style {0:X8} frame {1}" -f [W]::GetWindowLong($h, -16), ((Frame $h | ForEach-Object { "$($_.L),$($_.T),$($_.Rt),$($_.B)" })))
  Picture $name
  $d = Dots $h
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
        @('between the corner and the first circle', ($d.red[0] - $inward * 12), $d.red[1]))) {
      Front $h
      Check "$name is dragged $($spot[0])" (Pull $h $spot[1] $spot[2])
    }
    Front $h
    $d = Dots $h
  } else {
    Check "$name no line or box beside the circles" ((Seam $name $h) -eq 0)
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
    foreach ($spot in @(
        @('between two circles', [int](($d.red[0] + $d.green[0]) / 2), $d.red[1]),
        @('just under a circle', $d.green[0], ($d.green[1] + 11)))) {
      $d = Dots $h
      Check "$name is dragged $($spot[0])" (Pull $h $spot[1] $spot[2])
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

# the add-on where it would be installed, so that it finds the `look.json` rustyfiles keeps two folders up
$root = Join-Path $env:TEMP 'addons'
$dir = Join-Path $root 'trafficlights/test'
New-Item -ItemType Directory -Force $dir | Out-Null
Copy-Item $Addon (Join-Path $dir 'trafficlights.exe')
$lights = Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start' -PassThru
# as on a person's PC: a window being dragged moves with the mouse (a server moves only its outline until it is let go of)
[void][W]::SystemParametersInfo(0x25, 1, [IntPtr]::Zero, 2)
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Write-Host "INFO screen $($screen.Width)x$($screen.Height)"
Write-Host "INFO Windows build $([Environment]::OSVersion.Version.Build)"

Start-Process notepad; Start-Sleep 8
Try-Program 'notepad' 'notepad' 'right'
Stop-Process -Name notepad -Force -ErrorAction SilentlyContinue

$chrome = "$env:ProgramFiles/Google/Chrome/Application/chrome.exe"
foreach ($case in @(@('chrome-english', 'en-US', 'right'), @('chrome-hebrew', 'he', 'left'))) {
  Start-Process $chrome -ArgumentList "--lang=$($case[1])", '--no-first-run', '--no-default-browser-check', "--user-data-dir=$env:TEMP/$($case[0])", '--window-position=60,0', '--window-size=900,600', 'about:blank'
  Start-Sleep 12
  Try-Program $case[0] 'chrome' $case[2]
  Stop-Process -Name chrome -Force -ErrorAction SilentlyContinue; Start-Sleep 3
}

foreach ($case in @(@('rustyfiles-english', 'en', 'right'), @('rustyfiles-hebrew', 'he-IL', 'left'))) {
  $config = Join-Path $env:TEMP $case[0]
  New-Item -ItemType Directory -Force $config | Out-Null
  Set-Content (Join-Path $config 'settings.toml') "language = `"$($case[1])`""
  Set-Content (Join-Path $root 'look.json') "{ `"version`": 1, `"language`": `"$($case[1])`" }"
  $env:RUSTYFILES_CONFIG_DIR = $config
  Start-Process (Resolve-Path $App) -ArgumentList 'C:\Windows'
  Start-Sleep 20
  Try-Program $case[0] 'rustyfiles' $case[2]
  Stop-Process -Name rustyfiles -Force -ErrorAction SilentlyContinue; Start-Sleep 3
}

# for comparison, the version before this one dragged the same way (its failures are shown and not counted)
if (-not $lights.HasExited) { Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--uninstall' -Wait; Start-Sleep 2 }
$before = Join-Path $env:TEMP 'before'
Invoke-WebRequest 'https://github.com/Rknzx/RkRustyFiles/releases/download/addon-trafficlights-v0.1.5/trafficlights-0.1.5-x64.zip' -OutFile "$before.zip"
Expand-Archive "$before.zip" $before -Force
$old = Start-Process (Join-Path $before 'trafficlights.exe') -ArgumentList '--start' -PassThru
Start-Process notepad; Start-Sleep 8
$h = MainWindow 'notepad'; Front $h
$counted = $script:failed
Drag 'INFO-ONLY version 0.1.5 notepad' $h
$script:failed = $counted
Stop-Process -Name notepad -Force -ErrorAction SilentlyContinue
Stop-Process -Id $old.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 2

# ---- the add-on's window, as Open shows it

function Window($class) { [W]::FindWindow($class, [NullString]::Value) }
function Running { (Window 'rustyfiles.TrafficLights') -ne [IntPtr]::Zero }
function Settings { Window 'rustyfiles.TrafficLights.Settings' }
function Chosen($name) { (Get-ItemProperty 'HKCU:\Software\rustyfiles\TrafficLights' -ErrorAction SilentlyContinue).$name }
function AtSignIn { (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -ErrorAction SilentlyContinue).'rustyfiles Traffic Lights' }
function OpenAddon { Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--theme', 'light', '--lang', 'en' -PassThru; Start-Sleep 3 }
# a place inside the window (px at 100 %) is clicked
function Press($x, $y) { $p = New-Object W+P; [void][W]::ClientToScreen((Settings), [ref]$p); Click ($p.X + $x) ($p.Y + $y) }
$switch = @(377, 117); $reset = @(85, 353)
function Swatch($row, $i) { @((124 + $i * 31), (193 + $row * 50)) }
function Pick($row, $i) { $p = Swatch $row $i; Press $p[0] $p[1] }
# the colour window is looked at, and its OK pressed
function Answer($box, $name) {
  [void][W]::SetCursorPos(40, 600); Start-Sleep -Milliseconds 300
  $r = Frame $box; $img = Grab
  $part = $img.Clone((New-Object System.Drawing.Rectangle ([Math]::Max(0, $r.L)), ([Math]::Max(0, $r.T)), ([Math]::Min($img.Width - [Math]::Max(0, $r.L), $r.Rt - $r.L)), ([Math]::Min($img.Height - [Math]::Max(0, $r.T), $r.B - $r.T))), $img.PixelFormat)
  $m = New-Object System.IO.MemoryStream
  $part.Save($m, [System.Drawing.Imaging.ImageFormat]::Png)
  Write-Host "PICTURE $name $([Convert]::ToBase64String($m.ToArray()))"
  Write-Host "INFO $name boxes say $([W]::GetDlgItemInt($box, 706, [IntPtr]::Zero, $false)), $([W]::GetDlgItemInt($box, 707, [IntPtr]::Zero, $false)), $([W]::GetDlgItemInt($box, 708, [IntPtr]::Zero, $false))"
  $ok = Rect ([W]::GetDlgItem($box, 1))
  Click ([int](($ok.L + $ok.Rt) / 2)) ([int](($ok.T + $ok.B) / 2))
  Check "$name closes the colour window" (-not [W]::IsWindow($box))
  Write-Host "INFO $name kept $('{0:x6}' -f [int](Chosen 'Maximise'))"
}
function ColourAt($p) {
  [void][W]::SetCursorPos(40, 600); Start-Sleep -Milliseconds 500
  $img = Grab; $c = $img.GetPixel($p[0], $p[1]); $img.Dispose()
  '{0:x2}{1:x2}{2:x2}' -f $c.R, $c.G, $c.B
}
function Shot($name) {
  [void][W]::SetCursorPos(40, 600); Start-Sleep -Milliseconds 400
  $r = Frame (Settings); $img = Grab
  $part = $img.Clone((New-Object System.Drawing.Rectangle $r.L, $r.T, ($r.Rt - $r.L), ($r.B - $r.T)), $img.PixelFormat)
  $m = New-Object System.IO.MemoryStream
  $part.Save($m, [System.Drawing.Imaging.ImageFormat]::Png)
  Write-Host "PICTURE $name $([Convert]::ToBase64String($m.ToArray()))"
}
# (rustyfiles' renderer may round a channel by one)
function Near($got, $want) {
  -not (0, 2, 4 | Where-Object { [Math]::Abs([Convert]::ToInt32($got.Substring($_, 2), 16) - [Convert]::ToInt32($want.Substring($_, 2), 16)) -gt 3 })
}
# both places that draw circles show one colour
function Both($what, $mine, $theirs, $want) {
  $a = ColourAt $mine; $b = ColourAt $theirs
  Write-Host "INFO $what notepad $a, rustyfiles $b, wanted $want"
  Check "$what in another program" (Near $a $want)
  Check "$what in rustyfiles" (Near $b $want)
}

Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--uninstall' -Wait; Start-Sleep 2
$env:RUSTYFILES_CONFIG_DIR = Join-Path $env:TEMP 'rustyfiles-english'
Start-Process (Resolve-Path $App) -ArgumentList 'C:\Windows'
Start-Sleep 20
$rusty = MainWindow 'rustyfiles'; Front $rusty

$first = OpenAddon
Check 'Open shows the window' ((Settings) -ne [IntPtr]::Zero -and [W]::IsWindowVisible((Settings)))
Check 'and turns nothing on by itself' (-not (Running) -and -not (AtSignIn))
Shot 'window-off'
# the window's own background, and its title bar beside the title
function At($x, $y) { $p = New-Object W+P; [void][W]::ClientToScreen((Settings), [ref]$p); ColourAt @(($p.X + $x), ($p.Y + $y)) }
function Back { At 8 8 }
function Bar { $f = Frame (Settings); ColourAt @([int](($f.L + $f.Rt) / 2), ($f.T + 8)) }
$darkSwitch = @(377, 353)
# the outermost pixel in the middle of each side
function Edges {
  $f = Frame (Settings); $x = [int](($f.L + $f.Rt) / 2); $y = [int](($f.T + $f.B) / 2)
  @(@($f.L, $y), @(($f.Rt - 1), $y), @($x, $f.T), @($x, ($f.B - 1))) | ForEach-Object { ColourAt $_ }
}
function NoLine($when) {
  $edges = @(Edges)
  Write-Host "INFO edges $when (left right top bottom): $($edges -join ' ')"
  Check "no light line around the window $when" (@($edges | Where-Object { $_ -ne '000000' }).Count -eq 0)
}
NoLine 'when first opened'
# for comparison, the version with Windows' own frame on this same desktop (shown, not counted)
[void][W]::PostMessage((Settings), 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 1
$framed = Join-Path $env:TEMP 'framed'
Invoke-WebRequest 'https://github.com/Rknzx/RkRustyFiles/releases/download/addon-trafficlights-v0.2.1/trafficlights-0.2.1-x64.zip' -OutFile "$framed.zip"
Expand-Archive "$framed.zip" $framed -Force
$old = Start-Process (Join-Path $framed 'trafficlights.exe') -PassThru; Start-Sleep 3
Write-Host "INFO INFO-ONLY version 0.2.1 edges (left right top bottom): $(@(Edges) -join ' ')"
Stop-Process -Id $old.Id -Force; Start-Sleep 1
$first = OpenAddon
# moved by its own top bar
$f = Frame (Settings)
MoveTo ($f.L + 100) ($f.T + 14); Start-Sleep -Milliseconds 300
[W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 200
for ($i = 1; $i -le 20; $i++) { MoveTo ($f.L + 100 + $i * 6) ($f.T + 14 + $i * 3); Start-Sleep -Milliseconds 20 }
[W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 500
$g = Frame (Settings)
Write-Host "INFO window moved $($g.L - $f.L), $($g.T - $f.T)"
Check 'the window is moved by its top bar' (($g.L - $f.L) -gt 90 -and ($g.T - $f.T) -gt 40)
[void][W]::MoveWindow((Settings), $f.L, $f.T, $f.Rt - $f.L, $f.B - $f.T, $true); Start-Sleep 1
Press 397 16; Start-Sleep 1
Check 'its cross closes the window' ((Settings) -eq [IntPtr]::Zero)
$first = OpenAddon
Write-Host "INFO as first opened: background $(Back), title bar $(Bar)"
Check 'the window is black when first opened' ((Back) -eq '000000')
Check 'and so is its title bar' ((Bar) -eq '000000')
Press $darkSwitch[0] $darkSwitch[1]; Start-Sleep 1
Write-Host "INFO switched to light: background $(Back), title bar $(Bar)"
Check 'the dark mode switch turns it white' ((Back) -eq 'ffffff')
Check 'and the title bar with it' ((Bar) -eq 'ffffff')
Shot 'window-light'
[void][W]::PostMessage((Settings), 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 1
$first = OpenAddon
Check 'opened again it is still light' ((Back) -eq 'ffffff')
Press $darkSwitch[0] $darkSwitch[1]; Start-Sleep 1
Check 'and black again when switched back' ((Back) -eq '000000' -and (Bar) -eq '000000')
NoLine 'switched back to dark'
Check 'the mode is kept' ((Chosen 'Dark') -eq 1)
Press $switch[0] $switch[1]; Start-Sleep 2
Check 'the switch turns the circles on' (Running)
Check 'and on again at sign-in' ((AtSignIn) -like '*--start*')
Start-Sleep 1
Check 'nothing is laid over the window, which draws its own close circle' ((Cover (Settings)) -eq [IntPtr]::Zero)
$circle = At 402 16
Write-Host "INFO the window's own close circle is $circle"
Check 'in the close colour' (Near $circle 'ff5f57')
$r = Dots $rusty
Check 'rustyfiles shows them without being touched' ($r.red -and $r.green -and $r.yellow)

# (beside the window, and clear of the circles of rustyfiles at the right end)
Start-Process notepad; Start-Sleep 8; $note = MainWindow 'notepad'
[void][W]::MoveWindow($note, 0, 0, 600, 160, $true); Front $note
$n = Dots $note
Check 'another program shows them' ($n.red -and $n.green -and $n.yellow)
if ($r.red -and $r.green -and $r.yellow -and $n.red -and $n.green -and $n.yellow) {
  Pick 0 5; Start-Sleep 1
  Check 'the close colour is kept' ((Chosen 'Close') -eq 0x0a84ff)
  Both 'a blue close circle' $n.red $r.red '0a84ff'
  Pick 1 6; Pick 2 7; Start-Sleep 1
  Both 'a purple size circle' $n.green $r.green 'bf5af2'
  Both 'a grey hide circle' $n.yellow $r.yellow '8e8e93'
  Shot 'window-colours'
  Picture 'colours'

  # any other colour, from Windows' own colour window, used as a person uses it: (1) one of its basic colours is clicked
  Pick 1 8; Start-Sleep 2
  $box = [W]::FindWindow('#32770', 'Color')
  Check 'the last place opens the colour window' ($box -ne [IntPtr]::Zero)
  if ($box -ne [IntPtr]::Zero) {
    $grid = Rect ([W]::GetDlgItem($box, 720))
    Click ([int]($grid.L + ($grid.Rt - $grid.L) / 16)) ([int]($grid.T + ($grid.B - $grid.T) / 12))
    Answer $box 'picker-basic'
    Check 'a basic colour from the colour window is kept' ((Chosen 'Maximise') -eq 0xff8080)
    Both 'a size circle in a basic colour' $n.green $r.green 'ff8080'
  }
  # (2) numbers are typed into its Red, Green and Blue boxes
  Pick 1 8; Start-Sleep 2
  $box = [W]::FindWindow('#32770', 'Color')
  if ($box -ne [IntPtr]::Zero) {
    foreach ($field in @(@(706, '18'), @(707, '52'), @(708, '86'))) {
      $e = Rect ([W]::GetDlgItem($box, $field[0]))
      Click ([int](($e.L + $e.Rt) / 2)) ([int](($e.T + $e.B) / 2))
      [System.Windows.Forms.SendKeys]::SendWait("{END}{BACKSPACE 3}$($field[1])"); Start-Sleep -Milliseconds 500
    }
    Answer $box 'picker-typed'
    Check 'a typed colour is kept' ((Chosen 'Maximise') -eq 0x123456)
    Both 'a size circle in a typed colour' $n.green $r.green '123456'
    Shot 'window-own-colour'
  }
  Press $reset[0] $reset[1]; Start-Sleep 1
  Check 'reset puts the plain colours back' ((Chosen 'Close') -eq 0xff5f57 -and (Chosen 'Maximise') -eq 0x28c840 -and (Chosen 'Minimise') -eq 0xfebc2e)
  Both 'red again' $n.red $r.red 'ff5f57'
  Both 'green again' $n.green $r.green '28c840'
  Pick 0 6; Start-Sleep 1
}

$again = OpenAddon
Check 'opening it again shows no second window' (@([W]::Top() | Where-Object { [W]::Class($_) -eq 'rustyfiles.TrafficLights.Settings' }).Count -eq 1)
# the window has a red circle of its own, or here the colour just chosen: it closes the window, and the circles stay on
$f = Frame (Settings)
Click ($f.Rt - 18) ($f.T + 15); Start-Sleep 2
Check 'its close circle closes the window' ((Settings) -eq [IntPtr]::Zero)
Check 'and the circles stay on' (Running)
Stop-Process -Name notepad -Force -ErrorAction SilentlyContinue

# a copy from before an update still draws the circles when the new one is opened: the new one takes its place
Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--uninstall' -Wait; Start-Sleep 2
Start-Process notepad; Start-Sleep 8; $note = MainWindow 'notepad'
$run = Start-Process (Join-Path $before 'trafficlights.exe') -ArgumentList '--start' -PassThru
Start-Sleep 4
$first = OpenAddon; Start-Sleep 3
Check 'opening the new version ends the old one' $run.HasExited
$name = New-Object System.Text.StringBuilder 64; [void][W]::GetWindowText((Window 'rustyfiles.TrafficLights'), $name, 64)
Write-Host "INFO running version $name"
$version = (Select-String -Path "$PSScriptRoot/../Cargo.toml" -Pattern '^version = "(.+)"').Matches[0].Groups[1].Value
Check 'and the new one is running' ((Running) -and "$name" -eq $version)
[void][W]::PostMessage((Settings), 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 1
Front $note
$d = Dots $note
Check 'with the new order showing' ($d.red -and $d.green -and $d.yellow -and $d.yellow[0] -lt $d.green[0])
Stop-Process -Name notepad -Force -ErrorAction SilentlyContinue

if (Running) {
  $id = 0; [void][W]::GetWindowThreadProcessId((Window 'rustyfiles.TrafficLights'), [ref]$id)
  $p = Get-Process -Id $id; $seconds = $p.CPU; $handles = $p.HandleCount
  Start-Sleep 20
  $p = Get-Process -Id $id
  Write-Host "INFO memory $([int]($p.WorkingSet64 / 1MB)) MB, handles $handles then $($p.HandleCount), processor seconds in 20 quiet seconds: $([Math]::Round($p.CPU - $seconds, 2))"
}

# switched off from the window: rustyfiles has its ordinary buttons again; and on once more, straight away
Front $rusty
$first = OpenAddon
Shot 'window-on-again'
Press $switch[0] $switch[1]; Start-Sleep 2
Check 'the switch turns the circles off' (-not (Running))
Check 'and no longer at sign-in' (-not (AtSignIn))
$d = Dots $rusty
Check 'rustyfiles has its ordinary buttons again, without being touched' (-not $d.red -and -not $d.green -and -not $d.yellow)
Picture 'rustyfiles-after'
Press $switch[0] $switch[1]; Press $switch[0] $switch[1]; Press $switch[0] $switch[1]; Start-Sleep 2
Check 'switched on, off and on in a row, they are on' (Running)

Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--uninstall' -Wait
Start-Sleep 3
Check 'uninstall stops it' (-not (Running))
Check 'and closes its window' ((Settings) -eq [IntPtr]::Zero)
Check 'and leaves nothing behind' (-not (AtSignIn) -and -not (Test-Path 'HKCU:\Software\rustyfiles\TrafficLights'))
Stop-Process -Name rustyfiles -Force -ErrorAction SilentlyContinue

Write-Host "RESULT $($script:failed) failed"
if ($script:failed) { exit 1 }
