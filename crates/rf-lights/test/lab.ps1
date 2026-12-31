# Only the sections named here, against a release build.
param([string]$Addon)
foreach ($only in 'help button', 'a tool window', 'always on top') {
  & "$PSScriptRoot/stress.ps1" -Addon $Addon -Only $only
}
