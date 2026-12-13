# Installs out\kamvita.vpk in Vita3K, runs it until it exits (or times out) and prints its log lines.
param([int]$Timeout = 60)
$ErrorActionPreference = "Stop"
$v = "C:\Vita3K\Vita3K.exe"
$log = "C:\Vita3K\vita3k.log"
Get-Process Vita3K -ErrorAction SilentlyContinue | Stop-Process -Force
$i = Start-Process $v -ArgumentList "--console", "$PSScriptRoot\out\kamvita.vpk" -PassThru
if (-not $i.WaitForExit(60000)) { Stop-Process $i -Force }
Start-Process $v -ArgumentList "--frontend", "sdl", "-r", "KAMR00001" | Out-Null
# Vita3K stays open after the app exits, so watch the log instead of the process.
$end = (Get-Date).AddSeconds($Timeout)
Start-Sleep 3
while ((Get-Date) -lt $end -and -not (Select-String $log -Pattern "\[vitart\] exit code|Game closed" -Quiet)) { Start-Sleep 1 }
Get-Process Vita3K -ErrorAction SilentlyContinue | Stop-Process -Force
Select-String $log -Pattern "sceClibPrintf|\|C\||Unhandled|abort|Exception|PC:" |
    ForEach-Object { $_.Line -replace '.*sceClibPrintf\]:?\s*', '' } | Select-Object -Last 40
