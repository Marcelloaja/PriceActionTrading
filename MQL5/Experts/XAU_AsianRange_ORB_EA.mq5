#property copyright "XAU_AsianRange_ORB_EA"
#property version   "1.00"
#property description "Pure OHLC Asian Session Range Breakout EA (London-NY window) with box-width validation, market or retest limit entry, news shield, and auto-close before rollover."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\MarketStructure.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\CommonExec.mqh>

enum ENUM_ORB_MODE
  {
   ORB_BREAKOUT_CLOSE  = 0, // Market entry on close outside Asian box
   ORB_BREAKOUT_RETEST = 1  // Limit entry on retest of broken box edge
  };

enum ENUM_ORB_SL_MODE
  {
   ORB_SL_BOX_MID      = 0, // Stop loss at midpoint of Asian box
   ORB_SL_BOX_OPPOSITE = 1  // Stop loss at opposite edge of Asian box
  };

input group "1. Asian Box & Breakout"
input ENUM_TIMEFRAMES  InpEntryTf            = PERIOD_M15;         // Breakout execution timeframe
input ENUM_ORB_MODE    InpOrbMode            = ORB_BREAKOUT_CLOSE; // Breakout vs retest mode
input int              InpAsianStartUtc      = 0;                  // Asian box start hour (UTC)
input int              InpAsianEndUtc        = 7;                  // Asian box end hour exclusive (UTC)
input double           InpMinBoxPips         = 25.0;               // Skip dead days below this width (pips)
input double           InpMaxBoxPips         = 350.0;              // Skip exhausted days above width (pips)
input double           InpBreakoutBufferPips = 5.0;                // Close buffer beyond box edge (pips)
input double           InpMinBreakBodyPips   = 6.0;                // Min breakout candle body (pips)
input double           InpRetestBufferPips   = 2.0;                // Limit offset from broken edge (pips)
input int              InpRetestExpiryBars   = 6;                  // Retest pending expiry in entry TF bars
input bool             InpUseHtfFilter       = false;              // Filter direction via HTF MarketStructure
input ENUM_TIMEFRAMES  InpHtfFilterTf        = PERIOD_H4;          // HTF filter timeframe

input group "2. Risk, Exit & Rollover"
input ENUM_LOT_MODE    InpLotMode            = LOT_RISK_PERCENT;   // Lot sizing mode
input double           InpFixedLot           = 0.01;               // Fixed lot size
input double           InpRiskPercent        = 1.0;                // Risk % per trade
input double           InpMaxActualRiskPct   = 0.0;                // Max allowed risk % after min-lot clamp (0 = Off)
input ENUM_ORB_SL_MODE InpSlMode             = ORB_SL_BOX_MID;     // Stop loss anchor
input double           InpSlBufferPips       = 6.0;                // SL buffer beyond anchor (pips)
input double           InpMinSlPips          = 25.0;               // Minimum SL distance (pips)
input double           InpMaxSlPips          = 160.0;              // Maximum SL distance (pips)
input double           InpTargetRR           = 2.2;                // Take profit R:R multiple
input bool             InpUseBreakeven       = true;               // Move SL to breakeven + lock
input double           InpBeTriggerRR        = 1.0;                // R:R trigger for breakeven
input double           InpBeLockPips         = 3.0;                // Profit lock above entry (pips)
input bool             InpUseTrailing        = true;               // Trail SL once trade is in profit
input double           InpTrailStartRR       = 1.6;                // R:R trigger for trailing SL
input double           InpTrailDistPips      = 25.0;               // Trailing SL distance (pips)
input int              InpMaxTradesPerDay    = 2;                  // Max trades per UTC day
input double           InpMaxSpreadPips      = 4.5;                // Max allowed spread (pips)
input double           InpDailyMaxLossPct    = 3.0;                // Stop trading for day at -X% (0 = Off)
input bool             InpCloseBeforeRollover = true;              // Auto-close trades before rollover
input int              InpRolloverCloseHourUtc = 19;               // UTC hour to flatten all positions

input group "3. Session & News Filter"
input int              InpTradeStartUtc      = 7;                  // Breakout window start hour (UTC)
input int              InpTradeEndUtc        = 15;                 // Breakout window end hour inclusive (UTC)
input bool             InpUseNewsFilter      = true;               // Block entries around High-Impact news
input bool             InpFilterMediumImpact = false;              // Also block Medium-Impact news
input int              InpNewsBeforeHighMin  = 30;                 // Minutes before High-Impact news
input int              InpNewsAfterHighMin   = 30;                 // Minutes after High-Impact news
input int              InpNewsBeforeMedMin   = 15;                 // Minutes before Medium-Impact news
input int              InpNewsAfterMedMin    = 15;                 // Minutes after Medium-Impact news
input bool             InpProtectBeforeNews  = true;               // Lock profitable SL before High-Impact news
input int              InpProtectBeforeMin   = 15;                 // Minutes before High-Impact news to protect
input bool             InpUseForexFactoryWeb = true;               // Fetch ForexFactory JSON feed
input bool             InpUseInvestingCsv    = true;               // Load unified CSV from Common/Files
input bool             InpUseMt5Calendar     = true;               // Use MT5 native economic calendar
input int              InpNewsRefreshMinutes = 60;                 // News refresh interval (minutes)
input string           InpUnifiedCsvPath     = "PriceActionXAU\\news_unified.csv"; // Unified CSV path
input int              InpBrokerUtcOffset    = 0;                  // Strategy Tester broker UTC offset

input group "4. Execution, Journal & Visuals"
input ulong            InpMagicNumber        = 260440;             // EA magic number
input int              InpSlippagePoints     = 40;                 // Max slippage (points)
input bool             InpEnableJournal      = true;               // Write trade entries to Common/Files CSV
input string           InpJournalPath        = "PriceActionXAU\\orb_journal.csv"; // Journal CSV path
input bool             InpDrawVisuals        = true;               // Draw Asian Range box
input bool             InpShowHud            = true;               // Show compact telemetry HUD

CNewsEngine      g_news;
CMarketStructure g_htfMs;
SEaConfig        g_newsCfg;
datetime         g_lastBarTime = 0;
datetime         g_lastHtfTime = 0;
datetime         g_dayStartServer = 0;
int              g_dayKey = -1;
double           g_dayStartBalance = 0.0;
double           g_boxHigh = 0.0;
double           g_boxLow = 0.0;
datetime         g_boxStartTime = 0;
datetime         g_boxEndTime = 0;
bool             g_boxReady = false;
bool             g_boxSizeOk = false;
bool             g_boughtToday = false;
bool             g_soldToday = false;
ENUM_TREND_DIR   g_htfTrend = TREND_NONE;
string           g_lastAction = "Waiting Asian box";
string           g_prefix = "XORB_";
int              g_cntDays = 0;
int              g_cntBoxReady = 0;
int              g_cntBoxSkipSize = 0;
int              g_cntSignals = 0;
int              g_cntPlaced = 0;
int              g_cntSkipRisk = 0;
int              g_cntSkipSpread = 0;
int              g_cntOrderErr = 0;

void ResetDayState(const datetime utcNow)
  {
   int key = CE_GetUtcDayKey(utcNow);
   if(key == g_dayKey)
      return;

   g_dayKey = key;
   g_cntDays++;
   g_dayStartServer = CE_GetUtcDayStartServer(utcNow, InpBrokerUtcOffset);
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_boxHigh = 0.0;
   g_boxLow = 0.0;
   g_boxStartTime = 0;
   g_boxEndTime = 0;
   g_boxReady = false;
   g_boxSizeOk = false;
   g_boughtToday = false;
   g_soldToday = false;
   g_lastAction = "Forming Asian box";
  }

void BuildAsianBox(const datetime utcNow)
  {
   if(g_boxReady)
      return;

   MqlDateTime dtNow;
   TimeToStruct(utcNow, dtNow);
   if(dtNow.hour < InpAsianEndUtc)
      return;

   MqlRates m15[];
   ArraySetAsSeries(m15, true);
   int copied = CopyRates(_Symbol, PERIOD_M15, 0, 140, m15);
   double hi = -1.0;
   double lo = 1e12;
   datetime firstT = 0;
   datetime lastT = 0;
   int barsFound = 0;
   int todayKey = CE_GetUtcDayKey(utcNow);
   int barSec = PeriodSeconds(PERIOD_M15);

   for(int i = 1; i < copied; i++)
     {
      datetime barUtc = (datetime)(m15[i].time - InpBrokerUtcOffset * 3600);
      if(CE_GetUtcDayKey(barUtc) != todayKey)
         continue;
      MqlDateTime bdt;
      TimeToStruct(barUtc, bdt);
      if(bdt.hour >= InpAsianStartUtc && bdt.hour < InpAsianEndUtc)
        {
         if(m15[i].high > hi) hi = m15[i].high;
         if(m15[i].low < lo)  lo = m15[i].low;
         if(firstT == 0 || m15[i].time < firstT) firstT = m15[i].time;
         if(m15[i].time > lastT) lastT = m15[i].time;
         barsFound++;
        }
     }

   // Fall back to H1 on older history dates where M15 bars are missing.
   int minBars = 4;
   if(barsFound < 4)
     {
      MqlRates h1[];
      ArraySetAsSeries(h1, true);
      int copiedH1 = CopyRates(_Symbol, PERIOD_H1, 0, 48, h1);
      hi = -1.0;
      lo = 1e12;
      firstT = 0;
      lastT = 0;
      barsFound = 0;
      barSec = PeriodSeconds(PERIOD_H1);
      minBars = 2;

      for(int i = 1; i < copiedH1; i++)
        {
         datetime barUtc = (datetime)(h1[i].time - InpBrokerUtcOffset * 3600);
         if(CE_GetUtcDayKey(barUtc) != todayKey)
            continue;
         MqlDateTime bdt;
         TimeToStruct(barUtc, bdt);
         if(bdt.hour >= InpAsianStartUtc && bdt.hour < InpAsianEndUtc)
           {
            if(h1[i].high > hi) hi = h1[i].high;
            if(h1[i].low < lo)  lo = h1[i].low;
            if(firstT == 0 || h1[i].time < firstT) firstT = h1[i].time;
            if(h1[i].time > lastT) lastT = h1[i].time;
            barsFound++;
           }
        }
     }

   if(barsFound >= minBars && hi > lo)
     {
      double pip = CE_GetPipSize(_Symbol);
      double widthPips = (hi - lo) / pip;
      g_boxHigh = hi;
      g_boxLow = lo;
      g_boxStartTime = firstT;
      g_boxEndTime = lastT + barSec;
      g_boxReady = true;
      g_cntBoxReady++;
      g_boxSizeOk = (widthPips >= InpMinBoxPips && widthPips <= InpMaxBoxPips);
      if(!g_boxSizeOk)
         g_cntBoxSkipSize++;
      g_lastAction = g_boxSizeOk
                     ? ("Box ready " + DoubleToString(widthPips, 0) + "p")
                     : ("Box skipped " + DoubleToString(widthPips, 0) + "p");

      if(InpDrawVisuals && !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
        {
         string nm = g_prefix + "BOX";
         ObjectDelete(0, nm);
         ObjectCreate(0, nm, OBJ_RECTANGLE, 0, g_boxStartTime, g_boxHigh, g_boxEndTime, g_boxLow);
         ObjectSetInteger(0, nm, OBJPROP_COLOR, g_boxSizeOk ? C'238,184,74' : C'164,176,190');
         ObjectSetInteger(0, nm, OBJPROP_FILL, false);
         ObjectSetInteger(0, nm, OBJPROP_WIDTH, 1);
         ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, nm, OBJPROP_HIDDEN, true);
        }
     }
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

void TryEnterBreakout()
  {
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   if(CopyRates(_Symbol, InpEntryTf, 0, 5, rates) < 3)
      return;

   double pip = CE_GetPipSize(_Symbol);
   double buf = InpBreakoutBufferPips * pip;
   double minBody = InpMinBreakBodyPips * pip;
   double mid = (g_boxHigh + g_boxLow) * 0.5;
   double body1 = rates[1].close - rates[1].open;
   double maxChase = MathMax((g_boxHigh - g_boxLow) * 0.75, 60.0 * pip);

   bool bullBreak = (!g_boughtToday &&
                     rates[1].close > g_boxHigh + buf &&
                     rates[1].close <= g_boxHigh + maxChase &&
                     (rates[2].close <= g_boxHigh + buf || rates[1].open <= g_boxHigh + maxChase * 0.5) &&
                     body1 >= minBody &&
                     (!InpUseHtfFilter || g_htfTrend != TREND_BEAR));

   bool bearBreak = (!g_soldToday &&
                     rates[1].close < g_boxLow - buf &&
                     rates[1].close >= g_boxLow - maxChase &&
                     (rates[2].close >= g_boxLow - buf || rates[1].open >= g_boxLow - maxChase * 0.5) &&
                     (-body1) >= minBody &&
                     (!InpUseHtfFilter || g_htfTrend != TREND_BULL));

   if(!bullBreak && !bearBreak)
      return;

   g_cntSignals++;
   bool isBull = bullBreak;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double entryPrice = 0.0;
   double slAnchor = 0.0;

   if(isBull)
     {
      entryPrice = (InpOrbMode == ORB_BREAKOUT_CLOSE) ? ask : (g_boxHigh + InpRetestBufferPips * pip);
      slAnchor = (InpSlMode == ORB_SL_BOX_MID) ? mid : g_boxLow;
      double rawSl = slAnchor - InpSlBufferPips * pip;
      double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, entryPrice - rawSl));
      double slPrice = entryPrice - slDist;
      double tpPrice = entryPrice + slDist * InpTargetRR;
      double actualRisk = 0.0;
      double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                       InpMaxActualRiskPct, slDist, actualRisk);
      if(lot <= 0.0)
        {
         g_cntSkipRisk++;
         g_lastAction = "Risk cap blocked BUY";
         return;
        }

      ulong ticket = 0;
      bool ok = false;
      string tag = (InpOrbMode == ORB_BREAKOUT_CLOSE) ? "ORB_MKT" : "ORB_RET";
      if(InpOrbMode == ORB_BREAKOUT_CLOSE)
         ok = CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BULL, lot, slPrice, tpPrice, tag + " BUY", ticket);
      else
         ok = CE_PlaceLimit(_Symbol, InpMagicNumber, TREND_BULL, lot, entryPrice, slPrice, tpPrice,
                            TimeCurrent() + PeriodSeconds(InpEntryTf) * InpRetestExpiryBars, tag + " BUY", ticket);

      if(ok)
        {
         g_boughtToday = true;
         g_cntPlaced++;
         g_lastAction = tag + " BUY @" + DoubleToString(entryPrice, _Digits);
         CE_LogJournal(InpEnableJournal, InpJournalPath, "ORB", _Symbol, "BUY", tag,
                       entryPrice, slPrice, tpPrice, lot, InpTargetRR, "box=" + DoubleToString((g_boxHigh - g_boxLow) / pip, 1) + "p");
        }
      else
         g_cntOrderErr++;
     }
   else
     {
      entryPrice = (InpOrbMode == ORB_BREAKOUT_CLOSE) ? bid : (g_boxLow - InpRetestBufferPips * pip);
      slAnchor = (InpSlMode == ORB_SL_BOX_MID) ? mid : g_boxHigh;
      double rawSl = slAnchor + InpSlBufferPips * pip;
      double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, rawSl - entryPrice));
      double slPrice = entryPrice + slDist;
      double tpPrice = entryPrice - slDist * InpTargetRR;
      double actualRisk = 0.0;
      double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                       InpMaxActualRiskPct, slDist, actualRisk);
      if(lot <= 0.0)
        {
         g_cntSkipRisk++;
         g_lastAction = "Risk cap blocked SELL";
         return;
        }

      ulong ticket = 0;
      bool ok = false;
      string tag = (InpOrbMode == ORB_BREAKOUT_CLOSE) ? "ORB_MKT" : "ORB_RET";
      if(InpOrbMode == ORB_BREAKOUT_CLOSE)
         ok = CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BEAR, lot, slPrice, tpPrice, tag + " SELL", ticket);
      else
         ok = CE_PlaceLimit(_Symbol, InpMagicNumber, TREND_BEAR, lot, entryPrice, slPrice, tpPrice,
                            TimeCurrent() + PeriodSeconds(InpEntryTf) * InpRetestExpiryBars, tag + " SELL", ticket);

      if(ok)
        {
         g_soldToday = true;
         g_cntPlaced++;
         g_lastAction = tag + " SELL @" + DoubleToString(entryPrice, _Digits);
         CE_LogJournal(InpEnableJournal, InpJournalPath, "ORB", _Symbol, "SELL", tag,
                       entryPrice, slPrice, tpPrice, lot, InpTargetRR, "box=" + DoubleToString((g_boxHigh - g_boxLow) / pip, 1) + "p");
        }
      else
         g_cntOrderErr++;
     }
  }

void RenderHud(const SNewsSnapshot &newsSnap, const double dailyPnlPct, const int todayTrades)
  {
   if(!InpShowHud)
      return;

   double pip = CE_GetPipSize(_Symbol);
   string boxStr = g_boxReady
                   ? (DoubleToString(g_boxLow, _Digits) + "-" + DoubleToString(g_boxHigh, _Digits) +
                      " (" + DoubleToString((g_boxHigh - g_boxLow) / pip, 0) + "p)")
                   : "Forming";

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
              "XAU_AsianRange_ORB v1.0 | " + _Symbol + " " + PA_TfToString(InpEntryTf),
              "Box: " + boxStr,
              "HTF: " + PA_TrendToString(g_htfTrend) + " | Sprd: " + DoubleToString(CE_GetSpreadPips(_Symbol), 1) + "p",
              "Trades: " + IntegerToString(todayTrades) + "/" + IntegerToString(InpMaxTradesPerDay) +
              " | Open: " + IntegerToString(CE_CountPositions(_Symbol, InpMagicNumber)) +
              " Pnd: " + IntegerToString(CE_CountPendings(_Symbol, InpMagicNumber)),
              "Daily P/L: " + DoubleToString(dailyPnlPct, 2) + "%",
              "News: " + newsStr,
              "State: " + g_lastAction,
              g_boxSizeOk ? C'76,204,148' : C'164,176,190',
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
   g_htfMs.Init(_Symbol, 3, 3, 1.2);
   g_dayKey = -1;
   g_lastBarTime = 0;
   g_cntDays = 0;
   g_cntBoxReady = 0;
   g_cntBoxSkipSize = 0;
   g_cntSignals = 0;
   g_cntPlaced = 0;
   g_cntSkipRisk = 0;
   g_cntSkipSpread = 0;
   g_cntOrderErr = 0;
   ResetDayState(CE_GetUtcNow(InpBrokerUtcOffset));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(MQLInfoInteger(MQL_TESTER))
      Print("ORB stats: days=", g_cntDays, " boxReady=", g_cntBoxReady, " boxSkipSize=", g_cntBoxSkipSize,
            " sig=", g_cntSignals, " placed=", g_cntPlaced, " skipRisk=", g_cntSkipRisk,
            " skipSprd=", g_cntSkipSpread, " ordErr=", g_cntOrderErr);
   CE_ClearObjects(g_prefix);
  }

void OnTick()
  {
   datetime utcNow = CE_GetUtcNow(InpBrokerUtcOffset);
   ResetDayState(utcNow);
   BuildAsianBox(utcNow);

   g_news.Refresh(false);
   SNewsSnapshot newsSnap = g_news.Evaluate();

   MqlDateTime dtNow;
   TimeToStruct(utcNow, dtNow);
   if(InpCloseBeforeRollover && dtNow.hour >= InpRolloverCloseHourUtc)
     {
      if(CE_CountPendings(_Symbol, InpMagicNumber) > 0)
         CE_DeleteAllPending(_Symbol, InpMagicNumber);
      if(CE_CountPositions(_Symbol, InpMagicNumber) > 0)
         CE_CloseAllPositions(_Symbol, InpMagicNumber, InpSlippagePoints, "ORB Rollover Flat");
      g_lastAction = "Flattened for rollover";
      RenderHud(newsSnap, CE_ComputeDailyPnlPct(InpMagicNumber, g_dayStartServer, g_dayStartBalance),
                CE_CountTodayEntries(_Symbol, InpMagicNumber, g_dayStartServer));
      return;
     }

   ManagePositions();

   string protectReason = "";
   if(g_news.ShouldProtectPositions(protectReason))
      CE_ProtectPositionsBeforeNews(_Symbol, InpMagicNumber, InpBeLockPips);

   double dailyPnlPct = CE_ComputeDailyPnlPct(InpMagicNumber, g_dayStartServer, g_dayStartBalance);
   int todayTrades = CE_CountTodayEntries(_Symbol, InpMagicNumber, g_dayStartServer);
   bool dailyStopped = (InpDailyMaxLossPct > 0.0 && dailyPnlPct <= -InpDailyMaxLossPct);
   bool newsBlocked = (newsSnap.status == NEWS_BLOCKED_BEFORE || newsSnap.status == NEWS_BLOCKED_AFTER);
   bool inTradeWin = (dtNow.hour >= InpTradeStartUtc && dtNow.hour <= InpTradeEndUtc);

   if(dailyStopped || newsBlocked || !inTradeWin)
     {
      if(CE_CountPendings(_Symbol, InpMagicNumber) > 0)
         CE_DeleteAllPending(_Symbol, InpMagicNumber);
     }

   datetime barTime = iTime(_Symbol, InpEntryTf, 0);
   if(barTime == g_lastBarTime)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   g_lastBarTime = barTime;

   datetime htfTime = iTime(_Symbol, InpHtfFilterTf, 0);
   if(InpUseHtfFilter && htfTime != g_lastHtfTime)
     {
      g_lastHtfTime = htfTime;
      if(g_htfMs.Analyze(InpHtfFilterTf, 160))
         g_htfTrend = g_htfMs.GetSnapshot().trend;
     }

   if(!g_boxReady || !g_boxSizeOk || dailyStopped || newsBlocked || !inTradeWin)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(CE_CountPositions(_Symbol, InpMagicNumber) > 0 || CE_CountPendings(_Symbol, InpMagicNumber) > 0)
     {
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

   TryEnterBreakout();
   RenderHud(newsSnap, dailyPnlPct, todayTrades);
  }
