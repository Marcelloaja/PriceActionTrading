param(
    [int]$IntervalMinutes = 60,
    [string]$TaskName = "PriceActionXAU_NewsSync",
    [switch]$WithInvesting
)

$ErrorActionPreference = "Stop"

# Keep interval at or above 30 minutes to respect ForexFactory rate limits.
if ($IntervalMinutes -lt 30) {
    $IntervalMinutes = 30
}

$scriptPath = Join-Path $PSScriptRoot "news_sync.py"
if (-not (Test-Path $scriptPath)) {
    throw "File news_sync.py tidak ditemukan di $scriptPath"
}

$pythonExe = ""
$pywCmd = Get-Command pythonw -ErrorAction SilentlyContinue
if ($pywCmd) {
    $pythonExe = $pywCmd.Source
} else {
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if (-not $pyCmd) {
        throw "Python tidak ditemukan di PATH. Install Python 3 terlebih dahulu."
    }
    $siblingPyw = Join-Path (Split-Path -Parent $pyCmd.Source) "pythonw.exe"
    $pythonExe = if (Test-Path $siblingPyw) { $siblingPyw } else { $pyCmd.Source }
}

$arguments = "`"$scriptPath`" --once"
if ($WithInvesting) {
    $arguments += " --with-investing"
}

$action = New-ScheduledTaskAction -Execute $pythonExe -Argument $arguments -WorkingDirectory $PSScriptRoot
$triggerLogon = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
# Finite 10-year duration avoids TimeSpan.MaxValue XML errors on Windows Server PowerShell 5.1.
$triggerRepeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes $IntervalMinutes) -RepetitionDuration (New-TimeSpan -Days 3650)
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -MultipleInstances IgnoreNew -Hidden

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($triggerLogon, $triggerRepeat) -Settings $settings -Description "Auto-sync ForexFactory economic calendar into MT5 Common/Files for PriceActionXAU." -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName

Write-Host "Auto-run news sync berhasil diaktifkan." -ForegroundColor Green
Write-Host "  Task Name : $TaskName"
Write-Host "  Executor  : $pythonExe"
Write-Host "  Interval  : Setiap $IntervalMinutes menit + otomatis saat login/reboot"
Write-Host ""
Write-Host "Cek status: Get-ScheduledTask -TaskName $TaskName | Get-ScheduledTaskInfo"
Write-Host "Nonaktifkan: jalankan tools\matikan_auto_news.bat"
