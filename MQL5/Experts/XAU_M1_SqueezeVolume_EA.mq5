#property copyright "XAU_M1_SqueezeVolume_EA"
#property version   "1.00"
#property description "M1 volatility squeeze compression breakout EA confirmed by tick-volume surge and HTF EMA regime during London/NY killzones for Exness Standard and Cent."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\CommonExec.mqh>

input group "1. Squeeze Compression & Tick Volume"
input ENUM_TIMEFRAMES InpHtfTf              = PERIOD_M15;  // Higher TF trend regime timeframe
input int             InpHtfEmaPeriod       = 50;          // HTF EMA period
input int             InpSqueezeBars        = 8;           // M1 bars forming compression box
input int             InpM1AtrPeriod        = 14;          // M1 ATR period (pure MQL5 math)
input double          InpMinBoxPips         = 10.0;        // Min compression width (pips)
input double          InpMaxBoxPips         = 95.0;        // Max compression width (pips)
input double          InpMaxBoxAtrMult      = 4.0;         // Max box width relative to M1 ATR
input double          InpSqueezeAtrRatio    = 0.92;        // Max short ATR(5) vs long ATR(20) ratio
input double          InpBreakBufferPips    = 1.5;         // Close buffer outside box (pips)
input double          InpMinVolRatio        = 1.25;        // Breakout tick volume vs avg ratio
input int             InpVolAvgBars         = 20;          // Bars for average tick volume
input double          InpMaxSpikeBarAtr     = 3.5;         // Skip abnormal news-like spike bar

input group "2. Risk & Exit"
input ENUM_LOT_MODE   InpLotMode            = LOT_RISK_PERCENT; // Lot sizing mode
input double          InpFixedLot           = 0.01;        // Fixed lot size
input double          InpRiskPercent        = 1.0;         // Risk % per trade
input double          InpMaxActualRiskPct   = 0.0;         // Max allowed risk % after min-lot clamp (0 = Off)
input double          InpSlBufferPips       = 4.0;         // SL buffer beyond opposite box edge (pips)
input double          InpMinSlPips          = 20.0;        // Minimum SL distance (pips)
input double          InpMaxSlPips          = 90.0;        // Maximum SL distance (pips)
input double          InpTargetRR           = 2.6;         // Take profit R:R multiple
input bool            InpUseBreakeven       = true;        // Move SL to breakeven + lock
input double          InpBeTriggerRR        = 1.1;         // R:R trigger for breakeven
input double          InpBeLockPips         = 4.0;         // Profit lock above entry (pips)
input bool            InpUseTrailing        = true;        // Trail SL once in profit
input double          InpTrailStartRR       = 1.6;         // R:R trigger for trailing SL
input double          InpTrailDistPips      = 16.0;        // Trailing SL distance (pips)
input int             InpCooldownM1Bars     = 15;          // M1 bars to wait after any entry
input int             InpMaxTradesPerDay    = 6;           // Max trades per UTC day
input double          InpMaxSpreadPips      = 4.0;         // Max allowed spread (pips)
input double          InpDailyMaxLossPct    = 3.0;         // Stop trading for day at -X% (0 = Off)

input group "3. Dual Killzone & News Filter"
input bool            InpUseKillzones       = true;        // Restrict entries to London/NY killzones
input int             InpLondonStartUtc     = 7;           // London killzone start hour (UTC)
input int             InpLondonEndUtc       = 10;          // London killzone end hour inclusive (UTC)
input int             InpNyStartUtc         = 12;          // NY killzone start hour (UTC)
input int             InpNyEndUtc           = 16;          // NY killzone end hour inclusive (UTC)
input bool            InpUseNewsFilter      = true;        // Block entries around High-Impact news
input bool            InpFilterMediumImpact = false;       // Also block Medium-Impact news
input int             InpNewsBeforeHighMin  = 30;          // Minutes before High-Impact news
input int             InpNewsAfterHighMin   = 30;          // Minutes after High-Impact news
input int             InpNewsBeforeMedMin   = 15;          // Minutes before Medium-Impact news
input int             InpNewsAfterMedMin    = 15;          // Minutes after Medium-Impact news
input bool            InpProtectBeforeNews  = true;        // Lock profitable SL before High-Impact news
input int             InpProtectBeforeMin   = 15;          // Minutes before High-Impact news to protect
input bool            InpUseForexFactoryWeb = true;        // Fetch ForexFactory JSON feed
input bool            InpUseInvestingCsv    = true;        // Load unified CSV from Common/Files
input bool            InpUseMt5Calendar     = true;        // Use MT5 native economic calendar
input int             InpNewsRefreshMinutes = 60;          // News refresh interval (minutes)
input string          InpUnifiedCsvPath     = "PriceActionXAU\\news_unified.csv"; // Unified CSV path
input int             InpBrokerUtcOffset    = 0;           // Strategy Tester broker UTC offset

input group "4. Execution, Journal & HUD"
input ulong           InpMagicNumber        = 260520;      // EA magic number
input int             InpSlippagePoints     = 40;          // Max slippage (points)
input bool            InpEnableJournal      = true;        // Write trade entries to Common/Files CSV
input string          InpJournalPath        = "PriceActionXAU\\m1_squeeze_journal.csv"; // Journal CSV path
input bool            InpShowHud            = true;        // Show compact telemetry HUD

CNewsEngine    g_news;
SEaConfig      g_newsCfg;
datetime       g_lastM1BarTime = 0;
datetime       g_lastHtfBarTime = 0;
datetime       g_lastEntryTime = 0;
datetime       g_dayStartServer = 0;
int            g_dayKey = -1;
double         g_dayStartBalance = 0.0;
ENUM_TREND_DIR g_htfTrend = TREND_NONE;
double         g_lastBoxPips = 0.0;
double         g_lastVolRatio = 0.0;
string         g_lastAction = "Waiting squeeze";
string         g_prefix = "XM1S_";
int            g_cntBars = 0;
int            g_cntSqueezes = 0;
int            g_cntSignals = 0;
int            g_cntPlaced = 0;
int            g_cntSkipBox = 0;
int            g_cntSkipVol = 0;
int            g_cntSkipRisk = 0;
int            g_cntSkipSpread = 0;
int            g_cntSkipNews = 0;
int            g_cntOrderErr = 0;

void UpdateDayState(const datetime utcNow)
  {
   int key = CE_GetUtcDayKey(utcNow);
   if(key == g_dayKey)
      return;

   g_dayKey = key;
   g_dayStartServer = CE_GetUtcDayStartServer(utcNow, InpBrokerUtcOffset);
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
  }

bool IsInKillzone(const datetime utcNow)
  {
   if(!InpUseKillzones)
      return true;
   MqlDateTime dt;
   TimeToStruct(utcNow, dt);
   bool inLondon = (dt.hour >= InpLondonStartUtc && dt.hour <= InpLondonEndUtc);
   bool inNy     = (dt.hour >= InpNyStartUtc && dt.hour <= InpNyEndUtc);
   return (inLondon || inNy);
  }

void RefreshHtfBias()
  {
   g_htfTrend = TREND_NONE;
   MqlRates htf[];
   ArraySetAsSeries(htf, true);
   int needed = MathMax(140, InpHtfEmaPeriod * 3 + 15);
   if(CopyRates(_Symbol, InpHtfTf, 0, needed, htf) < InpHtfEmaPeriod + 15)
      return;

   double ema = CE_CalcEMA(htf, 1, InpHtfEmaPeriod);
   if(ema <= 0.0)
      return;
   g_htfTrend = (htf[1].close > ema) ? TREND_BULL : TREND_BEAR;
  }

void ManagePositions()
  {
   double pip = CE_GetPipSize(_Symbol);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;

      ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSl = PositionGetDouble(POSITION_SL);
      double curTp = PositionGetDouble(POSITION_TP);
      if(curSl <= 0.0)
         continue;

      double riskDist = (curTp > 0.0 && InpTargetRR > 0.0)
                        ? (MathAbs(curTp - openPrice) / InpTargetRR)
                        : MathAbs(openPrice - curSl);
      if(riskDist < InpMinSlPips * pip * 0.5)
         riskDist = InpMinSlPips * pip;

      double newSl = curSl;
      if(posType == POSITION_TYPE_BUY)
        {
         double gain = bid - openPrice;
         if(InpUseBreakeven && gain >= riskDist * InpBeTriggerRR)
            newSl = MathMax(newSl, openPrice + InpBeLockPips * pip);
         if(InpUseTrailing && gain >= riskDist * InpTrailStartRR)
            newSl = MathMax(newSl, bid - InpTrailDistPips * pip);
         if(newSl > curSl + point)
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
      else
        {
         double gain = openPrice - ask;
         if(InpUseBreakeven && gain >= riskDist * InpBeTriggerRR)
            newSl = MathMin(newSl, openPrice - InpBeLockPips * pip);
         if(InpUseTrailing && gain >= riskDist * InpTrailStartRR)
            newSl = MathMin(newSl, ask + InpTrailDistPips * pip);
         if(newSl < curSl - point)
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
     }
  }

void TryEnterSqueezeBreak(const MqlRates &rates[], const int total, const double pip)
  {
   if(g_htfTrend == TREND_NONE)
      return;

   double boxHigh = 0.0;
   double boxLow = 0.0;
   if(!CE_CalcDonchian(rates, 2, InpSqueezeBars, boxHigh, boxLow))
      return;

   double atr = CE_CalcATR(rates, 2, InpM1AtrPeriod);
   if(atr <= 0.0)
      return;

   double boxWidth = boxHigh - boxLow;
   g_lastBoxPips = boxWidth / pip;

   double volSum = 0.0;
   int volCount = 0;
   int volEnd = MathMin(total - 1, 1 + InpVolAvgBars);
   for(int i = 2; i <= volEnd; i++)
     {
      volSum += (double)rates[i].tick_volume;
      volCount++;
     }
   double avgVol = (volCount > 0) ? (volSum / (double)volCount) : 0.0;
   g_lastVolRatio = (avgVol > 0.0) ? ((double)rates[1].tick_volume / avgVol) : 0.0;

   double atrShort = CE_CalcATR(rates, 2, 5);
   double atrLong = CE_CalcATR(rates, 2, 20);
   bool atrContracted = (atrLong <= 0.0 || atrShort <= atrLong * InpSqueezeAtrRatio);

   if(g_lastBoxPips < InpMinBoxPips || g_lastBoxPips > InpMaxBoxPips ||
      boxWidth > atr * InpMaxBoxAtrMult || !atrContracted)
     {
      g_cntSkipBox++;
      g_lastAction = "No squeeze (" + DoubleToString(g_lastBoxPips, 1) + "p)";
      return;
     }

   g_cntSqueezes++;
   double barRange = PA_Range(rates[1]);
   double barBody = PA_Body(rates[1]);
   if(barRange > atr * InpMaxSpikeBarAtr || barBody < atr * 0.45 || g_lastVolRatio < InpMinVolRatio)
     {
      g_cntSkipVol++;
      g_lastAction = "Squeeze wait vol";
      return;
     }

   double buf = InpBreakBufferPips * pip;
   bool bullBreak = (g_htfTrend == TREND_BULL && PA_IsBullish(rates[1]) && rates[1].close > boxHigh + buf);
   bool bearBreak = (g_htfTrend == TREND_BEAR && PA_IsBearish(rates[1]) && rates[1].close < boxLow - buf);
   if(!bullBreak && !bearBreak)
     {
      g_lastAction = "Squeeze armed";
      return;
     }

   g_cntSignals++;
   if(bullBreak)
     {
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double rawSl = boxLow - InpSlBufferPips * pip;
      double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, ask - rawSl));
      double sl = ask - slDist;
      double tp = ask + slDist * InpTargetRR;
      double actualRisk = 0.0;
      double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                       InpMaxActualRiskPct, slDist, actualRisk);
      if(lot <= 0.0)
        {
         g_cntSkipRisk++;
         g_lastAction = "Risk cap blocked";
         return;
        }
      ulong ticket = 0;
      if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BULL, lot, sl, tp, "M1SQZ BUY", ticket))
        {
         g_cntPlaced++;
         g_lastEntryTime = TimeCurrent();
         g_lastAction = "BUY @" + DoubleToString(ask, _Digits);
         CE_LogJournal(InpEnableJournal, InpJournalPath, "M1_SQZ", _Symbol, "BUY", "SQZ_VOL",
                       ask, sl, tp, lot, InpTargetRR, "vr=" + DoubleToString(g_lastVolRatio, 2));
        }
      else
         g_cntOrderErr++;
     }
   else
     {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double rawSl = boxHigh + InpSlBufferPips * pip;
      double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, rawSl - bid));
      double sl = bid + slDist;
      double tp = bid - slDist * InpTargetRR;
      double actualRisk = 0.0;
      double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                       InpMaxActualRiskPct, slDist, actualRisk);
      if(lot <= 0.0)
        {
         g_cntSkipRisk++;
         g_lastAction = "Risk cap blocked";
         return;
        }
      ulong ticket = 0;
      if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BEAR, lot, sl, tp, "M1SQZ SELL", ticket))
        {
         g_cntPlaced++;
         g_lastEntryTime = TimeCurrent();
         g_lastAction = "SELL @" + DoubleToString(bid, _Digits);
         CE_LogJournal(InpEnableJournal, InpJournalPath, "M1_SQZ", _Symbol, "SELL", "SQZ_VOL",
                       bid, sl, tp, lot, InpTargetRR, "vr=" + DoubleToString(g_lastVolRatio, 2));
        }
      else
         g_cntOrderErr++;
     }
  }

void RenderHud(const SNewsSnapshot &newsSnap, const double dailyPnlPct, const int todayTrades)
  {
   if(!InpShowHud)
      return;

   string newsStr = "CLEAR";
   color newsClr = C'76,204,148';
   if(newsSnap.status == NEWS_BLOCKED_BEFORE || newsSnap.status == NEWS_BLOCKED_AFTER)
     {
      newsStr = "BLOCK " + newsSnap.activeCurrency + " (" + IntegerToString(newsSnap.minutesToEvent) + "m)";
      newsClr = C'236,108,114';
     }
   else if(newsSnap.minutesToNextHigh < 180)
     {
      newsStr = "NEXT " + newsSnap.nextHighCurrency + " " + IntegerToString(newsSnap.minutesToNextHigh) + "m";
      newsClr = C'238,184,74';
     }

   CE_DrawHud(g_prefix,
              "XAU_M1_SqueezeVol v1.0 | " + _Symbol + " M1",
              "HTF(" + PA_TfToString(InpHtfTf) + "): " + PA_TrendToString(g_htfTrend),
              "Box: " + DoubleToString(g_lastBoxPips, 1) + "p | Vol: " + DoubleToString(g_lastVolRatio, 2) +
              "x | Sprd: " + DoubleToString(CE_GetSpreadPips(_Symbol), 1) + "p",
              "Trades: " + IntegerToString(todayTrades) + "/" + IntegerToString(InpMaxTradesPerDay) +
              " | Open: " + IntegerToString(CE_CountPositions(_Symbol, InpMagicNumber)),
              "Daily P/L: " + DoubleToString(dailyPnlPct, 2) + "%",
              "News: " + newsStr,
              "State: " + g_lastAction,
              g_htfTrend == TREND_BULL ? C'76,204,148' : (g_htfTrend == TREND_BEAR ? C'236,108,114' : C'164,176,190'),
              C'235,240,245',
              C'235,240,245',
              dailyPnlPct >= 0.0 ? C'76,204,148' : C'236,108,114',
              newsClr,
              C'238,184,74');
  }

int OnInit()
  {
   CE_BuildNewsConfig(g_newsCfg, InpUseNewsFilter, InpFilterMediumImpact,
                      InpNewsBeforeHighMin, InpNewsAfterHighMin,
                      InpNewsBeforeMedMin, InpNewsAfterMedMin,
                      InpProtectBeforeNews, InpProtectBeforeMin,
                      InpUseForexFactoryWeb, InpUseInvestingCsv, InpUseMt5Calendar,
                      InpNewsRefreshMinutes, InpUnifiedCsvPath, InpBrokerUtcOffset);
   g_news.Init(_Symbol, g_newsCfg);
   g_dayKey = -1;
   g_lastM1BarTime = 0;
   g_lastHtfBarTime = 0;
   g_lastEntryTime = 0;
   g_cntBars = 0;
   g_cntSqueezes = 0;
   g_cntSignals = 0;
   g_cntPlaced = 0;
   g_cntSkipBox = 0;
   g_cntSkipVol = 0;
   g_cntSkipRisk = 0;
   g_cntSkipSpread = 0;
   g_cntSkipNews = 0;
   g_cntOrderErr = 0;
   UpdateDayState(CE_GetUtcNow(InpBrokerUtcOffset));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(MQLInfoInteger(MQL_TESTER))
      Print("M1Squeeze stats: bars=", g_cntBars, " sqz=", g_cntSqueezes, " sig=", g_cntSignals,
            " placed=", g_cntPlaced, " skipBox=", g_cntSkipBox, " skipVol=", g_cntSkipVol,
            " skipRisk=", g_cntSkipRisk, " skipSprd=", g_cntSkipSpread, " skipNews=", g_cntSkipNews,
            " ordErr=", g_cntOrderErr);
   CE_ClearObjects(g_prefix);
  }

void OnTick()
  {
   datetime utcNow = CE_GetUtcNow(InpBrokerUtcOffset);
   UpdateDayState(utcNow);
   g_news.Refresh(false);
   SNewsSnapshot newsSnap = g_news.Evaluate();

   ManagePositions();

   string protectReason = "";
   if(g_news.ShouldProtectPositions(protectReason))
      CE_ProtectPositionsBeforeNews(_Symbol, InpMagicNumber, InpBeLockPips);

   double dailyPnlPct = CE_ComputeDailyPnlPct(InpMagicNumber, g_dayStartServer, g_dayStartBalance);
   int todayTrades = CE_CountTodayEntries(_Symbol, InpMagicNumber, g_dayStartServer);

   datetime htfTime = iTime(_Symbol, InpHtfTf, 0);
   if(htfTime != g_lastHtfBarTime)
     {
      g_lastHtfBarTime = htfTime;
      RefreshHtfBias();
     }

   datetime barTime = iTime(_Symbol, PERIOD_M1, 0);
   if(barTime == g_lastM1BarTime)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   g_lastM1BarTime = barTime;
   g_cntBars++;

   if(CE_CountPositions(_Symbol, InpMagicNumber) > 0)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(InpDailyMaxLossPct > 0.0 && dailyPnlPct <= -InpDailyMaxLossPct)
     {
      g_lastAction = "Daily loss stop";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(newsSnap.status == NEWS_BLOCKED_BEFORE || newsSnap.status == NEWS_BLOCKED_AFTER)
     {
      g_cntSkipNews++;
      g_lastAction = "News hold";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(!IsInKillzone(utcNow))
     {
      g_lastAction = "Outside killzone";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(g_lastEntryTime > 0 && (TimeCurrent() - g_lastEntryTime) < InpCooldownM1Bars * 60)
     {
      g_lastAction = "Cooldown active";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(todayTrades >= InpMaxTradesPerDay)
     {
      g_lastAction = "Max trades reached";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(CE_GetSpreadPips(_Symbol) > InpMaxSpreadPips)
     {
      g_cntSkipSpread++;
      g_lastAction = "Spread too high";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int needed = MathMax(60, MathMax(InpSqueezeBars, InpVolAvgBars) + 25);
   int copied = CopyRates(_Symbol, PERIOD_M1, 0, needed, rates);
   if(copied < MathMax(InpSqueezeBars, InpVolAvgBars) + 5)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }

   TryEnterSqueezeBreak(rates, copied, CE_GetPipSize(_Symbol));
   RenderHud(newsSnap, dailyPnlPct, todayTrades);
  }
