param(
    [string]$GameDir = (Resolve-Path "$PSScriptRoot\..\..\.."),
    [double]$HoldSeconds = 4,
    [double]$IdleSeconds = 12,
    [int]$LoadTimeoutSeconds = 120
)

$ErrorActionPreference = 'Stop'

$sig = @'
using System;
using System.Runtime.InteropServices;
public class ScrollKeys {
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint MapVirtualKeyW(uint code, uint type);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  public static void Key(char k, bool down) {
    byte vk = (byte)k;
    keybd_event(vk, (byte)MapVirtualKeyW(vk, 0), down ? 0u : 2u, UIntPtr.Zero);
  }
  public static uint ForegroundPid() {
    uint pid; GetWindowThreadProcessId(GetForegroundWindow(), out pid); return pid;
  }
}
'@
if (-not ([System.Management.Automation.PSTypeName]'ScrollKeys').Type) { Add-Type -TypeDefinition $sig }

if (Get-Process game, gamemd -ErrorAction SilentlyContinue) { throw "The game is already running. Close it first." }
if (-not (Test-Path "$GameDir\spawn.ini")) { throw "spawn.ini is missing. Start one skirmish from the Mental Omega client first." }

$camTrace = Join-Path $GameDir 'camtrace.csv'
$frameTrace = Join-Path $GameDir 'frametrace.csv'
$speedLog = Join-Path $GameDir 'campaignspeed.log'
Remove-Item $camTrace, $frameTrace -ErrorAction SilentlyContinue
$logStart = if (Test-Path $speedLog) { (Get-Item $speedLog).Length } else { 0 }

function MapStarted {
    if (-not (Test-Path $speedLog)) { return $false }
    $stream = [System.IO.File]::Open($speedLog, 'Open', 'Read', 'ReadWrite')
    try {
        if ($stream.Length -le $logStart) { return $false }
        $stream.Position = $logStart
        return (New-Object System.IO.StreamReader($stream)).ReadToEnd() -match 'game mode \d'
    } finally { $stream.Dispose() }
}

Start-Process -FilePath "$GameDir\Syringe.exe" -ArgumentList '"gamemd.exe" -SPAWN -CD -SPEEDCONTROL -LOG' -WorkingDirectory $GameDir | Out-Null

$game = $null
$started = $false
$deadline = (Get-Date).AddSeconds($LoadTimeoutSeconds)
while ((Get-Date) -lt $deadline) {
    $game = Get-Process gamemd -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($game -and (MapStarted)) { $started = $true; break }
    Start-Sleep -Milliseconds 100
}
if (-not $game) { throw "gamemd.exe did not start." }
if (-not $started) { throw "The map did not load within $LoadTimeoutSeconds s." }

Write-Host "Map loaded. Scrolling now; keep the game window in front."

$pressed = $null
function Release { if ($script:pressed) { [ScrollKeys]::Key($script:pressed, $false); $script:pressed = $null } }

try {
    foreach ($k in 'D', 'A', 'D', 'A') {
        $end = (Get-Date).AddSeconds($HoldSeconds)
        while ((Get-Date) -lt $end) {
            if ($game.HasExited) { throw "The game closed during the test." }
            if ([ScrollKeys]::ForegroundPid() -eq $game.Id) {
                if ($pressed -ne $k) { Release; [ScrollKeys]::Key($k, $true); $pressed = $k }
            } else {
                Release
                $game.Refresh()
                if ($game.MainWindowHandle -ne [IntPtr]::Zero) { [void][ScrollKeys]::SetForegroundWindow($game.MainWindowHandle) }
            }
            Start-Sleep -Milliseconds 20
        }
        Release
        Start-Sleep -Milliseconds 500
    }
    Write-Host "Idle for $IdleSeconds s."
    Start-Sleep -Seconds $IdleSeconds
}
finally {
    Release
    Get-Process gamemd -ErrorAction SilentlyContinue | Stop-Process -Force
}

Start-Sleep -Seconds 2
Get-ChildItem $camTrace, $frameTrace -ErrorAction SilentlyContinue | Select-Object Name, Length
