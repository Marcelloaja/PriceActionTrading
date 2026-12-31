#property copyright "XAU_SMC_Liquidity_EA"
#property version   "1.00"
#property description "Pure Smart Money Concepts EA: Asian H/L, PDH/PDL, and Equal H/L liquidity sweep followed by displacement, MSS, and FVG/OB limit entry with news filter and Exness pip normalization."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\MarketStructure.mqh>
#include <PriceActionXAU\NewsEngine.mqh>
#include <PriceActionXAU\CommonExec.mqh>

input group "1. SMC Liquidity & Entry"
input ENUM_TIMEFRAMES InpEntryTf            = PERIOD_M15;  // Execution timeframe
input bool            InpUseHtfBias         = false;       // Require HTF MarketStructure alignment
input ENUM_TIMEFRAMES InpHtfBiasTf          = PERIOD_H1;   // HTF bias timeframe
input int             InpAsianStartUtc      = 0;           // Asian session start hour (UTC)
input int             InpAsianEndUtc        = 7;           // Asian session end hour exclusive (UTC)
input int             InpLiqLookbackBars    = 40;          // Bars scanned for local swing/equal pools
input double          InpEqualTolPips       = 5.0;         // Tolerance for Equal High/Low clustering (pips)
input double          InpMinSweepPips       = 3.0;         // Minimum wick pierce beyond pool (pips)
input int             InpMaxSweepAgeBars    = 6;           // Max closed bars from sweep to signal
input double          InpDisplacementFactor = 1.15;        // Displacement bar range vs avg range
input double          InpMinFvgPips         = 3.0;         // Minimum 3-candle FVG gap (pips)
input double          InpFvgEntryPct        = 30.0;        // Limit depth into FVG from near edge (%)
input bool            InpAllowObFallback    = true;        // Use Order Block edge when no FVG forms
input int             InpLimitExpiryBars    = 8;           // Pending limit expiry in entry TF bars

input group "2. Risk & Exit"
input ENUM_LOT_MODE   InpLotMode            = LOT_RISK_PERCENT; // Lot sizing mode
input double          InpFixedLot           = 0.01;        // Fixed lot size
input double          InpRiskPercent        = 1.0;         // Risk % per trade
input double          InpMaxActualRiskPct   = 0.0;         // Max allowed risk % after min-lot clamp (0 = Off)
input double          InpSlBufferPips       = 6.0;         // Buffer beyond sweep extreme (pips)
input double          InpMinSlPips          = 20.0;        // Minimum SL distance (pips)
input double          InpMaxSlPips          = 140.0;       // Maximum SL distance (pips)
input double          InpMinRR              = 2.2;         // Minimum R:R for opposing-liquidity TP
input double          InpDefaultRR          = 2.8;         // Fallback R:R target
input bool            InpUseBreakeven       = true;        // Move SL to breakeven + lock
input double          InpBeTriggerRR        = 1.2;         // R:R trigger for breakeven
input double          InpBeLockPips         = 3.0;         // Profit lock above entry (pips)
input double          InpStepLockTriggerRR  = 2.0;         // R:R trigger for step-lock
input double          InpStepLockProfitRR   = 1.0;         // Locked profit in R multiples
input double          InpMaxSpreadPips      = 4.5;         // Max allowed spread (pips)
input int             InpMaxTradesPerDay    = 3;           // Max new entries per UTC day
input double          InpDailyMaxLossPct    = 3.0;         // Stop trading for day at -X% (0 = Off)

input group "3. Session & News Filter"
input bool            InpUseSessionFilter   = true;        // Restrict entries to active session
input int             InpSessionStartUtc    = 7;           // Active session start hour (UTC)
input int             InpSessionEndUtc      = 16;          // Active session end hour inclusive (UTC)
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

input group "4. Execution, Journal & Visuals"
input ulong           InpMagicNumber        = 260430;      // EA magic number
input int             InpSlippagePoints     = 40;          // Max slippage (points)
input bool            InpEnableJournal      = true;        // Write trade entries to Common/Files CSV
input string          InpJournalPath        = "PriceActionXAU\\smc_journal.csv"; // Journal CSV path
input bool            InpDrawVisuals        = true;        // Draw Asian H/L, PDH/PDL, and FVG zone
input bool            InpShowHud            = true;        // Show compact telemetry HUD

CNewsEngine      g_news;
CMarketStructure g_htfMs;
SEaConfig        g_newsCfg;
datetime         g_lastBarTime = 0;
datetime         g_lastHtfTime = 0;
datetime         g_lastSweepTime = 0;
datetime         g_dayStartServer = 0;
int              g_dayKey = -1;
double           g_dayStartBalance = 0.0;
double           g_asianHigh = 0.0;
double           g_asianLow = 0.0;
bool             g_asianValid = false;
double           g_pdh = 0.0;
double           g_pdl = 0.0;
ENUM_TREND_DIR   g_htfTrend = TREND_NONE;
string           g_lastAction = "Waiting sweep";
string           g_prefix = "XSMC_";
int              g_cntBars = 0;
int              g_cntSignals = 0;
int              g_cntPlaced = 0;
int              g_cntSkipRisk = 0;
int              g_cntSkipSpread = 0;
int              g_cntOrderErr = 0;

void UpdateDayState(const datetime utcNow)
  {
   int key = CE_GetUtcDayKey(utcNow);
   if(key == g_dayKey)
      return;

   g_dayKey = key;
   g_dayStartServer = CE_GetUtcDayStartServer(utcNow, InpBrokerUtcOffset);
   g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_asianHigh = 0.0;
   g_asianLow = 0.0;
   g_asianValid = false;
  }

void ComputeAsianAndDailyLevels(const datetime utcNow)
  {
   MqlRates d1[];
   ArraySetAsSeries(d1, true);
   if(CopyRates(_Symbol, PERIOD_D1, 0, 3, d1) >= 2)
     {
      g_pdh = d1[1].high;
      g_pdl = d1[1].low;
     }

   MqlDateTime dtNow;
   TimeToStruct(utcNow, dtNow);
   if(dtNow.hour < InpAsianEndUtc)
      return;

   MqlRates m15[];
   ArraySetAsSeries(m15, true);
   int copied = CopyRates(_Symbol, PERIOD_M15, 0, 140, m15);
   double hi = -1.0;
   double lo = 1e12;
   int barsFound = 0;
   int todayKey = CE_GetUtcDayKey(utcNow);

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
      barsFound = 0;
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
            barsFound++;
           }
        }
     }

   if(barsFound >= minBars && hi > lo)
     {
      g_asianHigh = hi;
      g_asianLow = lo;
      g_asianValid = true;
     }
  }

void AddUniqueLevel(double &arr[], const double level, const double tol)
  {
   if(level <= 0.0)
      return;
   int n = ArraySize(arr);
   for(int i = 0; i < n; i++)
     {
      if(MathAbs(arr[i] - level) <= tol)
         return;
     }
   ArrayResize(arr, n + 1);
   arr[n] = level;
  }

void CollectLiquidityPools(const MqlRates &rates[], const int total, const int startBar, const double pip,
                           double &bsl[], double &ssl[])
  {
   ArrayResize(bsl, 0);
   ArrayResize(ssl, 0);
   double tol = MathMax(1.0, InpEqualTolPips) * pip;

   if(g_asianValid)
     {
      AddUniqueLevel(bsl, g_asianHigh, tol * 0.25);
      AddUniqueLevel(ssl, g_asianLow, tol * 0.25);
     }
   AddUniqueLevel(bsl, g_pdh, tol * 0.25);
   AddUniqueLevel(ssl, g_pdl, tol * 0.25);

   int maxIdx = MathMin(total - 3, startBar + InpLiqLookbackBars);
   double rawHighs[];
   double rawLows[];
   ArrayResize(rawHighs, 0);
   ArrayResize(rawLows, 0);

   for(int i = startBar; i <= maxIdx; i++)
     {
      if(rates[i].high > rates[i - 1].high && rates[i].high > rates[i + 1].high &&
         rates[i].high >= rates[i - 2].high && rates[i].high >= rates[i + 2].high)
        {
         int nh = ArraySize(rawHighs);
         ArrayResize(rawHighs, nh + 1);
         rawHighs[nh] = rates[i].high;
        }
      if(rates[i].low < rates[i - 1].low && rates[i].low < rates[i + 1].low &&
         rates[i].low <= rates[i - 2].low && rates[i].low <= rates[i + 2].low)
        {
         int nl = ArraySize(rawLows);
         ArrayResize(rawLows, nl + 1);
         rawLows[nl] = rates[i].low;
        }
     }

   // Include equal highs/lows and the most recent prominent pivots.
   int nh = ArraySize(rawHighs);
   for(int i = 0; i < nh; i++)
     {
      bool isEq = false;
      for(int j = i + 1; j < nh; j++)
        {
         if(MathAbs(rawHighs[i] - rawHighs[j]) <= tol)
           {
            isEq = true;
            break;
           }
        }
      if(isEq || i < 2)
         AddUniqueLevel(bsl, rawHighs[i], tol * 0.4);
     }

   int nl = ArraySize(rawLows);
   for(int i = 0; i < nl; i++)
     {
      bool isEq = false;
      for(int j = i + 1; j < nl; j++)
        {
         if(MathAbs(rawLows[i] - rawLows[j]) <= tol)
           {
            isEq = true;
            break;
           }
        }
      if(isEq || i < 2)
         AddUniqueLevel(ssl, rawLows[i], tol * 0.4);
     }
  }

void DrawLevelLine(const string name, const double price, const color clr)
  {
   if(price <= 0.0)
     {
      ObjectDelete(0, name);
      return;
     }
   if(ObjectFind(0, name) < 0)
     {
      ObjectCreate(0, name, OBJ_HLINE, 0, 0, price);
      ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
     }
   ObjectSetDouble(0, name, OBJPROP_PRICE, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
  }

void DrawFvgZone(const datetime tStart, const double lo, const double hi, const bool isBull)
  {
   if(!InpDrawVisuals || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
      return;

   string nm = g_prefix + "FVG";
   ObjectDelete(0, nm);
   datetime tEnd = TimeCurrent() + PeriodSeconds(InpEntryTf) * InpLimitExpiryBars;
   ObjectCreate(0, nm, OBJ_RECTANGLE, 0, tStart, hi, tEnd, lo);
   ObjectSetInteger(0, nm, OBJPROP_COLOR, isBull ? C'76,204,148' : C'236,108,114');
   ObjectSetInteger(0, nm, OBJPROP_FILL, false);
   ObjectSetInteger(0, nm, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, nm, OBJPROP_HIDDEN, true);
  }

void DrawStaticLevels()
  {
   if(!InpDrawVisuals || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
      return;
   DrawLevelLine(g_prefix + "ASH", g_asianHigh, C'238,184,74');
   DrawLevelLine(g_prefix + "ASL", g_asianLow, C'238,184,74');
   DrawLevelLine(g_prefix + "PDH", g_pdh, C'164,176,190');
   DrawLevelLine(g_prefix + "PDL", g_pdl, C'164,176,190');
  }

void ManageOpenPositions()
  {
   double pip = CE_GetPipSize(_Symbol);
   double lockDist = InpBeLockPips * pip;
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

      double riskDist = MathAbs(openPrice - curSl);
      if(curTp > 0.0 && InpDefaultRR > 0.0)
         riskDist = MathMax(riskDist, MathAbs(curTp - openPrice) / InpDefaultRR);
      if(riskDist < InpMinSlPips * pip * 0.5)
         riskDist = InpMinSlPips * pip;

      double newSl = curSl;
      if(posType == POSITION_TYPE_BUY)
        {
         double gain = bid - openPrice;
         if(InpUseBreakeven && gain >= riskDist * InpBeTriggerRR)
            newSl = MathMax(newSl, openPrice + lockDist);
         if(InpStepLockTriggerRR > 0.0 && gain >= riskDist * InpStepLockTriggerRR)
            newSl = MathMax(newSl, openPrice + riskDist * InpStepLockProfitRR);
         if(newSl > curSl + SymbolInfoDouble(_Symbol, SYMBOL_POINT))
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
      else
        {
         double gain = openPrice - ask;
         if(InpUseBreakeven && gain >= riskDist * InpBeTriggerRR)
            newSl = MathMin(newSl, openPrice - lockDist);
         if(InpStepLockTriggerRR > 0.0 && gain >= riskDist * InpStepLockTriggerRR)
            newSl = MathMin(newSl, openPrice - riskDist * InpStepLockProfitRR);
         if(newSl < curSl - SymbolInfoDouble(_Symbol, SYMBOL_POINT))
            CE_ModifyPositionSlTp(_Symbol, InpMagicNumber, ticket, newSl, curTp);
        }
     }
  }

double FindOpposingTarget(const bool isBull, const double entryPrice, const double riskDist,
                          const double &bsl[], const double &ssl[])
  {
   double best = 0.0;
   double minDist = riskDist * InpMinRR;
   if(isBull)
     {
      for(int i = 0; i < ArraySize(bsl); i++)
        {
         if(bsl[i] >= entryPrice + minDist && (best <= 0.0 || bsl[i] < best))
            best = bsl[i];
        }
      if(best <= 0.0)
         best = entryPrice + riskDist * InpDefaultRR;
     }
   else
     {
      for(int i = 0; i < ArraySize(ssl); i++)
        {
         if(ssl[i] <= entryPrice - minDist && (best <= 0.0 || ssl[i] > best))
            best = ssl[i];
        }
      if(best <= 0.0)
         best = entryPrice - riskDist * InpDefaultRR;
     }
   return best;
  }

bool TryPlaceSmcSetup(const MqlRates &rates[], const int total, const double pip,
                      const double &bsl[], const double &ssl[])
  {
   double avgRange = PA_AvgCandleRange(rates, 1, 20);
   if(avgRange <= 0.0)
      return false;

   double minSweep = InpMinSweepPips * pip;
   double minFvg = InpMinFvgPips * pip;
   int maxSweepShift = MathMin(total - 5, InpMaxSweepAgeBars + 1);

   for(int s = 2; s <= maxSweepShift; s++)
     {
      if(rates[s].time == g_lastSweepTime)
         continue;

      // Bullish sweep below SSL followed by upward displacement and FVG/OB.
      bool bullAllowed = (!InpUseHtfBias || g_htfTrend != TREND_BEAR);
      if(bullAllowed)
        {
         double sweptLvl = 0.0;
         for(int k = 0; k < ArraySize(ssl); k++)
           {
            if(rates[s].low < ssl[k] - minSweep && rates[s].close > ssl[k])
              {
               sweptLvl = ssl[k];
               break;
              }
           }

         if(sweptLvl > 0.0)
           {
            // Sweep-bar high serves as the internal structure level for MSS.
            double mssLevel = rates[s].high;
            int dispIdx = -1;
            for(int b = s - 1; b >= 1; b--)
              {
               if(PA_IsBullish(rates[b]) &&
                  PA_Range(rates[b]) >= avgRange * InpDisplacementFactor &&
                  rates[b].close > mssLevel)
                 {
                  dispIdx = b;
                  break;
                 }
              }

            if(dispIdx >= 1)
              {
               double zoneLow = 0.0;
               double zoneHigh = 0.0;
               datetime zoneTime = rates[dispIdx].time;
               string tag = "SMC_FVG";

               int fvgEnd = MathMin(s, dispIdx + 1);
               for(int f = 1; f <= fvgEnd && f + 2 < total; f++)
                 {
                  if(rates[f].low > rates[f + 2].high + minFvg)
                    {
                     zoneLow = rates[f + 2].high;
                     zoneHigh = rates[f].low;
                     zoneTime = rates[f + 1].time;
                     break;
                    }
                 }

               if(zoneHigh <= zoneLow && InpAllowObFallback)
                 {
                  for(int o = dispIdx + 1; o <= MathMin(total - 2, s + 1); o++)
                    {
                     if(PA_IsBearish(rates[o]))
                       {
                        zoneLow = rates[o].low;
                        zoneHigh = rates[o].high;
                        zoneTime = rates[o].time;
                        tag = "SMC_OB";
                        break;
                       }
                    }
                 }

               if(zoneHigh > zoneLow)
                 {
                  double depth = MathMax(0.0, MathMin(100.0, InpFvgEntryPct)) / 100.0;
                  double entryPrice = zoneHigh - (zoneHigh - zoneLow) * depth;
                  double rawSl = rates[s].low - InpSlBufferPips * pip;
                  double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, entryPrice - rawSl));
                  double slPrice = entryPrice - slDist;
                  double tpPrice = FindOpposingTarget(true, entryPrice, slDist, bsl, ssl);
                  double rr = (tpPrice - entryPrice) / slDist;
                  g_cntSignals++;
                  double actualRisk = 0.0;
                  double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                                   InpMaxActualRiskPct, slDist, actualRisk);

                  if(lot > 0.0)
                    {
                     datetime expiry = TimeCurrent() + PeriodSeconds(InpEntryTf) * InpLimitExpiryBars;
                     ulong ticket = 0;
                     if(CE_PlaceLimit(_Symbol, InpMagicNumber, TREND_BULL, lot, entryPrice, slPrice, tpPrice,
                                      expiry, tag + " BUY", ticket))
                       {
                        g_cntPlaced++;
                        g_lastSweepTime = rates[s].time;
                        g_lastAction = tag + " BUY @" + DoubleToString(entryPrice, _Digits);
                        DrawFvgZone(zoneTime, zoneLow, zoneHigh, true);
                        CE_LogJournal(InpEnableJournal, InpJournalPath, "SMC", _Symbol, "BUY_LIMIT", tag,
                                      entryPrice, slPrice, tpPrice, lot, rr, "sweep=" + TimeToString(rates[s].time));
                        return true;
                       }
                     else
                        g_cntOrderErr++;
                    }
                  else
                     g_cntSkipRisk++;
                 }
              }
           }
        }

      // Bearish sweep above BSL followed by downward displacement and FVG/OB.
      bool bearAllowed = (!InpUseHtfBias || g_htfTrend != TREND_BULL);
      if(bearAllowed)
        {
         double sweptLvl = 0.0;
         for(int k = 0; k < ArraySize(bsl); k++)
           {
            if(rates[s].high > bsl[k] + minSweep && rates[s].close < bsl[k])
              {
               sweptLvl = bsl[k];
               break;
              }
           }

         if(sweptLvl > 0.0)
           {
            double mssLevel = rates[s].low;
            int dispIdx = -1;
            for(int b = s - 1; b >= 1; b--)
              {
               if(PA_IsBearish(rates[b]) &&
                  PA_Range(rates[b]) >= avgRange * InpDisplacementFactor &&
                  rates[b].close < mssLevel)
                 {
                  dispIdx = b;
                  break;
                 }
              }

            if(dispIdx >= 1)
              {
               double zoneLow = 0.0;
               double zoneHigh = 0.0;
               datetime zoneTime = rates[dispIdx].time;
               string tag = "SMC_FVG";

               int fvgEnd = MathMin(s, dispIdx + 1);
               for(int f = 1; f <= fvgEnd && f + 2 < total; f++)
                 {
                  if(rates[f].high < rates[f + 2].low - minFvg)
                    {
                     zoneLow = rates[f].high;
                     zoneHigh = rates[f + 2].low;
                     zoneTime = rates[f + 1].time;
                     break;
                    }
                 }

               if(zoneHigh <= zoneLow && InpAllowObFallback)
                 {
                  for(int o = dispIdx + 1; o <= MathMin(total - 2, s + 1); o++)
                    {
                     if(PA_IsBullish(rates[o]))
                       {
                        zoneLow = rates[o].low;
                        zoneHigh = rates[o].high;
                        zoneTime = rates[o].time;
                        tag = "SMC_OB";
                        break;
                       }
                    }
                 }

               if(zoneHigh > zoneLow)
                 {
                  double depth = MathMax(0.0, MathMin(100.0, InpFvgEntryPct)) / 100.0;
                  double entryPrice = zoneLow + (zoneHigh - zoneLow) * depth;
                  double rawSl = rates[s].high + InpSlBufferPips * pip;
                  double slDist = MathMax(InpMinSlPips * pip, MathMin(InpMaxSlPips * pip, rawSl - entryPrice));
                  double slPrice = entryPrice + slDist;
                  double tpPrice = FindOpposingTarget(false, entryPrice, slDist, bsl, ssl);
                  double rr = (entryPrice - tpPrice) / slDist;
                  g_cntSignals++;
                  double actualRisk = 0.0;
                  double lot = CE_CalculateLotSize(_Symbol, InpLotMode, InpFixedLot, InpRiskPercent,
                                                   InpMaxActualRiskPct, slDist, actualRisk);

                  if(lot > 0.0)
                    {
                     datetime expiry = TimeCurrent() + PeriodSeconds(InpEntryTf) * InpLimitExpiryBars;
                     ulong ticket = 0;
                     if(CE_PlaceLimit(_Symbol, InpMagicNumber, TREND_BEAR, lot, entryPrice, slPrice, tpPrice,
                                      expiry, tag + " SELL", ticket))
                       {
                        g_cntPlaced++;
                        g_lastSweepTime = rates[s].time;
                        g_lastAction = tag + " SELL @" + DoubleToString(entryPrice, _Digits);
                        DrawFvgZone(zoneTime, zoneLow, zoneHigh, false);
                        CE_LogJournal(InpEnableJournal, InpJournalPath, "SMC", _Symbol, "SELL_LIMIT", tag,
                                      entryPrice, slPrice, tpPrice, lot, rr, "sweep=" + TimeToString(rates[s].time));
                        return true;
                       }
                     else
                        g_cntOrderErr++;
                    }
                  else
                     g_cntSkipRisk++;
                 }
              }
           }
        }
     }

   return false;
  }

void RenderHud(const SNewsSnapshot &newsSnap, const double dailyPnlPct, const int todayTrades)
  {
   if(!InpShowHud)
      return;

   double spreadPips = CE_GetSpreadPips(_Symbol);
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

   string asianStr = g_asianValid
                     ? (DoubleToString(g_asianLow, _Digits) + " - " + DoubleToString(g_asianHigh, _Digits))
                     : "Forming";

   CE_DrawHud(g_prefix,
              "XAU_SMC_Liquidity v1.0 | " + _Symbol + " " + PA_TfToString(InpEntryTf),
              "Asian: " + asianStr,
              "HTF: " + PA_TrendToString(g_htfTrend) + " | Sprd: " + DoubleToString(spreadPips, 1) + "p",
              "Trades: " + IntegerToString(todayTrades) + "/" + IntegerToString(InpMaxTradesPerDay) +
              " | Open: " + IntegerToString(CE_CountPositions(_Symbol, InpMagicNumber)) +
              " Pnd: " + IntegerToString(CE_CountPendings(_Symbol, InpMagicNumber)),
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
   g_htfMs.Init(_Symbol, 3, 3, 1.2);
   g_lastBarTime = 0;
   g_dayKey = -1;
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
      Print("SMC stats: bars=", g_cntBars, " sig=", g_cntSignals, " placed=", g_cntPlaced,
            " skipRisk=", g_cntSkipRisk, " skipSprd=", g_cntSkipSpread, " ordErr=", g_cntOrderErr);
   CE_ClearObjects(g_prefix);
  }

void OnTick()
  {
   datetime utcNow = CE_GetUtcNow(InpBrokerUtcOffset);
   UpdateDayState(utcNow);
   g_news.Refresh(false);
   SNewsSnapshot newsSnap = g_news.Evaluate();

   ManageOpenPositions();

   string protectReason = "";
   if(g_news.ShouldProtectPositions(protectReason))
      CE_ProtectPositionsBeforeNews(_Symbol, InpMagicNumber, InpBeLockPips);

   double dailyPnlPct = CE_ComputeDailyPnlPct(InpMagicNumber, g_dayStartServer, g_dayStartBalance);
   int todayTrades = CE_CountTodayEntries(_Symbol, InpMagicNumber, g_dayStartServer);

   bool dailyStopped = (InpDailyMaxLossPct > 0.0 && dailyPnlPct <= -InpDailyMaxLossPct);
   bool newsBlocked = (newsSnap.status == NEWS_BLOCKED_BEFORE || newsSnap.status == NEWS_BLOCKED_AFTER);
   bool sessionOk = (!InpUseSessionFilter || PA_IsWithinSessionUtc(InpBrokerUtcOffset, InpSessionStartUtc, InpSessionEndUtc));

   if(dailyStopped || newsBlocked || !sessionOk)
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
   g_cntBars++;

   ComputeAsianAndDailyLevels(utcNow);
   DrawStaticLevels();

   datetime htfTime = iTime(_Symbol, InpHtfBiasTf, 0);
   if(InpUseHtfBias && htfTime != g_lastHtfTime)
     {
      g_lastHtfTime = htfTime;
      if(g_htfMs.Analyze(InpHtfBiasTf, 160))
         g_htfTrend = g_htfMs.GetSnapshot().trend;
     }

   if(dailyStopped)
     {
      g_lastAction = "Daily loss stop";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(newsBlocked)
     {
      g_lastAction = "News hold";
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }
   if(!sessionOk)
     {
      g_lastAction = "Outside session";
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

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int needed = MathMax(80, InpLiqLookbackBars + InpMaxSweepAgeBars + 15);
   int copied = CopyRates(_Symbol, InpEntryTf, 0, needed, rates);
   if(copied < 40)
     {
      RenderHud(newsSnap, dailyPnlPct, todayTrades);
      return;
     }

   double pip = CE_GetPipSize(_Symbol);
   double bsl[];
   double ssl[];
   CollectLiquidityPools(rates, copied, InpMaxSweepAgeBars + 2, pip, bsl, ssl);

   if(!TryPlaceSmcSetup(rates, copied, pip, bsl, ssl))
      g_lastAction = "Scanning liquidity";

   RenderHud(newsSnap, dailyPnlPct, todayTrades);
  }
