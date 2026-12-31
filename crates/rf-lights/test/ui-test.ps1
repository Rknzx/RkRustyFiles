# Traffic Lights tried on a real Windows desktop, as a person would use it: the circles are found by their colour on screen, the
# pointer is moved to them and the button pressed, and the window is asked what happened. Pictures go into the log as text.
param([string]$App = 'publish/rustyfiles.exe', [string]$Addon = 'addon/trafficlights.exe')
. "$PSScriptRoot/common.ps1"

# the add-on where it would be installed, so that it finds the `look.json` rustyfiles keeps two folders up
$root = Join-Path $env:TEMP 'addons'
$dir = Join-Path $root 'trafficlights/test'
New-Item -ItemType Directory -Force $dir | Out-Null
Copy-Item $Addon (Join-Path $dir 'trafficlights.exe')
# the program has an icon of its own, and a shortcut to it (as rustyfiles puts one on the desktop) shows it
function IconDots($path) {
  $bits = [System.Drawing.Icon]::ExtractAssociatedIcon($path).ToBitmap()
  foreach ($want in @(@(255, 95, 87), @(40, 200, 64), @(254, 188, 46))) {
    $n = 0
    for ($y = 0; $y -lt $bits.Height; $y++) { for ($x = 0; $x -lt $bits.Width; $x++) {
      $p = $bits.GetPixel($x, $y)
      if ($p.A -gt 200 -and [Math]::Abs($p.R - $want[0]) + [Math]::Abs($p.G - $want[1]) + [Math]::Abs($p.B - $want[2]) -lt 60) { $n++ }
    } }
    $n
  }
}
$exe = Join-Path $dir 'trafficlights.exe'
$link = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Traffic Lights.lnk'
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link); $shortcut.TargetPath = $exe; $shortcut.Save()
foreach ($what in @(@('the program', $exe), @('its desktop shortcut', $link))) {
  $n = @(IconDots $what[1])
  Write-Host "INFO $($what[0]) icon has $($n -join ', ') pixels of red, green, yellow"
  Check "$($what[0]) shows the add-on's icon" (@($n | Where-Object { $_ -ge 6 }).Count -eq 3)
}
Remove-Item $link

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
# (a program's first start on a fresh machine can take far longer than any later one: its window is waited for, not guessed at)
function Started($process) { for ($i = 0; $i -lt 60 -and (MainWindow $process) -eq [IntPtr]::Zero; $i++) { Start-Sleep 1 }; Start-Sleep 8 }
foreach ($case in @(@('chrome-english', 'en-US', 'right'), @('chrome-hebrew', 'he', 'left'))) {
  Start-Process $chrome -ArgumentList "--lang=$($case[1])", '--no-first-run', '--no-default-browser-check', "--user-data-dir=$env:TEMP/$($case[0])", '--window-position=60,0', '--window-size=900,600', 'about:blank'
  Started 'chrome'
  Try-Program $case[0] 'chrome' $case[2]
  Stop-Process -Name chrome -Force -ErrorAction SilentlyContinue; Start-Sleep 3
}

# File Explorer on Windows 10, where Windows draws its buttons as it does a plain title bar's
if ([Environment]::OSVersion.Version.Build -lt 22000) {
  Start-Process explorer 'C:\Windows'; Start-Sleep 8
  $files = @([W]::Top() | Where-Object { [W]::Class($_) -eq 'CabinetWClass' -and [W]::IsWindowVisible($_) })
  Check 'File Explorer opened' ($files.Count -gt 0)
  if ($files.Count) { Under 'explorer' $files[0]; [void][W]::PostMessage($files[0], 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 2 }
}

# Chrome's picture-in-picture windows, of a video and of a page, have controls of their own: nothing is laid over them
$work = Join-Path $env:TEMP 'pip'; New-Item -ItemType Directory -Force $work | Out-Null
Set-Content (Join-Path $work 'pip.html') @'
<!doctype html><meta charset=utf-8><title>pip test</title>
<body style="margin:0;background:#ddd;height:100vh">
<canvas id=c width=320 height=180></canvas><video id=v muted playsinline style="width:320px"></video>
<script>
const c = document.getElementById('c').getContext('2d'); let n = 0;
setInterval(() => { c.fillStyle = n++ % 2 ? '#357' : '#375'; c.fillRect(0, 0, 320, 180) }, 100);
const v = document.getElementById('v'); v.srcObject = document.getElementById('c').captureStream(10); v.play();
document.body.onclick = e => (e.clientX < innerWidth / 2 ? v.requestPictureInPicture()
  : documentPictureInPicture.requestWindow({ width: 300, height: 420 }).then(w => { w.document.body.style.background = '#223' }))
  .catch(x => document.title = 'error ' + x);
</script>
'@
foreach ($lang in 'he', 'en-US') {
  Start-Process $chrome -ArgumentList "--lang=$lang", '--no-first-run', '--no-default-browser-check', '--autoplay-policy=no-user-gesture-required', "--user-data-dir=$work/$lang", '--window-position=60,40', '--window-size=900,600', "file:///$($work -replace '\\', '/')/pip.html"
  Started 'chrome'
  $main = MainWindow 'chrome'
  foreach ($kind in @(@('video', 0.25), @('page', 0.75))) {
    Front $main
    $r = Frame $main
    Click ([int]($r.L + ($r.Rt - $r.L) * $kind[1])) ([int]($r.T + ($r.B - $r.T) * 0.75)); Start-Sleep 5
    $ids = @(Get-Process chrome -ErrorAction SilentlyContinue | ForEach-Object Id)
    $over = @([W]::Top() | Where-Object { $i = 0; [void][W]::GetWindowThreadProcessId($_, [ref]$i); $q = Frame $_
      $ids -contains $i -and $_ -ne $main -and [W]::IsWindowVisible($_) -and ([W]::GetWindowLong($_, -20) -band 8) -ne 0 -and ($q.Rt - $q.L) -gt 150 -and ($q.B - $q.T) -gt 100 })
    Check "$lang picture-in-picture of a $($kind[0]) opened" ($over.Count -eq 1)
    if ($over.Count -ne 1) { continue }
    $p = Frame $over[0]
    MoveTo ([int](($p.L + $p.Rt) / 2)) ([int](($p.T + $p.B) / 2)); Start-Sleep 2
    Picture "pip-$lang-$($kind[0])" $over[0]
    # (only what stands above it: the page's own window lies behind, with circles of its own)
    $order = @([W]::Top())
    $laid = @($order[0..([Array]::IndexOf($order, $over[0]))] | Where-Object { [W]::Class($_) -eq 'rustyfiles.TrafficLight' -and [W]::IsWindowVisible($_) } | ForEach-Object { Rect $_ } |
      Where-Object { $_.Rt -gt $p.L -and $_.L -lt $p.Rt -and $_.B -gt $p.T -and $_.T -lt $p.T + 40 })
    Check "$lang picture-in-picture of a $($kind[0]) has nothing laid over it" ($laid.Count -eq 0)
    [void][W]::PostMessage($over[0], 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 3
  }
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
$switch = @(377, 117); $reset = @(95, 525); $closer = @(283, 405); $farther = @(383, 405); $smaller = @(79, 405); $bigger = @(179, 405)
# how wide the circle found at a place is, and where its middle is: from the pixels of its colour round that place
function Across($at, $want) {
  $img = Grab; $xs = @(); $ys = @()
  foreach ($y in [Math]::Max(0, $at[1] - 22)..[Math]::Min($img.Height - 1, $at[1] + 22)) { foreach ($x in [Math]::Max(0, $at[0] - 22)..[Math]::Min($img.Width - 1, $at[0] + 22)) {
    $p = $img.GetPixel($x, $y)
    if ([Math]::Abs($p.R - $want[0]) + [Math]::Abs($p.G - $want[1]) + [Math]::Abs($p.B - $want[2]) -le 6) { $xs += $x; $ys += $y }
  } }
  $img.Dispose()
  if (-not $xs.Count) { return @(0, $at[0], $at[1]) }
  $mx = $xs | Measure-Object -Minimum -Maximum; $my = $ys | Measure-Object -Minimum -Maximum
  @([int]($mx.Maximum - $mx.Minimum + 1), [int](($mx.Minimum + $mx.Maximum + 1) / 2), [int](($my.Minimum + $my.Maximum + 1) / 2))
}
# a circle's height, lower and higher: close, maximise, minimise
function Lower($row) { Press (125 + $row * 100) 472 }
function Higher($row) { Press (187 + $row * 100) 472 }
function Swatch($row, $i) { @((124 + $i * 31), (172 + $row * 76)) }
function Pick($row, $i) { $p = Swatch $row $i; Press $p[0] $p[1] }
# the signs on offer, in order: cross, plus, minus, square, arrows, up, down, dot, none
function PickSign($row, $i) { Press (124 + $i * 31) (204 + $row * 76) }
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
$darkSwitch = @(377, 525)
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
Press $reset[0] $reset[1]; Start-Sleep 1

# the pixels of a sign: what on the circle is nearer to the sign's ink than to the circle's colour (the colours are the usual
# ones here), the pointer resting between two circles so that all three show their signs and none is darkened
function Signs($d, $name, $h) {
  [void][W]::SetCursorPos([int](($d.red[0] + $d.green[0]) / 2), $d.red[1]); Start-Sleep -Milliseconds 900
  $img = Grab; $all = @{}
  foreach ($c in 'red', 'green', 'yellow') {
    $want = $colours[$c]
    $off = { param($x, $y) $p = $img.GetPixel($x, $y); [Math]::Abs($p.R - $want[0]) + [Math]::Abs($p.G - $want[1]) + [Math]::Abs($p.B - $want[2]) }
    # (the circle's exact middle, from the pixels of its colour round where it was found)
    $xs = @(); $ys = @()
    foreach ($y in ($d[$c][1] - 8)..($d[$c][1] + 8)) { foreach ($x in ($d[$c][0] - 8)..($d[$c][0] + 8)) { if ((& $off $x $y) -le 6) { $xs += $x; $ys += $y } } }
    $ink = @()
    if ($xs.Count) {
      $mx = $xs | Measure-Object -Minimum -Maximum; $my = $ys | Measure-Object -Minimum -Maximum
      $cx = [int](($mx.Minimum + $mx.Maximum + 1) / 2); $cy = [int](($my.Minimum + $my.Maximum + 1) / 2)
      # (the ink is 35 % of the colour: a pixel is the sign's when it has gone 0.42 of the way there)
      $far = 0.42 * 0.65 * ($want[0] + $want[1] + $want[2])
      foreach ($y in -5..4) { foreach ($x in -5..4) {
        if (($x + 0.5) * ($x + 0.5) + ($y + 0.5) * ($y + 0.5) -gt 25) { continue }
        if ((& $off ($cx + $x) ($cy + $y)) -gt $far) { $ink += "$x,$y" }
      } }
    }
    $all[$c] = $ink
  }
  $img.Dispose()
  Picture "signs-$name" $h
  $all
}
# how many pixels two signs differ by, the second moved by up to one pixel to make the best of it
function Unlike($one, $two) {
  $best = 99
  foreach ($mx in -1, 0, 1) { foreach ($my in -1, 0, 1) {
    $moved = @($two | ForEach-Object { $x, $y = $_ -split ','; "$([int]$x + $mx),$([int]$y + $my)" })
    $d = @($one | Where-Object { $moved -notcontains $_ }).Count + @($moved | Where-Object { $one -notcontains $_ }).Count
    if ($d -lt $best) { $best = $d }
  } }
  $best
}
# (beside the settings window, which is in the middle of the screen)
[void][W]::MoveWindow($note, 0, 0, 600, 130, $true)
Front $note; $n = Dots $note; Front $rusty; $r = Dots $rusty
if ($n.red -and $n.green -and $n.yellow -and $r.red -and $r.green -and $r.yellow) {
  $first = OpenAddon
  Front $note; $plain = Signs $n 'default-notepad' $note
  Front $rusty; $theirs = Signs $r 'default-rustyfiles' $rusty
  foreach ($c in 'red', 'green', 'yellow') {
    Write-Host "INFO default $c sign: $($plain[$c].Count) pixels in notepad, $($theirs[$c].Count) in rustyfiles, $(Unlike $plain[$c] $theirs[$c]) unlike"
    Check "the $c circle's sign is the same in rustyfiles as elsewhere" ($plain[$c].Count -gt 3 -and (Unlike $plain[$c] $theirs[$c]) -le 4)
  }
  Front (Settings)
  PickSign 0 4; PickSign 1 5; PickSign 2 7
  Check 'the chosen signs are kept' ((Chosen 'CloseSign') -eq 4 -and (Chosen 'MaximiseSign') -eq 5 -and (Chosen 'MinimiseSign') -eq 7)
  Shot 'window-signs'
  Front $note; $new = Signs $n 'chosen-notepad' $note
  Front $rusty; $theirs = Signs $r 'chosen-rustyfiles' $rusty
  foreach ($c in 'red', 'green', 'yellow') {
    Write-Host "INFO chosen $c sign: $($new[$c].Count) pixels in notepad, $(Unlike $plain[$c] $new[$c]) unlike the usual one, $(Unlike $new[$c] $theirs[$c]) unlike rustyfiles'"
    Check "the $c circle shows the sign chosen for it" ($new[$c].Count -gt 3 -and (Unlike $plain[$c] $new[$c]) -gt 4)
    Check "the $c circle's chosen sign is the same in rustyfiles" ((Unlike $new[$c] $theirs[$c]) -le 4)
  }
  Front (Settings); PickSign 0 8
  Front $note; $new = Signs $n 'none-notepad' $note
  Front $rusty; $theirs = Signs $r 'none-rustyfiles' $rusty
  Check 'a circle can be left without a sign' ($new.red.Count -eq 0 -and $theirs.red.Count -eq 0)

  # the gap: farther apart and closer together, as far as each goes
  foreach ($case in @(@('farther apart', $farther, 4, 16), @('as far apart as it goes', $farther, 10, 24), @('as close as it goes', $closer, 14, 2))) {
    Front (Settings)
    foreach ($i in 1..$case[2]) { Press $case[1][0] $case[1][1] }
    Check "$($case[0]): the gap is kept as $($case[3]) px" ((Chosen 'Gap') -eq $case[3])
    foreach ($where in @(@('another program', $note), @('rustyfiles', $rusty))) {
      Front $where[1]; $d = Dots $where[1]
      if (-not ($d.red -and $d.green -and $d.yellow)) { Check "$($case[0]): three circles in $($where[0])" $false; continue }
      $one = [Math]::Abs($d.red[0] - $d.green[0]); $two = [Math]::Abs($d.green[0] - $d.yellow[0])
      Write-Host "INFO $($case[0]) in $($where[0]): middles $one and $two px apart, at y=$($d.red[1]),$($d.green[1]),$($d.yellow[1])"
      Check "$($case[0]) in $($where[0])" ([Math]::Abs($one - 12 - $case[3]) -le 1 -and [Math]::Abs($two - 12 - $case[3]) -le 1)
      Check "$($case[0]) in $($where[0]): still level" ([Math]::Abs($d.red[1] - $d.green[1]) -le 1 -and [Math]::Abs($d.red[1] - $d.yellow[1]) -le 1)
      Picture "gap-$($case[3])-$($where[0] -replace ' ', '-')" $where[1]
    }
  }
  # each circle's height: close a little up, hide as far down as it goes
  Front (Settings)
  foreach ($i in 1..3) { Higher 0 }
  foreach ($i in 1..10) { Lower 2 }
  # (PowerShell reads a number below nothing back from the registry as a very large one)
  $kept = @('CloseLift', 'MaximiseLift', 'MinimiseLift' | ForEach-Object { $v = [long](Chosen $_); if ($v -gt 2147483647) { $v - 4294967296 } else { $v } })
  Write-Host "INFO heights kept: $($kept -join ', ')"
  Check 'the chosen heights are kept' (($kept -join ',') -eq '3,0,-8')
  Shot 'window-heights'
  foreach ($where in @(@('another program', $note), @('rustyfiles', $rusty))) {
    Front $where[1]; $d = Dots $where[1]
    if (-not ($d.red -and $d.green -and $d.yellow)) { Check "heights: three circles in $($where[0])" $false; continue }
    $up = $d.green[1] - $d.red[1]; $down = $d.yellow[1] - $d.green[1]
    Write-Host "INFO heights in $($where[0]): red $up px above green, yellow $down px below it"
    Check "in $($where[0]) the close circle stands higher" ($up -ge 2 -and $up -le 4)
    Check "in $($where[0]) the hide circle stands lower" ($down -ge 6 -and $down -le 9)
    Picture "heights-$($where[0] -replace ' ', '-')" $where[1]
  }
  # the size: bigger and smaller, as far as each goes
  Front (Settings); Press $reset[0] $reset[1]; Start-Sleep 1
  foreach ($case in @(@('bigger', $bigger, 2, 16), @('as big as they go', $bigger, 5, 20), @('as small as they go', $smaller, 9, 8), @('a step up again', $bigger, 1, 10), @('big for the clicks', $bigger, 5, 20))) {
    Front (Settings)
    foreach ($i in 1..$case[2]) { Press $case[1][0] $case[1][1] }
    Check "$($case[0]): the size is kept as $($case[3]) px" ((Chosen 'Size') -eq $case[3])
    Shot "window-size-$($case[3])"
    foreach ($where in @(@('another program', $note), @('rustyfiles', $rusty))) {
      Front $where[1]; $d = Dots $where[1]
      if (-not ($d.red -and $d.green -and $d.yellow)) { Check "$($case[0]): three circles in $($where[0])" $false; continue }
      $m = @{}; foreach ($c in 'red', 'green', 'yellow') { $m[$c] = @(Across $d[$c] $colours[$c]) }
      $one = [Math]::Abs($m.red[1] - $m.green[1]); $two = [Math]::Abs($m.green[1] - $m.yellow[1])
      Write-Host "INFO $($case[0]) in $($where[0]): circles $($m.red[0]), $($m.green[0]), $($m.yellow[0]) px across, middles $one and $two px apart, at y=$($m.red[2]),$($m.green[2]),$($m.yellow[2])"
      Check "$($case[0]) in $($where[0]): the circles are that wide" (@('red', 'green', 'yellow' | Where-Object { [Math]::Abs($m[$_][0] - $case[3]) -le 2 }).Count -eq 3)
      Check "$($case[0]) in $($where[0]): the gap between them is as it was" ([Math]::Abs($one - $case[3] - 8) -le 1 -and [Math]::Abs($two - $case[3] - 8) -le 1)
      Check "$($case[0]) in $($where[0]): still level" ([Math]::Abs($m.red[2] - $m.green[2]) -le 1 -and [Math]::Abs($m.red[2] - $m.yellow[2]) -le 1)
      Picture "size-$($case[3])-$($where[0] -replace ' ', '-')" $where[1]
    }
  }
  # the biggest take the pointer out to their rims, and do their job there
  Front $note; $d = Dots $note; $g = @(Across $d.green $colours.green); $was = [W]::IsZoomed($note)
  Click ($g[1] + 7) $g[2]
  Check 'a click by the rim of a big green circle maximises' ([W]::IsZoomed($note) -ne $was)
  $d = Dots $note
  if ($d.red -and $d.green -and $d.yellow) {
    $m = @('red', 'green', 'yellow' | ForEach-Object { (@(Across $d[$_] $colours[$_]))[0] })
    Write-Host "INFO maximised, the biggest circles are $($m -join ', ') px across"
    Check 'maximised, the biggest circles are all there and fit the title bar' (@($m | Where-Object { $_ -ge 17 -and $_ -le 21 }).Count -eq 3)
  } else { Check 'maximised, the biggest circles are all there and fit the title bar' $false }
  Picture 'size-20-maximised' $note
  [void][W]::ShowWindow($note, 9); Start-Sleep 1

  # a circle that was moved still does its job, where it now is
  Front $note; $d = Dots $note; $was = [W]::IsZoomed($note)
  Click $d.green[0] $d.green[1]
  Check 'moved closer, the green circle still maximises' ([W]::IsZoomed($note) -ne $was)
  [void][W]::ShowWindow($note, 9); Start-Sleep 1
  Front (Settings)
  Press $reset[0] $reset[1]; Start-Sleep 1
  Check 'reset puts the size back' ((Chosen 'Size') -eq 12)
  Check 'reset puts signs, gap and heights back' ((Chosen 'CloseSign') -eq 0 -and (Chosen 'MaximiseSign') -eq 1 -and (Chosen 'MinimiseSign') -eq 2 -and (Chosen 'Gap') -eq 8 -and (Chosen 'CloseLift') -eq 0 -and (Chosen 'MinimiseLift') -eq 0)
  [void][W]::PostMessage((Settings), 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 1
} else {
  Check 'circles in both places to try signs and gap on' $false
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

# ended or killed in the middle of a drag: the window has its buttons again, at once or at the next start
if (Running) {
  Start-Process notepad; Start-Sleep 8; $note = MainWindow 'notepad'
  [void][W]::MoveWindow($note, 100, 80, 700, 420, $true); Front $note
  $f = Frame $note; Hold ([int](($f.L + $f.Rt) / 2)) ($f.T + 12) 6 3
  Check 'mid-drag the window buttons are switched off' (-not (Whole $note))
  [void][W]::PostMessage((Window 'rustyfiles.TrafficLights'), 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep 2
  Check 'ended mid-drag, the add-on gives them back' ((Whole $note) -and -not (Running))
  LetGo
  Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start'; Start-Sleep 4
  $f = Frame $note; Hold ([int](($f.L + $f.Rt) / 2)) ($f.T + 12) 6 3
  $id = 0; [void][W]::GetWindowThreadProcessId((Window 'rustyfiles.TrafficLights'), [ref]$id)
  Stop-Process -Id $id -Force; Start-Sleep 1
  LetGo
  Check 'killed mid-drag, they stay off for the moment' (-not (Whole $note))
  Start-Process (Join-Path $dir 'trafficlights.exe') -ArgumentList '--start'; Start-Sleep 4
  Check 'and the next start gives them back' (Whole $note)
  Stop-Process -Name notepad -Force -ErrorAction SilentlyContinue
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
