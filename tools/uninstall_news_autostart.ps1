param(
    [string]$TaskName = "PriceActionXAU_NewsSync"
)

$ErrorActionPreference = "Stop"

$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if (-not $existing) {
    Write-Host "Task '$TaskName' tidak ditemukan (auto-run sudah nonaktif)."
    exit 0
}

Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
Write-Host "Auto-run news sync '$TaskName' berhasil dinonaktifkan dan dihapus." -ForegroundColor Green
