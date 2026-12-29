# Where Traffic Lights spends its time, function by function, measured by fast-anything (https://github.com/EL4CTEO/fast-anything,
# installed beforehand). It times a private copy of the add-on alone, outside the workspace, while perf.ps1 keeps it busy.
$ErrorActionPreference = 'Stop'
$here = Split-Path $PSScriptRoot
$copy = Join-Path $env:TEMP 'lights-scan'
Remove-Item -Recurse -Force $copy -ErrorAction SilentlyContinue
New-Item -ItemType Directory $copy | Out-Null
Copy-Item -Recurse (Join-Path $here 'src') $copy
# (the crate's own manifest, without what it takes from the workspace)
$manifest = Get-Content -Raw (Join-Path $here 'Cargo.toml')
$manifest = $manifest -replace 'edition\.workspace = true', 'edition = "2024"' -replace '(?m)^(license|publish)\.workspace = true\r?\n', ''
Set-Content (Join-Path $copy 'Cargo.toml') "$manifest`n[workspace]`n"
Set-Content (Join-Path $copy '.gitignore') "target/`n"
Set-Location $copy
git init -q; git add -A; git -c user.name=scan -c user.email=scan@localhost commit -qm copy
cargo generate-lockfile -q
cargo build -q --release
git add -A; git -c user.name=scan -c user.email=scan@localhost commit -qm lock

$done = Join-Path $env:TEMP 'scan-done'
Remove-Item $done -ErrorAction SilentlyContinue
$driver = Start-Process pwsh -ArgumentList '-NoProfile', '-File', (Join-Path $PSScriptRoot 'perf.ps1'), '-Drive', '-Until', $done -PassThru -NoNewWindow
Start-Sleep 40
$ErrorActionPreference = 'Continue'
# (the .cmd by name: PowerShell's own wrapper drops the `--`)
fast-anything.cmd scan --details --timeout 420 -- cargo run --release -- --start
Write-Host "INFO scan ended with $LASTEXITCODE"
New-Item -ItemType File $done | Out-Null
if (-not $driver.WaitForExit(120000)) { $driver.Kill() }
