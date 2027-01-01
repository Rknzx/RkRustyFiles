# Traffic Lights under what a person's day brings, on a real Windows desktop, and ui-test.ps1 does not: other programs (File
# Explorer, the Settings app, a right-to-left window, a dialog, an administrator's window), windows over one another, opening,
# restoring, resizing and snapping, a program that hangs, many windows coming and going, an update, and a bigger screen scale.
param([string]$Addon = 'addon/trafficlights.exe', [string]$Only = '')
. "$PSScriptRoot/common.ps1"

Add-Type @'
using System; using System.ComponentModel; using System.Runtime.InteropServices; using System.Text;
// a program started as an ordinary user's, from this one that runs as administrator: its integrity level is lowered to medium
public static class Ordinary {
  [StructLayout(LayoutKind.Sequential)] struct SI { public int cb; public IntPtr r, desktop, title; public int x, y, xs, ys, xc, yc, fill, flags; public short show, r2; public IntPtr r3, hin, hout, herr; }
  [StructLayout(LayoutKind.Sequential)] struct PI { public IntPtr process, thread; public int id, tid; }
  [StructLayout(LayoutKind.Sequential)] struct Label { public IntPtr Sid; public int Attributes; }
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool OpenProcessToken(IntPtr p, uint access, out IntPtr token);
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool DuplicateTokenEx(IntPtr token, uint access, IntPtr attributes, int level, int type, out IntPtr copy);
  [DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool ConvertStringSidToSid(string s, out IntPtr sid);
  [DllImport("advapi32.dll", SetLastError=true)] static extern bool SetTokenInformation(IntPtr token, int what, ref Label label, int length);
  [DllImport("advapi32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool CreateProcessAsUser(IntPtr token, string app, StringBuilder command, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr environment, string folder, ref SI si, out PI pi);
  public static int Start(string command) {
    IntPtr token, copy, sid;
    if (!OpenProcessToken(GetCurrentProcess(), 0x02000000, out token)) throw new Win32Exception();
    if (!DuplicateTokenEx(token, 0x02000000, IntPtr.Zero, 2, 1, out copy)) throw new Win32Exception();
    if (!ConvertStringSidToSid("S-1-16-8192", out sid)) throw new Win32Exception();
    var label = new Label { Sid = sid, Attributes = 0x20 };
    if (!SetTokenInformation(copy, 25, ref label, Marshal.SizeOf(label) + 12)) throw new Win32Exception();
    var si = new SI(); si.cb = Marshal.SizeOf(si); PI pi;
    if (!CreateProcessAsUser(copy, null, new StringBuilder(command), IntPtr.Zero, IntPtr.Zero, false, 0, IntPtr.Zero, null, ref si, out pi)) throw new Win32Exception();
    return pi.id;
  }
}
// the screen's resolution, for a try at a bigger scale
public static class Display {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)] public struct Mode {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string device; public short spec, driver, size, extra; public int fields, x, y, orientation, fixedOutput; public short colour, duplex, yresolution, tt, collate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string form; public short logPixels; public int bits, width, height, flags, frequency, icm, intent, media, dither, r1, r2, panWidth, panHeight; }
  [DllImport("user32.dll", CharSet=CharSet.Ansi)] static extern bool EnumDisplaySettings(string device, int n, ref Mode mode);
  [DllImport("user32.dll", CharSet=CharSet.Ansi)] static extern int ChangeDisplaySettings(ref Mode mode, int flags);
  public static bool Set(int width, int height) {
    var mode = new Mode(); mode.size = (short)Marshal.SizeOf(mode);
    for (int i = 0; EnumDisplaySettings(null, i, ref mode); i++)
      if (mode.width == width && mode.height == height && mode.bits == 32) return ChangeDisplaySettings(ref mode, 0) == 0;
    return false;
  }
}
'@

# the add-on installed as rustyfiles installs it: a folder per version, and which one is installed beside them
$version = (Select-String -Path "$PSScriptRoot/../Cargo.toml" -Pattern '^version = "(.+)"').Matches[0].Groups[1].Value
$root = Join-Path $env:TEMP 'addons'
$installs = Join-Path $root 'trafficlights'
$dir = Join-Path $installs $version
New-Item -ItemType Directory -Force $dir | Out-Null
Copy-Item $Addon (Join-Path $dir 'trafficlights.exe')
function Installed($v) { Set-Content (Join-Path $installs 'installed.json') "{ `"version`": `"$v`", `"exe`": `"trafficlights.exe`" }" }
Installed $version

function Running { [W]::FindWindow('rustyfiles.TrafficLights', [NullString]::Value) }
function Start-Lights { $script:lights = Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start' -PassThru; Start-Sleep 4 }
function Stop-Lights {
  if ((Running) -ne [IntPtr]::Zero) { [void][W]::PostMessage((Running), 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
  Start-Sleep 2
  Get-Process trafficlights -ErrorAction SilentlyContinue | Stop-Process -Force
}
# how long until something holds, in ms; -1 when it never did
function Until([scriptblock]$what, $limit = 5000) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  while ($clock.ElapsedMilliseconds -lt $limit) { if (& $what) { return [int]$clock.ElapsedMilliseconds }; Start-Sleep -Milliseconds 5 }
  -1
}
function ByTitle($title) { [W]::FindWindow([NullString]::Value, $title) }
function ByClass($class) { foreach ($o in [W]::Top()) { if ([W]::Class($o) -eq $class -and [W]::IsWindowVisible($o)) { return $o } }; [IntPtr]::Zero }
function OfProcess($id) {
  foreach ($o in [W]::Top()) { $owner = 0; [void][W]::GetWindowThreadProcessId($o, [ref]$owner); if ($owner -eq $id -and [W]::IsWindowVisible($o) -and [W]::Class($o) -notlike '*IME*') { return $o } }
  [IntPtr]::Zero
}
# the cover where it belongs: at the window's top, and at one of its sides
function Sits($h) {
  $o = Cover $h
  if ($o -eq [IntPtr]::Zero) { return $false }
  $r = Rect $o; $f = Frame $h
  [Math]::Abs($r.T - $f.T) -le 2 -and ([Math]::Abs($r.Rt - $f.Rt) -le 2 -or [Math]::Abs($r.L - $f.L) -le 2)
}
function ClassAt($x, $y) { $p = New-Object W+P; $p.X = $x; $p.Y = $y; [W]::Class([W]::GetAncestor([W]::WindowFromPoint($p), 2)) }
function At($x, $y) { $p = New-Object W+P; $p.X = $x; $p.Y = $y; [W]::GetAncestor([W]::WindowFromPoint($p), 2) }
function Key($code) { [W]::keybd_event($code, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 40; [W]::keybd_event($code, 0, 2, [UIntPtr]::Zero) }
function RightClick($x, $y) {
  [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 300
  [W]::mouse_event(8, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60; [W]::mouse_event(16, 0, 0, 0, [UIntPtr]::Zero)
}
function Notepad($x = 100, $y = 100, $w = 600, $ht = 400) {
  $p = Start-Process notepad -PassThru
  [void](Until { (OfProcess $p.Id) -ne [IntPtr]::Zero } 20000)
  $o = OfProcess $p.Id
  [void][W]::MoveWindow($o, $x, $y, $w, $ht, $true); Front $o
  @{ process = $p; window = $o }
}
# a window of our own, of a given kind, in a program of its own
$formScript = Join-Path $env:TEMP 'stress-form.ps1'
Set-Content -Encoding UTF8 $formScript @'
param($title, $kind)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
if ($kind -eq 'churn') {
  foreach ($n in 1..150) {
    $f = New-Object System.Windows.Forms.Form; $f.Text = "churn $n"; $f.StartPosition = 'Manual'; $f.Location = New-Object System.Drawing.Point (100 + $n % 20 * 10), 150
    $f.Show(); $until = [DateTime]::Now.AddMilliseconds(200); while ([DateTime]::Now -lt $until) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10 }
    $f.Close(); $f.Dispose()
  }
  return
}
if ($kind -eq 'deaf') {
  # a window that takes no notice of being asked to move, as a Store app's and some games' and tools' do not
  Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition 'public class Deaf : System.Windows.Forms.Form { protected override void WndProc(ref System.Windows.Forms.Message m) { if (m.Msg == 0x112 && ((int)m.WParam & 0xFFF0) == 0xF010) return; base.WndProc(ref m); } }'
  $f = New-Object Deaf
} elseif ($kind -eq 'raising') {
  # a window that raises itself at every press of a mouse button, as Chrome's does
  Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition 'public class Raising : System.Windows.Forms.Form { [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SetWindowPos(System.IntPtr h, System.IntPtr after, int x, int y, int cx, int cy, uint flags); protected override void WndProc(ref System.Windows.Forms.Message m) { if (m.Msg == 0x201 || m.Msg == 0x204 || m.Msg == 0x207) SetWindowPos(Handle, System.IntPtr.Zero, 0, 0, 0, 0, 0x13); base.WndProc(ref m); } }'
  $f = New-Object Raising
} else { $f = New-Object System.Windows.Forms.Form }
$f.Text = $title; $f.StartPosition = 'Manual'; $f.Location = New-Object System.Drawing.Point 160, 120; $f.Size = New-Object System.Drawing.Size 640, 420
if ($kind -eq 'topmost') { $f.TopMost = $true }
if ($kind -eq 'mirrored') { $f.RightToLeft = 'Yes'; $f.RightToLeftLayout = $true }
if ($kind -eq 'dialog') { $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false }
if ($kind -eq 'nomax') { $f.MaximizeBox = $false }
if ($kind -eq 'borderless') { $f.FormBorderStyle = 'None'; $f.WindowState = 'Maximized' }
if ($kind -eq 'hung') { $f.Add_Shown({ Start-Sleep 90 }) }
if ($kind -eq 'help') { $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false; $f.HelpButton = $true }
if ($kind -eq 'tool') { $f.FormBorderStyle = 'SizableToolWindow'; $f.Size = New-Object System.Drawing.Size 420, 300 }
if ($kind -eq 'narrow') { $f.Size = New-Object System.Drawing.Size 230, 200 }
if ($kind -eq 'long') { $f.Size = New-Object System.Drawing.Size 520, 360; $f.Text = $title + ' WWWWWWWW a title so long that it runs all the way to the buttons of the window WWWWWWWW and then some more of it' }
if ($kind -eq 'box') { $f.Dispose(); [void][System.Windows.Forms.MessageBox]::Show('A message box', $title); return }
[System.Windows.Forms.Application]::Run($f)
'@
function Open-Form($title, $kind) {
  $p = Start-Process powershell -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $formScript, $title, $kind -PassThru
  if ((Until { (ByTitle $title) -ne [IntPtr]::Zero } 60000) -lt 0) { Write-Host "INFO $title never opened" }
  Start-Sleep 3
  @{ process = $p; window = ByTitle $title }
}
function Close($it) { Stop-Process -Id $it.process.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 1 }
function Section($name, [scriptblock]$body) {
  if ($Only -and $name -notlike "*$Only*") { return }
  Write-Host "SECTION $name"
  try { & $body } catch { Check "$name ran to its end ($($_.Exception.Message), line $($_.InvocationInfo.ScriptLineNumber))" $false }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
  if ((Running) -eq [IntPtr]::Zero) { Check "$name left the add-on running" $false; Start-Lights }
}

[void][W]::SystemParametersInfo(0x25, 1, [IntPtr]::Zero, 2)
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Write-Host "INFO screen $($screen.Width)x$($screen.Height), Windows build $([Environment]::OSVersion.Version.Build), add-on $version"
Write-Host "INFO this test runs at $((whoami /groups | Select-String 'Mandatory Label') -replace '\s+', ' ')"
Start-Lights

Section 'opening, restoring and maximising' {
  $p = Start-Process notepad -PassThru
  [void](Until { (OfProcess $p.Id) -ne [IntPtr]::Zero } 20000)
  $o = OfProcess $p.Id
  $ms = Until { Sits $o } 3000
  Write-Host "INFO circles on a new window after $ms ms"
  Check 'a new window has its circles within 400 ms' ($ms -ge 0 -and $ms -le 400)
  [void][W]::MoveWindow($o, 100, 100, 600, 400, $true); Front $o
  foreach ($n in 1..3) {
    [void][W]::ShowWindow($o, 6); Start-Sleep 2
    Check "minimised, its circles are gone (round $n)" ((Cover $o) -eq [IntPtr]::Zero)
    [void][W]::ShowWindow($o, 9)
    $ms = Until { Sits $o } 3000
    Write-Host "INFO circles back after restoring after $ms ms"
    Check "restored, they are back within 400 ms (round $n)" ($ms -ge 0 -and $ms -le 400)
    Start-Sleep 1
    [void][W]::ShowWindow($o, 3)
    $ms = Until { Sits $o } 3000
    Check "maximised, they are in its corner within 200 ms (round $n)" ($ms -ge 0 -and $ms -le 200)
    Start-Sleep -Milliseconds 700
    Check "maximised, no box of another colour round them (round $n)" ((Seam 'maximised' $o) -eq 0)
    [void][W]::ShowWindow($o, 9)
    $ms = Until { Sits $o } 3000
    Check "put back, they are in its corner within 200 ms (round $n)" ($ms -ge 0 -and $ms -le 200)
    Start-Sleep -Milliseconds 700
    Check "put back, no box of another colour round them (round $n)" ((Seam 'put back' $o) -eq 0)
  }
  Stop-Process -Id $p.Id -Force; Start-Sleep 1
  Check 'closed, no cover is left behind' (@([W]::Top() | Where-Object { [W]::Class($_) -eq 'rustyfiles.TrafficLight' -and [W]::IsWindowVisible($_) -and (Rect $_).T -ge 90 -and (Rect $_).T -le 110 }).Count -eq 0)
}

Section 'resizing and snapping' {
  $n = Notepad
  $o = $n.window
  foreach ($edge in 'right', 'top') {
    $f = Frame $o
    $x = if ($edge -eq 'right') { $f.Rt + 2 } else { $f.L + 250 }
    $y = if ($edge -eq 'right') { $f.T + 200 } else { $f.T + 1 }
    $cover = Cover $o; $behind = 0; $was = Rect $o; $c = Rect $cover; $dx = $c.Rt - $was.Rt; $dy = $c.T - $was.T; $off = @()
    MoveTo $x $y; Start-Sleep -Milliseconds 300
    [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 200
    foreach ($i in 1..25) {
      if ($edge -eq 'right') { MoveTo ($x + $i * 7) $y } else { MoveTo $x ($y - $i * 3) }
      Start-Sleep -Milliseconds 20
      # (against the window's own rectangle: what Windows says of the visible frame can itself lag while it is resized)
      $w = Rect $o; $r = Rect $cover
      if ([Math]::Abs($r.Rt - $w.Rt - $dx) -gt 2 -or [Math]::Abs($r.T - $w.T - $dy) -gt 2) { $behind++; $off += "$($r.Rt - $w.Rt - $dx),$($r.T - $w.T - $dy)" }
    }
    [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 700
    $now = Rect $o
    Write-Host "INFO resized by the $edge edge to $($now.Rt - $now.L)x$($now.B - $now.T) from $($was.Rt - $was.L)x$($was.B - $was.T), cover behind in $behind of 25 looks $(($off | Select-Object -First 6) -join ' ')"
    Check "the window was resized by its $edge edge" ((($now.Rt - $now.L) - ($was.Rt - $was.L)) -gt 50 -or (($now.B - $now.T) - ($was.B - $was.T)) -gt 30)
    Check "the circles keep their corner while resized by the $edge edge" ($behind -le 2)
  }
  Front $o
  [W]::keybd_event(0x5B, 0, 0, [UIntPtr]::Zero); Key 0x25; [W]::keybd_event(0x5B, 0, 2, [UIntPtr]::Zero); Start-Sleep 2; Key 0x1B; Start-Sleep 2
  $f = Frame $o
  Write-Host "INFO snapped to $($f.L),$($f.T),$($f.Rt),$($f.B)"
  Check 'snapped to the left half, the circles are in its corner' (Sits $o)
  Check 'snapped, no box of another colour round them' ((Seam 'snapped' $o) -eq 0)
  Stop-Process -Id $n.process.Id -Force; Start-Sleep 1
}

Section 'one window over another' {
  $a = Notepad 100 100 600 400
  $b = Notepad 350 80 600 400
  Start-Sleep 1
  # (a's red circle lies under b)
  $f = Frame $a.window; $x = $f.Rt - 18; $y = $f.T + 15
  $over = ClassAt $x $y
  Write-Host "INFO over the covered circle stands $over"
  Check 'the circles of a window behind stay behind the window in front' ((At $x $y) -eq $b.window)
  # a is brought forward by a click in it, as a person does it
  [void][W]::SetCursorPos(200, 300); [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
  $ms = Until { (ClassAt $x $y) -eq 'rustyfiles.TrafficLight' } 3000
  Write-Host "INFO its circles came forward with it after $ms ms"
  Check 'brought forward, its circles are on it within 200 ms' ($ms -ge 0 -and $ms -le 200)
  Start-Sleep 2
  Check 'and stay there' ((ClassAt $x $y) -eq 'rustyfiles.TrafficLight')
  Stop-Process -Id $a.process.Id, $b.process.Id -Force; Start-Sleep 1
}

# (as a player or Task Manager does with "always on top": the circles go where their window goes, both ways)
Section 'a window set always on top, and back' {
  $a = Notepad 100 100 600 400
  $b = Notepad 350 80 600 400
  $f = Frame $a.window; $x = $f.Rt - 18; $y = $f.T + 15
  $press = { param($px, $py) [void][W]::SetCursorPos($px, $py); Start-Sleep -Milliseconds 150; [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero) }
  # how often, in a second and a half, what stands at a's red circle is not what it should be
  $wrong = { param($ok) $n = 0; foreach ($i in 1..15) { if (-not (& $ok)) { $n++ }; Start-Sleep -Milliseconds 100 }; $n }
  & $press 200 300; Start-Sleep 1
  [void][W]::SetWindowPos($a.window, [IntPtr](-1), 0, 0, 0, 0, 0x13)
  & $press 900 300; Start-Sleep 1
  Check 'the window behind is in front' ([W]::GetForegroundWindow() -eq $b.window)
  $n = & $wrong { (ClassAt $x $y) -eq 'rustyfiles.TrafficLight' }
  Check "on top of all, it keeps its circles over the window in front ($n of 15 looks without)" ($n -eq 0)
  [void][W]::SetWindowPos($a.window, [IntPtr](-2), 0, 0, 0, 0, 0x13)
  & $press 200 300; Start-Sleep 1
  & $press 900 300; Start-Sleep -Milliseconds 300
  $n = & $wrong { (At $x $y) -eq $b.window }
  Check "no longer on top, its circles stay behind the window in front ($n of 15 looks over it)" ($n -eq 0)
  $o = Cover $a.window
  Check 'and its cover is not on top of all either' ($o -ne [IntPtr]::Zero -and ([W]::GetWindowLong($o, -20) -band 8) -eq 0)
  & $press 200 300
  $ms = Until { (ClassAt $x $y) -eq 'rustyfiles.TrafficLight' } 3000
  Check "brought forward again, its circles are on it within 200 ms ($ms ms)" ($ms -ge 0 -and $ms -le 200)
  Stop-Process -Id $a.process.Id, $b.process.Id -Force; Start-Sleep 1
}

Section 'a menu on the right button' {
  $n = Notepad
  $d = Dots $n.window
  RightClick ($d.yellow[0] - 40) $d.yellow[1]
  $ms = Until { (ByClass '#32768') -ne [IntPtr]::Zero } 3000
  Check 'a right click beside the circles opens the window''s menu, as on its title bar' ($ms -ge 0)
  Key 0x1B; Start-Sleep 1
  Check 'and Esc puts it away' ((ByClass '#32768') -eq [IntPtr]::Zero)
  Stop-Process -Id $n.process.Id -Force; Start-Sleep 1
}

# the empty part of a window's cover: beside its circles, where Windows' own buttons were
function Bare($h) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  do { $d = Dots $h } while (-not $d.yellow -and $clock.ElapsedMilliseconds -lt 6000)
  if (-not $d.yellow) { Picture "no-circles-$([long]$h)" $h; throw 'the window shows no circles' }
  if ($clock.ElapsedMilliseconds -gt 2000) { Write-Host "INFO the circles were seen only after $($clock.ElapsedMilliseconds) ms" }
  @(($d.yellow[0] - 40), $d.yellow[1])
}
# pressed there, moved and let go of at once, as a hurried hand does; then the mouse moves on with no button down
function Flick($h) {
  $at = Bare $h
  MoveTo $at[0] $at[1]; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
  MoveTo ($at[0] - 20) ($at[1] + 20); MoveTo ($at[0] - 40) ($at[1] + 40)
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

Section 'pulled by the empty part of the cover' {
  $n = Notepad
  $o = $n.window
  foreach ($round in 1, 2, 3) {
    Front $o
    $at = Bare $o
    Check "it comes along (round $round)" (Pull $o $at[0] $at[1])
  }
  foreach ($round in 1, 2, 3) {
    [void][W]::MoveWindow($o, 100, 100, 600, 400, $true); Front $o
    Check "let go of in a hurry, it does not stay stuck to the mouse (round $round)" (Flick $o)
  }
  [void][W]::MoveWindow($o, 100, 100, 600, 400, $true); Front $o
  $at = Bare $o
  MoveTo $at[0] $at[1]; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
  foreach ($i in 1..15) { MoveTo ($at[0] - $i * 3) ([int]($at[1] * (15 - $i) / 15)); Start-Sleep -Milliseconds 30 }
  Start-Sleep -Milliseconds 700; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 1200
  Check 'pulled to the top of the screen it is maximised, as by its title bar' ([W]::IsZoomed($o))
  Check 'and the circles are in its corner' (Sits $o)
  [void][W]::ShowWindow($o, 9); Start-Sleep 1
  Stop-Process -Id $n.process.Id -Force; Start-Sleep 1
}

Section 'signs on the circles under the pointer' {
  $n = Notepad
  $d = Dots $n.window
  if (-not ($d.red -and $d.green -and $d.yellow)) { Check 'circles to point at' $false; return }
  foreach ($c in 'red', 'green', 'yellow') { Check "the $c circle is plain with the pointer away" (-not (HasSign $d[$c])) }
  [void][W]::SetCursorPos($d.red[0], ($d.red[1] + 4)); Start-Sleep -Milliseconds 500
  foreach ($c in 'red', 'green', 'yellow') { Check "the $c circle shows its sign while the pointer is on the circles" (HasSign $d[$c]) }
  [void][W]::SetCursorPos(500, 600); Start-Sleep -Milliseconds 700
  foreach ($c in 'red', 'green', 'yellow') { Check "the $c circle is plain again with the pointer away" (-not (HasSign $d[$c])) }
  Stop-Process -Id $n.process.Id -Force; Start-Sleep 1
}

# a window with Windows' own title bar and nothing under it, as Stremio has: maximised, its title bar is the shortest there is
Section 'a plain title bar, maximised (as Stremio)' {
  $w = Open-Form 'stress-plain' 'plain'
  $h = $w.window
  foreach ($state in 'restored', 'maximised') {
    if ($state -eq 'maximised') { [void][W]::ShowWindow($h, 3) }
    Front $h
    $d = Dots $h
    if (-not ($d.red -and $d.green -and $d.yellow)) { Check "$state, it has its circles" $false; continue }
    $f = Frame $h; $outer = Rect $h
    $b = New-Object W+R; [void][W]::DwmGetWindowAttribute($h, 5, [ref]$b, 16)
    $client = New-Object W+P; [void][W]::ClientToScreen($h, [ref]$client)
    $left = $outer.L + $b.L
    $cover = Cover $h
    $r = Rect $cover
    Write-Host "INFO $state title bar $($f.T) to $($client.Y), Windows draws its buttons from x=$left to y=$($outer.T + $b.B); cover $($r.L),$($r.T),$($r.Rt),$($r.B); circles at y=$($d.red[1]),$($d.green[1]),$($d.yellow[1])"
    Check "$state, the cover reaches over all of Windows' buttons" ($r.L -le $left + 1)
    Check "$state, and not past the title bar into the window" ($r.B -le $client.Y)
    Check "$state, the circles stand in the middle of the title bar" ([Math]::Abs($d.red[1] - ($f.T + $client.Y) / 2) -le 1.5)
    # every place where a button of Windows' would be drawn is plain title bar, but for the circles
    [void][W]::SetCursorPos(500, 600); Start-Sleep -Milliseconds 700
    $img = Grab; $bar = $img.GetPixel($left - 8, [int](($f.T + $client.Y) / 2)); $seen = @()
    for ($y = $f.T + 2; $y -lt $client.Y - 1; $y++) {
      for ($x = $left; $x -lt $f.Rt - 2; $x++) {
        if (@($d.red, $d.green, $d.yellow | Where-Object { [Math]::Abs($x - $_[0]) -le 8 -and [Math]::Abs($y - $_[1]) -le 8 }).Count) { continue }
        $p = $img.GetPixel($x, $y)
        if ([Math]::Abs($p.R - $bar.R) + [Math]::Abs($p.G - $bar.G) + [Math]::Abs($p.B - $bar.B) -gt 30) { $seen += "$($f.Rt - $x),$($y - $f.T)" }
      }
    }
    $img.Dispose()
    Write-Host "INFO $state, marks left of Windows' own buttons: $($seen.Count) $(($seen | Select-Object -First 8) -join ' ')"
    Check "$state, none of Windows' buttons shows beside the circles" ($seen.Count -eq 0)
    Picture "plain-$state" $h
  }
  Close $w
}

Section 'a window that cannot be maximised' {
  $w = Open-Form 'stress-nomax' 'nomax'
  $d = Dots $w.window
  Check 'it has its red and yellow circles' ($d.red -and $d.yellow)
  Check 'and no green one, which would do nothing' (-not $d.green)
  if ($d.red -and $d.yellow) {
    $mid = [int](($d.red[0] + $d.yellow[0]) / 2)
    $dot = Pixel $mid $d.red[1]; $bar = Pixel $mid ($d.red[1] - 12)
    Write-Host "INFO in the middle place $($dot -join ','), the bar $($bar -join ',')"
    Check 'a grey circle stands in the middle place' ((Apart $dot $bar) -gt 20 -and [Math]::Abs($dot[0] - $dot[2]) -le 12)
    Click $mid $d.red[1]
    Check 'a click on it does nothing' ([W]::IsWindow($w.window) -and -not [W]::IsZoomed($w.window) -and -not [W]::IsIconic($w.window))
    DoubleClick ($d.yellow[0] - 30) $d.yellow[1]
    Check 'a double click beside the circles does not maximise it either' (-not [W]::IsZoomed($w.window))
  }
  Close $w
}

Section 'a dialog with a close button only' {
  $w = Open-Form 'stress-dialog' 'dialog'
  $d = Dots $w.window
  Check 'it has a red circle only' ($d.red -and -not $d.green -and -not $d.yellow)
  if ($d.red) {
    $f = Frame $w.window
    Check 'it is dragged from beside the circle' (Pull $w.window ($f.Rt - 36) ($f.T + 12))
    Front $w.window; $d = Dots $w.window
    Click $d.red[0] $d.red[1]
    Check 'red closes it' (-not [W]::IsWindow($w.window) -or -not [W]::IsWindowVisible($w.window))
  }
  Close $w
}

# the buttons of a narrow window reach past its middle
# (Windows' "?" stands beside the close button of many a properties dialog: the circles must not take its place)
Section 'a dialog with a help button' {
  $w = Open-Form 'stress-help' 'help'
  $h = $w.window; Front $h
  $f = Frame $h; $y = $f.T + 15
  $helpAt = @(for ($x = $f.L; $x -lt $f.Rt; $x += 3) { if ([int][W]::SendMessage($h, 0x84, [IntPtr]::Zero, [IntPtr](($y -shl 16) -bor ($x -band 0xffff))) -eq 21) { $x } })
  Write-Host "INFO its help button spans $($helpAt | Select-Object -First 1) to $($helpAt | Select-Object -Last 1), the window ends at $($f.Rt)"
  Check '(control) the window has a help button' ($helpAt.Count -gt 3)
  Picture 'stress-help' $h
  if ($helpAt.Count) { Check 'nothing lies over the help button' ((At ([int](($helpAt[0] + $helpAt[-1]) / 2)) $y) -eq $h) }
  $d = Dots $h
  Check 'it has its red circle' ([bool]$d.red)
  Check 'no line or box beside the circle' ((Seam 'stress-help' $h) -eq 0)
  if ($d.red) { Click $d.red[0] $d.red[1]; Start-Sleep 1; Check 'red closes it' (-not [W]::IsWindow($h) -or -not [W]::IsWindowVisible($h)) }
  Close $w
}

# (a small floating tool window, as palettes and find boxes are: a circle that works, or its own button left alone)
Section 'a tool window' {
  $w = Open-Form 'stress-tool' 'tool'
  $h = $w.window; Front $h
  Picture 'stress-tool' $h
  $d = Dots $h
  $covered = (Cover $h) -ne [IntPtr]::Zero
  Write-Host "INFO tool window: covered $covered, red circle at $($d.red -join ',')"
  if ($covered) {
    Check 'a covered tool window shows its red circle' ([bool]$d.red)
    Check 'no line or box beside it' ((Seam 'stress-tool' $h) -eq 0)
    if ($d.red) { Click $d.red[0] $d.red[1]; Start-Sleep 1; Check 'red closes it' (-not [W]::IsWindow($h) -or -not [W]::IsWindowVisible($h)) }
  }
  Close $w
}

Section 'a narrow window' {
  $w = Open-Form 'stress-narrow' 'narrow'
  $d = Dots $w.window; $f = Frame $w.window
  Check 'a narrow window has its three circles' ($d.red -and $d.green -and $d.yellow)
  if ($d.red -and $d.yellow) {
    Check 'at its right corner' (($f.Rt - $d.red[0]) -lt 30 -and $d.yellow[0] -gt $f.L)
    Click $d.yellow[0] $d.yellow[1]
    Check 'yellow minimises it' ([W]::IsIconic($w.window))
    [void][W]::ShowWindow($w.window, 9); Start-Sleep 2; Front $w.window
    $d = Dots $w.window
    if ($d.green) { Click $d.green[0] $d.green[1] }
    Check 'green maximises it' ([W]::IsZoomed($w.window))
    Check 'and the cover goes with it' ((Until { Sits $w.window }) -ge 0)
  }
  Close $w
}

Section 'a message box' {
  $w = Open-Form 'stress-box' 'box'
  $d = Dots $w.window
  Check 'a message box has its red circle only' ($d.red -and -not $d.green -and -not $d.yellow)
  if ($d.red) {
    Click $d.red[0] $d.red[1]
    Check 'and red closes it' (-not [W]::IsWindow($w.window) -or -not [W]::IsWindowVisible($w.window))
  }
  Close $w
}

# a click must never leave a window's own buttons in sight, however briefly, nor one window's circles on another
Section 'a click and the circles stay' {
  $a = Open-Form 'stress-raising-a' 'raising'; $b = Open-Form 'stress-raising-b' 'raising'
  $press = @{ left = @(2, 4); right = @(8, 16); middle = @(0x20, 0x40) }
  function Press($which) { [W]::mouse_event($press[$which][0], 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 70; [W]::mouse_event($press[$which][1], 0, 0, 0, [UIntPtr]::Zero) }
  function Point($x, $y) { [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 600 }
  # b reaches over a's buttons and a not over b's; a point on each clear of the other
  function Arrange {
    [void][W]::MoveWindow($a.window, 100, 100, 600, 450, $true); [void][W]::MoveWindow($b.window, 480, 60, 480, 450, $true)
    Front $b.window; Front $a.window
  }
  Arrange
  foreach ($size in 'restored', 'maximised') {
    if ($size -eq 'maximised') { [void][W]::ShowWindow($a.window, 3); Start-Sleep 2 }
    foreach ($which in 'left', 'middle', 'right') {
      Point 300 350; $o = Cover $a.window
      if ($o -eq [IntPtr]::Zero) { Check "$size, it has its cover" $false; continue }
      [Watch]::Bare($a.window, $o)
      foreach ($n in 1..8) { Press $which; Start-Sleep -Milliseconds 250 }
      [Watch]::Stop()
      Write-Host "INFO $size, 8 $which clicks on a window that raises itself: over its cover $([Watch]::Times) times (longest $([Math]::Round([Watch]::LongestMs, 2)) ms)"
      Check "$size, $which clicks: its buttons never come over the circles" ([Watch]::LongestMs -le 1)
    }
    [void][W]::ShowWindow($a.window, 9); Start-Sleep 1
  }
  # the pointer goes to the window behind, and a click raises that one over the first one's buttons
  Arrange; Point 300 350; $o = Cover $a.window
  [void][W]::SetCursorPos(850, 300); Start-Sleep -Milliseconds 400
  [Watch]::Left($a.window, $o, $b.window); Press 'left'; Start-Sleep 1; [Watch]::Stop()
  Write-Host "INFO a click on the window behind: the first one's circles stayed on it for $([Math]::Round([Watch]::LongestMs, 1)) ms"
  Check 'a window clicked forward is free of the other one''s circles' ([Watch]::LongestMs -le 1 -and [Watch]::Higher($o, $b.window))
  # switched to from outside, as by Alt+Tab or a dock, with the pointer still on the first
  foreach ($n in 1..3) {
    Arrange; Point 300 350; $o = Cover $a.window
    [Watch]::Left($a.window, $o, $b.window); [void][W]::SetForegroundWindow($b.window); Start-Sleep 1; [Watch]::Stop()
    Write-Host "INFO switch $n from outside: the first one's circles stayed on the new window for $([Math]::Round([Watch]::LongestMs, 1)) ms"
    Check "switched to from outside ($n), the circles of the one before leave it within 50 ms" ([Watch]::Higher($a.window, $b.window) -and [Watch]::LongestMs -le 50)
  }
  # and switched to with the pointer elsewhere, a window whose buttons another one covered
  foreach ($n in 1..3) {
    Arrange; Front $b.window; Point 990 700; $o = Cover $a.window
    [Watch]::Bare($a.window, $o); [void][W]::SetForegroundWindow($a.window); Start-Sleep 1; [Watch]::Stop()
    Write-Host "INFO switch $n to a covered window: over its own cover for $([Math]::Round([Watch]::LongestMs, 1)) ms"
    Check "a covered window switched to ($n) is not over its cover for a frame" ([Watch]::LongestMs -le 16 -and [Watch]::Higher($a.window, $o))
  }
  # an always-on-top window over the buttons stays over the circles (on top from its start: Windows does not let a program
  # behind put another program's window on top)
  Arrange; $top = Open-Form 'stress-on-top' 'topmost'
  [void][W]::MoveWindow($top.window, 480, 60, 320, 240, $true); Front $a.window
  Check 'the other window is on top for good' (([W]::GetWindowLong($top.window, -20) -band 8) -ne 0)
  Point 300 350; $o = Cover $a.window
  Check 'an always-on-top window over the buttons stays over the circles' ($o -ne [IntPtr]::Zero -and [Watch]::Higher($o, $top.window))
  Point 600 200; Point 300 350
  Check 'and still does when the pointer comes back' ([Watch]::Higher($o, $top.window))
  Close $top
  # the pointer gone, the cover is an ordinary window again, right above its own
  Arrange; Point 990 700; $o = Cover $a.window
  Check 'the pointer gone, the cover is an ordinary window right above its own' (([W]::GetWindowLong($o, -20) -band 8) -eq 0 -and [Watch]::Higher($a.window, $o))
  Close $a; Close $b
}

# the cover takes the title bar's colour from beside it, where the letters of a long title are
Section 'a title that runs up to the buttons' {
  $p = Start-Process powershell -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $formScript, 'stress-long', 'long' -PassThru
  [void](Until { (OfProcess $p.Id) -ne [IntPtr]::Zero } 60000); Start-Sleep 3
  $h = OfProcess $p.Id; Front $h
  $o = Cover $h
  Check 'it has its cover' ($o -ne [IntPtr]::Zero)
  if ($o -ne [IntPtr]::Zero) {
    [void][W]::SetCursorPos(500, 600); Start-Sleep -Milliseconds 700
    $c = Rect $o; $f = Frame $h; $bad = @()
    foreach ($y in ($c.T + 2)..($c.B - 3)) {
      $here = Pixel ($c.L + 1) $y; $bar = Pixel ($f.L + 3) $y
      if ((Apart $here $bar) -gt 24) { $bad += $y - $c.T }
    }
    Write-Host "INFO rows of the cover unlike the title bar: $($bad -join ' ')"
    Check 'and none of the title''s letters are copied across it' ($bad.Count -eq 0)
    Picture 'long-title' $h
  }
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 1
}

# Windows now and then begins no move when asked (once in the tests of 0.4.0, on a plain Notepad); the window is then moved from
# here, after a third of a second of holding, or when a quicker flick is let go of
Section 'a window that takes no notice of being asked to move' {
  $w = Open-Form 'stress-deaf' 'deaf'
  $d = Dots $w.window
  Check 'it has its three circles' ($d.red -and $d.green -and $d.yellow)
  if ($d.red -and $d.green) {
    $x = [int](($d.red[0] + $d.green[0]) / 2); $y = $d.red[1]
    foreach ($try in @(@('flicked', 30), @('held', 700))) {
      Front $w.window
      $was = Rect $w.window
      MoveTo $x $y; Start-Sleep -Milliseconds 300
      [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 40
      MoveTo ($x - 12) ($y + 12); Start-Sleep -Milliseconds 40
      MoveTo ($x - 80) ($y + 90); Start-Sleep -Milliseconds $try[1]
      [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 800
      $now = Rect $w.window
      Write-Host "INFO $($try[0]): the window went $($now.L - $was.L),$($now.T - $was.T) for a pull of -80,90"
      Check "$($try[0]), it goes where it was pulled" ([Math]::Abs($now.L - $was.L + 80) -le 25 -and [Math]::Abs($now.T - $was.T - 90) -le 25)
      [void][W]::MoveWindow($w.window, $was.L, $was.T, $was.Rt - $was.L, $was.B - $was.T, $true); Start-Sleep 2
    }
  }
  Close $w
}

Section 'a full-screen window without a title bar' {
  $w = Open-Form 'stress-borderless' 'borderless'
  Check 'nothing is laid over it' ((Cover $w.window) -eq [IntPtr]::Zero)
  Close $w
}

Section 'a right-to-left window' {
  $w = Open-Form 'stress-mirrored' 'mirrored'
  Try-Program 'mirrored' 'powershell' 'left' $w.window
  Close $w
}

Section 'File Explorer' {
  Start-Process explorer.exe 'C:\Windows'
  [void](Until { (ByClass 'CabinetWClass') -ne [IntPtr]::Zero } 30000)
  Start-Sleep 3
  $o = ByClass 'CabinetWClass'
  if ($o -eq [IntPtr]::Zero) { Check 'File Explorer opened' $false; return }
  [void][W]::MoveWindow($o, 100, 60, 800, 560, $true); Start-Sleep 2
  Try-Program 'explorer' 'explorer' 'right' $o
}

# a window moved by the add-on itself or by Windows: pulled by the cover, a maximised one comes loose, and the top of the
# screen maximises it
function LooseAndTop($h) {
  Front $h; [void][W]::ShowWindow($h, 3); Start-Sleep 3
  $at = Bare $h
  MoveTo $at[0] $at[1]; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
  foreach ($i in 1..30) { MoveTo ($at[0] - $i * 4) ($at[1] + $i * 6); Start-Sleep -Milliseconds 20 }
  Start-Sleep -Milliseconds 500
  $f = Frame $h; $in = ($at[0] - 120) -ge $f.L -and ($at[0] - 120) -le $f.Rt -and ($at[1] + 180 - $f.T) -le 40
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep 2
  Check 'maximised, it is pulled loose by the cover' (-not [W]::IsZoomed($h))
  Check 'and stays under the pointer by its title bar' $in
  $at = Bare $h
  MoveTo $at[0] $at[1]; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 200
  foreach ($i in 1..15) { MoveTo ($at[0] - $i * 3) ([int]($at[1] * (15 - $i) / 15)); Start-Sleep -Milliseconds 30 }
  Start-Sleep -Milliseconds 700; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep 2
  Check 'pulled to the top of the screen it is maximised' ([W]::IsZoomed($h))
  [void][W]::ShowWindow($h, 9); Start-Sleep 1
  Front $h
  Check 'let go of in a hurry, it does not stay stuck to the mouse' (Flick $h)
}

Section 'a console window' {
  # (the classic console, the usual one on Windows 10; its window's thread is not the program's own)
  # (told from the test's own by being new: its title differs with the rights it runs under)
  $consoles = { @([W]::Top() | Where-Object { [W]::Class($_) -eq 'ConsoleWindowClass' -and [W]::IsWindowVisible($_) }) }
  $had = & $consoles
  $p = Start-Process conhost.exe -ArgumentList 'cmd.exe', '/k', 'echo stress-console' -PassThru
  $ms = Until { @(& $consoles | Where-Object { $had -notcontains $_ }).Count -gt 0 } 30000
  Check 'a console window opens' ($ms -ge 0)
  $o = @(& $consoles | Where-Object { $had -notcontains $_ })[0]
  [void][W]::MoveWindow($o, 150, 120, 640, 420, $true)
  [void](Until { (Cover $o) -ne [IntPtr]::Zero } 10000)
  Front $o; $d = Dots $o
  Write-Host "INFO console is $([W]::Class($o)): red $($d.red -join ','), yellow $($d.yellow -join ',')"
  Picture 'console'
  Check 'a console window has its three circles' ($d.red -and $d.green -and $d.yellow)
  if ($d.red -and $d.green -and $d.yellow) {
    Check 'it is dragged from beside them' (Pull $o ($d.yellow[0] - 40) $d.yellow[1])
    Check 'and the circles are in its corner afterwards' (Sits $o)
    LooseAndTop $o
    Front $o; $d = Dots $o
    Click $d.red[0] $d.red[1]
    Check 'red closes it' ((Until { -not [W]::IsWindowVisible($o) } 10000) -ge 0)
  }
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 1
}

Section 'the Settings app' {
  Start-Process 'ms-settings:'
  $ms = Until { (ByClass 'ApplicationFrameWindow') -ne [IntPtr]::Zero } 30000
  if ($ms -lt 0) { Write-Host 'INFO no Settings app on this machine'; return }
  Start-Sleep 8
  $o = ByClass 'ApplicationFrameWindow'
  Front $o
  $d = Dots $o
  Write-Host "INFO Settings: red $($d.red -join ','), green $($d.green -join ','), yellow $($d.yellow -join ',')"
  Picture 'settings-app'
  Check 'the Settings app has its three circles' ($d.red -and $d.green -and $d.yellow)
  if ($d.red -and $d.green -and $d.yellow) {
    Check 'no line or box beside them' ((Seam 'settings-app' $o) -eq 0)
    $f = Frame $o
    $r = Rect $o
    Write-Host "INFO Settings is $([W]::Class($o)) at $($r.L),$($r.T),$($r.Rt),$($r.B); its cover: $(Cover $o)"
    Check 'it is dragged from beside them' (Pull $o ($d.yellow[0] - 40) $d.yellow[1])
    Check 'and the circles are in its corner afterwards' (Sits $o)
    LooseAndTop $o
    Front $o; $d = Dots $o
    Click $d.yellow[0] $d.yellow[1]
    Check 'yellow minimises it' ([W]::IsIconic($o) -or -not [W]::IsWindowVisible($o) -or (Cover $o) -eq [IntPtr]::Zero)
  }
  Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep 3
  $shown = @([W]::Top() | Where-Object { [W]::IsWindowVisible($_) -and -not [W]::IsIconic($_) -and [W]::Class($_) -ne 'rustyfiles.TrafficLight' } | ForEach-Object { $cloaked = 0; [void][W]::DwmGetWindowAttribute($_, 14, [ref]$cloaked, 4); if (-not $cloaked) { Frame $_ } })
  $left = @([W]::Top() | Where-Object { [W]::Class($_) -eq 'rustyfiles.TrafficLight' -and [W]::IsWindowVisible($_) } | Where-Object { $r = Rect $_; -not ($shown | Where-Object { [Math]::Abs($_.T - $r.T) -le 2 -and $r.L -ge $_.L - 2 -and $r.Rt -le $_.Rt + 2 }) })
  Check 'closed, no circles of it are left on the screen' ($left.Count -eq 0)
}

Section 'a window run as administrator' {
  Stop-Lights
  $id = [Ordinary]::Start("`"$(Join-Path $dir 'trafficlights.exe')`" --start")
  Start-Sleep 4
  Check 'the add-on runs as an ordinary program' ((Running) -ne [IntPtr]::Zero)
  $admin = Notepad 120 120 600 400
  $f = Frame $admin.window
  $covered = (Cover $admin.window) -ne [IntPtr]::Zero
  if ($covered) {
    # (what a person meets: a circle that does nothing)
    $d = Dots $admin.window
    Click $d.yellow[0] $d.yellow[1]
    Write-Host "INFO the administrator's window has circles; a click on yellow minimised it: $([W]::IsIconic($admin.window))"
    Front $admin.window
  }
  Check 'a window run as administrator keeps its own buttons, which work' (-not $covered)
  $ordinary = [Ordinary]::Start('notepad.exe')
  [void](Until { (OfProcess $ordinary) -ne [IntPtr]::Zero } 20000)
  $o = OfProcess $ordinary
  [void][W]::MoveWindow($o, 300, 200, 600, 400, $true); Front $o
  $d = Dots $o
  Check 'an ordinary window beside it has its circles' ($d.red -and $d.green -and $d.yellow)
  if ($d.green) { Click $d.green[0] $d.green[1]; Check 'and they work' ([W]::IsZoomed($o)) }
  Stop-Process -Id $ordinary, $admin.process.Id -Force -ErrorAction SilentlyContinue
  Stop-Lights
  Start-Lights
}

Section 'a program that hangs' {
  $n = Notepad 100 100 600 400
  $w = Open-Form 'stress-hung' 'hung'
  Start-Sleep 8
  Front $n.window
  Drag 'with a hung program about, notepad' $n.window
  $p = Start-Process notepad -PassThru
  [void](Until { (OfProcess $p.Id) -ne [IntPtr]::Zero } 20000)
  $o = OfProcess $p.Id
  $ms = Until { Sits $o } 5000
  Write-Host "INFO with a hung program about, circles on a new window after $ms ms"
  Check 'a new window still has its circles within 600 ms' ($ms -ge 0 -and $ms -le 600)
  # (pulling the hung window by its cover does nothing, and leaves the other circles working)
  if ((Cover $w.window) -ne [IntPtr]::Zero) {
    Front $w.window
    $r = Rect (Cover $w.window); $was = Rect $w.window
    MoveTo ($r.L + 8) ($r.T + 12); [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 100
    foreach ($i in 1..10) { MoveTo ($r.L + 8 - $i * 8) ($r.T + 12 + $i * 8); Start-Sleep -Milliseconds 20 }
    [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep 1
  }
  Front $o
  $at = Bare $o
  Check 'after a pull on a hung window, another window is still pulled by its cover' (Pull $o $at[0] $at[1])
  Front $o; $d = Dots $o
  Click $d.yellow[0] $d.yellow[1]
  Check 'and its circles still work' ([W]::IsIconic($o))
  Stop-Process -Id $p.Id, $n.process.Id -Force
  Close $w
}

Section 'a program that is busy now and then' {
  # (a title bar of its own, as a browser or a chat program has, in a program that stops answering for most of a second at a time,
  # from a few seconds after it opens: the add-on reads a program's buttons while it answers)
  $busyScript = Join-Path $env:TEMP 'stress-busy.ps1'
  Set-Content -Encoding UTF8 $busyScript @"
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @'
using System; using System.Drawing; using System.Windows.Forms; using System.Threading;
public class Busy : Form {
  public Busy() { Text = "stress-busy"; FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.Manual; Location = new Point(200, 160); Size = new Size(620, 360); BackColor = Color.FromArgb(40, 40, 90);
    var t = new System.Windows.Forms.Timer(); t.Interval = 500; t.Tick += (s, e) => Thread.Sleep(900);
    var first = new System.Windows.Forms.Timer(); first.Interval = 3000; first.Tick += (s, e) => { first.Stop(); t.Start(); };
    Shown += (s, e) => first.Start(); }
  protected override CreateParams CreateParams { get { var p = base.CreateParams; p.Style |= 0x000B0000; return p; } }
  protected override void WndProc(ref Message m) {
    if (m.Msg == 0x84) { long l = (long)m.LParam; var p = PointToClient(new Point(unchecked((short)l), unchecked((short)(l >> 16))));
      if (p.Y >= 0 && p.Y < 32) { int from = ClientSize.Width - p.X; m.Result = (IntPtr)(from <= 0 ? 0 : from <= 46 ? 20 : from <= 92 ? 9 : from <= 138 ? 8 : 2); return; } }
    base.WndProc(ref m);
  }
}
'@
[System.Windows.Forms.Application]::Run([Busy]::new())
"@
  $p = Start-Process powershell -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $busyScript -PassThru
  [void](Until { (ByTitle 'stress-busy') -ne [IntPtr]::Zero } 90000)
  $o = ByTitle 'stress-busy'
  [void](Until { (Cover $o) -ne [IntPtr]::Zero } 10000)
  Check 'a busy program with its own title bar gets its circles' ((Cover $o) -ne [IntPtr]::Zero)
  $gone = 0; $looks = 0; $clock = [Diagnostics.Stopwatch]::StartNew()
  while ($clock.ElapsedMilliseconds -lt 20000) { $looks++; if ((Cover $o) -eq [IntPtr]::Zero) { $gone++ }; Start-Sleep -Milliseconds 50 }
  Write-Host "INFO its circles were gone in $gone of $looks looks over 20 s"
  Check 'and they stay while it is busy' ($gone -eq 0)
  $n = Notepad 100 100 600 400
  Drag 'with a busy program about, notepad' $n.window
  Stop-Process -Id $n.process.Id -Force; Start-Sleep 1
  [void][W]::MoveWindow($o, 200, 160, 620, 360, $true); Front $o
  # (each flick ends in a click elsewhere, which may bring another window over this one)
  foreach ($round in 1, 2) { Front $o; Check "a busy window let go of in a hurry does not stay stuck to the mouse (round $round)" (Flick $o) }
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; Start-Sleep 1
}

Section 'many windows coming and going' {
  $us = Get-Process -Id $script:lights.Id
  Start-Sleep 3; $us.Refresh()
  $before = @{ handles = $us.HandleCount; gdi = [W]::GetGuiResources($us.Handle, 0); user = [W]::GetGuiResources($us.Handle, 1); memory = [int]($us.PrivateMemorySize64 / 1KB) }
  $p = Start-Process powershell -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $formScript, 'churn', 'churn' -PassThru
  if (-not $p.WaitForExit(180000)) { Stop-Process -Id $p.Id -Force }
  Start-Sleep 6; $us.Refresh()
  $after = @{ handles = $us.HandleCount; gdi = [W]::GetGuiResources($us.Handle, 0); user = [W]::GetGuiResources($us.Handle, 1); memory = [int]($us.PrivateMemorySize64 / 1KB) }
  Write-Host "INFO after 150 windows: handles $($before.handles) then $($after.handles), GDI objects $($before.gdi) then $($after.gdi), USER objects $($before.user) then $($after.user), memory $($before.memory) then $($after.memory) KB"
  Check 'no handles are left over' ($after.handles -le $before.handles + 25)
  Check 'no drawing objects are left over' ($after.gdi -le $before.gdi + 8 -and $after.user -le $before.user + 8)
  Check 'no memory is left over' ($after.memory -le $before.memory + 4096)
  Check 'and the add-on is the same one, still running' (-not $us.HasExited)
}

Section 'the processor while nothing happens' {
  $open = 1..6 | ForEach-Object { Notepad (60 + $_ * 40) (40 + $_ * 30) 500 300 }
  Start-Sleep 5
  $us = Get-Process -Id $script:lights.Id; $us.Refresh(); $from = $us.TotalProcessorTime
  [void][W]::SetCursorPos(900, 700); Start-Sleep 20
  $us.Refresh(); $used = ($us.TotalProcessorTime - $from).TotalMilliseconds
  Write-Host "INFO with six windows open the add-on used $([int]$used) ms of processor time in 20 s ($([Math]::Round($used / 200, 2)) % of one processor)"
  Check 'it uses less than 3 % of one processor while nothing happens' ($used -lt 600)
  $open | ForEach-Object { Stop-Process -Id $_.process.Id -Force }
}

Section 'an update' {
  $new = Join-Path $installs '9.9.9'
  New-Item -ItemType Directory -Force $new | Out-Null
  Copy-Item (Join-Path $dir 'trafficlights.exe') (Join-Path $new 'trafficlights.exe') -Force
  Installed '9.9.9'
  $ms = Until { @(Get-Process trafficlights -ErrorAction SilentlyContinue | Where-Object { $_.Path -like '*\9.9.9\*' }).Count -eq 1 -and (Running) -ne [IntPtr]::Zero } 20000
  Start-Sleep 3
  Write-Host "INFO after an update the new version took over after $ms ms: $((Get-Process trafficlights -ErrorAction SilentlyContinue | ForEach-Object Path) -join ', ')"
  Check 'a newly installed version takes the running one''s place by itself' ($ms -ge 0)
  Check 'and only one is running' (@(Get-Process trafficlights -ErrorAction SilentlyContinue).Count -eq 1)
  Installed $version
  Stop-Lights
  Start-Lights
}

Section 'a bigger scale (150 %)' {
  if (-not [Display]::Set(1920, 1080)) { Write-Host 'INFO this screen offers no 1920x1080'; return }
  Start-Sleep 3
  [void][W]::SystemParametersInfo(0x009F, 2, [IntPtr]::Zero, 1); Start-Sleep 5
  # (in the screen's own pixels from here: this test would be told scaled-down places and looked for circles in the wrong ones)
  [void][W]::SetThreadDpiAwarenessContext([IntPtr](-4))
  $script:screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  Stop-Lights; Start-Lights
  $n = Notepad 100 100 900 600
  $dpi = [W]::GetDpiForWindow($n.window)
  Write-Host "INFO notepad now says $dpi dots per inch"
  if ($dpi -lt 120) { Write-Host 'INFO the scale did not change here; nothing to check'; Stop-Process -Id $n.process.Id -Force; return }
  $d = Dots $n.window
  if ($d.red -and $d.green) {
    Write-Host "INFO red $($d.red -join ','), green $($d.green -join ','), from the edge $((Frame $n.window).Rt - $d.red[0])"
    Check 'at 150 % the circles are bigger, with it' ($d.red[2] -gt 180)
    Check 'and further apart' (([Math]::Abs($d.green[0] - $d.red[0])) -ge 27)
  }
  Try-Program 'notepad-150' 'notepad' 'right' $n.window
  Stop-Process -Id $n.process.Id -Force -ErrorAction SilentlyContinue
  # (the add-on's own window where the screen has less room than it wants at this scale, as a laptop's of 768 rows: all of it
  # on the screen)
  $all = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea.Bottom
  $room = [System.Runtime.InteropServices.Marshal]::AllocHGlobal(16)
  $down = { param($to) [System.Runtime.InteropServices.Marshal]::Copy([int[]]@(0, 0, $script:screen.Width, $to), 0, $room, 4); [void][W]::SystemParametersInfo(0x002F, 0, $room, 2); Start-Sleep 1 }
  & $down 708
  [void][W]::SetCursorPos(500, 400)
  $p = Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--lang', 'en' -PassThru; Start-Sleep 3
  $s = [W]::FindWindow('rustyfiles.TrafficLights.Settings', [NullString]::Value)
  Check 'its own window opens with little room' ($s -ne [IntPtr]::Zero)
  if ($s -ne [IntPtr]::Zero) {
    $r = Rect $s
    # (the room Windows says its screen has: the newest Windows keeps its own and takes no other from a script)
    $mon = New-Object W+Mon; $mon.size = [System.Runtime.InteropServices.Marshal]::SizeOf($mon)
    [void][W]::GetMonitorInfo([W]::MonitorFromWindow($s, 2), [ref]$mon)
    Write-Host "INFO its window stands at $($r.L),$($r.T),$($r.Rt),$($r.B) with room down to $($mon.work.B) (708 asked for)"
    Check 'and is all on the screen' ($r.T -ge 0 -and $r.B -le $mon.work.B)
    $img = Grab; $m = New-Object System.IO.MemoryStream
    $img.Clone((New-Object System.Drawing.Rectangle $r.L, $r.T, ($r.Rt - $r.L), ($r.B - $r.T)), $img.PixelFormat).Save($m, [System.Drawing.Imaging.ImageFormat]::Png)
    Write-Host "PICTURE settings-small $([Convert]::ToBase64String($m.ToArray()))"
    $img.Dispose()
    # (its close button, at its top right, scaled with the rest)
    $k = ($r.Rt - $r.L) / 420
    Click ([int]($r.Rt - 23 * $k)) ([int]($r.T + 16 * $k)); Start-Sleep 1
    Check 'and its close button is where it is drawn' (-not [W]::IsWindow($s))
    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
  }
  & $down $all
}

Stop-Lights
Write-Host "RESULT $script:failed failed"
if ($script:failed) { exit 1 }
