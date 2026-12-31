#property copyright "XAU_MeanReversion_EA"
#property version   "1.00"
#property description "Statistical mean-reversion EA using pure-MQL5 Session VWAP or EMA mean, ATR envelope, Wilder RSI exhaustion, H1 runaway-trend circuit breaker, time stop, and news filter."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\CommonExec.mqh>

enum ENUM_MR_ANCHOR
  {
   MR_ANCHOR_VWAP = 0, // Daily session VWAP (tick-volume weighted)
   MR_ANCHOR_EMA  = 1  // Rolling EMA mean
  };

input group "1. Mean, Envelope & Exhaustion"
input ENUM_TIMEFRAMES InpEntryTf            = PERIOD_M15;     // Execution timeframe
input ENUM_MR_ANCHOR  InpAnchorMode         = MR_ANCHOR_VWAP; // Mean anchor calculation
input int             InpMeanEmaPeriod      = 20;             // EMA period (or VWAP early-day fallback)
input int             InpAtrPeriod          = 14;             // ATR period (pure MQL5 math)
input double          InpBandAtrMult        = 2.2;            // Outer band distance (x ATR)
input int             InpRsiPeriod          = 14;             // Wilder RSI period
input double          InpRsiOversold        = 28.0;           // Oversold threshold for BUY
input double          InpRsiOverbought      = 72.0;           // Overbought threshold for SELL
input double          InpMinDistToMeanPips  = 20.0;           // Min distance to mean before entry (pips)
input double          InpMinAtrPips         = 8.0;            // Skip flat markets below ATR (pips)

input group "2. Trend-Spike Circuit Breaker"
input bool            InpUseTrendBreaker    = true;           // Block fading extreme runaway moves
input ENUM_TIMEFRAMES InpBreakerTf          = PERIOD_H1;      // Higher TF for stretch check
input int             InpBreakerEmaPeriod   = 50;             // Breaker EMA period
input double          InpMaxH1StretchAtr    = 3.5;            // Max stretch from HTF EMA (x HTF ATR)
input int             InpBlockConsecImpulse = 3;              // Block fading N consecutive impulse bars

input group "3. Risk, Exit & Time Stop"
input ENUM_LOT_MODE   InpLotMode            = LOT_RISK_PERCENT; // Lot sizing mode
input double          InpFixedLot           = 0.01;           // Fixed lot size
input double          InpRiskPercent        = 1.0;            // Risk % per trade
input double          InpMaxActualRiskPct   = 0.0;            // Max allowed risk % after min-lot clamp (0 = Off)
input double          InpSlAtrBuffer        = 0.8;            // SL buffer beyond recent extreme (x ATR)
input double          InpMinSlPips          = 25.0;           // Minimum SL distance (pips)
input double          InpMaxSlPips          = 140.0;          // Maximum SL distance (pips)
input double          InpTargetMeanPct      = 90.0;           // Target fraction of distance to mean (%)
input double          InpMinRR              = 1.2;            // Minimum R:R required to enter
input bool            InpUseBreakeven       = true;           // Move SL to breakeven + lock
input double          InpBeTriggerRR        = 0.8;            // R:R trigger for breakeven
input double          InpBeLockPips         = 3.0;            // Profit lock above entry (pips)
input int             InpMaxHoldBars        = 16;             // Time stop in entry TF bars (0 = Off)
input int             InpMaxTradesPerDay    = 4;              // Max new trades per UTC day
input double          InpMaxSpreadPips      = 4.5;            // Max allowed spread (pips)
input double          InpDailyMaxLossPct    = 3.0;            // Stop trading for day at -X% (0 = Off)

input group "4. Session & News Filter"
input bool            InpUseSessionFilter   = true;           // Restrict entries to active session
input int             InpSessionStartUtc    = 7;              // Session start hour (UTC)
input int             InpSessionEndUtc      = 17;             // Session end hour inclusive (UTC)
input bool            InpUseNewsFilter      = true;           // Block fading around news spikes
input bool            InpFilterMediumImpact = true;           // Also block Medium-Impact news
input int             InpNewsBeforeHighMin  = 45;             // Minutes before High-Impact news
input int             InpNewsAfterHighMin   = 45;             // Minutes after High-Impact news
input int             InpNewsBeforeMedMin   = 20;             // Minutes before Medium-Impact news
input int             InpNewsAfterMedMin    = 20;             // Minutes after Medium-Impact news
input bool            InpProtectBeforeNews  = true;           // Lock profitable SL before High-Impact news
input int             InpProtectBeforeMin   = 15;             // Minutes before High-Impact news to protect
input bool            InpUseForexFactoryWeb = true;           // Fetch ForexFactory JSON feed
input bool            InpUseInvestingCsv    = true;           // Load unified CSV from Common/Files
input bool            InpUseMt5Calendar     = true;           // Use MT5 native economic calendar
input int             InpNewsRefreshMinutes = 60;             // News refresh interval (minutes)
input string          InpUnifiedCsvPath     = "PriceActionXAU\\news_unified.csv"; // Unified CSV path
input int             InpBrokerUtcOffset    = 0;              // Strategy Tester broker UTC offset

input group "5. Execution, Journal & HUD"
input ulong           InpMagicNumber        = 260460;         // EA magic number
input int             InpSlippagePoints     = 40;             // Max slippage (points)
input bool            InpEnableJournal      = true;           // Write trade entries to Common/Files CSV
input string          InpJournalPath        = "PriceActionXAU\\meanrev_journal.csv"; // Journal CSV path
input bool            InpShowHud            = true;           // Show compact telemetry HUD

CNewsEngine g_news;
SEaConfig   g_newsCfg;
datetime    g_lastBarTime = 0;
datetime    g_dayStartServer = 0;
int         g_dayKey = -1;
double      g_dayStartBalance = 0.0;
double      g_lastMean = 0.0;
double      g_lastRsi = 50.0;
double      g_lastAtrPips = 0.0;
string      g_lastAction = "Waiting extreme";
string      g_prefix = "XMRV_";
int         g_cntBars = 0;
int         g_cntSignals = 0;
int         g_cntPlaced = 0;
int         g_cntSkipRisk = 0;
int         g_cntSkipSpread = 0;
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

double CalcMeanAnchor(const MqlRates &rates[], const int total, const datetime utcNow)
  {
   if(InpAnchorMode == MR_ANCHOR_EMA)
      return CE_CalcEMA(rates, 1, InpMeanEmaPeriod);

   int todayKey = CE_GetUtcDayKey(utcNow);
   double sumPv = 0.0;
   double sumVol = 0.0;
   int barsToday = 0;

   for(int i = 1; i < total; i++)
     {
      datetime barUtc = (datetime)(rates[i].time - InpBrokerUtcOffset * 3600);
      if(CE_GetUtcDayKey(barUtc) != todayKey)
         break;
      double typical = (rates[i].high + rates[i].low + rates[i].close) / 3.0;
      double vol = (rates[i].tick_volume > 0) ? (double)rates[i].tick_volume : 1.0;
      sumPv += typical * vol;
      sumVol += vol;
      barsToday++;
     }

   // Early in the UTC day VWAP lacks sample depth, so fall back to EMA.
   if(barsToday < 6 || sumVol <= 0.0)
      return CE_CalcEMA(rates, 1, InpMeanEmaPeriod);

   return sumPv / sumVol;
  }

bool IsRunawayBlocked(const bool wantBuy, const MqlRates &rates[], const double atr)
  {
   if(!InpUseTrendBreaker)
      return false;

   if(InpBlockConsecImpulse > 0 && ArraySize(rates) > InpBlockConsecImpulse + 2)
     {
      bool allImpulseAgainst = true;
      for(int i = 1; i <= InpBlockConsecImpulse; i++)
        {
         double body = rates[i].close - rates[i].open;
         if(wantBuy && !(body < 0.0 && (-body) > atr))
           {
            allImpulseAgainst = false;
            break;
           }
         if(!wantBuy && !(body > 0.0 && body > atr))
           {
            allImpulseAgainst = false;
            break;
           }
        }
      if(allImpulseAgainst)
         return true;
     }

   MqlRates htf[];
   ArraySetAsSeries(htf, true);
   int needed = MathMax(120, InpBreakerEmaPeriod * 3 + 15);
   if(CopyRates(_Symbol, InpBreakerTf, 0, needed, htf) >= InpBreakerEmaPeriod + 15)
     {
      double htfEma = CE_CalcEMA(htf, 1, InpBreakerEmaPeriod);
      double htfAtr = CE_CalcATR(htf, 1, InpAtrPeriod);
      if(htfEma > 0.0 && htfAtr > 0.0)
        {
         double stretch = htf[1].close - htfEma;
         if(wantBuy && stretch < -htfAtr * InpMaxH1StretchAtr)
            return true;
         if(!wantBuy && stretch > htfAtr * InpMaxH1StretchAtr)
            return true;
        }
     }

   return false;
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

      datetime openTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(InpMaxHoldBars > 0 && (TimeCurrent() - openTime) >= PeriodSeconds(InpEntryTf) * InpMaxHoldBars)
        {
         if(CE_ClosePosition(_Symbol, InpMagicNumber, InpSlippagePoints, ticket, "MR Time Stop"))
            g_lastAction = "Time stop exit";
         continue;
        }

      if(!InpUseBreakeven)
         continue;

      ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSl = PositionGetDouble(POSITION_SL);
      double curTp = PositionGetDouble(POSITION_TP);
      if(curSl <= 0.0)
         continue;

      double riskDist = MathAbs(openPrice - curSl);
      if(riskDist < InpMinSlPips * pip * 0.5)
         riskDist = InpMinSlPips * pip;

      if(posType == POSITION_TYPE_BUY)
        {
         if((bid - openPrice) >= riskDist * InpBeTriggerRR)
           {
            double newSl = openPrice + InpBeLockPips * pip;
            if(newSl > curSl + point)
               CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
           }
        }
      else
        {
         if((openPrice - ask) >= riskDist * InpBeTriggerRR)
           {
            double newSl = openPrice - InpBeLockPips * pip;
            if(newSl < curSl - point)
               CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
           }
        }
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

   string anchorTag = (InpAnchorMode == MR_ANCHOR_VWAP) ? "VWAP" : "EMA";

   CE_DrawHud(g_prefix,
              "XAU_MeanReversion v1.0 | " + _Symbol + " " + PA_TfToString(InpEntryTf),
              anchorTag + ": " + (g_lastMean > 0.0 ? DoubleToString(g_lastMean, _Digits) : "-"),
              "RSI: " + DoubleToString(g_lastRsi, 1) +
              " | ATR: " + DoubleToString(g_lastAtrPips, 1) +
              "p | Sprd: " + DoubleToString(CE_GetSpreadPips(_Symbol), 1) + "p",
              "Trades: " + IntegerToString(todayTrades) + "/" + IntegerToString(InpMaxTradesPerDay) +
              " | Open: " + IntegerToString(CE_CountPositions(_Symbol, InpMagicNumber)),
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
   g_cntOrderErr = 0;
   UpdateDayState(CE_GetUtcNow(InpBrokerUtcOffset));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(MQLInfoInteger(MQL_TESTER))
      Print("MeanRev stats: bars=", g_cntBars, " sig=", g_cntSignals, " placed=", g_cntPlaced,
            " skipRisk=", g_cntSkipRisk, " skipSprd=", g_cntSkipSpread, " ordErr=", g_cntOrderErr);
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

   datetime barTime = iTime(_Symbol, InpEntryTf, 0);
   if(barTime == g_lastBarTime)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   g_lastBarTime = barTime;
   g_cntBars++;

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int needed = MathMax(160, MathMax(InpMeanEmaPeriod * 3 + 20, InpRsiPeriod * 5 + 20));
   int copied = CopyRates(_Symbol, InpEntryTf, 0, needed, rates);
   if(copied < 80)
     {
      g_lastAction = "Insufficient history";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }

   double pip = CE_GetPipSize(_Symbol);
   double mean = CalcMeanAnchor(rates, copied, utcNow);
   double atr = CE_CalcATR(rates, 1, InpAtrPeriod);
   double rsi1 = CE_CalcRSI(rates, 1, InpRsiPeriod);
   double rsi2 = CE_CalcRSI(rates, 2, InpRsiPeriod);
   g_lastMean = mean;
   g_lastRsi = rsi1;
   g_lastAtrPips = (pip > 0.0) ? (atr / pip) : 0.0;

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
   if(mean <= 0.0 || g_lastAtrPips < InpMinAtrPips)
     {
      g_lastAction = "Low volatility";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }

   double upperBand = mean + atr * InpBandAtrMult;
   double lowerBand = mean - atr * InpBandAtrMult;
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double targetFrac = MathMax(20.0, MathMin(100.0, InpTargetMeanPct)) / 100.0;

   bool bullReject = (PA_IsBullish(rates[1]) || PA_IsBullishPinBar(rates[1], atr));
   bool bearReject = (PA_IsBearish(rates[1]) || PA_IsBearishPinBar(rates[1], atr));

   bool buySetup = ((rates[1].low <= lowerBand || rates[2].low <= lowerBand) &&
                    (rsi1 <= InpRsiOversold || rsi2 <= InpRsiOversold) &&
                    bullReject &&
                    (mean - ask) >= InpMinDistToMeanPips * pip);

   bool sellSetup = ((rates[1].high >= upperBand || rates[2].high >= upperBand) &&
                     (rsi1 >= InpRsiOverbought || rsi2 >= InpRsiOverbought) &&
                     bearReject &&
                     (bid - mean) >= InpMinDistToMeanPips * pip);

   if(buySetup)
     {
      if(IsRunawayBlocked(true, rates, atr))
        {
         g_lastAction = "Circuit breaker (bear)";
         RenderHud(newsSnap, dailyPnlPct, todayTrades);
         return;
        }
      double rawSl = MathMin(rates[1].low, rates[2].low) - atr * InpSlAtrBuffer;
      double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, ask - rawSl));
      double sl = ask - slDist;
      double tpDist = (mean - ask) * targetFrac;
      double rr = tpDist / slDist;
      if(rr >= InpMinRR)
        {
         g_cntSignals++;
         double actualRisk = 0.0;
         double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                          InpMaxActualRiskPct, slDist, actualRisk);
         if(lot > 0.0)
           {
            ulong ticket = 0;
            double tp = ask + tpDist;
            if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BULL, lot, sl, tp, "MR BUY", ticket))
              {
               g_cntPlaced++;
               g_lastAction = "BUY @" + DoubleToString(ask, _Digits);
               CE_LogJournal(InpEnableJournal, InpJournalPath, "MEANREV", _Symbol, "BUY",
                             (InpAnchorMode == MR_ANCHOR_VWAP) ? "VWAP_SNAP" : "EMA_SNAP",
                             ask, sl, tp, lot, rr, "rsi=" + DoubleToString(rsi1, 1));
              }
            else
               g_cntOrderErr++;
           }
         else
            g_cntSkipRisk++;
        }
      else
         g_lastAction = "BUY skipped (RR " + DoubleToString(rr, 2) + ")";
     }
   else if(sellSetup)
     {
      if(IsRunawayBlocked(false, rates, atr))
        {
         g_lastAction = "Circuit breaker (bull)";
         RenderHud(newsSnap, dailyPnlPct, todayTrades);
         return;
        }
      double rawSl = MathMax(rates[1].high, rates[2].high) + atr * InpSlAtrBuffer;
      double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, rawSl - bid));
      double sl = bid + slDist;
      double tpDist = (bid - mean) * targetFrac;
      double rr = tpDist / slDist;
      if(rr >= InpMinRR)
        {
         g_cntSignals++;
         double actualRisk = 0.0;
         double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                          InpMaxActualRiskPct, slDist, actualRisk);
         if(lot > 0.0)
           {
            ulong ticket = 0;
            double tp = bid - tpDist;
            if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BEAR, lot, sl, tp, "MR SELL", ticket))
              {
               g_cntPlaced++;
               g_lastAction = "SELL @" + DoubleToString(bid, _Digits);
               CE_LogJournal(InpEnableJournal, InpJournalPath, "MEANREV", _Symbol, "SELL",
                             (InpAnchorMode == MR_ANCHOR_VWAP) ? "VWAP_SNAP" : "EMA_SNAP",
                             bid, sl, tp, lot, rr, "rsi=" + DoubleToString(rsi1, 1));
              }
            else
               g_cntOrderErr++;
           }
         else
            g_cntSkipRisk++;
        }
      else
         g_lastAction = "SELL skipped (RR " + DoubleToString(rr, 2) + ")";
     }
   else
     {
      g_lastAction = "Scanning extreme";
     }

   RenderHud(newsSnap, dailyPnlPct, todayTrades);
  }
