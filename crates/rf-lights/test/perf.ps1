# How much Traffic Lights costs and how fast it answers, on a real Windows desktop with a handful of windows open: two builds
# (`-Before`, `-After`) taken in turns, several rounds each, beside rounds with no add-on at all. It prints numbers and judges
# nothing: what it compares is in the last table. `-Drive` only keeps a copy started by someone else (a profiler) busy.
param([string]$Before, [string]$After, [int]$Rounds = 5, [switch]$Drive, [string]$Until)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text;
public static class W {
  public delegate bool Each(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct R { public int L, T, Rt, B; }
  [DllImport("user32.dll")] public static extern bool EnumWindows(Each f, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int ht, bool r);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint value, IntPtr data, uint how);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
  [DllImport("gdi32.dll")] public static extern uint GetPixel(IntPtr dc, int x, int y);
  [DllImport("user32.dll")] public static extern uint GetGuiResources(IntPtr process, uint what);
  [DllImport("kernel32.dll")] public static extern bool QueryProcessCycleTime(IntPtr process, out ulong cycles);
  public static List<IntPtr> Top() { var all = new List<IntPtr>(); EnumWindows((h, l) => { all.Add(h); return true; }, IntPtr.Zero); return all; }
  public static string Class(IntPtr h) { var s = new StringBuilder(128); GetClassName(h, s, 128); return s.ToString(); }
  // milliseconds until the pixel is that colour (0x00BBGGRR), or -1 after two seconds
  public static double Until(int x, int y, uint colour) {
    var dc = GetDC(IntPtr.Zero); var w = Stopwatch.StartNew();
    while (w.ElapsedMilliseconds < 2000) if (GetPixel(dc, x, y) == colour) return w.Elapsed.TotalMilliseconds;
    return -1;
  }
}
'@
$CONTROL = 'rustyfiles.TrafficLights'
# (PowerShell hands a plain $null to Windows as an empty text, which matches nothing)
function Control { [W]::FindWindow($CONTROL, [NullString]::Value) }
function MoveTo($x, $y) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  [W]::mouse_event(0x8001, [int][Math]::Ceiling($x * 65535 / ($b.Width - 1)), [int][Math]::Ceiling($y * 65535 / ($b.Height - 1)), 0, [UIntPtr]::Zero)
}
function Park { MoveTo 500 640 }
function Rect($h) { $r = New-Object W+R; [void][W]::GetWindowRect($h, [ref]$r); $r }
function BarCover {
  $f = Rect $script:bar
  foreach ($o in [W]::Top()) {
    if ([W]::Class($o) -ne 'rustyfiles.TrafficLight' -or -not [W]::IsWindowVisible($o)) { continue }
    $r = Rect $o
    if ([Math]::Abs($r.T - $f.T) -le 2 -and [Math]::Abs($r.Rt - $f.Rt) -le 2) { return $o }
  }
  [IntPtr]::Zero
}

# the windows: Notepads, a browser (which draws its own title bar) and a window whose title bar's colour can be changed
$barScript = Join-Path $env:TEMP 'perf-bar.ps1'
Set-Content $barScript @'
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @"
using System; using System.Drawing; using System.Windows.Forms;
public class Bar : Form {
  static readonly Color One = Color.FromArgb(40, 40, 90), Two = Color.FromArgb(200, 220, 240);
  public Bar() { Text = "perf-bar"; FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.Manual; Location = new Point(420, 300); Size = new Size(520, 260); BackColor = One; }
  protected override CreateParams CreateParams { get { var p = base.CreateParams; p.Style |= 0x000B0000; return p; } }
  protected override void WndProc(ref Message m) {
    if (m.Msg == 0x84) {
      long l = (long)m.LParam; var p = PointToClient(new Point(unchecked((short)l), unchecked((short)(l >> 16))));
      if (p.Y >= 0 && p.Y < 32) { int from = ClientSize.Width - p.X; m.Result = (IntPtr)(from <= 0 ? 0 : from <= 46 ? 20 : from <= 92 ? 9 : from <= 138 ? 8 : 2); return; }
    }
    if (m.Msg == 0x8005) { BackColor = BackColor == One ? Two : One; Refresh(); return; }
    base.WndProc(ref m);
  }
}
"@
[System.Windows.Forms.Application]::Run([Bar]::new())
'@
[void][W]::SystemParametersInfo(0x25, 1, [IntPtr]::Zero, 2)
$opened = @()
1..5 | ForEach-Object { $opened += Start-Process notepad -PassThru; Start-Sleep 2 }
$chrome = "$env:ProgramFiles/Google/Chrome/Application/chrome.exe"
Start-Process $chrome -ArgumentList '--no-first-run', '--no-default-browser-check', "--user-data-dir=$env:TEMP/perf-chrome", '--window-position=20,40', '--window-size=800,500', 'about:blank'
$opened += Start-Process powershell -ArgumentList '-NoProfile', '-File', $barScript -PassThru -RedirectStandardError $barScript.Replace('.ps1', '.err')
Start-Sleep 12
# (a first start on a new machine takes a while: it compiles the window's code)
$wait = [Diagnostics.Stopwatch]::StartNew()
do { $script:bar = [W]::FindWindow([NullString]::Value, 'perf-bar'); if ($script:bar -ne [IntPtr]::Zero) { break }; Start-Sleep 2 } while ($wait.Elapsed.TotalSeconds -lt 90)
if ($script:bar -eq [IntPtr]::Zero) { Write-Host "INFO the colour window did not open: $(Get-Content -Raw $barScript.Replace('.ps1', '.err'))" }
$notes = @(Get-Process notepad | Where-Object MainWindowHandle | ForEach-Object MainWindowHandle)
$i = 0; foreach ($n in $notes) { [void][W]::MoveWindow($n, 80 + 60 * $i, 60 + 50 * $i, 520, 360, $true); $i++ }
Write-Host "INFO Windows build $([Environment]::OSVersion.Version.Build), $([Environment]::ProcessorCount) processors, $($notes.Count) Notepads, bar $($script:bar)"

# a window dragged round by its title bar for eight seconds; how often its cover was not where it belongs
function Drag {
  $h = $notes[-1]
  [void][W]::SetForegroundWindow($h); Start-Sleep -Milliseconds 800
  $w = Rect $h
  $cover = [IntPtr]::Zero
  foreach ($o in [W]::Top()) {
    if ([W]::Class($o) -ne 'rustyfiles.TrafficLight' -or -not [W]::IsWindowVisible($o)) { continue }
    $r = Rect $o
    if ([Math]::Abs($r.T - $w.T) -le 2 -and [Math]::Abs($r.Rt - $w.Rt) -le 12) { $cover = $o; break }
  }
  $x = $w.L + 200; $y = $w.T + 12; $looks = 0; $behind = 0
  $c = if ($cover -ne [IntPtr]::Zero) { Rect $cover }
  MoveTo $x $y; Start-Sleep -Milliseconds 200
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
  $clock = [Diagnostics.Stopwatch]::StartNew(); $k = 0
  while ($clock.Elapsed.TotalSeconds -lt 8) {
    $k++
    MoveTo ([int]($x + 150 * [Math]::Sin($k / 12))) ([int]($y + 90 * (1 - [Math]::Cos($k / 12))))
    Start-Sleep -Milliseconds 15
    if ($cover -eq [IntPtr]::Zero) { continue }
    $n = Rect $h; $o = Rect $cover; $looks++
    if ([Math]::Abs(($o.L - $n.L) - ($c.L - $w.L)) -gt 2 -or [Math]::Abs(($o.T - $n.T) - ($c.T - $w.T)) -gt 2) { $behind++ }
  }
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 300
  [void][W]::MoveWindow($h, $w.L, $w.T, $w.Rt - $w.L, $w.B - $w.T, $true)
  @($looks, $behind)
}

# how long after the title bar changes colour, and after the pointer reaches a circle, the cover shows it (milliseconds)
function Latency {
  [void][W]::SetForegroundWindow($script:bar); Park; Start-Sleep 2
  $cover = BarCover
  if ($cover -eq [IntPtr]::Zero) { return $null }
  $c = Rect $cover; $f = Rect $script:bar
  $spot = @(($c.L + 4), ($c.T + 16)); $outside = @(($c.L - 30), ($c.T + 16))
  # the window's colour is changed, and the answer is how much later than the window the cover shows it
  $change = {
    param($k)
    [void][W]::PostMessage($script:bar, 0x8005, [IntPtr]::Zero, [IntPtr]::Zero)
    $wanted = if ($k % 2) { 0x00F0DCC8 } else { 0x005A2828 }
    [void][W]::Until($outside[0], $outside[1], $wanted)
    [W]::Until($spot[0], $spot[1], $wanted)
  }
  # by itself, with nothing the add-on could notice
  $colour = @()
  foreach ($k in 1..10) { $colour += & $change $k; Start-Sleep -Milliseconds (700 + 37 * $k) }
  # right after a click in the window, as a person changing a tab or a page does it
  $clicked = @()
  foreach ($k in 11..20) {
    MoveTo ($f.L + 100) ($f.T + 150); Start-Sleep -Milliseconds (700 + 37 * ($k - 10))
    [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60; [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
    $clicked += & $change $k
  }
  $hover = @()
  foreach ($k in 1..10) {
    Park; Start-Sleep -Milliseconds (250 + 23 * $k)
    [void][W]::SetCursorPos($f.Rt - 18, $c.T + 16)
    # (the red circle, drawn darker under the pointer; read beside its middle, where the pointer brings up a sign)
    $hover += [W]::Until($f.Rt - 14, $c.T + 16, 0x00434AC6)
  }
  Park
  @{ colour = $colour; clicked = $clicked; hover = $hover }
}

function Median($v) { $s = @($v | Sort-Object); if (-not $s.Count) { return $null }; $s[[int][Math]::Floor($s.Count / 2)] }
function Usage($p, $seconds) {
  $dwm = Get-Process dwm
  $p.Refresh()
  $a = [uint64]0; [void][W]::QueryProcessCycleTime($p.Handle, [ref]$a); $t = $p.TotalProcessorTime; $d = ($dwm | ForEach-Object TotalProcessorTime | Measure-Object -Property TotalMilliseconds -Sum).Sum
  $clock = [Diagnostics.Stopwatch]::StartNew()
  Start-Sleep $seconds
  $p.Refresh(); $dwm = Get-Process dwm
  $b = [uint64]0; [void][W]::QueryProcessCycleTime($p.Handle, [ref]$b)
  $s = $clock.Elapsed.TotalSeconds
  @{ mcycles = ($b - $a) / 1e6 / $s; cpu = ($p.TotalProcessorTime - $t).TotalMilliseconds / $s
     dwm = (($dwm | ForEach-Object TotalProcessorTime | Measure-Object -Property TotalMilliseconds -Sum).Sum - $d) / $s }
}

if ($Drive) {
  while (-not (Test-Path $Until)) {
    $copy = Control
    if ($copy -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 300; continue }
    Write-Host 'INFO a copy under the profiler: kept busy'
    Start-Sleep 3
    [void][W]::SetForegroundWindow($notes[0]); Park; Start-Sleep 8
    $null = Drag
    $null = Latency
    [void][W]::PostMessage($copy, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep 3
  }
  Get-Process notepad, chrome -ErrorAction SilentlyContinue | Stop-Process -Force
  $opened[-1] | Stop-Process -Force -ErrorAction SilentlyContinue
  return
}

$builds = @{ before = (Resolve-Path $Before).Path; after = (Resolve-Path $After).Path }
$rows = @()
foreach ($round in 1..$Rounds) {
  foreach ($name in 'none', 'before', 'after') {
    $p = $null
    if ($name -ne 'none') { $p = Start-Process $builds[$name] -ArgumentList '--start' -PassThru; $null = $p.Handle }
    [void][W]::SetForegroundWindow($notes[0]); Park; Start-Sleep 7
    $row = [ordered]@{ round = $round; build = $name }
    if ($p) {
      $idle = Usage $p 20
      $row.idleMcycles = $idle.mcycles; $row.idleCpu = $idle.cpu; $row.idleDwm = $idle.dwm
      $a = [uint64]0; [void][W]::QueryProcessCycleTime($p.Handle, [ref]$a); $clock = [Diagnostics.Stopwatch]::StartNew()
      $drag = Drag
      $b = [uint64]0; [void][W]::QueryProcessCycleTime($p.Handle, [ref]$b)
      $row.dragMcycles = ($b - $a) / 1e6 / $clock.Elapsed.TotalSeconds; $row.looks = $drag[0]; $row.behind = $drag[1]
      $late = Latency
      if ($late) {
        $row.colourMs = Median ($late.colour | Where-Object { $_ -ge 0 }); $row.colourMissed = @($late.colour | Where-Object { $_ -lt 0 }).Count
        $row.clickColourMs = Median ($late.clicked | Where-Object { $_ -ge 0 }); $row.clickColourMissed = @($late.clicked | Where-Object { $_ -lt 0 }).Count
        $row.hoverMs = Median ($late.hover | Where-Object { $_ -ge 0 }); $row.hoverMissed = @($late.hover | Where-Object { $_ -lt 0 }).Count
      }
      $p.Refresh()
      $row.privateMB = $p.PrivateMemorySize64 / 1MB; $row.handles = $p.HandleCount
      $row.gdi = [W]::GetGuiResources($p.Handle, 0); $row.user = [W]::GetGuiResources($p.Handle, 1)
      [void][W]::PostMessage((Control), 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
      if (-not $p.WaitForExit(5000)) { $p.Kill(); Write-Host "INFO $name did not leave when asked" }
    } else {
      $dwm = Get-Process dwm
      $d = ($dwm | ForEach-Object TotalProcessorTime | Measure-Object -Property TotalMilliseconds -Sum).Sum
      Start-Sleep 20
      $row.idleDwm = (((Get-Process dwm) | ForEach-Object TotalProcessorTime | Measure-Object -Property TotalMilliseconds -Sum).Sum - $d) / 20
    }
    Write-Host "ROW $($row | ConvertTo-Json -Compress)"
    $rows += [pscustomobject]$row
  }
}
Get-Process notepad, chrome -ErrorAction SilentlyContinue | Stop-Process -Force
$opened[-1] | Stop-Process -Force -ErrorAction SilentlyContinue

Write-Host 'TABLE build: median (lowest to highest) over the rounds'
foreach ($what in 'idleMcycles', 'idleCpu', 'idleDwm', 'dragMcycles', 'behind', 'looks', 'colourMs', 'colourMissed', 'clickColourMs', 'clickColourMissed', 'hoverMs', 'hoverMissed', 'privateMB', 'handles', 'gdi', 'user') {
  $line = "TABLE $what"
  foreach ($name in 'none', 'before', 'after') {
    $v = @($rows | Where-Object build -eq $name | ForEach-Object { $_.$what } | Where-Object { $null -ne $_ } | Sort-Object)
    if ($v.Count) { $line += " | $name {0:N1} ({1:N1} to {2:N1})" -f (Median $v), $v[0], $v[-1] }
  }
  Write-Host $line
}
