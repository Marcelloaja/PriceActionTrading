# PriceActionXAU EA (MetaTrader 5 / Exness)

Expert Advisor (EA) **Pure Price Action** untuk **Forex** dan **Emas (XAUUSD)** di **MetaTrader 5 Exness**, dirancang 100% dari data harga mentah (OHLC) tanpa indikator tambahan (tanpa MA, RSI, MACD, Bollinger Bands, maupun iATR) dan dilengkapi sistem berita **Dual-Engine** dari **ForexFactory**, **Investing.com**, serta **MT5 Native Economic Calendar**.

## 1. Struktur Proyek

```text
PriceActionXAU/
├── MQL5/
│   ├── Experts/
│   │   ├── PriceActionXAU_EA.mq5        # Source utama EA
│   │   └── PriceActionXAU_EA.ex5        # Binary siap pakai hasil kompilasi MetaEditor64
│   └── Include/
│       └── PriceActionXAU/
│           ├── Types.mqh                # Tipe data, deteksi suffix Exness, Engulfing multi-candle, Pin Bar
│           ├── MarketStructure.mqh      # Swing V/A, HH/HL/LH/LL, BOS, CHoCH (W1/D1/H4/H1)
│           ├── SnrEngine.mqh            # Valid Support/Resistance (Engulfing + Breakout), Key Level
│           ├── AdvanceSnr.mqh           # RBS/SBR, Base (RBR/DBD/DBR/RBD), Swap Zone, Valid Flip
│           ├── FakeoutEngine.mqh        # False Breakout / Liquidity Sweep di Significant SNR & Key Level
│           ├── TrendlineEngine.mqh      # Trendline objektif (H4/H1) + konfluensi SNR
│           ├── NewsEngine.mqh           # ForexFactory WebRequest + Unified CSV (Investing) + MT5 Calendar
│           ├── SignalEngine.mqh         # Evaluasi 5 setup Price Action, Follow-Trend, Confluence Score, R:R
│           ├── TradeManager.mqh         # Eksekusi Exness, Auto Lot %, Partial TP, BEP, HL/LH Structure Trailing
│           └── ChartVisuals.mqh         # Zona SNR/Swap/Base, label HH/HL/LH/LL, Trendline, dan HUD ringkas
├── Presets/
│   ├── XAUUSD_Exness_H1.set             # Preset default untuk XAUUSD / XAUUSDm / XAUUSDc
│   └── Forex_Major_Exness_H1.set        # Preset default untuk pair Forex Major (EURUSDm, GBPUSDm, USDJPYm)
└── tools/
    ├── news_sync.py                     # Skrip Python sinkronisasi ForexFactory + Investing.com -> CSV MT5
    ├── run_news_sync.bat                # Launcher 1-klik untuk Windows
    └── install_to_mt5.ps1               # Installer otomatis ke folder Data MetaTrader 5 Anda
```

## 2. Metode Price Action yang Diterapkan

EA ini mengikuti prinsip *Naked Trader* murni dengan hierarki timeframe besar terlebih dahulu (`W1` -> `D1` -> `H4` -> `H1`):

1. **Market Structure & Follow-Trend Ketat (`MarketStructure.mqh`)**
   - Mengidentifikasi rangkaian **HH / HL** (Uptrend) dan **LH / LL** (Downtrend), **BOS**, serta **CHoCH**.
   - Secara default (`InpFollowTrendOnly = true`), EA hanya mengambil **BUY** saat struktur `H4` (atau `D1` saat `H4` sideways) sedang **Uptrend**, dan hanya **SELL** saat **Downtrend**. Opsi counter-trend di Key Level `W1/D1` tersedia di input (`InpAllowCounterAtKey = false`).
2. **Valid Support & Resistance (`SnrEngine.mqh`)**
   - **Valid Support**: Pola lantai bentuk V dengan **Bullish Engulfing** (1 candle bearish dimatikan oleh 1 hingga 3 candle bullish berurutan) diikuti breakout penutupan di atas resistance minor terdekat.
   - **Valid Resistance**: Pola langit-langit bentuk A dengan **Bearish Engulfing** (1 candle bullish dimatikan oleh 1 hingga 3 candle bearish berurutan) diikuti breakout penutupan di bawah support minor terdekat.
   - **Significant SNR & Key Level**: Mengelompokkan level historis dari `W1`, `D1`, dan `H4`, menghitung jumlah pengujian (*Testing Level Harga*), serta mendeteksi riwayat perubahan peran (Support <-> Resistance).
3. **Advance SNR: RBS/SBR, Base, Swap Zone & Valid Flip (`AdvanceSnr.mqh`)**
   - Mendeteksi 4 pola **BASE** dari pergerakan impulsif dan konsolidasi body kecil: **RBR** (Rally-Base-Rally), **DBD** (Drop-Base-Drop), **DBR** (Drop-Base-Rally), dan **RBD** (Rally-Base-Drop).
   - Menerapkan SOP **Breakout -> Pullback (maksimal 3 retest) -> Entry** pada zona **RBS**, **SBR**, **Swap Zone**, dan **Valid Flip** (breakout wajib ditutup impulsif dengan displacement bersih, bukan sekadar tembus lemah).
4. **Fakeout / Liquidity Sweep (`FakeoutEngine.mqh`)**
   - Mendeteksi perangkap breakout palsu (*bull trap* di resistance / *bear trap* di support) saat harga menyapu luar zona Significant SNR atau Key Level lalu segera menutup kuat kembali ke dalam zona.
5. **Trendline Power + SNR (`TrendlineEngine.mqh`)**
   - Membangun trendline objektif dari swing terkonfirmasi tanpa pelanggaran body candle, lalu mencari titik pertemuan antara garis trendline dan zona SNR aktif.

## 3. Integrasi News Dual-Engine (ForexFactory + Investing.com + MT5 Calendar)

EA menggabungkan 3 lapisan sumber berita secara otomatis dan menghapus duplikat antar sumber:

1. **Unified CSV dari `tools/news_sync.py` (ForexFactory + Investing.com)**:
   - Skrip Python mengambil jadwal kalender dari `https://nfs.faireconomy.media/ff_calendar_thisweek.json` dan `https://www.investing.com/economic-calendar/Service/getCalendarFilteredData`, menormalkan waktu ke **UTC**, menggabungkan keduanya, lalu menyimpannya ke `%APPDATA%\MetaQuotes\Terminal\Common\Files\PriceActionXAU\news_unified.csv`.
   - Karena tersimpan di `Common\Files`, data ini bisa dibaca baik saat live trading maupun di **MT5 Strategy Tester**.
   - Catatan: Investing.com mengaktifkan proteksi Cloudflare WAF (HTTP 403) pada banyak IP VPS/datacenter. Oleh karena itu `news_sync.py` secara default menyinkronkan ForexFactory tanpa error 403 (opsi `--with-investing` tersedia jika dijalankan dari jaringan yang tidak diblokir), sementara **MT5 Native Calendar** tetap berjalan otomatis di dalam MT5.
2. **ForexFactory Native `WebRequest` di MQL5**:
   - EA mengunduh feed ForexFactory langsung dengan cache disk minimal 60 menit (tidak pernah memanggil `WebRequest` di dalam `OnTick`) agar aman dari batas rate limit FairEconomy.
3. **MT5 Built-In Economic Calendar (`CalendarValueHistory`)**:
   - Berjalan otomatis di akun live MT5 tanpa perlu izin URL tambahan dan menyediakan angka **Actual vs Forecast** secara real-time saat berita dirilis.

### Cara Kerja Filter & Proteksi Berita
- **Deteksi Mata Uang Otomatis**: Suffix akun Exness (`XAUUSDm`, `XAUUSDc`, `EURUSDm`, `USDJPY`) dibersihkan otomatis. Untuk **XAUUSD**, EA memantau berita **USD**; untuk pair Forex, EA memantau mata uang base dan quote secara otomatis.
- **Blokir Entry**: Menghentikan pembukaan posisi baru sebelum dan sesudah berita High-Impact (default 30 menit sebelum / 30 menit sesudah; 35 menit pada preset XAUUSD).
- **Proteksi Posisi Terbuka**: Jika `InpProtectBeforeNews = true`, posisi yang sudah profit minimal `0.45R` otomatis digeser SL-nya ke **Breakeven** menjelang rilis High-Impact news.
- **Jendela Post-News Opportunity**: Setelah masa cooldown selesai (default hingga 90 menit pasca-news), setup Fakeout atau struktur bersih mendapat bonus skor konfluensi.

## 4. Manajemen Risiko & Exit Khusus Exness

- **Auto Deteksi Simbol & Filling Mode**: Otomatis menyesuaikan `ORDER_FILLING_IOC` / `FOK` / `RETURN`, ukuran kontrak, `SYMBOL_TRADE_TICK_VALUE_LOSS`, `STOPS_LEVEL`, dan `FREEZE_LEVEL` di akun Exness Standard (`m`), Standard Cent (`c`), Raw Spread, maupun Zero.
- **Lot Otomatis 1% Risiko**: Ukuran lot dihitung dari jarak SL struktural terhadap ekuitas/saldo akun (`InpLotMode = LOT_RISK_PERCENT`, default `1.0%`). Bisa diganti ke `LOT_FIXED` untuk modal kecil.
- **TP Struktural & Validasi R:R**: Target TP membidik zona Significant SNR lawan terdekat. Jika ruang ke SNR lawan lebih kecil dari `InpMinRR` (default `1:1.8`), entry dibatalkan otomatis.
- **Partial TP + Breakeven + Structure Trailing**:
  - Tutup `50%` lot saat profit mencapai `1:1.5 R` dan geser SL ke Breakeven (`1.0 R`).
  - Setelah mencapai `>= 1.0 R`, SL digeser mengikuti swing terkonfirmasi terbaru (**HL** untuk BUY, **LH** untuk SELL).
- **Guard Tambahan**: Filter spread otomatis (mencegah entry saat rollover spread melebar di Exness Gold) dan batas rugi harian (`InpDailyMaxLossPct = 3.0%`).

## 5. Cara Instalasi & Penggunaan

### Langkah 1: Pasang File EA ke MetaTrader 5
Jalankan PowerShell di folder proyek:
```powershell
powershell -ExecutionPolicy Bypass -File ".\tools\install_to_mt5.ps1"
```
(Atau salin manual isi folder `MQL5\` ke `File -> Open Data Folder -> MQL5\` di MetaTrader 5 Anda.)

### Langkah 2: Izinkan WebRequest untuk ForexFactory di MT5
1. Buka MetaTrader 5 -> menu **Tools -> Options -> Expert Advisors**.
2. Centang **Allow Algorithmic Trading**.
3. Centang **Allow WebRequest for listed URL**, lalu tambahkan:
   ```text
   https://nfs.faireconomy.media
   ```
4. Klik **OK**.

### Langkah 3: Jalankan Sinkronisasi News (ForexFactory + Investing.com)
- Klik ganda `tools\run_news_sync.bat` (biarkan berjalan di latar belakang, sinkronisasi otomatis tiap 60 menit), atau jalankan sekali via terminal:
  ```powershell
  python .\tools\news_sync.py --once
  ```

### Langkah 4: Pasang EA di Chart
1. Di jendela **Navigator** MT5, klik kanan **Expert Advisors -> Refresh**.
2. Buka chart **XAUUSD** (atau `XAUUSDm` / pair Forex) pada timeframe **H1**.
3. Tarik `PriceActionXAU_EA` ke chart.
4. Pada tab **Inputs**, klik **Load** dan pilih preset `XAUUSD_Exness_H1.set` atau `Forex_Major_Exness_H1.set` (jika memasang di lebih dari satu pair, pastikan `InpMagicNumber` berbeda atau gunakan default per preset).
5. Pastikan tombol **Algo Trading** di toolbar MT5 menyala hijau.

## 6. Catatan Uji Coba & Risiko

- Lakukan pengujian terlebih dahulu di **MT5 Strategy Tester** (gunakan mode *Every tick based on real ticks* pada data historis Exness) dan akun **Exness Demo** sebelum memakai dana riil.
- Nilai parameter default (skor konfluensi, buffer SL, dan jeda berita) adalah titik awal yang perlu disesuaikan dengan profil risiko dan jenis akun Exness Anda.
