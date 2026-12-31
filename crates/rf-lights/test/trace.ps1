# Switching to a window that lay behind another: when does Windows raise it, when does it say so, when is its cover over it?
param([string]$Addon)
. "$PSScriptRoot/common.ps1"
Add-Type @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading;
public static class Trace {
  [StructLayout(LayoutKind.Sequential)] struct Msg { public IntPtr h; public uint m; public IntPtr w, l; public uint time; public int x, y; }
  [DllImport("user32.dll")] static extern int GetMessage(out Msg m, IntPtr h, uint lo, uint hi);
  delegate void Proc(IntPtr hook, uint ev, IntPtr h, int obj, int child, uint thread, uint time);
  [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint lo, uint hi, IntPtr mod, Proc p, uint pid, uint tid, uint flags);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("kernel32.dll")] static extern uint GetTickCount();
  static readonly Stopwatch clock = Stopwatch.StartNew();
  static readonly List<string> log = new List<string>(); static Proc keep; static IntPtr A, B, Cover; static volatile bool on, stop;
  static void Say(string what) { if (on) lock (log) log.Add((DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalMilliseconds.ToString("F1") + " " + what); }
  static bool Higher(IntPtr lower, IntPtr upper) { for (var h = GetWindow(lower, 3); h != IntPtr.Zero; h = GetWindow(h, 3)) if (h == upper) return true; return false; }
  static string Name(IntPtr h) { return h == A ? "A" : h == B ? "B" : h == Cover ? "coverA" : null; }
  public static void Listen() {
    var t = new Thread(() => {
      keep = (hook, ev, h, obj, child, thread, time) => { var n = Name(h); if (n != null && child == 0 && (ev < 0x800B || ev > 0x800B)) Say("event 0x" + ev.ToString("X4") + " object " + obj + " " + n + " (made " + (int)(GetTickCount() - time) + " ms before)"); else if (ev == 3) Say("event FOREGROUND other " + h); };
      SetWinEventHook(1, 0x8FFF, IntPtr.Zero, keep, 0, 0, 0); Msg m; while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) { }
    });
    t.IsBackground = true; t.Start(); Thread.Sleep(300);
  }
  public static void Start(IntPtr a, IntPtr b, IntPtr cover) {
    A = a; B = b; Cover = cover; lock (log) log.Clear(); stop = false; on = true;
    var w = new Thread(() => {
      bool ab = false, ac = false, top = false; IntPtr front = GetForegroundWindow();
      while (!stop) {
        bool n1 = Higher(B, A), n2 = Higher(A, Cover), n3 = (GetWindowLong(Cover, -20) & 8) != 0; var f = GetForegroundWindow();
        if (n1 != ab) { ab = n1; Say("order: A above B = " + n1); }
        if (n2 != ac) { ac = n2; Say("order: cover above A = " + n2); }
        if (n3 != top) { top = n3; Say("cover topmost = " + n3); }
        if (f != front) { front = f; Say("GetForegroundWindow = " + (Name(f) ?? f.ToString())); }
        Thread.Yield();
      }
    });
    w.Priority = ThreadPriority.AboveNormal; w.Start(); Thread.Sleep(150); Say("switch now");
  }
  public static string[] Stop() { Thread.Sleep(250); stop = true; on = false; Thread.Sleep(20); lock (log) return log.ToArray(); }
}
'@
$dir = Join-Path $env:TEMP 'addons\trafficlights\lab'
New-Item -ItemType Directory -Force $dir | Out-Null
Copy-Item $Addon (Join-Path $dir 'trafficlights.exe')
[void][W]::SystemParametersInfo(0x25, 1, [IntPtr]::Zero, 2)
Write-Host "INFO Windows build $([Environment]::OSVersion.Version.Build)"
Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start'; Start-Sleep 4
function Note { $p = Start-Process notepad -PassThru; Start-Sleep 4; foreach ($o in [W]::Top()) { $id = 0; [void][W]::GetWindowThreadProcessId($o, [ref]$id); if ($id -eq $p.Id -and [W]::IsWindowVisible($o) -and [W]::Class($o) -eq 'Notepad') { return $o } } }
$a = Note; $b = Note
Write-Host "INFO A $a B $b"
[void][W]::MoveWindow($a, 100, 100, 600, 450, $true); [void][W]::MoveWindow($b, 480, 60, 480, 450, $true)
[Trace]::Listen()
foreach ($n in 1..10) {
  # (a click first: it gives this script the right to move windows to the front)
  [void][W]::SetCursorPos(1000, 740); [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
  Front $a; Front $b; [void][W]::SetCursorPos(990, 700); Start-Sleep -Milliseconds (700 + 37 * $n)
  $ca = Cover $a
  [Trace]::Start($a, $b, $ca); [void][W]::SetForegroundWindow($a); $lines = [Trace]::Stop()
  Write-Host "INFO switch $n"; $lines | ForEach-Object { Write-Host "INFO   $_" }
}
Get-Content (Join-Path $env:TEMP 'lights-timing.log') -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "INFO log $_" }
Get-Process notepad, trafficlights -ErrorAction SilentlyContinue | Stop-Process -Force
Write-Host 'RESULT 0 failed'
