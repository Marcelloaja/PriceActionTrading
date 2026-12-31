#property copyright "XAU_M1_KillzoneSweep_EA"
#property version   "1.00"
#property description "M1 killzone liquidity sweep and round-number reversal EA with tick-volume spike confirmation, H1 runaway-trend guard, and news shield for Exness Standard and Cent."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\CommonExec.mqh>

input group "1. Killzone Liquidity & Round Numbers"
input bool            InpUseKillzones       = true;        // Restrict entries to London/NY killzones
input int             InpLondonStartUtc     = 7;           // London killzone start hour (UTC)
input int             InpLondonEndUtc       = 10;          // London killzone end hour inclusive (UTC)
input int             InpNyStartUtc         = 12;          // NY killzone start hour (UTC)
input int             InpNyEndUtc           = 16;          // NY killzone end hour inclusive (UTC)
input int             InpM15SwingBars       = 4;           // Completed M15 bars for swing High/Low
input bool            InpUseRoundLevels     = true;        // Include psychological round prices
input double          InpRoundStepPrice     = 5.0;         // Round level increment in USD ($5 / $10)
input double          InpMinSweepPips       = 2.5;         // Min wick pierce beyond level (pips)
input double          InpMinVolRatio        = 1.3;         // Sweep bar tick volume vs avg ratio
input int             InpVolAvgBars         = 20;          // Bars for average tick volume
input int             InpM1AtrPeriod        = 14;          // M1 ATR period (pure MQL5 math)
input double          InpMinM1AtrPips       = 3.5;         // Min M1 ATR to avoid dead chop (pips)
input bool            InpUseH1TrendGuard    = true;        // Block fading runaway H1 moves
input double          InpMaxH1StretchAtr    = 3.5;         // Max H1 stretch vs EMA50 (x H1 ATR)

input group "2. Risk & Exit"
input ENUM_LOT_MODE   InpLotMode            = LOT_RISK_PERCENT; // Lot sizing mode
input double          InpFixedLot           = 0.01;        // Fixed lot size
input double          InpRiskPercent        = 1.0;         // Risk % per trade
input double          InpMaxActualRiskPct   = 0.0;         // Max allowed risk % after min-lot clamp (0 = Off)
input double          InpSlBufferPips       = 4.0;         // SL buffer beyond sweep wick (pips)
input double          InpMinSlPips          = 16.0;        // Minimum SL distance (pips)
input double          InpMaxSlPips          = 45.0;        // Maximum SL distance (pips)
input double          InpTargetRR           = 2.6;         // Take profit R:R multiple
input bool            InpUseBreakeven       = true;        // Move SL to breakeven + lock
input double          InpBeTriggerRR        = 1.1;         // R:R trigger for breakeven
input double          InpBeLockPips         = 4.0;         // Profit lock above entry (pips)
input double          InpStepLockTriggerRR  = 1.8;         // R:R trigger for step-lock
input double          InpStepLockProfitRR   = 0.9;         // Locked profit in R multiples
input int             InpCooldownM1Bars     = 15;          // M1 bars to wait after any entry
input int             InpMaxTradesPerDay    = 6;           // Max trades per UTC day
input double          InpMaxSpreadPips      = 4.0;         // Max allowed spread (pips)
input double          InpDailyMaxLossPct    = 3.0;         // Stop trading for day at -X% (0 = Off)

input group "3. News Filter"
input bool            InpUseNewsFilter      = true;        // Block fading around news spikes
input bool            InpFilterMediumImpact = true;        // Also block Medium-Impact news
input int             InpNewsBeforeHighMin  = 45;          // Minutes before High-Impact news
input int             InpNewsAfterHighMin   = 45;          // Minutes after High-Impact news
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
input ulong           InpMagicNumber        = 260530;      // EA magic number
input int             InpSlippagePoints     = 40;          // Max slippage (points)
input bool            InpEnableJournal      = true;        // Write trade entries to Common/Files CSV
input string          InpJournalPath        = "PriceActionXAU\\m1_sweep_journal.csv"; // Journal CSV path
input bool            InpShowHud            = true;        // Show compact telemetry HUD

CNewsEngine g_news;
SEaConfig   g_newsCfg;
datetime    g_lastM1BarTime = 0;
datetime    g_lastEntryTime = 0;
datetime    g_lastSweepTime = 0;
double      g_lastSweptLevel = 0.0;
datetime    g_dayStartServer = 0;
int         g_dayKey = -1;
double      g_dayStartBalance = 0.0;
double      g_lastAtrPips = 0.0;
double      g_lastVolRatio = 0.0;
string      g_lastAction = "Waiting sweep";
string      g_prefix = "XM1K_";
int         g_cntBars = 0;
int         g_cntSignals = 0;
int         g_cntPlaced = 0;
int         g_cntSkipRisk = 0;
int         g_cntSkipSpread = 0;
int         g_cntSkipNews = 0;
int         g_cntSkipGuard = 0;
int         g_cntOrderErr = 0;

void UpdateDayState(const datetime utcNow)
  {
   int key = CE_GetUtcDayKey(utcNow);
   if(key == g_dayKey)
      return;

   g_dayKey = key;
   g_dayStartServer = CE_GetUtcDayStartServer(utcNow, InpBrokerUtcOffset);
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_lastSweptLevel = 0.0;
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

bool IsH1RunawayAgainst(const bool wantBuy)
  {
   if(!InpUseH1TrendGuard)
      return false;

   MqlRates h1[];
   ArraySetAsSeries(h1, true);
   if(CopyRates(_Symbol, PERIOD_H1, 0, 170, h1) < 65)
      return false;

   double ema50 = CE_CalcEMA(h1, 1, 50);
   double atrH1 = CE_CalcATR(h1, 1, 14);
   if(ema50 <= 0.0 || atrH1 <= 0.0)
      return false;

   double stretch = h1[1].close - ema50;
   if(wantBuy && stretch < -atrH1 * InpMaxH1StretchAtr)
      return true;
   if(!wantBuy && stretch > atrH1 * InpMaxH1StretchAtr)
      return true;
   return false;
  }

void AddLevel(double &arr[], const double price, const double minGap)
  {
   if(price <= 0.0)
      return;
   int n = ArraySize(arr);
   for(int i = 0; i < n; i++)
     {
      if(MathAbs(arr[i] - price) <= minGap)
         return;
     }
   ArrayResize(arr, n + 1);
   arr[n] = price;
  }

void CollectLevels(const double refPrice, const double pip, double &sup[], double &res[])
  {
   ArrayResize(sup, 0);
   ArrayResize(res, 0);
   double minGap = pip * 2.0;

   MqlRates m15[];
   ArraySetAsSeries(m15, true);
   int copied = CopyRates(_Symbol, PERIOD_M15, 0, MathMax(6, InpM15SwingBars + 2), m15);
   if(copied >= 2)
     {
      AddLevel(sup, m15[1].low, minGap);
      AddLevel(res, m15[1].high, minGap);

      double sHigh = m15[1].high;
      double sLow = m15[1].low;
      int lim = MathMin(copied - 1, InpM15SwingBars);
      for(int i = 2; i <= lim; i++)
        {
         if(m15[i].high > sHigh) sHigh = m15[i].high;
         if(m15[i].low < sLow)   sLow = m15[i].low;
        }
      AddLevel(sup, sLow, minGap);
      AddLevel(res, sHigh, minGap);
     }

   if(InpUseRoundLevels && InpRoundStepPrice > 0.0)
     {
      double rndLow = MathFloor(refPrice / InpRoundStepPrice) * InpRoundStepPrice;
      double rndHigh = MathCeil(refPrice / InpRoundStepPrice) * InpRoundStepPrice;
      AddLevel(sup, rndLow, minGap);
      AddLevel(res, rndHigh, minGap);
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
         if(InpStepLockTriggerRR > 0.0 && gain >= riskDist * InpStepLockTriggerRR)
            newSl = MathMax(newSl, openPrice + riskDist * InpStepLockProfitRR);
         if(newSl > curSl + point)
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
      else
        {
         double gain = openPrice - ask;
         if(InpUseBreakeven && gain >= riskDist * InpBeTriggerRR)
            newSl = MathMin(newSl, openPrice - InpBeLockPips * pip);
         if(InpStepLockTriggerRR > 0.0 && gain >= riskDist * InpStepLockTriggerRR)
            newSl = MathMin(newSl, openPrice - riskDist * InpStepLockProfitRR);
         if(newSl < curSl - point)
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
     }
  }

void TryEnterSweep(const MqlRates &rates[], const int total, const double pip)
  {
   double atr = CE_CalcATR(rates, 2, InpM1AtrPeriod);
   g_lastAtrPips = (pip > 0.0) ? (atr / pip) : 0.0;
   if(atr <= 0.0 || g_lastAtrPips < InpMinM1AtrPips)
     {
      g_lastAction = "Low M1 volatility";
      return;
     }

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
   if(g_lastVolRatio < InpMinVolRatio)
     {
      g_lastAction = "Low sweep vol";
      return;
     }

   double sup[];
   double res[];
   CollectLevels(rates[1].close, pip, sup, res);

   double minSweep = InpMinSweepPips * pip;
   double barRange = PA_Range(rates[1]);
   bool bullShape = (PA_IsBullishPinBar(rates[1], atr) ||
                     (PA_IsBullish(rates[1]) && barRange > 0.0 && PA_LowerWick(rates[1]) >= barRange * 0.40));
   bool bearShape = (PA_IsBearishPinBar(rates[1], atr) ||
                     (PA_IsBearish(rates[1]) && barRange > 0.0 && PA_UpperWick(rates[1]) >= barRange * 0.40));

   if(bullShape)
     {
      double swept = 0.0;
      for(int i = 0; i < ArraySize(sup); i++)
        {
         bool sameRecent = (MathAbs(sup[i] - g_lastSweptLevel) <= pip * 2.0 &&
                            (TimeCurrent() - g_lastSweepTime) < 1800);
         if(!sameRecent && rates[1].low < sup[i] - minSweep && rates[1].close > sup[i] + pip)
           {
            swept = sup[i];
            break;
           }
        }
      if(swept > 0.0)
        {
         if(IsH1RunawayAgainst(true))
           {
            g_cntSkipGuard++;
            g_lastAction = "H1 guard blocked BUY";
            return;
           }
         g_cntSignals++;
         double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         double rawSl = rates[1].low - InpSlBufferPips * pip;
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
         if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BULL, lot, sl, tp, "M1SWP BUY", ticket))
           {
            g_cntPlaced++;
            g_lastEntryTime = TimeCurrent();
            g_lastSweepTime = TimeCurrent();
            g_lastSweptLevel = swept;
            g_lastAction = "BUY sweep @" + DoubleToString(swept, _Digits);
            CE_LogJournal(InpEnableJournal, InpJournalPath, "M1_SWEEP", _Symbol, "BUY", "KZ_SWEEP",
                          ask, sl, tp, lot, InpTargetRR, "lvl=" + DoubleToString(swept, _Digits));
            return;
           }
         g_cntOrderErr++;
        }
     }

   if(bearShape)
     {
      double swept = 0.0;
      for(int i = 0; i < ArraySize(res); i++)
        {
         bool sameRecent = (MathAbs(res[i] - g_lastSweptLevel) <= pip * 2.0 &&
                            (TimeCurrent() - g_lastSweepTime) < 1800);
         if(!sameRecent && rates[1].high > res[i] + minSweep && rates[1].close < res[i] - pip)
           {
            swept = res[i];
            break;
           }
        }
      if(swept > 0.0)
        {
         if(IsH1RunawayAgainst(false))
           {
            g_cntSkipGuard++;
            g_lastAction = "H1 guard blocked SELL";
            return;
           }
         g_cntSignals++;
         double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
         double rawSl = rates[1].high + InpSlBufferPips * pip;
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
         if(CE_OpenMarket(_Symbol, InpMagicNumber, InpSlippagePoints, TREND_BEAR, lot, sl, tp, "M1SWP SELL", ticket))
           {
            g_cntPlaced++;
            g_lastEntryTime = TimeCurrent();
            g_lastSweepTime = TimeCurrent();
            g_lastSweptLevel = swept;
            g_lastAction = "SELL sweep @" + DoubleToString(swept, _Digits);
            CE_LogJournal(InpEnableJournal, InpJournalPath, "M1_SWEEP", _Symbol, "SELL", "KZ_SWEEP",
                          bid, sl, tp, lot, InpTargetRR, "lvl=" + DoubleToString(swept, _Digits));
            return;
           }
         g_cntOrderErr++;
        }
     }

   g_lastAction = "Scanning sweep";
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
              "XAU_M1_KillzoneSweep v1.0 | " + _Symbol + " M1",
              "Round: $" + DoubleToString(InpRoundStepPrice, 0) + " | M15 Bars: " + IntegerToString(InpM15SwingBars),
              "ATR: " + DoubleToString(g_lastAtrPips, 1) + "p | Vol: " + DoubleToString(g_lastVolRatio, 2) +
              "x | Sprd: " + DoubleToString(CE_GetSpreadPips(_Symbol), 1) + "p",
              "Trades: " + IntegerToString(todayTrades) + "/" + IntegerToString(InpMaxTradesPerDay) +
              " | Open: " + IntegerToString(CE_CountPositions(_Symbol, InpMagicNumber)),
              "Daily P/L: " + DoubleToString(dailyPnlPct, 2) + "%",
              "News: " + newsStr,
              "State: " + g_lastAction,
              C'164,176,190',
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
   g_lastEntryTime = 0;
   g_lastSweepTime = 0;
   g_lastSweptLevel = 0.0;
   g_cntBars = 0;
   g_cntSignals = 0;
   g_cntPlaced = 0;
   g_cntSkipRisk = 0;
   g_cntSkipSpread = 0;
   g_cntSkipNews = 0;
   g_cntSkipGuard = 0;
   g_cntOrderErr = 0;
   UpdateDayState(CE_GetUtcNow(InpBrokerUtcOffset));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(MQLInfoInteger(MQL_TESTER))
      Print("M1Sweep stats: bars=", g_cntBars, " sig=", g_cntSignals, " placed=", g_cntPlaced,
            " skipRisk=", g_cntSkipRisk, " skipSprd=", g_cntSkipSpread, " skipNews=", g_cntSkipNews,
            " skipGuard=", g_cntSkipGuard, " ordErr=", g_cntOrderErr);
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
   int needed = MathMax(60, MathMax(InpM1AtrPeriod, InpVolAvgBars) + 15);
   int copied = CopyRates(_Symbol, PERIOD_M1, 0, needed, rates);
   if(copied < MathMax(InpM1AtrPeriod, InpVolAvgBars) + 5)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }

   TryEnterSweep(rates, copied, CE_GetPipSize(_Symbol));
   RenderHud(newsSnap, dailyPnlPct, todayTrades);
  }
