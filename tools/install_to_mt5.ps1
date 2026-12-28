param(
    [string]$TargetTerminalDir = ""
)

$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $PSScriptRoot
$srcExperts  = Join-Path $projectRoot "MQL5\Experts"
$srcInclude  = Join-Path $projectRoot "MQL5\Include\PriceActionXAU"
$srcPresets  = Join-Path $projectRoot "Presets"

if (-not $TargetTerminalDir) {
    $metaRoot = Join-Path $env:APPDATA "MetaQuotes\Terminal"
    if (-not (Test-Path $metaRoot)) {
        throw "Folder Data MT5 tidak ditemukan di $metaRoot. Buka MetaTrader 5 minimal sekali terlebih dahulu."
    }

    $candidates = Get-ChildItem $metaRoot -Directory | Where-Object {
        Test-Path (Join-Path $_.FullName "MQL5")
    }

    if ($candidates.Count -eq 0) {
        throw "Tidak ditemukan folder terminal MT5 yang berisi folder MQL5."
    }

    $exnessMatch = $candidates | Where-Object {
        $orig = Join-Path $_.FullName "origin.txt"
        (Test-Path $orig) -and ((Get-Content $orig -Raw) -match "Exness|MetaTrader 5")
    } | Select-Object -First 1

    $TargetTerminalDir = if ($exnessMatch) { $exnessMatch.FullName } else { $candidates[0].FullName }
}

$dstExperts = Join-Path $TargetTerminalDir "MQL5\Experts\PriceActionXAU"
$dstInclude = Join-Path $TargetTerminalDir "MQL5\Include\PriceActionXAU"
$dstPresets = Join-Path $TargetTerminalDir "MQL5\Presets"

New-Item -ItemType Directory -Force -Path $dstExperts, $dstInclude, $dstPresets | Out-Null

Copy-Item (Join-Path $srcExperts "PriceActionXAU_EA.mq5") $dstExperts -Force
$ex5Path = Join-Path $srcExperts "PriceActionXAU_EA.ex5"
if (Test-Path $ex5Path) {
    Copy-Item $ex5Path $dstExperts -Force
}
Copy-Item (Join-Path $srcInclude "*.mqh") $dstInclude -Force
Copy-Item (Join-Path $srcPresets "*.set") $dstPresets -Force

Write-Host "Instalasi selesai ke: $TargetTerminalDir" -ForegroundColor Green
Write-Host "  Experts : $dstExperts"
Write-Host "  Include : $dstInclude"
Write-Host "  Presets : $dstPresets"
Write-Host ""
Write-Host "Langkah berikutnya di MT5:"
Write-Host "1. Tools -> Options -> Expert Advisors -> centang Allow WebRequest for listed URL -> tambahkan https://nfs.faireconomy.media"
Write-Host "2. Klik kanan Navigator -> Refresh -> drag PriceActionXAU_EA ke chart H1 XAUUSD / Forex."
Write-Host "3. Jalankan tools\run_news_sync.bat untuk sinkronisasi rutin ForexFactory + Investing.com."
