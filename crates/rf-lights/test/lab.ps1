# A look at one program's title bar under Traffic Lights: what Windows and the window say of its buttons, and pictures of it.
param([string]$Addon)
$ErrorActionPreference = 'Continue'
. "$PSScriptRoot/common.ps1"
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class L {
  [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint flags, uint ms, out IntPtr answer);
  [DllImport("user32.dll")] public static extern IntPtr GetWindowDpiAwarenessContext(IntPtr h);
  [DllImport("user32.dll")] public static extern int GetAwarenessFromDpiAwarenessContext(IntPtr c);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
[void][W]::SetThreadDpiAwarenessContext([IntPtr](-4))
function Tell($h) {
  $f = Frame $h; $w = Rect $h
  $b = New-Object W+R; [void][W]::DwmGetWindowAttribute($h, 5, [ref]$b, 16)
  $p = New-Object W+P; [void][W]::ClientToScreen($h, [ref]$p)
  $id = 0; [void][W]::GetWindowThreadProcessId($h, [ref]$id)
  Write-Host ("INFO window class={0} process={1} style={2:x8} ex={3:x8} dpi={4} awareness={5}" -f [W]::Class($h), (Get-Process -Id $id).ProcessName, [W]::GetWindowLong($h, -16), [W]::GetWindowLong($h, -20), [W]::GetDpiForWindow($h), [L]::GetAwarenessFromDpiAwarenessContext([L]::GetWindowDpiAwarenessContext($h)))
  Write-Host "INFO window $($w.L),$($w.T),$($w.Rt),$($w.B) visible $($f.L),$($f.T),$($f.Rt),$($f.B) client top $($p.Y) caption buttons $($b.L),$($b.T),$($b.Rt),$($b.B)"
  foreach ($dy in 2, 12, 20, 28) {
    $line = @(); $last = -999; $from = 0
    for ($x = $f.Rt - 1; $x -ge $f.Rt - 240; $x--) {
      $ans = [IntPtr]::Zero
      $at = [IntPtr][int](((($f.T + $dy) -band 0xffff) -shl 16) -bor ($x -band 0xffff))
      $sent = [L]::SendMessageTimeout($h, 0x84, [IntPtr]::Zero, $at, 2, 200, [ref]$ans)
      $code = if ($sent -eq [IntPtr]::Zero) { -100 } else { [int]$ans }
      if ($code -ne $last) { if ($last -ne -999) { $line += "$last from $from to $($f.Rt - $x - 1)" }; $last = $code; $from = $f.Rt - $x }
    }
    $line += "$last from $from to 240"
    Write-Host "INFO hit-test at y=+$dy, by distance from the right edge: $($line -join '; ')"
  }
}
function Overlays($h) {
  $f = Frame $h
  foreach ($o in [W]::Top()) {
    if ([W]::Class($o) -ne 'rustyfiles.TrafficLight' -or -not [W]::IsWindowVisible($o)) { continue }
    $r = Rect $o
    if ($r.Rt -lt $f.L -or $r.L -gt $f.Rt -or $r.B -lt $f.T -or $r.T -gt $f.B) { continue }
    Write-Host "INFO cover $($r.L - $f.L),$($r.T - $f.T) size $($r.Rt - $r.L)x$($r.B - $r.T) (from the window's left top; window is $($f.Rt - $f.L) wide)"
  }
}

$work = Join-Path $env:RUNNER_TEMP 'lab'; New-Item -ItemType Directory -Force $work | Out-Null
$page = (Invoke-WebRequest https://www.stremio.com/downloads -UseBasicParsing).Content
$links = [regex]::Matches($page, 'https://dl\.strem\.io/[^"''\s<>\\]+\.exe') | ForEach-Object Value | Sort-Object -Unique
Write-Host "INFO installers on the download page: $($links -join '  ')"
$links = @($links)
$i = 0
foreach ($url in $links | Where-Object { $_ -notmatch 'arm64|x86[^_]' }) {
  $i++; $setup = Join-Path $work "setup$i.exe"
  Write-Host "INFO installing $url"
  Invoke-WebRequest $url -OutFile $setup -UseBasicParsing
  $silent = if ($url -match 'shell-ng|StremioSetup') { '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-' } else { @('/S') }
  $p = Start-Process $setup -ArgumentList $silent -PassThru
  if (-not $p.WaitForExit(240000)) { Write-Host "INFO the installer did not end"; continue }
  Write-Host "INFO installer ended with $($p.ExitCode)"
}
$exes = Get-ChildItem -Path "$env:LOCALAPPDATA\Programs", "$env:ProgramFiles", "${env:ProgramFiles(x86)}" -Recurse -ErrorAction SilentlyContinue -Include 'stremio.exe', 'stremio-shell-ng.exe'
Write-Host "INFO programs: $($exes.FullName -join '  ')"
$add = Start-Process $Addon -ArgumentList '--start' -PassThru
Start-Sleep -Seconds 2
foreach ($exe in $exes) {
  Write-Host "INFO ===== $($exe.FullName) $($exe.VersionInfo.FileVersion)"
  $app = Start-Process $exe.FullName -PassThru
  Start-Sleep -Seconds 25
  $name = [IO.Path]::GetFileNameWithoutExtension($exe.Name)
  $h = MainWindow $name
  if ($h -eq [IntPtr]::Zero) { Write-Host "INFO it showed no window"; continue }
  [void][W]::MoveWindow($h, 60, 60, 900, 600, $true)
  [void][W]::SetForegroundWindow($h); Start-Sleep -Seconds 4
  Tell $h; Overlays $h; Picture "$name-normal" $h
  [void][W]::ShowWindow($h, 3); Start-Sleep -Seconds 3
  Write-Host 'INFO maximised'; Tell $h; Overlays $h; Picture "$name-maximised" $h
  Get-Process $name -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 2
}
Stop-Process -Id $add.Id -Force -ErrorAction SilentlyContinue
