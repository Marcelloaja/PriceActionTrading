#property copyright "PriceActionXAU Pure Price Action EA"
#property version   "2.01"
#property description "Pure Naked Price Action EA v2 (HTF W1/D1/H4 SNR, Base, Swap/Flip, Fakeout, Trendline + optional M15 Sniper & Limit Pullback + Major HTF TP Runner + Candle Trailing + CSV Trade Journal + Dual-Engine News)."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\MarketStructure.mqh>
#include <PriceActionXAU\SnrEngine.mqh>
#include <PriceActionXAU\AdvanceSnr.mqh>
#include <PriceActionXAU\FakeoutEngine.mqh>
#include <PriceActionXAU\TrendlineEngine.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\SignalEngine.mqh>
#include <PriceActionXAU\TradeManager.mqh>
#include <PriceActionXAU\ChartVisuals.mqh>

input group "1. Multi-Timeframe Hierarchy (HTF First)"
input ENUM_TIMEFRAMES InpMacroTf1            = PERIOD_W1;   // Macro Key Level TF 1
input ENUM_TIMEFRAMES InpMacroTf2            = PERIOD_D1;   // Macro Bias & Key Level TF 2
input ENUM_TIMEFRAMES InpStructTf            = PERIOD_H4;   // Primary Structure, Base & Swap TF
input ENUM_TIMEFRAMES InpEntryTf             = PERIOD_H1;   // Entry Confirmation TF (H1 recommended)

input group "2. Pure Price Action & SNR Parameters"
input int             InpSwingLeftBars       = 3;           // Swing Pivot Left Bars (V/A Shape)
input int             InpSwingRightBars      = 3;           // Swing Pivot Right Bars (V/A Shape)
input double          InpMinSwingLegFactor   = 1.20;        // Min Structural Swing Leg (x Avg Range)
input int             InpMaxEngulfBars       = 3;           // Max Candles for Multi-Candle Engulfing
input int             InpMaxBaseCandles      = 4;           // Max Consolidation Candles in Base
input double          InpBaseBodyRatio       = 0.55;        // Max Base Candle Body (x Avg Range)
input double          InpImpulseMultiplier   = 1.60;        // Min Breakout/Departure Impulse (x Avg Range)
input double          InpZoneMergeFactor     = 0.55;        // SNR Zone Clustering Distance (x Entry Avg Range)
input int             InpMaxPullbackRetests  = 3;           // Max Pullback Retests Allowed per Flip/Base

input group "3. Setup Strategy & Trend Discipline"
input bool            InpFollowTrendOnly     = true;        // Strict Follow-Trend (Buy Uptrend / Sell Downtrend)
input bool            InpRequireD1NonConflict = true;       // Block Entries Opposing Confirmed D1 Macro Trend
input bool            InpAllowCounterAtKey   = false;       // Allow Counter-Trend Only at W1/D1 Key Level
input bool            InpEnableRbsSbrBase    = true;        // Enable RBS/SBR + Base (RBR/DBD/DBR/RBD)
input bool            InpEnableSwapFlip      = true;        // Enable Swap Zone & Valid Flip Pullback
input bool            InpEnableKeySnrReject  = true;        // Enable Significant Valid SNR / Key Level Rejection
input bool            InpEnableFakeoutSweep  = true;        // Enable Fakeout / Liquidity Sweep Reversal
input bool            InpEnableTrendlineSnr  = true;        // Enable Trendline Power + SNR Confluence
input int             InpMinConfluenceScore  = 6;           // Minimum Confluence Score to Enter (Recommended 6-8)
input bool            InpUseSessionFilter    = true;        // Trade Active London/NY Session Only (Avoid Rollover)
input int             InpSessionStartUtc     = 6;           // Session Start Hour (UTC, Exness Server = UTC+0)
input int             InpSessionEndUtc       = 17;          // Session End Hour Inclusive (UTC)

input group "4. Exness Risk & Exit Management"
input ENUM_LOT_MODE        InpLotMode             = LOT_RISK_PERCENT; // Lot Sizing Mode
input ENUM_ENTRY_EXEC_MODE InpEntryExecMode       = ENTRY_MARKET;     // Entry Mode (Market vs Pullback Limit)
input double               InpLimitRetracePct     = 45.0;             // Limit Pullback Retrace (% of Confirm Candle)
input int                  InpLimitExpiryBars     = 3;                // Limit Order Expiry (Entry TF Bars)
input double               InpRiskPercent         = 1.0;              // Risk % Per Trade (when Risk Percent mode)
input double               InpMaxActualRiskPct    = 3.0;              // Max Real Risk % After Min-Lot Clamp (0 = Off)
input double               InpFixedLot            = 0.01;             // Fixed Lot Size (when Fixed mode)
input double               InpMinRR               = 1.8;              // Minimum Risk:Reward to Opposing SNR
input double               InpDefaultRR           = 3.5;              // Target R:R When Major SNR Is Far (Runner)
input bool                 InpUseMajorTpOnly      = true;             // Target H4/D1/W1 Major SNR Only (Skip Minor H1)
input double               InpSlBufferFactor      = 0.25;             // SL Buffer Beyond Zone/Wick (x Avg Range)
input double               InpMaxSpreadPoints     = 0.0;              // Max Spread Points (0 = Auto Exness Gold/Forex)
input double               InpDailyMaxLossPct     = 3.0;              // Daily Max Loss % Circuit Breaker (0 = Off)
input int                  InpSlCooldownBars      = 4;                // Cooldown Entry TF Bars After Stop Loss (0 = Off)
input int                  InpMaxOpenSymbol       = 1;                // Max Concurrent Positions This Symbol
input int                  InpMaxOpenTotal        = 3;                // Max Concurrent Positions All Symbols

input group "5. Partial TP, Breakeven & Pure-OHLC Trailing"
input bool                 InpUsePartialTp        = true;             // Enable Partial Take Profit
input double               InpPartialTpRR         = 1.5;              // Partial TP Trigger (R Multiple)
input double               InpPartialClosePct     = 50.0;             // % of Position Closed at Partial TP
input bool                 InpUseBreakeven        = true;             // Enable Breakeven Stop
input double               InpBreakevenTriggerRR  = 1.0;              // Breakeven Trigger (R Multiple)
input double               InpBreakevenLockPoints = 25.0;             // Profit Lock Above/Below Entry (Points)
input double               InpStepLockTriggerRR   = 1.6;              // Step-Lock Profit Trigger (R Multiple, 0 = Off)
input double               InpStepLockProfitRR    = 0.60;             // Profit Locked at Step-Lock Trigger (R Multiple)
input bool                 InpUseStructTrailing   = true;             // Pure Price Action HL/LH Structure Trailing
input bool                 InpUseCandleTrailing   = true;             // Pure OHLC N-Candle Runner Trailing
input double               InpCandleTrailStartRR  = 1.8;              // Start Candle Trailing At (R Multiple)
input int                  InpCandleTrailLookback = 2;                // Closed Candles Behind Trailing SL
input double               InpTrailingBufFactor   = 0.25;             // Structure/Candle Trailing Buffer (x Avg Range)

input group "6. Dual-Engine News (ForexFactory + Investing + MT5)"
input bool            InpUseNewsFilter       = true;        // Enable Economic News Filter
input bool            InpFilterMediumImpact  = false;       // Also Block Medium-Impact News
input int             InpNewsBeforeHighMin   = 30;          // Block Minutes Before High-Impact News
input int             InpNewsAfterHighMin    = 30;          // Block Minutes After High-Impact News
input int             InpNewsBeforeMedMin    = 15;          // Block Minutes Before Medium-Impact News
input int             InpNewsAfterMedMin     = 15;          // Block Minutes After Medium-Impact News
input int             InpPostNewsWindowMin   = 90;          // Post-News Fakeout/Structure Opportunity Window (Min)
input bool            InpProtectBeforeNews   = true;        // Move Profitable Trades to BEP Before High News
input int             InpProtectBeforeMin    = 15;          // Minutes Before High News to Protect Positions
input bool            InpUseNewsBiasFilter   = false;       // Require Alignment with Recent Actual-vs-Forecast Bias
input bool            InpUseForexFactoryWeb  = true;        // Fetch ForexFactory Feed Directly via WebRequest
input bool            InpUseInvestingCsv     = true;        // Load Unified CSV (tools/news_sync.py: FF + Investing)
input bool            InpUseMt5Calendar      = true;        // Use MT5 Native Economic Calendar as Live Cross-Check
input int             InpNewsRefreshMinutes  = 60;          // News Refresh Interval (Min, >=60 for FF rate limit)
input string          InpUnifiedCsvPath      = "PriceActionXAU\\news_unified.csv"; // Unified CSV Path in Common/Files
input int             InpBrokerUtcOffset     = 0;           // Strategy Tester Broker UTC Offset (Exness = 0)

input group "7. Execution, Journal & Visuals"
input ulong           InpMagicNumber         = 260410;      // EA Magic Number
input int             InpSlippagePoints      = 30;          // Max Slippage (Points)
input bool            InpEnableTradeJournal  = true;        // Log Closed Trades by Setup to Common/Files CSV
input string          InpJournalCsvPath      = "PriceActionXAU\\trade_journal.csv"; // Trade Journal CSV Path
input bool            InpDrawVisuals         = true;        // Draw SNR, Base, Swings & Trendlines on Chart
input bool            InpShowHud             = true;        // Show Compact Price Action & News HUD

SEaConfig         g_cfg;
CMarketStructure  g_msW1;
CMarketStructure  g_msD1;
CMarketStructure  g_msH4;
CMarketStructure  g_msH1;
CSnrEngine        g_snr;
CAdvanceSnr       g_advSnr;
CFakeoutEngine    g_fakeout;
CTrendlineEngine  g_trendline;
CNewsEngine       g_news;
CSignalEngine     g_signal;
CTradeManager     g_trade;
CChartVisuals     g_visuals;

datetime          g_lastEntryBarTime = 0;
datetime          g_lastTradedBarTime = 0;
STradeSetup       g_lastSetup;

double ResolveAutoMaxSpread()
  {
   if(InpMaxSpreadPoints > 0.0)
      return InpMaxSpreadPoints;

   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(PA_IsGoldSymbol(_Symbol))
      return (digits >= 3) ? 450.0 : 45.0;

   return (digits == 3 || digits == 5) ? 30.0 : 5.0;
  }

void PopulateConfig()
  {
   g_cfg.macroTf1 = InpMacroTf1;
   g_cfg.macroTf2 = InpMacroTf2;
   g_cfg.structTf = InpStructTf;
   g_cfg.entryTf  = InpEntryTf;

   g_cfg.swingLeftBars     = InpSwingLeftBars;
   g_cfg.swingRightBars    = InpSwingRightBars;
   g_cfg.minSwingLegFactor = InpMinSwingLegFactor;
   g_cfg.maxEngulfBars     = InpMaxEngulfBars;
   g_cfg.maxBaseCandles    = InpMaxBaseCandles;
   g_cfg.baseBodyRatio     = InpBaseBodyRatio;
   g_cfg.impulseMultiplier = InpImpulseMultiplier;
   g_cfg.zoneMergeFactor   = InpZoneMergeFactor;
   g_cfg.maxPullbackRetests = InpMaxPullbackRetests;

   g_cfg.followTrendOnly            = InpFollowTrendOnly;
   g_cfg.requireD1NonConflict       = InpRequireD1NonConflict;
   g_cfg.allowCounterTrendAtKeyLevel = InpAllowCounterAtKey;
   g_cfg.enableRbsSbrBase           = InpEnableRbsSbrBase;
   g_cfg.enableSwapFlip             = InpEnableSwapFlip;
   g_cfg.enableKeySnrRejection      = InpEnableKeySnrReject;
   g_cfg.enableFakeoutSweep         = InpEnableFakeoutSweep;
   g_cfg.enableTrendlineSnr         = InpEnableTrendlineSnr;
   g_cfg.minConfluenceScore         = InpMinConfluenceScore;
   g_cfg.useSessionFilter           = InpUseSessionFilter;
   g_cfg.sessionStartHourUtc        = InpSessionStartUtc;
   g_cfg.sessionEndHourUtc          = InpSessionEndUtc;

   g_cfg.lotMode             = InpLotMode;
   g_cfg.entryExecMode       = InpEntryExecMode;
   g_cfg.limitRetracePct     = InpLimitRetracePct;
   g_cfg.limitExpiryBars     = InpLimitExpiryBars;
   g_cfg.riskPercent         = InpRiskPercent;
   g_cfg.maxActualRiskPct    = InpMaxActualRiskPct;
   g_cfg.fixedLot            = InpFixedLot;
   g_cfg.minRR               = InpMinRR;
   g_cfg.defaultRR           = InpDefaultRR;
   g_cfg.useMajorTpOnly      = InpUseMajorTpOnly;
   g_cfg.slBufferFactor      = InpSlBufferFactor;
   g_cfg.maxSpreadPoints     = ResolveAutoMaxSpread();
   g_cfg.dailyMaxLossPct     = InpDailyMaxLossPct;
   g_cfg.slCooldownBars      = InpSlCooldownBars;
   g_cfg.maxOpenTradesSymbol = InpMaxOpenSymbol;
   g_cfg.maxOpenTradesTotal  = InpMaxOpenTotal;

   g_cfg.usePartialTp         = InpUsePartialTp;
   g_cfg.partialTpRR          = InpPartialTpRR;
   g_cfg.partialClosePct      = InpPartialClosePct;
   g_cfg.useBreakeven         = InpUseBreakeven;
   g_cfg.breakevenTriggerRR   = InpBreakevenTriggerRR;
   g_cfg.breakevenLockPoints  = InpBreakevenLockPoints;
   g_cfg.stepLockTriggerRR    = InpStepLockTriggerRR;
   g_cfg.stepLockProfitRR     = InpStepLockProfitRR;
   g_cfg.useStructureTrailing = InpUseStructTrailing;
   g_cfg.useCandleTrailing    = InpUseCandleTrailing;
   g_cfg.candleTrailStartRR   = InpCandleTrailStartRR;
   g_cfg.candleTrailLookback  = InpCandleTrailLookback;
   g_cfg.trailingBufferFactor = InpTrailingBufFactor;

   g_cfg.useNewsFilter           = InpUseNewsFilter;
   g_cfg.filterMediumImpact      = InpFilterMediumImpact;
   g_cfg.newsMinutesBeforeHigh   = InpNewsBeforeHighMin;
   g_cfg.newsMinutesAfterHigh    = InpNewsAfterHighMin;
   g_cfg.newsMinutesBeforeMed    = InpNewsBeforeMedMin;
   g_cfg.newsMinutesAfterMed     = InpNewsAfterMedMin;
   g_cfg.postNewsOpportunityMins = InpPostNewsWindowMin;
   g_cfg.protectBeforeHighNews   = InpProtectBeforeNews;
   g_cfg.protectMinutesBefore    = InpProtectBeforeMin;
   g_cfg.useNewsBiasAlignment    = InpUseNewsBiasFilter;
   g_cfg.useForexFactoryWeb      = InpUseForexFactoryWeb;
   g_cfg.useInvestingCsv         = InpUseInvestingCsv;
   g_cfg.useMt5Calendar          = InpUseMt5Calendar;
   g_cfg.newsRefreshMinutes      = InpNewsRefreshMinutes;
   g_cfg.unifiedCsvPath          = InpUnifiedCsvPath;
   g_cfg.brokerUtcOffsetFallback = InpBrokerUtcOffset;

   g_cfg.magicNumber        = InpMagicNumber;
   g_cfg.slippagePoints     = InpSlippagePoints;
   g_cfg.enableTradeJournal = InpEnableTradeJournal;
   g_cfg.journalCsvPath     = InpJournalCsvPath;
   g_cfg.drawVisuals        = InpDrawVisuals;
   g_cfg.showHud            = InpShowHud;
  }

void RunFullAnalysis(const bool allowTradeExecution)
  {
   g_msW1.Analyze(g_cfg.macroTf1, 100);
   g_msD1.Analyze(g_cfg.macroTf2, 160);
   g_msH4.Analyze(g_cfg.structTf, 220);
   g_msH1.Analyze(g_cfg.entryTf,  220);

   g_snr.Rebuild(g_cfg.macroTf1, g_cfg.macroTf2, g_cfg.structTf, g_cfg.entryTf);
   g_advSnr.Analyze(g_cfg.structTf, g_cfg.entryTf, g_snr);
   // Prioritize structural H4 trendlines; fall back to entry TF only on H1+.
   if(!g_trendline.Analyze(g_cfg.structTf, g_msH4, g_snr) && g_cfg.entryTf >= PERIOD_H1)
      g_trendline.Analyze(g_cfg.entryTf, g_msH1, g_snr);

   SStructureSnapshot w1Snap = g_msW1.GetSnapshot();
   SStructureSnapshot d1Snap = g_msD1.GetSnapshot();
   SStructureSnapshot h4Snap = g_msH4.GetSnapshot();
   SStructureSnapshot h1Snap = g_msH1.GetSnapshot();
   SNewsSnapshot newsSnap    = g_news.Evaluate();

   STradeSetup candidate;
   if(g_signal.Evaluate(d1Snap, h4Snap, h1Snap, g_snr, g_advSnr, g_fakeout, g_trendline, newsSnap, candidate))
     {
      g_lastSetup = candidate;
      if(allowTradeExecution && candidate.signalBarTime != g_lastTradedBarTime)
        {
         if(g_trade.ExecuteSetup(candidate))
            g_lastTradedBarTime = candidate.signalBarTime;
        }
     }

   double spreadPts = 0.0;
   g_trade.IsSpreadAcceptable(spreadPts);
   double dayPnl = g_trade.GetDailyPnLPercent();
   int openPos = g_trade.CountOpenPositions(true);

   g_visuals.Render(w1Snap, d1Snap, h4Snap, h1Snap, g_msH1, g_snr, g_advSnr, g_trendline, newsSnap, g_lastSetup, spreadPts, dayPnl, openPos);
  }

int OnInit()
  {
   if(InpMinRR <= 0.5 || InpDefaultRR < InpMinRR)
     {
      Print("PriceActionXAU Init Error: DefaultRR must be >= MinRR and MinRR > 0.5.");
      return INIT_PARAMETERS_INCORRECT;
     }

   if(InpLotMode == LOT_RISK_PERCENT && (InpRiskPercent <= 0.0 || InpRiskPercent > 10.0))
     {
      Print("PriceActionXAU Init Error: RiskPercent must be between 0.01 and 10.0.");
      return INIT_PARAMETERS_INCORRECT;
     }

   PopulateConfig();
   ZeroMemory(g_lastSetup);

   g_msW1.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.minSwingLegFactor);
   g_msD1.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.minSwingLegFactor);
   g_msH4.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.minSwingLegFactor);
   g_msH1.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.minSwingLegFactor);

   g_snr.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.maxEngulfBars, g_cfg.zoneMergeFactor);
   g_advSnr.Init(_Symbol, g_cfg.maxBaseCandles, g_cfg.baseBodyRatio, g_cfg.impulseMultiplier, g_cfg.maxPullbackRetests);
   g_fakeout.Init(_Symbol, g_cfg.maxEngulfBars);
   g_trendline.Init(_Symbol);
   g_news.Init(_Symbol, g_cfg);
   g_signal.Init(_Symbol, g_cfg);
   g_trade.Init(_Symbol, g_cfg);
   g_visuals.Init(_Symbol, g_cfg);

   g_lastEntryBarTime = iTime(_Symbol, g_cfg.entryTf, 0);
   RunFullAnalysis(false);

   EventSetTimer(60);
   Print("PriceActionXAU EA initialized on ", _Symbol, " | EntryTF=", PA_TfToString(g_cfg.entryTf),
         " | MaxSpread=", DoubleToString(g_cfg.maxSpreadPoints, 0), " pts");
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   g_trade.FlushJournal();
   g_visuals.ClearAll();
  }

void OnTimer()
  {
   g_news.Refresh(false);

   double spreadPts = 0.0;
   g_trade.IsSpreadAcceptable(spreadPts);
   double dayPnl = g_trade.GetDailyPnLPercent();
   int openPos = g_trade.CountOpenPositions(true);
   SNewsSnapshot newsSnap = g_news.Evaluate();

   g_visuals.Render(g_msW1.GetSnapshot(), g_msD1.GetSnapshot(), g_msH4.GetSnapshot(), g_msH1.GetSnapshot(),
                    g_msH1, g_snr, g_advSnr, g_trendline, newsSnap, g_lastSetup, spreadPts, dayPnl, openPos);
  }

void OnTick()
  {
   g_trade.ManageOpenPositions(g_msH1, g_msH4, g_news);

   datetime curBarTime = iTime(_Symbol, g_cfg.entryTf, 0);
   if(curBarTime <= 0 || curBarTime == g_lastEntryBarTime)
      return;

   g_lastEntryBarTime = curBarTime;
   g_news.Refresh(false);
   RunFullAnalysis(true);
  }
