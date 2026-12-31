#property copyright "PriceActionXAU Indicator"
#property version   "1.00"
#property description "Pure Naked Price Action MT5 Indicator (W1/D1/H4 SNR, RBS/SBR, Base, Swap/Flip, Fakeout, Trendline, BUY/SELL arrows, Entry/SL/TP reference lines, Data Window SL/TP buffers, News CSV + MT5 Calendar HUD, and alerts)."
#property strict

#property indicator_chart_window
#property indicator_buffers 4
#property indicator_plots   2

#property indicator_label1  "PA BUY"
#property indicator_type1   DRAW_ARROW
#property indicator_color1  C'76,204,148'
#property indicator_style1  STYLE_SOLID
#property indicator_width1  2

#property indicator_label2  "PA SELL"
#property indicator_type2   DRAW_ARROW
#property indicator_color2  C'236,108,114'
#property indicator_style2  STYLE_SOLID
#property indicator_width2  2

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\MarketStructure.mqh>
#include <PriceActionXAU\SnrEngine.mqh>
#include <PriceActionXAU\AdvanceSnr.mqh>
#include <PriceActionXAU\FakeoutEngine.mqh>
#include <PriceActionXAU\TrendlineEngine.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\SignalEngine.mqh>
#include <PriceActionXAU\ChartVisuals.mqh>

input group "1. Multi-Timeframe Hierarchy"
input ENUM_TIMEFRAMES InpMacroTf1            = PERIOD_W1;      // Macro Key Level TF 1
input ENUM_TIMEFRAMES InpMacroTf2            = PERIOD_D1;      // Macro Bias & Key Level TF 2
input ENUM_TIMEFRAMES InpStructTf            = PERIOD_H4;      // Primary Structure, Base & Swap TF
input ENUM_TIMEFRAMES InpEntryTf             = PERIOD_CURRENT; // Signal TF (CURRENT follows chart TF)

input group "2. Pure Price Action & SNR Parameters"
input int             InpSwingLeftBars       = 3;              // Swing Pivot Left Bars (V/A Shape)
input int             InpSwingRightBars      = 3;              // Swing Pivot Right Bars (V/A Shape)
input double          InpMinSwingLegFactor   = 1.20;           // Min Structural Swing Leg (x Avg Range)
input int             InpMaxEngulfBars       = 3;              // Max Candles for Multi-Candle Engulfing
input int             InpMaxBaseCandles      = 4;              // Max Consolidation Candles in Base
input double          InpBaseBodyRatio       = 0.55;           // Max Base Candle Body (x Avg Range)
input double          InpImpulseMultiplier   = 1.60;           // Min Breakout/Departure Impulse (x Avg Range)
input double          InpZoneMergeFactor     = 0.55;           // SNR Zone Clustering Distance (x Entry Avg Range)
input int             InpMaxPullbackRetests  = 3;              // Max Pullback Retests Allowed per Flip/Base

input group "3. Setup Filters & Risk Targets"
input bool            InpFollowTrendOnly     = true;           // Strict Follow-Trend (Buy Uptrend / Sell Downtrend)
input bool            InpRequireD1NonConflict = true;          // Block Signals Opposing Confirmed D1 Trend
input bool            InpAllowCounterAtKey   = false;          // Allow Counter-Trend Only at W1/D1 Key Level
input bool            InpEnableRbsSbrBase    = true;           // Enable RBS/SBR + Base (RBR/DBD/DBR/RBD)
input bool            InpEnableSwapFlip      = true;           // Enable Swap Zone & Valid Flip Pullback
input bool            InpEnableKeySnrReject  = true;           // Enable Significant Valid SNR / Key Level Rejection
input bool            InpEnableFakeoutSweep  = true;           // Enable Fakeout / Liquidity Sweep Reversal
input bool            InpEnableTrendlineSnr  = true;           // Enable Trendline Power + SNR Confluence
input int             InpMinConfluenceScore  = 6;              // Minimum Confluence Score (Recommended 6-8)
input bool            InpUseSessionFilter    = true;           // Highlight Active London/NY Session Only
input int             InpSessionStartUtc     = 6;              // Session Start Hour (UTC)
input int             InpSessionEndUtc       = 17;             // Session End Hour Inclusive (UTC)
input double          InpMinRR               = 1.8;            // Minimum Risk:Reward to Opposing SNR
input double          InpDefaultRR           = 3.5;            // Target R:R When Major SNR Is Far
input bool            InpUseMajorTpOnly      = true;           // Target H4/D1/W1 Major SNR Only
input double          InpSlBufferFactor      = 0.25;           // SL Buffer Beyond Zone/Wick (x Avg Range)

input group "4. News Panel (CSV + MT5 Native Calendar)"
input bool            InpUseNewsFilter       = true;           // Enable Economic News Panel & Gate
input bool            InpFilterMediumImpact  = false;          // Also Flag Medium-Impact News
input int             InpNewsBeforeHighMin   = 30;             // Block Minutes Before High-Impact News
input int             InpNewsAfterHighMin    = 30;             // Block Minutes After High-Impact News
input int             InpNewsBeforeMedMin    = 15;             // Block Minutes Before Medium-Impact News
input int             InpNewsAfterMedMin     = 15;             // Block Minutes After Medium-Impact News
input int             InpPostNewsWindowMin   = 90;             // Post-News Opportunity Window (Min)
input bool            InpUseNewsBiasFilter   = false;          // Require Alignment with Actual-vs-Forecast Bias
input bool            InpUseInvestingCsv     = true;           // Load Unified CSV from Common/Files
input bool            InpUseMt5Calendar      = true;           // Use MT5 Native Economic Calendar
input int             InpNewsRefreshMinutes  = 60;             // News Refresh Interval (Min)
input string          InpUnifiedCsvPath      = "PriceActionXAU\\news_unified.csv"; // Unified CSV Path
input int             InpBrokerUtcOffset     = 0;              // Strategy Tester Broker UTC Offset

input group "5. Alerts & Visuals"
input ulong           InpVisualId            = 260900;         // Unique Chart Object ID (avoid EA conflict)
input bool            InpDrawVisuals         = true;           // Draw SNR, Base, Swings & Trendlines
input bool            InpDrawSignalLines     = true;           // Draw Entry, SL & TP Lines for Last Signal
input bool            InpShowHud             = true;           // Show Compact Price Action & News HUD
input bool            InpAlertPopup          = true;           // Show MT5 Alert Popup on New Signal
input bool            InpAlertSound          = true;           // Play Sound on New Signal
input string          InpAlertSoundFile      = "alert.wav";    // Sound File Name
input bool            InpAlertPush           = false;          // Send Push Notification to MT5 Mobile
input bool            InpAlertEmail          = false;          // Send Email Alert

double            g_buyBuf[];
double            g_sellBuf[];
double            g_slBuf[];
double            g_tpBuf[];

SEaConfig         g_cfg;
CMarketStructure  g_msW1;
CMarketStructure  g_msD1;
CMarketStructure  g_msH4;
CMarketStructure  g_msEntry;
CSnrEngine        g_snr;
CAdvanceSnr       g_advSnr;
CFakeoutEngine    g_fakeout;
CTrendlineEngine  g_trendline;
CNewsEngine       g_news;
CSignalEngine     g_signal;
CChartVisuals     g_visuals;

datetime          g_lastBarTime = 0;
datetime          g_lastAlertBarTime = 0;
STradeSetup       g_lastSetup;
string            g_sigPrefix = "";

double ResolveAutoMaxSpread()
  {
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(PA_IsGoldSymbol(_Symbol))
      return (digits >= 3) ? 450.0 : 45.0;
   return (digits == 3 || digits == 5) ? 30.0 : 5.0;
  }

void PopulateConfig()
  {
   ZeroMemory(g_cfg);
   g_cfg.macroTf1 = InpMacroTf1;
   g_cfg.macroTf2 = InpMacroTf2;
   g_cfg.structTf = InpStructTf;
   g_cfg.entryTf  = (InpEntryTf == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpEntryTf;

   g_cfg.swingLeftBars      = InpSwingLeftBars;
   g_cfg.swingRightBars     = InpSwingRightBars;
   g_cfg.minSwingLegFactor  = InpMinSwingLegFactor;
   g_cfg.maxEngulfBars      = InpMaxEngulfBars;
   g_cfg.maxBaseCandles     = InpMaxBaseCandles;
   g_cfg.baseBodyRatio      = InpBaseBodyRatio;
   g_cfg.impulseMultiplier  = InpImpulseMultiplier;
   g_cfg.zoneMergeFactor    = InpZoneMergeFactor;
   g_cfg.maxPullbackRetests = InpMaxPullbackRetests;

   g_cfg.followTrendOnly             = InpFollowTrendOnly;
   g_cfg.requireD1NonConflict        = InpRequireD1NonConflict;
   g_cfg.allowCounterTrendAtKeyLevel = InpAllowCounterAtKey;
   g_cfg.enableRbsSbrBase            = InpEnableRbsSbrBase;
   g_cfg.enableSwapFlip              = InpEnableSwapFlip;
   g_cfg.enableKeySnrRejection       = InpEnableKeySnrReject;
   g_cfg.enableFakeoutSweep          = InpEnableFakeoutSweep;
   g_cfg.enableTrendlineSnr          = InpEnableTrendlineSnr;
   g_cfg.minConfluenceScore          = InpMinConfluenceScore;
   g_cfg.useSessionFilter            = InpUseSessionFilter;
   g_cfg.sessionStartHourUtc         = InpSessionStartUtc;
   g_cfg.sessionEndHourUtc           = InpSessionEndUtc;

   g_cfg.minRR           = InpMinRR;
   g_cfg.defaultRR       = InpDefaultRR;
   g_cfg.useMajorTpOnly  = InpUseMajorTpOnly;
   g_cfg.slBufferFactor  = InpSlBufferFactor;
   g_cfg.maxSpreadPoints = ResolveAutoMaxSpread();

   g_cfg.useNewsFilter           = InpUseNewsFilter;
   g_cfg.filterMediumImpact      = InpFilterMediumImpact;
   g_cfg.newsMinutesBeforeHigh   = InpNewsBeforeHighMin;
   g_cfg.newsMinutesAfterHigh    = InpNewsAfterHighMin;
   g_cfg.newsMinutesBeforeMed    = InpNewsBeforeMedMin;
   g_cfg.newsMinutesAfterMed     = InpNewsAfterMedMin;
   g_cfg.postNewsOpportunityMins = InpPostNewsWindowMin;
   g_cfg.useNewsBiasAlignment    = InpUseNewsBiasFilter;
   // MT5 prohibits WebRequest inside indicators; use CSV and native calendar instead.
   g_cfg.useForexFactoryWeb      = false;
   g_cfg.useInvestingCsv         = InpUseInvestingCsv;
   g_cfg.useMt5Calendar          = InpUseMt5Calendar;
   g_cfg.newsRefreshMinutes      = InpNewsRefreshMinutes;
   g_cfg.unifiedCsvPath          = InpUnifiedCsvPath;
   g_cfg.brokerUtcOffsetFallback = InpBrokerUtcOffset;

   g_cfg.magicNumber = InpVisualId;
   g_cfg.drawVisuals = InpDrawVisuals;
   g_cfg.showHud     = InpShowHud;
  }

void DrawSigLine(const string tag, const datetime t1, const datetime t2, const double price, const color clr, const string label)
  {
   string lineName = g_sigPrefix + tag;
   if(ObjectFind(0, lineName) < 0)
      ObjectCreate(0, lineName, OBJ_TREND, 0, t1, price, t2, price);
   else
     {
      ObjectSetInteger(0, lineName, OBJPROP_TIME, 0, t1);
      ObjectSetDouble(0, lineName, OBJPROP_PRICE, 0, price);
      ObjectSetInteger(0, lineName, OBJPROP_TIME, 1, t2);
      ObjectSetDouble(0, lineName, OBJPROP_PRICE, 1, price);
     }
   ObjectSetInteger(0, lineName, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, lineName, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, lineName, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, lineName, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, lineName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, lineName, OBJPROP_HIDDEN, true);

   string txtName = g_sigPrefix + tag + "_TXT";
   if(ObjectFind(0, txtName) < 0)
      ObjectCreate(0, txtName, OBJ_TEXT, 0, t2, price);
   else
     {
      ObjectSetInteger(0, txtName, OBJPROP_TIME, 0, t2);
      ObjectSetDouble(0, txtName, OBJPROP_PRICE, 0, price);
     }
   ObjectSetString(0, txtName, OBJPROP_TEXT, " " + label + " " + DoubleToString(price, _Digits));
   ObjectSetString(0, txtName, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, txtName, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, txtName, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, txtName, OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, txtName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, txtName, OBJPROP_HIDDEN, true);
  }

void RenderSignalLines(const STradeSetup &setup)
  {
   ObjectsDeleteAll(0, g_sigPrefix);
   if(!InpDrawSignalLines || !setup.valid)
      return;

   datetime t1 = (setup.signalBarTime > 0) ? setup.signalBarTime : TimeCurrent();
   datetime t2 = t1 + PeriodSeconds(g_cfg.entryTf) * 20;
   double entryRef = (setup.limitPrice > 0.0) ? setup.limitPrice : setup.entryPrice;

   DrawSigLine("ENT", t1, t2, entryRef, C'238,184,74', setup.direction == TREND_BULL ? "BUY" : "SELL");
   DrawSigLine("SL",  t1, t2, setup.stopLoss, C'236,108,114', "SL");
   DrawSigLine("TP",  t1, t2, setup.takeProfit, C'76,204,148', "TP");
  }

void FireSignalAlert(const STradeSetup &setup)
  {
   if(setup.signalBarTime == g_lastAlertBarTime)
      return;
   g_lastAlertBarTime = setup.signalBarTime;

   string dirStr = (setup.direction == TREND_BULL) ? "BUY" : "SELL";
   string msg = "PriceActionXAU " + _Symbol + " " + PA_TfToString(g_cfg.entryTf) + " | " +
                dirStr + " " + setup.summary +
                " | E=" + DoubleToString(setup.entryPrice, _Digits) +
                " SL=" + DoubleToString(setup.stopLoss, _Digits) +
                " TP=" + DoubleToString(setup.takeProfit, _Digits) +
                " RR=1:" + DoubleToString(setup.rrRatio, 1);

   if(InpAlertPopup)
      Alert(msg);
   if(InpAlertSound && InpAlertSoundFile != "")
      PlaySound(InpAlertSoundFile);
   if(InpAlertPush)
      SendNotification(msg);
   if(InpAlertEmail)
      SendMail("PriceActionXAU Signal: " + _Symbol, msg);
  }

int OnInit()
  {
   SetIndexBuffer(0, g_buyBuf, INDICATOR_DATA);
   SetIndexBuffer(1, g_sellBuf, INDICATOR_DATA);
   SetIndexBuffer(2, g_slBuf, INDICATOR_CALCULATIONS);
   SetIndexBuffer(3, g_tpBuf, INDICATOR_CALCULATIONS);

   PlotIndexSetInteger(0, PLOT_ARROW, 233);
   PlotIndexSetInteger(1, PLOT_ARROW, 234);
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   PlotIndexSetDouble(1, PLOT_EMPTY_VALUE, EMPTY_VALUE);

   PlotIndexSetString(0, PLOT_LABEL, "PA BUY");
   PlotIndexSetString(1, PLOT_LABEL, "PA SELL");

   PopulateConfig();
   ZeroMemory(g_lastSetup);
   g_lastBarTime = 0;
   g_lastAlertBarTime = 0;
   g_sigPrefix = "PAXAU_" + IntegerToString((long)InpVisualId) + "_SIG_";

   IndicatorSetString(INDICATOR_SHORTNAME, "PriceActionXAU (" + PA_TfToString(g_cfg.entryTf) + ")");
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);

   g_msW1.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.minSwingLegFactor);
   g_msD1.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.minSwingLegFactor);
   g_msH4.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.minSwingLegFactor);
   g_msEntry.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.minSwingLegFactor);

   g_snr.Init(_Symbol, g_cfg.swingLeftBars, g_cfg.swingRightBars, g_cfg.maxEngulfBars, g_cfg.zoneMergeFactor);
   g_advSnr.Init(_Symbol, g_cfg.maxBaseCandles, g_cfg.baseBodyRatio, g_cfg.impulseMultiplier, g_cfg.maxPullbackRetests);
   g_fakeout.Init(_Symbol, g_cfg.maxEngulfBars);
   g_trendline.Init(_Symbol);
   g_news.Init(_Symbol, g_cfg);
   g_signal.Init(_Symbol, g_cfg);
   g_visuals.Init(_Symbol, g_cfg);

   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, g_sigPrefix);
   g_visuals.ClearAll();
  }

int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
  {
   if(rates_total < 50)
      return 0;

   int startIdx = (prev_calculated <= 0) ? 0 : prev_calculated;
   for(int i = startIdx; i < rates_total; i++)
     {
      g_buyBuf[i]  = EMPTY_VALUE;
      g_sellBuf[i] = EMPTY_VALUE;
      g_slBuf[i]   = EMPTY_VALUE;
      g_tpBuf[i]   = EMPTY_VALUE;
     }

   datetime curBarTime = time[rates_total - 1];
   if(prev_calculated > 0 && curBarTime == g_lastBarTime)
      return rates_total;

   g_lastBarTime = curBarTime;
   g_news.Refresh(false);

   g_msW1.Analyze(g_cfg.macroTf1, 100);
   g_msD1.Analyze(g_cfg.macroTf2, 160);
   g_msH4.Analyze(g_cfg.structTf, 220);
   g_msEntry.Analyze(g_cfg.entryTf, 220);

   g_snr.Rebuild(g_cfg.macroTf1, g_cfg.macroTf2, g_cfg.structTf, g_cfg.entryTf);
   g_advSnr.Analyze(g_cfg.structTf, g_cfg.entryTf, g_snr);
   if(!g_trendline.Analyze(g_cfg.structTf, g_msH4, g_snr) && g_cfg.entryTf >= PERIOD_H1)
      g_trendline.Analyze(g_cfg.entryTf, g_msEntry, g_snr);

   SStructureSnapshot w1Snap = g_msW1.GetSnapshot();
   SStructureSnapshot d1Snap = g_msD1.GetSnapshot();
   SStructureSnapshot h4Snap = g_msH4.GetSnapshot();
   SStructureSnapshot enSnap = g_msEntry.GetSnapshot();
   SNewsSnapshot newsSnap    = g_news.Evaluate();

   STradeSetup candidate;
   if(g_signal.Evaluate(d1Snap, h4Snap, enSnap, g_snr, g_advSnr, g_fakeout, g_trendline, newsSnap, candidate))
     {
      g_lastSetup = candidate;

      int sigIdx = rates_total - 2;
      int scanEnd = MathMax(0, rates_total - 12);
      for(int k = rates_total - 2; k >= scanEnd; k--)
        {
         if(time[k] == candidate.signalBarTime)
           {
            sigIdx = k;
            break;
           }
        }

      double barRange = high[sigIdx] - low[sigIdx];
      double offset = MathMax(barRange * 0.35, _Point * 30.0);
      if(candidate.direction == TREND_BULL)
         g_buyBuf[sigIdx] = low[sigIdx] - offset;
      else
         g_sellBuf[sigIdx] = high[sigIdx] + offset;

      g_slBuf[sigIdx] = candidate.stopLoss;
      g_tpBuf[sigIdx] = candidate.takeProfit;
      RenderSignalLines(candidate);

      if(prev_calculated > 0)
         FireSignalAlert(candidate);
     }

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spreadPts = (_Point > 0.0) ? ((ask - bid) / _Point) : 0.0;
   g_visuals.Render(w1Snap, d1Snap, h4Snap, enSnap, g_msEntry, g_snr, g_advSnr, g_trendline, newsSnap, g_lastSetup, spreadPts, 0.0, 0);

   return rates_total;
  }
