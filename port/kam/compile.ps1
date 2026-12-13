# Pascal-only compile of the engine; prints the first errors from out\compile.log.
$ErrorActionPreference = "Continue"
New-Item -ItemType Directory -Force "$PSScriptRoot\out" | Out-Null
try { & "$PSScriptRoot\build.ps1" -Compile *> "$PSScriptRoot\out\compile.log" } catch { }
$e = Select-String "$PSScriptRoot\out\compile.log" -Pattern "Error:|Fatal:|compile OK"
$e | Select-Object -First 25 | ForEach-Object Line
"-- units compiled: " + (Get-ChildItem "$PSScriptRoot\out\units\*.ppu" -ErrorAction SilentlyContinue).Count
