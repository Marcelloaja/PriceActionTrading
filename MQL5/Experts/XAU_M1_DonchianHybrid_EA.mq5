#property copyright "XAU_M1_DonchianHybrid_EA"
#property version   "1.00"
#property description "Hybrid Donchian H1 trend brain with M1 sniper pullback entry and M1 fast profit-lock trailing for Exness Standard and Cent accounts."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\CommonExec.mqh>

input group "1. H1 Donchian Brain"
input ENUM_TIMEFRAMES InpTrendTf             = PERIOD_H1;  // Macro breakout timeframe
input int             InpEntryChannelBars    = 20;         // Entry Donchian lookback bars
input bool            InpUseDonchianExit     = true;       // Close on opposite exit-channel break
input int             InpExitChannelBars     = 10;         // Exit Donchian lookback bars
input int             InpMacroEmaPeriod      = 200;        // Macro regime EMA period
input bool            InpRequireEmaSlope     = false;      // Require EMA slope aligned with breakout
input int             InpAtrPeriod           = 14;         // ATR period (pure MQL5 math)
input double          InpMinAtrPips          = 15.0;       // Min H1 ATR to avoid flat market (pips)
input double          InpMaxBreakBarAtr      = 3.0;        // Skip overextended H1 spike bar (x ATR)

input group "2. M1 Sniper Entry & Fast Profit Lock"
input int             InpM1WaitMinutes       = 35;         // Max minutes to wait for M1 sniper entry
input int             InpM1FallbackMinutes   = 15;         // Allow continuation entry after N mins
input int             InpM1FastEma           = 9;          // M1 EMA period for pullback trigger
input double          InpPullbackPct         = 25.0;       // Pullback depth into H1 breakout bar (%)
input double          InpMaxOverextH1Atr     = 0.8;        // Max chase beyond break level (x H1 ATR)
input double          InpM1FastLockH1Atr     = 3.5;        // Profit trigger for tight M1 lock (x H1 ATR)
input double          InpM1TightAtrMult      = 1.5;        // Tight M1 trailing distance (x H1 ATR)

input group "3. Dynamic Risk & Chandelier Exit"
input ENUM_LOT_MODE   InpLotMode             = LOT_RISK_PERCENT; // Lot sizing mode
input double          InpFixedLot            = 0.01;       // Fixed lot size
input double          InpRiskPercent         = 1.0;        // Risk % per trade
input double          InpMaxActualRiskPct    = 0.0;        // Max allowed risk % after min-lot clamp (0 = Off)
input double          InpSlH1AtrMult         = 1.6;        // Tighter initial SL using M1 entry (x H1 ATR)
input double          InpMinSlPips           = 30.0;       // Minimum SL distance (pips)
input double          InpMaxSlPips           = 180.0;      // Maximum SL distance (pips)
input double          InpHardTpRR            = 0.0;        // Fixed TP in R (0 = uncapped trend ride)
input bool            InpUseBreakeven        = true;       // Move SL to breakeven + lock
input double          InpBeTriggerAtr        = 1.2;        // Profit trigger for breakeven (x H1 ATR)
input double          InpBeLockPips          = 5.0;        // Profit lock above entry (pips)
input bool            InpUseChandelierTrail  = true;       // Trail SL with Chandelier Exit
input double          InpTrailStartAtr       = 1.8;        // Profit trigger for trail (x H1 ATR)
input double          InpChandelierAtrMult   = 2.6;        // Standard trail distance (x H1 ATR)
input int             InpCooldownH1BarsAfterSl = 3;        // H1 bars to wait after losing close
input double          InpMaxSpreadPips       = 4.0;        // Max allowed spread (pips)
input double          InpDailyMaxLossPct     = 3.0;        // Stop trading for day at -X% (0 = Off)

input group "4. Session & News Filter"
input bool            InpUseSessionFilter    = false;      // Restrict new entries to session window
input int             InpSessionStartUtc     = 6;          // Session start hour (UTC)
input int             InpSessionEndUtc       = 20;         // Session end hour inclusive (UTC)
input bool            InpUseNewsFilter       = true;       // Block entries around High-Impact news
input bool            InpFilterMediumImpact  = false;      // Also block Medium-Impact news
input int             InpNewsBeforeHighMin   = 30;         // Minutes before High-Impact news
input int             InpNewsAfterHighMin    = 30;         // Minutes after High-Impact news
input int             InpNewsBeforeMedMin    = 15;         // Minutes before Medium-Impact news
input int             InpNewsAfterMedMin     = 15;         // Minutes after Medium-Impact news
input bool            InpProtectBeforeNews   = true;       // Lock profitable SL before High-Impact news
input int             InpProtectBeforeMin    = 15;         // Minutes before High-Impact news to protect
input bool            InpUseForexFactoryWeb  = true;       // Fetch ForexFactory JSON feed
input bool            InpUseInvestingCsv     = true;       // Load unified CSV from Common/Files
input bool            InpUseMt5Calendar      = true;       // Use MT5 native economic calendar
input int             InpNewsRefreshMinutes  = 60;         // News refresh interval (minutes)
input string          InpUnifiedCsvPath      = "PriceActionXAU\\news_unified.csv"; // Unified CSV path
input int             InpBrokerUtcOffset     = 0;          // Strategy Tester broker UTC offset

input group "5. Execution, Journal & HUD"
input ulong           InpMagicNumber         = 260540;     // EA magic number
input int             InpSlippagePoints      = 40;         // Max slippage (points)
input bool            InpEnableJournal       = true;       // Write trade entries to Common/Files CSV
input string          InpJournalPath         = "PriceActionXAU\\m1_donchian_hybrid_journal.csv"; // Journal CSV path
input bool            InpShowHud             = true;       // Show compact telemetry HUD

CNewsEngine    g_news;
SEaConfig      g_newsCfg;
datetime       g_lastH1BarTime = 0;
datetime       g_lastM1BarTime = 0;
datetime       g_dayStartServer = 0;
int            g_dayKey = -1;
double         g_dayStartBalance = 0.0;
ulong          g_trackedTicket = 0;
double         g_bestExtreme = 0.0;
double         g_lastEma = 0.0;
double         g_lastH1Atr = 0.0;
ENUM_TREND_DIR g_armedDir = TREND_NONE;
double         g_armedBreakLvl = 0.0;
double         g_armedPullbackTarget = 0.0;
double         g_armedH1Atr = 0.0;
datetime       g_armedTime = 0;
datetime       g_armedExpiry = 0;
string         g_lastAction = "Waiting H1 break";
string         g_prefix = "XM1D_";
int            g_cntH1Bars = 0;
int            g_cntArmed = 0;
int            g_cntExpired = 0;
int            g_cntPlaced = 0;
int            g_cntSkipRisk = 0;
int            g_cntSkipSpread = 0;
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

void DisarmSniper()
  {
   g_armedDir = TREND_NONE;
   g_armedBreakLvl = 0.0;
   g_armedPullbackTarget = 0.0;
   g_armedH1Atr = 0.0;
   g_armedTime = 0;
   g_armedExpiry = 0;
  }

bool IsInLossCooldown()
  {
   if(InpCooldownH1BarsAfterSl <= 0)
      return false;

   datetime lookback = TimeCurrent() - PeriodSeconds(InpTrendTf) * (InpCooldownH1BarsAfterSl + 4);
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

   return ((TimeCurrent() - latestLossTime) < PeriodSeconds(InpTrendTf) * InpCooldownH1BarsAfterSl);
  }

void InitExtremeForTicket(const ulong ticket, const ENUM_POSITION_TYPE posType, const datetime openTime, const double openPrice)
  {
   g_trackedTicket = ticket;
   g_bestExtreme = openPrice;

   MqlRates hist[];
   ArraySetAsSeries(hist, true);
   int copied = CopyRates(_Symbol, PERIOD_M1, openTime, TimeCurrent(), hist);
   for(int i = 0; i < copied; i++)
     {
      if(posType == POSITION_TYPE_BUY && hist[i].high > g_bestExtreme)
         g_bestExtreme = hist[i].high;
      else if(posType == POSITION_TYPE_SELL && hist[i].low < g_bestExtreme)
         g_bestExtreme = hist[i].low;
     }
  }

void ManagePositionsOnM1(const double m1High, const double m1Low)
  {
   if(g_lastH1Atr <= 0.0)
      return;

   double pip = CE_GetPipSize(_Symbol);
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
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
         double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         double peak = MathMax(m1High, bid);
         if(peak > g_bestExtreme)
            g_bestExtreme = peak;
         double gain = g_bestExtreme - openPrice;
         double newSl = curSl;

         if(InpUseBreakeven && gain >= g_lastH1Atr * InpBeTriggerAtr)
            newSl = MathMax(newSl, openPrice + InpBeLockPips * pip);
         if(InpUseChandelierTrail && gain >= g_lastH1Atr * InpTrailStartAtr)
           {
            double mult = (gain >= g_lastH1Atr * InpM1FastLockH1Atr) ? InpM1TightAtrMult : InpChandelierAtrMult;
            newSl = MathMax(newSl, g_bestExtreme - g_lastH1Atr * mult);
           }
         if(newSl > curSl + point)
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
      else
        {
         double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         double trough = MathMin(m1Low, ask);
         if(trough < g_bestExtreme || g_bestExtreme <= 0.0)
            g_bestExtreme = trough;
         double gain = openPrice - g_bestExtreme;
         double newSl = curSl;

         if(InpUseBreakeven && gain >= g_lastH1Atr * InpBeTriggerAtr)
            newSl = (newSl > 0.0) ? MathMin(newSl, openPrice - InpBeLockPips * pip) : (openPrice - InpBeLockPips * pip);
         if(InpUseChandelierTrail && gain >= g_lastH1Atr * InpTrailStartAtr)
           {
            double mult = (gain >= g_lastH1Atr * InpM1FastLockH1Atr) ? InpM1TightAtrMult : InpChandelierAtrMult;
            double chanSl = g_bestExtreme + g_lastH1Atr * mult;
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

void CheckH1ExitChannel(const MqlRates &h1Rates[])
  {
   if(!InpUseDonchianExit)
      return;

   double exitHigh = 0.0, exitLow = 0.0;
   if(!CE_CalcDonchian(h1Rates, 2, InpExitChannelBars, exitHigh, exitLow))
      return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;

      ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(posType == POSITION_TYPE_BUY && h1Rates[1].close < exitLow)
        {
         if(CE_ClosePosition(_Symbol, InpMagicNumber, InpSlippagePoints, ticket, "Hyb DC Exit"))
            g_lastAction = "H1 exit BUY";
        }
      else if(posType == POSITION_TYPE_SELL && h1Rates[1].close > exitHigh)
        {
         if(CE_ClosePosition(_Symbol, InpMagicNumber, InpSlippagePoints, ticket, "Hyb DC Exit"))
            g_lastAction = "H1 exit SELL";
        }
     }
  }

void TryExecuteArmedM1(const MqlRates &m1Rates[], const double pip)
  {
   if(g_armedDir == TREND_NONE)
      return;

   if(TimeCurrent() >= g_armedExpiry)
     {
      g_cntExpired++;
      g_lastAction = "Sniper expired";
      DisarmSniper();
      return;
     }

   if(CE_GetSpreadPips(_Symbol) > InpMaxSpreadPips)
     {
      g_cntSkipSpread++;
      return;
     }

   double emaFast = CE_CalcEMA(m1Rates, 1, InpM1FastEma);
   if(emaFast <= 0.0)
      return;

   bool elapsedFallback = ((TimeCurrent() - g_armedTime) >= InpM1FallbackMinutes * 60);
   double maxChase = g_armedH1Atr * InpMaxOverextH1Atr;
   bool trigger = false;
   string tag = "M1_PB";

   if(g_armedDir == TREND_BULL)
     {
      double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      bool pbHit = ((m1Rates[1].low <= emaFast || m1Rates[2].low <= emaFast || m1Rates[2].low <= g_armedPullbackTarget) &&
                    PA_IsBullish(m1Rates[1]) && m1Rates[1].close > emaFast);
      bool contOk = (elapsedFallback && m1Rates[1].close > g_armedBreakLvl &&
                     ask <= g_armedBreakLvl + maxChase && PA_IsBullish(m1Rates[1]));
      if(pbHit)
         trigger = true;
      else if(contOk)
        {
         trigger = true;
         tag = "M1_CONT";
        }

      if(trigger)
        {
         double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, g_armedH1Atr * InpSlH1AtrMult));
         double sl = ask - slDist;
         double tp = (InpHardTpRR > 0.0) ? (ask + slDist * InpHardTpRR) : 0.0;
         double actualRisk = 0.0;
         double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                          InpMaxActualRiskPct, slDist, actualRisk);
         if(lot <= 0.0)
           {
            g_cntSkipRisk++;
            DisarmSniper();
            return;
           }
         ulong ticket = 0;
         if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BULL, lot, sl, tp, "HYB BUY", ticket))
           {
            g_cntPlaced++;
            g_lastAction = tag + " BUY @" + DoubleToString(ask, _Digits);
            CE_LogJournal(InpEnableJournal, InpJournalPath, "M1_HYB", _Symbol, "BUY", tag,
                          ask, sl, tp, lot, InpHardTpRR, "h1atr=" + DoubleToString(g_armedH1Atr / pip, 1) + "p");
           }
         else
            g_cntOrderErr++;
         DisarmSniper();
        }
     }
   else
     {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      bool pbHit = ((m1Rates[1].high >= emaFast || m1Rates[2].high >= emaFast || m1Rates[2].high >= g_armedPullbackTarget) &&
                    PA_IsBearish(m1Rates[1]) && m1Rates[1].close < emaFast);
      bool contOk = (elapsedFallback && m1Rates[1].close < g_armedBreakLvl &&
                     bid >= g_armedBreakLvl - maxChase && PA_IsBearish(m1Rates[1]));
      if(pbHit)
         trigger = true;
      else if(contOk)
        {
         trigger = true;
         tag = "M1_CONT";
        }

      if(trigger)
        {
         double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, g_armedH1Atr * InpSlH1AtrMult));
         double sl = bid + slDist;
         double tp = (InpHardTpRR > 0.0) ? (bid - slDist * InpHardTpRR) : 0.0;
         double actualRisk = 0.0;
         double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                          InpMaxActualRiskPct, slDist, actualRisk);
         if(lot <= 0.0)
           {
            g_cntSkipRisk++;
            DisarmSniper();
            return;
           }
         ulong ticket = 0;
         if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BEAR, lot, sl, tp, "HYB SELL", ticket))
           {
            g_cntPlaced++;
            g_lastAction = tag + " SELL @" + DoubleToString(bid, _Digits);
            CE_LogJournal(InpEnableJournal, InpJournalPath, "M1_HYB", _Symbol, "SELL", tag,
                          bid, sl, tp, lot, InpHardTpRR, "h1atr=" + DoubleToString(g_armedH1Atr / pip, 1) + "p");
           }
         else
            g_cntOrderErr++;
         DisarmSniper();
        }
     }
  }

void RenderHud(const SNewsSnapshot &newsSnap, const double dailyPnlPct)
  {
   if(!InpShowHud)
      return;

   double pip = CE_GetPipSize(_Symbol);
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

   string armStr = (g_armedDir == TREND_NONE) ? "NONE"
                   : ((g_armedDir == TREND_BULL ? "BUY " : "SELL ") + DoubleToString(g_armedBreakLvl, _Digits));

   CE_DrawHud(g_prefix,
              "XAU_M1_DonchianHyb v1.0 | " + _Symbol + " H1->M1",
              "Armed: " + armStr + " | EMA: " + (g_lastEma > 0.0 ? DoubleToString(g_lastEma, _Digits) : "-"),
              "H1 ATR: " + DoubleToString(pip > 0.0 ? g_lastH1Atr / pip : 0.0, 1) +
              "p | Sprd: " + DoubleToString(CE_GetSpreadPips(_Symbol), 1) + "p",
              "Open: " + IntegerToString(CE_CountPositions(_Symbol, InpMagicNumber)) +
              " | Ext: " + (g_bestExtreme > 0.0 ? DoubleToString(g_bestExtreme, _Digits) : "-"),
              "Daily P/L: " + DoubleToString(dailyPnlPct, 2) + "%",
              "News: " + newsStr,
              "State: " + g_lastAction,
              g_armedDir == TREND_NONE ? C'164,176,190' : C'238,184,74',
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
   g_lastH1BarTime = 0;
   g_lastM1BarTime = 0;
   g_trackedTicket = 0;
   g_bestExtreme = 0.0;
   DisarmSniper();
   g_cntH1Bars = 0;
   g_cntArmed = 0;
   g_cntExpired = 0;
   g_cntPlaced = 0;
   g_cntSkipRisk = 0;
   g_cntSkipSpread = 0;
   g_cntOrderErr = 0;
   UpdateDayState(CE_GetUtcNow(InpBrokerUtcOffset));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(MQLInfoInteger(MQL_TESTER))
      Print("M1DonchianHyb stats: h1Bars=", g_cntH1Bars, " armed=", g_cntArmed, " expired=", g_cntExpired,
            " placed=", g_cntPlaced, " skipRisk=", g_cntSkipRisk, " skipSprd=", g_cntSkipSpread,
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
   double pip = CE_GetPipSize(_Symbol);
   bool dailyStopped = (InpDailyMaxLossPct > 0.0 && dailyPnlPct <= -InpDailyMaxLossPct);
   bool newsBlocked = (newsSnap.status == NEWS_BLOCKED_BEFORE || newsSnap.status == NEWS_BLOCKED_AFTER);

   if(dailyStopped || newsBlocked)
      DisarmSniper();

   datetime h1Time = iTime(_Symbol, InpTrendTf, 0);
   if(h1Time != g_lastH1BarTime)
     {
      g_lastH1BarTime = h1Time;
      g_cntH1Bars++;

      MqlRates h1[];
      ArraySetAsSeries(h1, true);
      int neededH1 = MathMax(260, InpMacroEmaPeriod * 3 + 30);
      int copiedH1 = CopyRates(_Symbol, InpTrendTf, 0, neededH1, h1);
      if(copiedH1 >= MathMax(InpMacroEmaPeriod + 15, InpEntryChannelBars + 15))
        {
         g_lastH1Atr = CE_CalcATR(h1, 1, InpAtrPeriod);
         g_lastEma = CE_CalcEMA(h1, 1, InpMacroEmaPeriod);
         double emaPrev = CE_CalcEMA(h1, 6, InpMacroEmaPeriod);

         CheckH1ExitChannel(h1);

         if(CE_CountPositions(_Symbol, InpMagicNumber) == 0 &&
            !dailyStopped && !newsBlocked &&
            (!InpUseSessionFilter || PA_IsWithinSessionUtc(InpBrokerUtcOffset, InpSessionStartUtc, InpSessionEndUtc)) &&
            !IsInLossCooldown() &&
            g_lastEma > 0.0 && g_lastH1Atr >= InpMinAtrPips * pip)
           {
            double entryHigh = 0.0, entryLow = 0.0;
            double prevEntryHigh = 0.0, prevEntryLow = 0.0;
            // Exclude bar 1 from the channel window so close[1] tests a genuine breakout.
            if(CE_CalcDonchian(h1, 2, InpEntryChannelBars, entryHigh, entryLow) &&
               CE_CalcDonchian(h1, 3, InpEntryChannelBars, prevEntryHigh, prevEntryLow))
              {
               double bar1Range = PA_Range(h1[1]);
               if(bar1Range <= g_lastH1Atr * InpMaxBreakBarAtr)
                 {
                  bool bullBreak = (h1[1].close > entryHigh && h1[2].close <= prevEntryHigh &&
                                    h1[1].close > g_lastEma && (!InpRequireEmaSlope || g_lastEma >= emaPrev));
                  bool bearBreak = (h1[1].close < entryLow && h1[2].close >= prevEntryLow &&
                                    h1[1].close < g_lastEma && (!InpRequireEmaSlope || g_lastEma <= emaPrev));

                  double pbFrac = MathMax(0.0, MathMin(60.0, InpPullbackPct)) / 100.0;
                  if(bullBreak)
                    {
                     g_armedDir = TREND_BULL;
                     g_armedBreakLvl = entryHigh;
                     g_armedPullbackTarget = h1[1].close - bar1Range * pbFrac;
                     g_armedH1Atr = g_lastH1Atr;
                     g_armedTime = TimeCurrent();
                     g_armedExpiry = TimeCurrent() + InpM1WaitMinutes * 60;
                     g_cntArmed++;
                     g_lastAction = "Armed BUY M1";
                    }
                  else if(bearBreak)
                    {
                     g_armedDir = TREND_BEAR;
                     g_armedBreakLvl = entryLow;
                     g_armedPullbackTarget = h1[1].close + bar1Range * pbFrac;
                     g_armedH1Atr = g_lastH1Atr;
                     g_armedTime = TimeCurrent();
                     g_armedExpiry = TimeCurrent() + InpM1WaitMinutes * 60;
                     g_cntArmed++;
                     g_lastAction = "Armed SELL M1";
                    }
                 }
              }
           }
        }
     }

   datetime m1Time = iTime(_Symbol, PERIOD_M1, 0);
   if(m1Time == g_lastM1BarTime)
     {
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }
   g_lastM1BarTime = m1Time;

   MqlRates m1[];
   ArraySetAsSeries(m1, true);
   int neededM1 = MathMax(40, InpM1FastEma * 3 + 10);
   int copiedM1 = CopyRates(_Symbol, PERIOD_M1, 0, neededM1, m1);
   if(copiedM1 < InpM1FastEma + 5)
     {
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }

   if(CE_CountPositions(_Symbol, InpMagicNumber) > 0)
     {
      DisarmSniper();
      ManagePositionsOnM1(m1[1].high, m1[1].low);
      RenderHud(newsSnap, dailyPnlPct);
      return;
     }

   if(g_armedDir != TREND_NONE)
      TryExecuteArmedM1(m1, pip);

   RenderHud(newsSnap, dailyPnlPct);
  }
