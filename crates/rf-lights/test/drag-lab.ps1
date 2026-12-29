# Which way of asking moves another program's window, when the mouse was pressed on a window of ours lying over its title
# bar, as a cover does? Each way is tried on Notepad, and the window's travel is printed.
. "$PSScriptRoot/common.ps1"

$coverScript = Join-Path $env:TEMP 'drag-lab-cover.ps1'
Set-Content -Encoding UTF8 $coverScript @'
param([long]$target, [string]$way, [int]$x, [int]$y, [string]$log)
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @"
using System; using System.Drawing; using System.IO; using System.Runtime.InteropServices; using System.Windows.Forms;
public class Lab : Form {
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool ReleaseCapture();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool on);
  [DllImport("user32.dll")] static extern bool GetKeyboardState(byte[] s);
  [DllImport("user32.dll")] static extern bool SetKeyboardState(byte[] s);
  [DllImport("user32.dll")] static extern short GetKeyState(int k);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern short GetAsyncKeyState(int k);
  public IntPtr Target; public string Way, LogPath; bool fired; Point from;
  public Lab() { FormBorderStyle = FormBorderStyle.None; StartPosition = FormStartPosition.Manual; ShowInTaskbar = false; TopMost = true; BackColor = Color.Orange; }
  protected override CreateParams CreateParams { get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x80 | 0x08; return p; } }
  protected override bool ShowWithoutActivation { get { return true; } }
  void Say(string s) { File.AppendAllText(LogPath, s + "\r\n"); }
  protected override void WndProc(ref Message m) { if (m.Msg == 0x21) { m.Result = (IntPtr)3; return; } base.WndProc(ref m); }
  protected override void OnMouseUp(MouseEventArgs e) {
    if (e.Button == MouseButtons.Right) {
      var p = Cursor.Position; var at = (IntPtr)((p.Y << 16) | (p.X & 0xffff)); SetForegroundWindow(Target);
      if (Way == "menu-popup") PostMessage(Target, 0x313, IntPtr.Zero, at);
      else if (Way == "menu-ncrbutton") PostMessage(Target, 0xA5, (IntPtr)2, at);
      else if (Way == "menu-context") PostMessage(Target, 0x7B, Target, at);
      Say("menu asked");
    }
    base.OnMouseUp(e);
  }
  protected override void OnMouseDown(MouseEventArgs e) {
    if (e.Button != MouseButtons.Left) { base.OnMouseDown(e); return; } from = e.Location; fired = false; Say("down, front is target: " + (GetForegroundWindow() == Target)); base.OnMouseDown(e); }
  protected override void OnMouseMove(MouseEventArgs e) {
    if (!fired && e.Button == MouseButtons.Left && (Math.Abs(e.X - from.X) > 4 || Math.Abs(e.Y - from.Y) > 4)) { fired = true; Ask(); }
    base.OnMouseMove(e);
  }
  void Ask() {
    uint pid; uint theirs = GetWindowThreadProcessId(Target, out pid), ours = GetCurrentThreadId();
    Capture = false; ReleaseCapture();
    var move = (IntPtr)0xF012;
    if (Way == "syscommand") { SetForegroundWindow(Target); PostMessage(Target, 0x112, move, IntPtr.Zero); }
    else if (Way == "nclbuttondown") { SetForegroundWindow(Target); var p = Cursor.Position; PostMessage(Target, 0xA1, (IntPtr)2, (IntPtr)((p.Y << 16) | (p.X & 0xffff))); }
    else if (Way == "front-change") { SetForegroundWindow(Handle); SetForegroundWindow(Target); PostMessage(Target, 0x112, move, IntPtr.Zero); }
    else if (Way == "attach-held") {
      Say("attached: " + AttachThreadInput(ours, theirs, true));
      SetForegroundWindow(Target); PostMessage(Target, 0x112, move, IntPtr.Zero);
      var t = new Timer(); t.Interval = 30; t.Tick += (o, a) => { if (GetAsyncKeyState(1) < 0) return; t.Stop(); AttachThreadInput(ours, theirs, false); Say("detached on release"); }; t.Start();
    }
    else if (Way == "attach" || Way == "attach-keys") {
      bool on = AttachThreadInput(ours, theirs, true); Say("attached: " + on);
      if (Way == "attach-keys") { var s = new byte[256]; GetKeyboardState(s); s[1] |= 0x80; SetKeyboardState(s); }
      SetForegroundWindow(Target); PostMessage(Target, 0x112, move, IntPtr.Zero);
      var t = new Timer(); t.Interval = 150; t.Tick += (o, a) => { t.Stop(); AttachThreadInput(ours, theirs, false); Say("detached"); }; t.Start();
    }
    Say("asked, our thread sees the button down: " + (GetKeyState(1) < 0));
  }
}
"@
$f = [Lab]::new(); $f.Target = [IntPtr]$target; $f.Way = $way; $f.LogPath = $log
$f.Location = New-Object System.Drawing.Point ($x - 20), ($y - 10); $f.Size = New-Object System.Drawing.Size 40, 20
[System.Windows.Forms.Application]::Run($f)
'@

[void][W]::SystemParametersInfo(0x25, 1, [IntPtr]::Zero, 2)
$p = Start-Process notepad -PassThru; Start-Sleep 4
$h = MainWindow 'notepad'
Write-Host "INFO Windows build $([Environment]::OSVersion.Version.Build)"
function Try-Way($way, $what, [scriptblock]$prepare, [scriptblock]$act) {
  [void][W]::ShowWindow($h, 9); [void][W]::MoveWindow($h, 100, 100, 600, 400, $true); Front $h
  & $prepare
  $f = Frame $h; $x = $f.L + 250; $y = $f.T + 14
  $log = Join-Path $env:TEMP "drag-lab-$way-$what.log"; Remove-Item $log -ErrorAction SilentlyContinue
  $cover = Start-Process powershell -ArgumentList '-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', $coverScript, ([long]$h), $way, $x, $y, $log -PassThru
  Start-Sleep 6
  $was = Rect $h
  $said = & $act $x $y $was
  Write-Host "RESULT $way ($what): $said; $((Get-Content $log -ErrorAction SilentlyContinue) -join ' | ')"
  Stop-Process -Id $cover.Id -Force -ErrorAction SilentlyContinue
  [W]::keybd_event(0x1B, 0, 0, [UIntPtr]::Zero); [W]::keybd_event(0x1B, 0, 2, [UIntPtr]::Zero)
  [void][W]::SetCursorPos(500, 650); [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep 1
}
$pull = {
  param($x, $y, $was)
  MoveTo $x $y; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
  for ($i = 1; $i -le 15; $i++) { MoveTo ($x + $i * 10) ($y + $i * 6); Start-Sleep -Milliseconds 30 }
  Start-Sleep -Milliseconds 300
  $during = Rect $h
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 700
  $now = Rect $h
  "moved $($now.L - $was.L),$($now.T - $was.T) of 150,90 (while held $($during.L - $was.L),$($during.T - $was.T)), zoomed $([W]::IsZoomed($h))"
}
$toTop = {
  param($x, $y, $was)
  MoveTo $x $y; Start-Sleep -Milliseconds 300
  [W]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
  for ($i = 1; $i -le 15; $i++) { MoveTo ($x + $i * 4) ([int]($y * (15 - $i) / 15)); Start-Sleep -Milliseconds 30 }
  Start-Sleep -Milliseconds 700
  [W]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 1200
  "pulled to the top of the screen, zoomed $([W]::IsZoomed($h))"
}
$right = {
  param($x, $y, $was)
  [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 300
  [W]::mouse_event(8, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 60; [W]::mouse_event(16, 0, 0, 0, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 1200
  $menu = [W]::FindWindow('#32768', [NullString]::Value)
  "menu shown: $($menu -ne [IntPtr]::Zero -and [W]::IsWindowVisible($menu))"
}
foreach ($round in 1, 2, 3) {
  Try-Way 'attach-held' "pull $round" {} $pull
  Try-Way 'attach-held' "maximised $round" { [void][W]::ShowWindow($h, 3); Start-Sleep 2 } $pull
}
Try-Way 'attach-held' 'to the top' {} $toTop
Try-Way 'menu-popup' 'right button' {} $right
Try-Way 'menu-ncrbutton' 'right button' {} $right
Try-Way 'menu-context' 'right button' {} $right
Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
