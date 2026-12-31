# PriceActionXAU Suite (MetaTrader 5 / Exness)

Suite trading **MetaTrader 5 Exness** untuk **Emas (XAUUSD)** (`XAUUSDm` Standard, `XAUUSDc` Cent, `XAUUSD` Raw/Zero) dan **Forex Major**, terdiri dari **10 Expert Advisor (EA)** yang berdiri sendiri, **1 Custom Indicator Pure Price Action**, serta sistem berita **Dual-Engine** (**ForexFactory**, **Investing.com** opsional, dan **MT5 Native Economic Calendar**) dengan auto-run Windows Task Scheduler.

Seluruh EA dan indikator dibangun dengan native MQL5 (`OrderCheck`/`OrderSend`, tanpa ketergantungan `<Trade\Trade.mqh>`) dan tanpa panggilan handle indikator bawaan MT5 (`iMA`/`iATR`/`iRSI`/`iBands`).

## 1. Struktur Proyek

```text
PriceActionXAU/
├── MQL5/
│   ├── Experts/
│   │   ├── PriceActionXAU_EA.mq5 / .ex5              # Pure Price Action (W1/D1/H4/H1 atau M15)
│   │   ├── PriceActionXAU_TrailingFlip_EA.mq5 / .ex5 # Straddle Breakout + Trailing SL/Flip
│   │   ├── XAU_SMC_Liquidity_EA.mq5 / .ex5           # SMC Liquidity Sweep + FVG/OB Limit
│   │   ├── XAU_AsianRange_ORB_EA.mq5 / .ex5          # Asian Session Range Breakout (ORB)
│   │   ├── XAU_Donchian_Trend_EA.mq5 / .ex5          # Donchian Channel + EMA200 + Chandelier Exit
│   │   ├── XAU_MeanReversion_EA.mq5 / .ex5           # VWAP/EMA + ATR Band + Wilder RSI Snapback
│   │   ├── XAU_M1_MomentumPullback_EA.mq5 / .ex5     # M1 Impulse Pullback searah EMA M15/H1
│   │   ├── XAU_M1_SqueezeVolume_EA.mq5 / .ex5        # M1 Volatility Squeeze + Tick-Volume Breakout
│   │   ├── XAU_M1_KillzoneSweep_EA.mq5 / .ex5        # M1 Killzone Sweep & Round-Number Reversal
│   │   └── XAU_M1_DonchianHybrid_EA.mq5 / .ex5       # Hybrid Donchian H1 + M1 Sniper Entry & Lock
│   ├── Indicators/
│   │   ├── PriceActionXAU_Indicator.mq5              # Custom Indicator Pure Price Action + Alert
│   │   └── PriceActionXAU_Indicator.ex5              # Binary siap pakai hasil kompilasi MetaEditor64
│   └── Include/
│       └── PriceActionXAU/
│           ├── Types.mqh                # Tipe data, deteksi suffix Exness, Engulfing multi-candle, Pin Bar
│           ├── MarketStructure.mqh      # Swing V/A, HH/HL/LH/LL, BOS, CHoCH
│           ├── SnrEngine.mqh            # Valid Support/Resistance (Engulfing + Breakout), Key Level
│           ├── AdvanceSnr.mqh           # RBS/SBR, Base (RBR/DBD/DBR/RBD), Swap Zone, Valid Flip
│           ├── FakeoutEngine.mqh        # False Breakout / Liquidity Sweep di Significant SNR & Key Level
│           ├── TrendlineEngine.mqh      # Trendline objektif + konfluensi SNR
│           ├── NewsEngine.mqh           # ForexFactory WebRequest + Unified CSV + MT5 Native Calendar
│           ├── SignalEngine.mqh         # Evaluasi setup Price Action, Follow-Trend, Confluence, R:R
│           ├── TradeManager.mqh         # Eksekusi Exness, Lot %, Partial TP, BEP, Structure Trailing
│           ├── ChartVisuals.mqh         # Zona SNR/Swap/Base, label HH/HL/LH/LL, Trendline, HUD
│           └── CommonExec.mqh           # Normalisasi pip emas, eksekusi native, math ATR/EMA/RSI/Donchian
├── Presets/                             # 18 preset Exness (Standard, Cent, Raw, Forex)
└── tools/
    ├── news_sync.py                     # Skrip Python sinkronisasi berita -> CSV Common/Files MT5
    ├── run_news_sync.bat                # Launcher manual news sync (loop tiap 60 menit)
    ├── aktifkan_auto_news.bat           # 1-klik aktifkan auto-run Task Scheduler (tanpa popup CMD)
    ├── matikan_auto_news.bat            # 1-klik nonaktifkan auto-run Task Scheduler
    ├── install_news_autostart.ps1       # Registrasi Windows Task Scheduler (pythonw.exe)
    ├── uninstall_news_autostart.ps1     # Hapus Windows Task Scheduler
    └── install_to_mt5.ps1               # Installer otomatis Experts, Indicators, Include & Presets ke MT5
```

## 2. Daftar 10 Expert Advisor (Berdiri Sendiri)

Setiap EA memiliki `InpMagicNumber` unik sehingga aman diuji terpisah maupun dijalankan berdampingan.

| Expert Advisor | Magic | Timeframe Utama | Algoritma / Strategi | Preset Exness |
| --- | --- | --- | --- | --- |
| `PriceActionXAU_EA` | `260410` | `H1` / `M15` | Pure Price Action (0 indikator): W1/D1/H4/H1 SNR valid engulfing, RBS/SBR + Base (`RBR/DBD/DBR/RBD`), Swap/Flip, Fakeout, Trendline Power | `XAUUSD_Exness_H1.set`, `XAUUSD_Exness_Sniper_M15.set`, `Forex_Major_Exness_H1.set` |
| `PriceActionXAU_TrailingFlip_EA` | `260420` | `M1` / `M15` | Straddle breakout N-bar + trailing SL / flip adaptif spread, filter volatilitas OHLC & struktur HTF | `TrailingFlip_XAUUSDm_M1.set`, `TrailingFlip_XAUUSDc_Cent_M15.set`, `TrailingFlip_XAUUSD_Raw_M1.set` |
| `XAU_SMC_Liquidity_EA` | `260430` | `M15` | Pure SMC (0 indikator): sweep Asian H/L, PDH/PDL, Equal H/L -> displacement + MSS -> limit FVG/OB | `XAU_SMC_Liquidity_M15.set` |
| `XAU_AsianRange_ORB_EA` | `260440` | `M15` | Pure OHLC (0 indikator): breakout box sesi Asia (`00:00-06:59 UTC`) pada London-NY (`07:00-15:00 UTC`), fallback H1, auto-close jam `19:00 UTC` | `XAU_AsianRange_ORB_M15.set` |
| `XAU_Donchian_Trend_EA` | `260450` | `H1` (bisa diubah ke `M15`/`M30`/`H4`) | CTA/Turtle trend-following: Donchian breakout `N=20`, rezim EMA `200`, SL `2.0x ATR`, tanpa TP tetap, Chandelier Exit `2.8x ATR` + Donchian exit `M=10` | `XAU_Donchian_Trend_H1.set` |
| `XAU_MeanReversion_EA` | `260460` | `M15` | Snapback overextension: Session VWAP harian (fallback EMA) / EMA + amplop `2.2x ATR` + Wilder RSI (`28/72`) + circuit breaker H1 + time stop `16` bar | `XAU_MeanReversion_M15.set` |
| `XAU_M1_MomentumPullback_EA` | `260510` | `M1` | Bias EMA `M15` (+ opsi `H1`), impulse burst 3-bar `M1`, pullback ke EMA `9/21`, entry konfirmasi searah tren, whipsaw cooldown | `M1_MomentumPullback_XAUUSDm_Std.set`, `M1_MomentumPullback_XAUUSDc_Cent.set` |
| `XAU_M1_SqueezeVolume_EA` | `260520` | `M1` | Kompresi kotak `8` bar `M1` + rasio kontraksi `ATR(5)/ATR(20)` + breakout searah EMA `50` `M15` + lonjakan tick volume pada killzone London/NY | `M1_SqueezeVolume_XAUUSDm_Std.set`, `M1_SqueezeVolume_XAUUSDc_Cent.set` |
| `XAU_M1_KillzoneSweep_EA` | `260530` | `M1` | Sweep wick High/Low `M15` dan round number `$5` + lonjakan tick volume + guard tren ekstrem `H1` + filter news ketat | `M1_KillzoneSweep_XAUUSDm_Std.set`, `M1_KillzoneSweep_XAUUSDc_Cent.set` |
| `XAU_M1_DonchianHybrid_EA` | `260540` | `M1` (otak `H1`) | Breakout Donchian `20` + EMA `200` di `H1`, entry sniper pullback/continuation di `M1`, SL lebih rapat (`1.6x H1 ATR`), fast profit-lock trailing `M1` | `M1_DonchianHybrid_XAUUSDm_Std.set`, `M1_DonchianHybrid_XAUUSDc_Cent.set` |

### Catatan Normalisasi Exness Standard vs Cent
- Seluruh EA baru menormalkan **`1 pip` emas = `$0.10`** baik di simbol 3-digit (`XAUUSDm`, `XAUUSDc`) maupun 2-digit (`XAUUSD`).
- Preset **Standard (`*_Std.set`)** disetel untuk spread tipis (`InpMaxSpreadPips=4.0`, `InpBeLockPips=4.0-5.0`).
- Preset **Cent (`*_Cent.set`)** memberi ruang ekstra untuk spread Cent `~0.30` (`InpMaxSpreadPips=5.5`, `InpBeLockPips=6.0-7.0`, SL sedikit lebih lebar).
- Default `InpMaxActualRiskPct=0.0` pada EA baru agar lot minimum `0.01` pada modal `$500` Standard tidak memblokir entry secara diam-diam (risiko maksimum per trade tetap dikendalikan oleh `InpMaxSlPips` dan `InpDailyMaxLossPct`).

## 3. Custom Indicator (`PriceActionXAU_Indicator`)

Untuk trading manual atau analisis visual di chart tanpa auto-entry, gunakan `MQL5/Indicators/PriceActionXAU_Indicator.ex5`:

- **Visual Pure Price Action:** zona SNR valid engulfing, RBS/SBR, Swap/Flip, Base (`RBR/DBD/DBR/RBD`), label swing `HH/HL/LH/LL`, serta Trendline Power.
- **Panah Sinyal & Garis Order:** panah `BUY` / `SELL` beserta garis putus-putus **Entry, SL, dan TP** untuk sinyal terakhir.
- **Buffer Data Window / `iCustom()`:** `PA BUY`, `PA SELL`, `PA Suggested SL`, dan `PA Suggested TP`.
- **News Panel di Indikator:** membaca `Common\Files\PriceActionXAU\news_unified.csv` dan **MT5 Native Calendar** (`WebRequest` ForexFactory dimatikan otomatis di indikator karena aturan MT5 melarang `WebRequest` dalam konteks indikator).
- **Alert Otomatis:** Popup Alert, suara (`alert.wav`), opsi Push Notification ke MT5 HP, dan Email saat sinyal baru muncul.
- **Prefix objek terpisah (`PAXAU_260900_`):** aman dipasang berdampingan dengan `PriceActionXAU_EA`.

## 4. Integrasi News Dual-Engine & Auto-Run (PC & VPS Windows)

Data berita digabungkan dari 3 sumber dan disimpan bebas duplikat di `%APPDATA%\MetaQuotes\Terminal\Common\Files\PriceActionXAU\news_unified.csv` (bisa dibaca di live chart maupun Strategy Tester):

1. **ForexFactory JSON (`tools/news_sync.py`):** sumber utama mingguan.
2. **Investing.com (opsional `--with-investing`):** Investing.com mengaktifkan Cloudflare WAF (HTTP 403) pada banyak IP VPS/datacenter, jadi default `news_sync.py` hanya mengambil ForexFactory agar tidak spam error 403.
3. **MT5 Native Calendar (`CalendarValueHistory`):** otomatis berjalan di MT5 live dan menyediakan angka **Actual vs Forecast** real-time.

### Auto-Run Tanpa Buka `.bat` Manual (Windows Task Scheduler)
- **Aktifkan (1-klik):** double-click `tools\aktifkan_auto_news.bat` (memakai `pythonw.exe` tanpa popup jendela CMD). Task `PriceActionXAU_NewsSync` otomatis berjalan setiap **60 menit** dan setiap kali PC/VPS login atau reboot.
- **Atur interval via PowerShell (minimum 30 menit):**
  ```powershell
  powershell -ExecutionPolicy Bypass -File ".\tools\install_news_autostart.ps1" -IntervalMinutes 60
  ```
- **Cek status task:**
  ```powershell
  Get-ScheduledTask -TaskName "PriceActionXAU_NewsSync" | Get-ScheduledTaskInfo
  ```
- **Nonaktifkan (1-klik):** double-click `tools\matikan_auto_news.bat`.
- **Mode manual (opsional):** jalankan `tools\run_news_sync.bat` atau `python .\tools\news_sync.py --once`.

## 5. Cara Instalasi ke MetaTrader 5

### Langkah 1: Salin Semua EA, Indikator, Include, dan Preset
Jalankan PowerShell di folder proyek:
```powershell
powershell -ExecutionPolicy Bypass -File ".\tools\install_to_mt5.ps1"
```
Skrip ini otomatis menyalin:
- `MQL5\Experts\*.mq5` dan `*.ex5` -> `<MT5 Data>\MQL5\Experts\PriceActionXAU`
- `MQL5\Indicators\*.mq5` dan `*.ex5` -> `<MT5 Data>\MQL5\Indicators\PriceActionXAU`
- `MQL5\Include\PriceActionXAU\*.mqh` -> `<MT5 Data>\MQL5\Include\PriceActionXAU`
- `Presets\*.set` -> `<MT5 Data>\MQL5\Presets`

### Langkah 2: Izin WebRequest untuk EA
1. Di MT5, buka **Tools -> Options -> Expert Advisors**.
2. Centang **Allow Algorithmic Trading**.
3. Centang **Allow WebRequest for listed URL**, lalu tambahkan `https://nfs.faireconomy.media`.
4. Klik **OK**, lalu klik kanan **Navigator -> Refresh**.

### Langkah 3: Pasang EA atau Indikator
- **EA:** tarik salah satu EA dari `Expert Advisors -> PriceActionXAU` ke chart, lalu di tab **Inputs** klik **Load** dan pilih preset `.set` yang sesuai.
- **Indikator:** tarik `Indicators -> PriceActionXAU -> PriceActionXAU_Indicator` ke chart `XAUUSDm`/`XAUUSDc`/Forex (`H1` atau `M15`; default `InpEntryTf = PERIOD_CURRENT`).

## 6. Panduan Backtest di Strategy Tester

1. Gunakan `Delays = Random delay` dan `Modelling = 1 minute OHLC` atau `Every tick`.
2. **Matikan centang `visual mode`** saat menguji rentang `6-12 bulan` agar eksekusi cepat (HUD otomatis dilewati pada mode non-visual).
3. Simulasi modal yang setara:
   - **Standard (`XAUUSDm`):** Deposit `500`, gunakan preset `*_Std.set`.
   - **Cent (`XAUUSDc`):** Deposit `50000` (setara `$500` dalam USC), gunakan preset `*_Cent.set`.
4. Setelah update EA/preset, klik tombol **Reset** atau **Load ulang `.set`** di tab **Inputs** agar MT5 tidak memakai cache parameter lama.
5. Setelah backtest selesai, periksa baris ringkasan statistik (`ORB stats:`, `Donchian stats:`, `SMC stats:`, `MeanRev stats:`, `M1Momentum stats:`, `M1Squeeze stats:`, `M1Sweep stats:`, atau `M1DonchianHyb stats:`) di tab **Journal** untuk memantau jumlah sinyal dan filter yang aktif.

## 7. Catatan Uji Coba & Risiko

- Lakukan pengujian terlebih dahulu di **MT5 Strategy Tester** dan akun **Exness Demo** sebelum memakai dana riil.
- Seluruh parameter default adalah titik awal pengujian, bukan jaminan profit; sesuaikan risiko, jenis akun, dan timeframe dengan toleransi drawdown masing-masing.
