# Runs KAMR00001 in Vita3K and captures the emulator window after N seconds (PNG files in -Out).
# Does not bring the window to the front.
# -Install installs out\kamvita.vpk first.
param([int[]]$At = @(20, 40), [string]$Out = "$PSScriptRoot\out\snaps", [switch]$Install)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class W32 {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
"@
[W32]::SetProcessDPIAware() | Out-Null
New-Item -ItemType Directory -Force $Out | Out-Null
$v = "C:\Vita3K\Vita3K.exe"
Get-Process Vita3K -ErrorAction SilentlyContinue | Stop-Process -Force
if ($Install) {
    $i = Start-Process $v -ArgumentList "--console", "$PSScriptRoot\out\kamvita.vpk" -PassThru
    if (-not $i.WaitForExit(60000)) { Stop-Process $i -Force }
}
$p =Start-Process $v -ArgumentList "--frontend", "sdl", "-r", "KAMR00001" -PassThru
$t0 = Get-Date
foreach ($s in $At) {
    while (((Get-Date) - $t0).TotalSeconds -lt $s) { Start-Sleep -Milliseconds 250 }
    $p.Refresh()
    $h = $p.MainWindowHandle
    if ($p.HasExited -or $h -eq [IntPtr]::Zero) { Write-Host "Vita3K window is gone (crash?)"; break }
    $r = New-Object W32+RECT
    [W32]::GetWindowRect($h, [ref]$r) | Out-Null
    $bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    # PrintWindow (PW_RENDERFULLCONTENT) reads the window even when it is covered by other windows
    $dc = $g.GetHdc(); [W32]::PrintWindow($h, $dc, 2) | Out-Null; $g.ReleaseHdc($dc)
    $bmp.Save("$Out\snap_$s.png", [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "saved $Out\snap_$s.png"
}
Get-Process Vita3K -ErrorAction SilentlyContinue | Stop-Process -Force
