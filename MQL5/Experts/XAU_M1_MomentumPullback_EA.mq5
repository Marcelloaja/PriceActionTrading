#property copyright "XAU_M1_MomentumPullback_EA"
#property version   "1.00"
#property description "M1 micro-momentum impulse pullback EA aligned with HTF EMA trend, pure-MQL5 ATR/EMA math, whipsaw cooldown, session and news shields for Exness Standard and Cent."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\CommonExec.mqh>

input group "1. HTF Bias & M1 Impulse Pullback"
input ENUM_TIMEFRAMES InpHtfTf              = PERIOD_M15;  // Higher TF trend bias timeframe
input int             InpHtfFastEma         = 20;          // HTF fast EMA period
input int             InpHtfSlowEma         = 50;          // HTF slow EMA period
input bool            InpUseH1Confirm       = false;       // Require H1 EMA50 alignment
input int             InpM1FastEma          = 9;           // M1 fast pullback EMA period
input int             InpM1SlowEma          = 21;          // M1 slow pullback EMA period
input int             InpM1AtrPeriod        = 14;          // M1 ATR period (pure MQL5 math)
input double          InpMinM1AtrPips       = 4.0;         // Min M1 ATR to avoid flat chop (pips)
input int             InpImpulseLookback    = 8;           // Bars scanned for impulse origin check
input double          InpImpulseAtrMult     = 2.6;         // 3-bar impulse size vs M1 ATR
input int             InpPullbackMaxBars    = 4;           // Max closed bars since impulse end

input group "2. Risk, Exit & Shields"
input ENUM_LOT_MODE   InpLotMode            = LOT_RISK_PERCENT; // Lot sizing mode
input double          InpFixedLot           = 0.01;        // Fixed lot size
input double          InpRiskPercent        = 1.0;         // Risk % per trade
input double          InpMaxActualRiskPct   = 0.0;         // Max allowed risk % after min-lot clamp (0 = Off)
input int             InpSlLookbackBars     = 5;           // Bars for pullback SL swing extreme
input double          InpSlBufferPips       = 5.0;         // SL buffer beyond pullback swing (pips)
input double          InpMinSlPips          = 18.0;        // Minimum SL distance (pips)
input double          InpMaxSlPips          = 55.0;        // Maximum SL distance (pips)
input double          InpTargetRR           = 2.8;         // Take profit R:R multiple
input bool            InpUseBreakeven       = true;        // Move SL to breakeven + lock
input double          InpBeTriggerRR        = 1.2;         // R:R trigger for breakeven
input double          InpBeLockPips         = 4.0;         // Profit lock above entry (pips)
input bool            InpUseTrailing        = true;        // Trail SL once in profit
input double          InpTrailStartRR       = 1.8;         // R:R trigger for trailing SL
input double          InpTrailDistPips      = 18.0;        // Trailing SL distance (pips)
input int             InpCooldownM1Bars     = 10;          // M1 bars to wait after any entry
input int             InpMaxConsecLosses    = 3;           // Pause after N consecutive losses (0 = Off)
input int             InpWhipsawCooldownMin = 30;          // Whipsaw pause duration (minutes)
input int             InpMaxTradesPerDay    = 8;           // Max trades per UTC day
input double          InpMaxSpreadPips      = 4.0;         // Max allowed spread (pips)
input double          InpDailyMaxLossPct    = 3.0;         // Stop trading for day at -X% (0 = Off)

input group "3. Session & News Filter"
input bool            InpUseSessionFilter   = true;        // Restrict entries to active session
input int             InpSessionStartUtc    = 7;           // Session start hour (UTC)
input int             InpSessionEndUtc      = 17;          // Session end hour inclusive (UTC)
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
input ulong           InpMagicNumber        = 260510;      // EA magic number
input int             InpSlippagePoints     = 40;          // Max slippage (points)
input bool            InpEnableJournal      = true;        // Write trade entries to Common/Files CSV
input string          InpJournalPath        = "PriceActionXAU\\m1_momentum_journal.csv"; // Journal CSV path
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
int            g_consecLosses = 0;
datetime       g_cooldownUntil = 0;
ulong          g_lastCountedDeal = 0;
double         g_lastAtrPips = 0.0;
string         g_lastAction = "Waiting impulse";
string         g_prefix = "XM1M_";
int            g_cntBars = 0;
int            g_cntSignals = 0;
int            g_cntPlaced = 0;
int            g_cntSkipRisk = 0;
int            g_cntSkipSpread = 0;
int            g_cntSkipNews = 0;
int            g_cntSkipCool = 0;
int            g_cntOrderErr = 0;

void UpdateDayState(const datetime utcNow)
  {
   int key = CE_GetUtcDayKey(utcNow);
   if(key == g_dayKey)
      return;

   g_dayKey = key;
   g_dayStartServer = CE_GetUtcDayStartServer(utcNow, InpBrokerUtcOffset);
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_consecLosses = 0;
  }

void UpdateConsecutiveLosses()
  {
   if(InpMaxConsecLosses <= 0)
      return;

   if(!HistorySelect(g_dayStartServer, TimeCurrent() + 60))
      return;

   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0 || deal <= g_lastCountedDeal)
         continue;
      if(HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol ||
         (ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != InpMagicNumber)
         continue;
      ENUM_DEAL_ENTRY et = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY);
      if(et != DEAL_ENTRY_OUT && et != DEAL_ENTRY_OUT_BY)
         continue;

      g_lastCountedDeal = deal;
      double net = HistoryDealGetDouble(deal, DEAL_PROFIT)
                 + HistoryDealGetDouble(deal, DEAL_SWAP)
                 + HistoryDealGetDouble(deal, DEAL_COMMISSION);
      if(net < 0.0)
        {
         g_consecLosses++;
         if(g_consecLosses >= InpMaxConsecLosses)
           {
            g_cooldownUntil = TimeCurrent() + InpWhipsawCooldownMin * 60;
            g_consecLosses = 0;
           }
        }
      else
         g_consecLosses = 0;
     }
  }

void RefreshHtfBias()
  {
   g_htfTrend = TREND_NONE;
   MqlRates htf[];
   ArraySetAsSeries(htf, true);
   int needed = MathMax(140, InpHtfSlowEma * 3 + 15);
   if(CopyRates(_Symbol, InpHtfTf, 0, needed, htf) < InpHtfSlowEma + 15)
      return;

   double fast = CE_CalcEMA(htf, 1, InpHtfFastEma);
   double slow = CE_CalcEMA(htf, 1, InpHtfSlowEma);
   if(fast <= 0.0 || slow <= 0.0)
      return;

   ENUM_TREND_DIR dir = TREND_NONE;
   if(htf[1].close > fast && fast > slow)
      dir = TREND_BULL;
   else if(htf[1].close < fast && fast < slow)
      dir = TREND_BEAR;

   if(dir != TREND_NONE && InpUseH1Confirm)
     {
      MqlRates h1[];
      ArraySetAsSeries(h1, true);
      if(CopyRates(_Symbol, PERIOD_H1, 0, 170, h1) >= 65)
        {
         double ema50 = CE_CalcEMA(h1, 1, 50);
         if(dir == TREND_BULL && h1[1].close < ema50)
            dir = TREND_NONE;
         else if(dir == TREND_BEAR && h1[1].close > ema50)
            dir = TREND_NONE;
        }
     }

   g_htfTrend = dir;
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

void TryEnterMomentumPullback(const MqlRates &rates[], const int total, const double pip)
  {
   if(g_htfTrend == TREND_NONE)
      return;

   double atr = CE_CalcATR(rates, 1, InpM1AtrPeriod);
   double emaFast = CE_CalcEMA(rates, 1, InpM1FastEma);
   double emaSlow = CE_CalcEMA(rates, 1, InpM1SlowEma);
   g_lastAtrPips = (pip > 0.0) ? (atr / pip) : 0.0;
   if(atr <= 0.0 || emaFast <= 0.0 || emaSlow <= 0.0 || g_lastAtrPips < InpMinM1AtrPips)
     {
      g_lastAction = "Low M1 volatility";
      return;
     }

   int maxK = MathMin(total - 6, 1 + InpPullbackMaxBars);
   bool matched = false;
   if(g_htfTrend == TREND_BULL)
     {
      if(!(PA_IsBullish(rates[1]) && rates[1].close > emaFast &&
           rates[1].close > rates[2].high && PA_Body(rates[1]) >= atr * 0.40))
        {
         g_lastAction = "Scanning bull PB";
         return;
        }

      for(int k = 2; k <= maxK; k++)
        {
         int originIdx = MathMin(total - 2, k + 2);
         if(originIdx > k + InpImpulseLookback)
            break;
         double impMove = rates[k].close - rates[originIdx].open;
         if(impMove < atr * InpImpulseAtrMult)
            continue;

         double impOriginLow = rates[originIdx].low;
         bool touchedEma = false;
         bool heldOrigin = true;
         for(int p = 1; p < k; p++)
           {
            if(rates[p].low <= emaFast || rates[p].low <= emaSlow)
               touchedEma = true;
            if(rates[p].low < impOriginLow)
               heldOrigin = false;
           }
         if(touchedEma && heldOrigin)
           {
            matched = true;
            break;
           }
        }
     }
   else
     {
      if(!(PA_IsBearish(rates[1]) && rates[1].close < emaFast &&
           rates[1].close < rates[2].low && PA_Body(rates[1]) >= atr * 0.40))
        {
         g_lastAction = "Scanning bear PB";
         return;
        }

      for(int k = 2; k <= maxK; k++)
        {
         int originIdx = MathMin(total - 2, k + 2);
         if(originIdx > k + InpImpulseLookback)
            break;
         double impMove = rates[originIdx].open - rates[k].close;
         if(impMove < atr * InpImpulseAtrMult)
            continue;

         double impOriginHigh = rates[originIdx].high;
         bool touchedEma = false;
         bool heldOrigin = true;
         for(int p = 1; p < k; p++)
           {
            if(rates[p].high >= emaFast || rates[p].high >= emaSlow)
               touchedEma = true;
            if(rates[p].high > impOriginHigh)
               heldOrigin = false;
           }
         if(touchedEma && heldOrigin)
           {
            matched = true;
            break;
           }
        }
     }

   if(!matched)
     {
      g_lastAction = "Waiting impulse PB";
      return;
     }

   g_cntSignals++;
   double swingLow = rates[1].low;
   double swingHigh = rates[1].high;
   int slBars = MathMin(total - 2, InpSlLookbackBars);
   for(int i = 2; i <= slBars; i++)
     {
      if(rates[i].low < swingLow) swingLow = rates[i].low;
      if(rates[i].high > swingHigh) swingHigh = rates[i].high;
     }

   if(g_htfTrend == TREND_BULL)
     {
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double rawSl = swingLow - InpSlBufferPips * pip;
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
      if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BULL, lot, sl, tp, "M1MOM BUY", ticket))
        {
         g_cntPlaced++;
         g_lastEntryTime = TimeCurrent();
         g_lastAction = "BUY @" + DoubleToString(ask, _Digits);
         CE_LogJournal(InpEnableJournal, InpJournalPath, "M1_MOM", _Symbol, "BUY", "IMP_PB",
                       ask, sl, tp, lot, InpTargetRR, "atr=" + DoubleToString(g_lastAtrPips, 1) + "p");
        }
      else
         g_cntOrderErr++;
     }
   else
     {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double rawSl = swingHigh + InpSlBufferPips * pip;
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
      if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BEAR, lot, sl, tp, "M1MOM SELL", ticket))
        {
         g_cntPlaced++;
         g_lastEntryTime = TimeCurrent();
         g_lastAction = "SELL @" + DoubleToString(bid, _Digits);
         CE_LogJournal(InpEnableJournal, InpJournalPath, "M1_MOM", _Symbol, "SELL", "IMP_PB",
                       bid, sl, tp, lot, InpTargetRR, "atr=" + DoubleToString(g_lastAtrPips, 1) + "p");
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
              "XAU_M1_MomentumPB v1.0 | " + _Symbol + " M1",
              "HTF(" + PA_TfToString(InpHtfTf) + "): " + PA_TrendToString(g_htfTrend),
              "ATR(M1): " + DoubleToString(g_lastAtrPips, 1) + "p | Sprd: " + DoubleToString(CE_GetSpreadPips(_Symbol), 1) + "p",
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
   g_cooldownUntil = 0;
   g_lastCountedDeal = 0;
   g_cntBars = 0;
   g_cntSignals = 0;
   g_cntPlaced = 0;
   g_cntSkipRisk = 0;
   g_cntSkipSpread = 0;
   g_cntSkipNews = 0;
   g_cntSkipCool = 0;
   g_cntOrderErr = 0;
   UpdateDayState(CE_GetUtcNow(InpBrokerUtcOffset));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(MQLInfoInteger(MQL_TESTER))
      Print("M1Momentum stats: bars=", g_cntBars, " sig=", g_cntSignals, " placed=", g_cntPlaced,
            " skipRisk=", g_cntSkipRisk, " skipSprd=", g_cntSkipSpread, " skipNews=", g_cntSkipNews,
            " skipCool=", g_cntSkipCool, " ordErr=", g_cntOrderErr);
   CE_ClearObjects(g_prefix);
  }

void OnTick()
  {
   datetime utcNow = CE_GetUtcNow(InpBrokerUtcOffset);
   UpdateDayState(utcNow);
   UpdateConsecutiveLosses();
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
   if(InpUseSessionFilter && !PA_IsWithinSessionUtc(InpBrokerUtcOffset, InpSessionStartUtc, InpSessionEndUtc))
     {
      g_lastAction = "Outside session";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(TimeCurrent() < g_cooldownUntil ||
      (g_lastEntryTime > 0 && (TimeCurrent() - g_lastEntryTime) < InpCooldownM1Bars * 60))
     {
      g_cntSkipCool++;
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
   int needed = MathMax(120, InpM1SlowEma * 3 + 20);
   int copied = CopyRates(_Symbol, PERIOD_M1, 0, needed, rates);
   if(copied < 60)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }

   TryEnterMomentumPullback(rates, copied, CE_GetPipSize(_Symbol));
   RenderHud(newsSnap, dailyPnlPct, todayTrades);
  }
