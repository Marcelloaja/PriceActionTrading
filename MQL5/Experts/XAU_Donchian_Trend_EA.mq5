#property copyright "XAU_Donchian_Trend_EA"
#property version   "1.00"
#property description "CTA/Turtle Donchian Channel trend-following EA on H1/H4 using pure-MQL5 EMA200 regime filter, ATR volatility expansion, Chandelier Exit trailing, and news shield."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\CommonExec.mqh>

input group "1. Donchian & Macro Regime"
input ENUM_TIMEFRAMES InpTrendTf            = PERIOD_H1;  // Primary trend timeframe
input int             InpEntryChannelBars   = 20;         // Entry Donchian lookback bars
input bool            InpUseDonchianExit    = true;       // Close on opposite exit-channel break
input int             InpExitChannelBars    = 10;         // Exit Donchian lookback bars
input int             InpMacroEmaPeriod     = 200;        // Macro regime EMA period
input bool            InpRequireEmaSlope    = false;      // Require EMA slope aligned with breakout
input int             InpAtrPeriod          = 14;         // ATR period (pure MQL5 math)
input double          InpMinAtrPips         = 15.0;       // Min ATR to avoid dead compression (pips)
input double          InpMaxBreakBarAtr     = 3.0;        // Skip overextended spike bars (x ATR)

input group "2. Dynamic ATR Risk & Chandelier Exit"
input ENUM_LOT_MODE   InpLotMode            = LOT_RISK_PERCENT; // Lot sizing mode
input double          InpFixedLot           = 0.01;       // Fixed lot size
input double          InpRiskPercent        = 1.0;        // Risk % per trade
input double          InpMaxActualRiskPct   = 0.0;        // Max allowed risk % after min-lot clamp (0 = Off)
input double          InpSlAtrMult          = 2.0;        // Initial hard SL (x ATR)
input double          InpMinSlPips          = 35.0;       // Minimum SL distance (pips)
input double          InpMaxSlPips          = 250.0;      // Maximum SL distance (pips)
input double          InpHardTpRR           = 0.0;        // Fixed TP in R (0 = uncapped trend ride)
input bool            InpUseBreakeven       = true;       // Move SL to breakeven + lock
input double          InpBeTriggerAtr       = 1.5;        // Profit trigger for breakeven (x ATR)
input double          InpBeLockPips         = 4.0;        // Profit lock above entry (pips)
input bool            InpUseChandelierTrail = true;       // Trail SL with Chandelier Exit
input double          InpTrailStartAtr      = 2.0;        // Profit trigger before trailing starts (x ATR)
input double          InpChandelierAtrMult  = 2.8;        // Chandelier trail distance from extreme (x ATR)
input int             InpCooldownBarsAfterSl = 3;         // Bars to wait after a losing close
input double          InpMaxSpreadPips      = 4.5;        // Max allowed spread (pips)
input double          InpDailyMaxLossPct    = 3.0;        // Stop trading for day at -X% (0 = Off)

input group "3. Session & News Filter"
input bool            InpUseSessionFilter   = false;      // Restrict new entries to session window
input int             InpSessionStartUtc    = 6;          // Session start hour (UTC)
input int             InpSessionEndUtc      = 20;         // Session end hour inclusive (UTC)
input bool            InpUseNewsFilter      = true;       // Block new entries around High-Impact news
input bool            InpFilterMediumImpact = false;      // Also block Medium-Impact news
input int             InpNewsBeforeHighMin  = 30;         // Minutes before High-Impact news
input int             InpNewsAfterHighMin   = 30;         // Minutes after High-Impact news
input int             InpNewsBeforeMedMin   = 15;         // Minutes before Medium-Impact news
input int             InpNewsAfterMedMin    = 15;         // Minutes after Medium-Impact news
input bool            InpProtectBeforeNews  = true;       // Lock profitable SL before High-Impact news
input int             InpProtectBeforeMin   = 15;         // Minutes before High-Impact news to protect
input bool            InpUseForexFactoryWeb = true;       // Fetch ForexFactory JSON feed
input bool            InpUseInvestingCsv    = true;       // Load unified CSV from Common/Files
input bool            InpUseMt5Calendar     = true;       // Use MT5 native economic calendar
input int             InpNewsRefreshMinutes = 60;         // News refresh interval (minutes)
input string          InpUnifiedCsvPath     = "PriceActionXAU\\news_unified.csv"; // Unified CSV path
input int             InpBrokerUtcOffset    = 0;          // Strategy Tester broker UTC offset

input group "4. Execution, Journal & HUD"
input ulong           InpMagicNumber        = 260450;     // EA magic number
input int             InpSlippagePoints     = 40;         // Max slippage (points)
input bool            InpEnableJournal      = true;       // Write trade entries to Common/Files CSV
input string          InpJournalPath        = "PriceActionXAU\\donchian_journal.csv"; // Journal CSV path
input bool            InpShowHud            = true;       // Show compact telemetry HUD

CNewsEngine g_news;
SEaConfig   g_newsCfg;
datetime    g_lastBarTime = 0;
datetime    g_dayStartServer = 0;
int         g_dayKey = -1;
double      g_dayStartBalance = 0.0;
ulong       g_trackedTicket = 0;
double      g_bestExtreme = 0.0;
double      g_lastEma = 0.0;
double      g_lastAtrPips = 0.0;
string      g_lastAction = "Waiting breakout";
string      g_prefix = "XDON_";
int         g_cntBars = 0;
int         g_cntSignals = 0;
int         g_cntPlaced = 0;
int         g_cntSkipRisk = 0;
int         g_cntSkipSpread = 0;
int         g_cntSkipVol = 0;
int         g_cntSkipNews = 0;
int         g_cntSkipCool = 0;
int         g_cntSkipSpike = 0;
int         g_cntOrderErr = 0;

void UpdateDayState(const datetime utcNow)
  {
   int key = CE_GetUtcDayKey(utcNow);
   if(key == g_dayKey)
      return;

   g_dayKey = key;
   g_dayStartServer = CE_GetUtcDayStartServer(utcNow, InpBrokerUtcOffset);
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
  }

bool IsInLossCooldown()
  {
   if(InpCooldownBarsAfterSl <= 0)
      return false;

   datetime lookback = TimeCurrent() - PeriodSeconds(InpTrendTf) * (InpCooldownBarsAfterSl + 4);
   if(!HistorySelect(lookback, TimeCurrent() + 60))
      return false;

   datetime latestLossTime = 0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0 || HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol)
         continue;
      if((ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != InpMagicNumber)
         continue;
      ENUM_DEAL_ENTRY et = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY);
      if(et != DEAL_ENTRY_OUT && et != DEAL_ENTRY_OUT_BY)
         continue;
      double net = HistoryDealGetDouble(deal, DEAL_PROFIT)
                 + HistoryDealGetDouble(deal, DEAL_SWAP)
                 + HistoryDealGetDouble(deal, DEAL_COMMISSION);
      if(net < 0.0)
        {
         datetime dt = (datetime)HistoryDealGetInteger(deal, DEAL_TIME);
         if(dt > latestLossTime)
            latestLossTime = dt;
        }
     }

   if(latestLossTime == 0)
      return false;

   return ((TimeCurrent() - latestLossTime) < PeriodSeconds(InpTrendTf) * InpCooldownBarsAfterSl);
  }

void InitExtremeForTicket(const ulong ticket, const ENUM_POSITION_TYPE posType, const datetime openTime, const double openPrice)
  {
   g_trackedTicket = ticket;
   g_bestExtreme = openPrice;

   MqlRates hist[];
   ArraySetAsSeries(hist, true);
   int copied = CopyRates(_Symbol, InpTrendTf, openTime, TimeCurrent(), hist);
   for(int i = 0; i < copied; i++)
     {
      if(posType == POSITION_TYPE_BUY && hist[i].high > g_bestExtreme)
         g_bestExtreme = hist[i].high;
      else if(posType == POSITION_TYPE_SELL && hist[i].low < g_bestExtreme)
         g_bestExtreme = hist[i].low;
     }
  }

void ManageOpenPosition(const MqlRates &rates[], const double atr)
  {
   if(atr <= 0.0)
      return;

   double pip = CE_GetPipSize(_Symbol);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double exitHigh = 0.0;
   double exitLow = 0.0;
   bool hasExitChan = (InpUseDonchianExit && CE_CalcDonchian(rates, 2, InpExitChannelBars, exitHigh, exitLow));

   bool foundAny = false;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;

      foundAny = true;
      ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
      double curSl = PositionGetDouble(POSITION_SL);
      double curTp = PositionGetDouble(POSITION_TP);

      if(g_trackedTicket != ticket)
         InitExtremeForTicket(ticket, posType, openTime, openPrice);

      if(posType == POSITION_TYPE_BUY)
        {
         if(rates[1].high > g_bestExtreme)
            g_bestExtreme = rates[1].high;
         if(hasExitChan && rates[1].close < exitLow)
           {
            if(CE_ClosePosition(_Symbol, InpMagicNumber, InpSlippagePoints, ticket, "Donchian Exit"))
               g_lastAction = "Donchian exit BUY";
            continue;
           }

         double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         double gain = MathMax(bid, rates[1].high) - openPrice;
         double newSl = curSl;
         if(InpUseBreakeven && gain >= atr * InpBeTriggerAtr)
            newSl = MathMax(newSl, openPrice + InpBeLockPips * pip);
         if(InpUseChandelierTrail && gain >= atr * InpTrailStartAtr)
            newSl = MathMax(newSl, g_bestExtreme - atr * InpChandelierAtrMult);
         if(newSl > curSl + point)
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
      else
        {
         if(rates[1].low < g_bestExtreme || g_bestExtreme <= 0.0)
            g_bestExtreme = rates[1].low;
         if(hasExitChan && rates[1].close > exitHigh)
           {
            if(CE_ClosePosition(_Symbol, InpMagicNumber, InpSlippagePoints, ticket, "Donchian Exit"))
               g_lastAction = "Donchian exit SELL";
            continue;
           }

         double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         double gain = openPrice - MathMin(ask, rates[1].low);
         double newSl = curSl;
         if(InpUseBreakeven && gain >= atr * InpBeTriggerAtr)
            newSl = (newSl > 0.0) ? MathMin(newSl, openPrice - InpBeLockPips * pip) : (openPrice - InpBeLockPips * pip);
         if(InpUseChandelierTrail && gain >= atr * InpTrailStartAtr)
           {
            double chanSl = g_bestExtreme + atr * InpChandelierAtrMult;
            newSl = (newSl > 0.0) ? MathMin(newSl, chanSl) : chanSl;
           }
         if(curSl <= 0.0 || newSl < curSl - point)
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
     }

   if(!foundAny)
     {
      g_trackedTicket = 0;
      g_bestExtreme = 0.0;
     }
  }

void RenderHud(const SNewsSnapshot &newsSnap, const double dailyPnlPct)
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

   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   string regime = (g_lastEma <= 0.0) ? "WARMUP" : (bid > g_lastEma ? "ABOVE EMA" : "BELOW EMA");

   CE_DrawHud(g_prefix,
              "XAU_Donchian_Trend v1.0 | " + _Symbol + " " + PA_TfToString(InpTrendTf),
              "Regime: " + regime + " (" + DoubleToString(g_lastEma, _Digits) + ")",
              "ATR(" + IntegerToString(InpAtrPeriod) + "): " + DoubleToString(g_lastAtrPips, 1) +
              "p | Sprd: " + DoubleToString(CE_GetSpreadPips(_Symbol), 1) + "p",
              "Open Pos: " + IntegerToString(CE_CountPositions(_Symbol, InpMagicNumber)) +
              " | Trail: " + (g_bestExtreme > 0.0 ? DoubleToString(g_bestExtreme, _Digits) : "-"),
              "Daily P/L: " + DoubleToString(dailyPnlPct, 2) + "%",
              "News: " + newsStr,
              "State: " + g_lastAction,
              C'235,240,245',
              C'164,176,190',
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
   g_lastBarTime = 0;
   g_cntBars = 0;
   g_cntSignals = 0;
   g_cntPlaced = 0;
   g_cntSkipRisk = 0;
   g_cntSkipSpread = 0;
   g_cntSkipVol = 0;
   g_cntSkipNews = 0;
   g_cntSkipCool = 0;
   g_cntSkipSpike = 0;
   g_cntOrderErr = 0;
   UpdateDayState(CE_GetUtcNow(InpBrokerUtcOffset));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(MQLInfoInteger(MQL_TESTER))
      Print("Donchian stats: bars=", g_cntBars, " sig=", g_cntSignals, " placed=", g_cntPlaced,
            " skipRisk=", g_cntSkipRisk, " skipSprd=", g_cntSkipSpread, " skipVol=", g_cntSkipVol,
            " skipNews=", g_cntSkipNews, " skipCool=", g_cntSkipCool, " skipSpike=", g_cntSkipSpike,
            " ordErr=", g_cntOrderErr);
   CE_ClearObjects(g_prefix);
  }

void OnTick()
  {
   datetime utcNow = CE_GetUtcNow(InpBrokerUtcOffset);
   UpdateDayState(utcNow);
   g_news.Refresh(false);
   SNewsSnapshot newsSnap = g_news.Evaluate();

   string protectReason = "";
   if(g_news.ShouldProtectPositions(protectReason))
      CE_ProtectPositionsBeforeNews(_Symbol, InpMagicNumber, InpBeLockPips);

   double dailyPnlPct = CE_ComputeDailyPnlPct(InpMagicNumber, g_dayStartServer, g_dayStartBalance);

   datetime barTime = iTime(_Symbol, InpTrendTf, 0);
   if(barTime == g_lastBarTime)
     {
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }
   g_lastBarTime = barTime;
   g_cntBars++;

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int needed = MathMax(260, InpMacroEmaPeriod * 3 + 30);
   int copied = CopyRates(_Symbol, InpTrendTf, 0, needed, rates);
   if(copied < MathMax(InpMacroEmaPeriod + 15, InpEntryChannelBars + 15))
     {
      g_lastAction = "Insufficient history";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }

   double pip = CE_GetPipSize(_Symbol);
   double atr = CE_CalcATR(rates, 1, InpAtrPeriod);
   double ema = CE_CalcEMA(rates, 1, InpMacroEmaPeriod);
   double emaPrev = CE_CalcEMA(rates, 6, InpMacroEmaPeriod);
   g_lastEma = ema;
   g_lastAtrPips = (pip > 0.0) ? (atr / pip) : 0.0;

   ManageOpenPosition(rates, atr);

   if(CE_CountPositions(_Symbol, InpMagicNumber) > 0)
     {
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }
   if(InpDailyMaxLossPct > 0.0 && dailyPnlPct <= -InpDailyMaxLossPct)
     {
      g_lastAction = "Daily loss stop";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }
   if(newsSnap.status == NEWS_BLOCKED_BEFORE || newsSnap.status == NEWS_BLOCKED_AFTER)
     {
      g_cntSkipNews++;
      g_lastAction = "News hold";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }
   if(InpUseSessionFilter && !PA_IsWithinSessionUtc(InpBrokerUtcOffset, InpSessionStartUtc, InpSessionEndUtc))
     {
      g_lastAction = "Outside session";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }
   if(IsInLossCooldown())
     {
      g_cntSkipCool++;
      g_lastAction = "SL cooldown";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }
   if(CE_GetSpreadPips(_Symbol) > InpMaxSpreadPips)
     {
      g_cntSkipSpread++;
      g_lastAction = "Spread too high";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }
   if(g_lastAtrPips < InpMinAtrPips || ema <= 0.0)
     {
      g_cntSkipVol++;
      g_lastAction = "Low volatility";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }

   double entryHigh = 0.0, entryLow = 0.0;
   double prevEntryHigh = 0.0, prevEntryLow = 0.0;
   // Exclude bar 1 from the channel window so close[1] tests a genuine breakout.
   if(!CE_CalcDonchian(rates, 2, InpEntryChannelBars, entryHigh, entryLow) ||
      !CE_CalcDonchian(rates, 3, InpEntryChannelBars, prevEntryHigh, prevEntryLow))
      return;

   double bar1Range = rates[1].high - rates[1].low;
   if(bar1Range > atr * InpMaxBreakBarAtr)
     {
      g_cntSkipSpike++;
      g_lastAction = "Spike bar skipped";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }

   bool bullBreak = (rates[1].close > entryHigh &&
                     rates[2].close <= prevEntryHigh &&
                     rates[1].close > ema &&
                     (!InpRequireEmaSlope || ema >= emaPrev));

   bool bearBreak = (rates[1].close < entryLow &&
                     rates[2].close >= prevEntryLow &&
                     rates[1].close < ema &&
                     (!InpRequireEmaSlope || ema <= emaPrev));

   if(!bullBreak && !bearBreak)
     {
      g_lastAction = "Scanning breakout";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }

   g_cntSignals++;
   double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, atr * InpSlAtrMult));
   double actualRisk = 0.0;
   double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                    InpMaxActualRiskPct, slDist, actualRisk);
   if(lot <= 0.0)
     {
      g_cntSkipRisk++;
      g_lastAction = "Risk cap blocked";
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }

   ulong ticket = 0;
   if(bullBreak)
     {
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double sl = ask - slDist;
      double tp = (InpHardTpRR > 0.0) ? (ask + slDist * InpHardTpRR) : 0.0;
      if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BULL, lot, sl, tp, "DON BUY", ticket))
        {
         g_cntPlaced++;
         g_lastAction = "BUY @" + DoubleToString(ask, _Digits);
         CE_LogJournal(InpEnableJournal, InpJournalPath, "DONCHIAN", _Symbol, "BUY", "DC" + IntegerToString(InpEntryChannelBars),
                       ask, sl, tp, lot, InpHardTpRR, "atr=" + DoubleToString(g_lastAtrPips, 1) + "p");
        }
      else
         g_cntOrderErr++;
     }
   else
     {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double sl = bid + slDist;
      double tp = (InpHardTpRR > 0.0) ? (bid - slDist * InpHardTpRR) : 0.0;
      if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BEAR, lot, sl, tp, "DON SELL", ticket))
        {
         g_cntPlaced++;
         g_lastAction = "SELL @" + DoubleToString(bid, _Digits);
         CE_LogJournal(InpEnableJournal, InpJournalPath, "DONCHIAN", _Symbol, "SELL", "DC" + IntegerToString(InpEntryChannelBars),
                       bid, sl, tp, lot, InpHardTpRR, "atr=" + DoubleToString(g_lastAtrPips, 1) + "p");
        }
      else
         g_cntOrderErr++;
     }

   RenderHud(newsSnap, dailyPnlPct);
  }
