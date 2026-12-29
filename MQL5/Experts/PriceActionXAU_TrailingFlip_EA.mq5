#property copyright "PriceActionXAU Trailing Stop-Order v2.00"
#property version   "2.00"
#property description "Pure OHLC M1/M5 Trend-Aligned Trailing BUY STOP / SELL STOP Scalper with Real Trailing SL, Chop/Sideways Filter, Whipsaw Cooldown, Session & News Protection."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\NewsEngine.mqh>

enum ENUM_TF_EXEC_MODE
  {
   MODE_TREND_TRAIL_ONLY = 0, // Trend-Aligned Trailing Pending + Real Trailing SL (Recommended)
   MODE_STRADDLE_NO_FLIP = 1, // Two-Way Straddle Breakout + Real Trailing SL (No Blind Flip)
   MODE_SMART_FLIP       = 2  // Original Flip Style (With Fixed Cooldown & Chop Filter)
  };

input group "1. Strategy Mode & Pure OHLC Trend / Chop Filter"
input ENUM_TF_EXEC_MODE InpExecMode            = MODE_TREND_TRAIL_ONLY; // Execution Mode
input ENUM_TIMEFRAMES   InpBiasTf              = PERIOD_M5;   // Pure OHLC Micro-Trend Bias Timeframe
input bool              InpUseChopFilter       = true;        // Block Entries During Flat Sideways Chop
input double            InpMinEfficiencyRatio  = 0.30;        // Min OHLC Directional Efficiency (0.20 - 0.50)
input int               InpEfficiencyBars      = 10;          // M1 Bars Used to Measure Trend Efficiency
input double            InpMinVolatilityMult   = 1.80;        // Min M1 Avg Range vs Spread Ratio (Skip Dead Market)

input group "2. Trailing Pending Entry & Real Trailing Stop Loss"
input double            InpLotSize             = 0.01;        // Fixed Lot Size per Order
input int               InpEntryPendingPts     = 550;         // Min Pending Distance From Price (Points; 3-digit Gold: 550=$0.55)
input double            InpEntryRangeMult      = 0.55;        // Adaptive Pending Distance (x M1 Avg Range)
input int               InpTrailStepPts        = 80;          // Min Price Move to Modify Pending or SL (Points)
input int               InpInitialStopPts      = 1400;        // Min Initial Stop Loss (Points; 3-digit Gold: 1400=$1.40)
input double            InpStopRangeMult       = 1.25;        // Adaptive Initial SL (x M1 Avg Range)
input int               InpBreakevenPts        = 900;         // Move SL to Breakeven After +X Points Profit
input int               InpBreakevenLockPts    = 150;         // Profit Locked at Breakeven (Points)
input int               InpTrailStartPts       = 1100;        // Start Tight Trailing SL After +X Points Profit
input int               InpTrailDistPts        = 750;         // Trailing SL Distance Behind Price (Points)
input double            InpTrailRangeMult      = 0.75;        // Adaptive Trail Distance (x M1 Avg Range)
input int               InpHardTakeProfitPts   = 0;           // Optional Hard TP (Points, 0 = Let Trailing SL Ride Trend)

input group "3. Anti-Whipsaw, Overtrading & Daily Risk Guards"
input int               InpMaxSpreadPoints     = 300;         // Max Allowed Spread (Points; 3-digit XAUUSDm/c: 300=$0.30)
input int               InpMinEntryGapSec      = 90;          // Min Seconds Between New Positions (Stop Rapid-Fire Chop)
input int               InpMaxTradesPerHour    = 6;           // Max Positions Opened Per Rolling Hour (0 = Off)
input int               InpMaxConsecLosses     = 2;           // Pause After N Consecutive Losses (0 = Off)
input int               InpWhipsawCooldownMin  = 15;          // Cooldown Minutes After Consecutive Losses
input double            InpDailyMaxLossPct     = 5.0;         // Stop & Close for Day at -X% Loss (0 = Off)
input double            InpDailyProfitTargetPct = 0.0;        // Optional Stop for Day at +X% Profit (0 = Off)

input group "4. Session & News Filter (ForexFactory + CSV + MT5)"
input bool              InpUseSessionFilter    = true;        // Trade Active London/NY Session Only
input int               InpSessionStartUtc     = 7;           // Session Start Hour (UTC, Exness Server = UTC+0)
input int               InpSessionEndUtc       = 17;          // Session End Hour Inclusive (UTC)
input bool              InpUseNewsFilter       = true;        // Pause & Clear Pending Orders Around High-Impact News
input bool              InpFilterMediumImpact  = false;       // Also Block Medium-Impact News
input int               InpNewsBeforeHighMin   = 30;          // Minutes Before High-Impact News
input int               InpNewsAfterHighMin    = 30;          // Minutes After High-Impact News
input bool              InpUseForexFactoryWeb  = true;        // Fetch ForexFactory Feed Directly
input bool              InpUseInvestingCsv     = true;        // Load Unified CSV from Common/Files
input bool              InpUseMt5Calendar      = true;        // Use MT5 Native Economic Calendar
input int               InpNewsRefreshMinutes  = 60;          // News Refresh Interval (Minutes)
input string            InpUnifiedCsvPath      = "PriceActionXAU\\news_unified.csv"; // Unified CSV Path
input int               InpBrokerUtcOffset     = 0;           // Strategy Tester Broker UTC Offset (Exness = 0)

input group "5. Execution & HUD"
input ulong             InpMagicNumber         = 260420;      // EA Magic Number
input int               InpSlippagePoints      = 40;          // Max Slippage (Points)
input bool              InpShowHud             = true;        // Show Compact Telemetry HUD

CNewsEngine g_news;
SEaConfig   g_newsCfg;
datetime    g_dayStart = 0;
double      g_dayStartBalance = 0.0;
int         g_consecLosses = 0;
datetime    g_cooldownUntil = 0;
ulong       g_lastCountedDeal = 0;
datetime    g_lastPosOpenTime = 0;
string      g_hudPrefix = "";

ENUM_ORDER_TYPE_FILLING ResolveFillingMode()
  {
   long fillFlags = SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
   if((fillFlags & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;
   if((fillFlags & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;
   return ORDER_FILLING_RETURN;
  }

double NormalizeLot(const double rawLot)
  {
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(stepLot <= 0.0) stepLot = 0.01;
   double clamped = MathMax(minLot, MathMin(maxLot, rawLot));
   double steps = MathFloor((clamped + 1e-9) / stepLot);
   double norm = MathMax(minLot, steps * stepLot);
   return NormalizeDouble(norm, 2);
  }

double GetMinStopDistance()
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int stopsPts  = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   int freezePts = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   double spread = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return MathMax((double)MathMax(stopsPts, freezePts) * point, spread) + 15.0 * point;
  }

bool SendRequest(MqlTradeRequest &req, MqlTradeResult &res)
  {
   ZeroMemory(res);
   MqlTradeCheckResult check;
   ZeroMemory(check);
   if(!OrderCheck(req, check))
      return false;
   bool ok = OrderSend(req, res);
   return (ok && (res.retcode == TRADE_RETCODE_DONE || res.retcode == TRADE_RETCODE_PLACED || res.retcode == TRADE_RETCODE_DONE_PARTIAL));
  }

bool ClosePositionByTicket(const ulong ticket)
  {
   if(!PositionSelectByTicket(ticket))
      return false;

   ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   double vol = PositionGetDouble(POSITION_VOLUME);

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action       = TRADE_ACTION_DEAL;
   req.position     = ticket;
   req.symbol       = _Symbol;
   req.volume       = vol;
   req.type         = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   req.price        = (posType == POSITION_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   req.deviation    = (ulong)InpSlippagePoints;
   req.magic        = InpMagicNumber;
   req.type_filling = ResolveFillingMode();
   req.comment      = "PAXAU TF2 Close";
   return SendRequest(req, res);
  }

void CloseAllOwnPositions()
  {
   int total = PositionsTotal();
   for(int i = total - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;
      ClosePositionByTicket(ticket);
     }
  }

bool ModifyPositionSlTp(const ulong ticket, const double newSl, const double newTp)
  {
   if(!PositionSelectByTicket(ticket))
      return false;

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double minDist = GetMinStopDistance();

   ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   double curSl = PositionGetDouble(POSITION_SL);
   double curTp = PositionGetDouble(POSITION_TP);
   double normSl = PA_NormalizePrice(_Symbol, newSl);
   double normTp = PA_NormalizePrice(_Symbol, newTp);

   if(MathAbs(normSl - curSl) < InpTrailStepPts * point && MathAbs(normTp - curTp) < point)
      return false;
   if(posType == POSITION_TYPE_BUY && normSl > 0.0 && (bid - normSl) <= minDist)
      return false;
   if(posType == POSITION_TYPE_SELL && normSl > 0.0 && (normSl - ask) <= minDist)
      return false;

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action   = TRADE_ACTION_SLTP;
   req.position = ticket;
   req.symbol   = _Symbol;
   req.sl       = normSl;
   req.tp       = normTp;
   req.magic    = InpMagicNumber;
   return SendRequest(req, res);
  }

bool DeletePendingOrder(const ulong ticket)
  {
   if(!OrderSelect(ticket))
      return false;
   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action = TRADE_ACTION_REMOVE;
   req.order  = ticket;
   req.symbol = _Symbol;
   req.magic  = InpMagicNumber;
   return SendRequest(req, res);
  }

void DeleteAllPending(const ENUM_ORDER_TYPE filterType = (ENUM_ORDER_TYPE)-1)
  {
   int total = OrdersTotal();
   for(int i = total - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || !OrderSelect(ticket))
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagicNumber)
         continue;
      ENUM_ORDER_TYPE oType = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      if(filterType != (ENUM_ORDER_TYPE)-1 && oType != filterType)
         continue;
      DeletePendingOrder(ticket);
     }
  }

// Compute pure OHLC M1 average range and directional efficiency ratio (net move / path length).
bool EvaluateMarketQuality(double &outAvgM1Range, double &outEfficiency, bool &outIsTrending)
  {
   outAvgM1Range = 0.0;
   outEfficiency = 0.0;
   outIsTrending = true;

   int barsNeeded = MathMax(25, InpEfficiencyBars + 5);
   MqlRates m1[];
   ArraySetAsSeries(m1, true);
   int copied = CopyRates(_Symbol, PERIOD_M1, 0, barsNeeded, m1);
   if(copied < barsNeeded)
      return false;

   outAvgM1Range = PA_AvgCandleRange(m1, 1, 20);
   if(outAvgM1Range <= 0.0)
      return false;

   double spread = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(spread > 0.0 && outAvgM1Range < spread * InpMinVolatilityMult)
     {
      outIsTrending = false;
      return true;
     }

   int n = MathMax(4, InpEfficiencyBars);
   double netMove = MathAbs(m1[1].close - m1[n].open);
   double pathLen = 0.0;
   for(int i = 1; i <= n; i++)
      pathLen += MathAbs(m1[i].close - m1[i].open);

   outEfficiency = (pathLen > 0.0) ? (netMove / pathLen) : 0.0;
   outIsTrending = (!InpUseChopFilter || outEfficiency >= InpMinEfficiencyRatio);
   return true;
  }

// Pure OHLC directional bias on M5/M15 combining swing structure and recent candle impulse.
ENUM_TREND_DIR EvaluateMicroTrendBias()
  {
   MqlRates ht[];
   ArraySetAsSeries(ht, true);
   int copied = CopyRates(_Symbol, InpBiasTf, 0, 24, ht);
   if(copied < 12)
      return TREND_NONE;

   double avgRange = PA_AvgCandleRange(ht, 1, 14);
   if(avgRange <= 0.0)
      return TREND_NONE;

   // Compare recent 3-bar displacement and higher/lower close structure against earlier 6-bar range.
   double net3 = ht[1].close - ht[4].open;
   double recentHigh = MathMax(ht[1].high, MathMax(ht[2].high, ht[3].high));
   double recentLow  = MathMin(ht[1].low,  MathMin(ht[2].low,  ht[3].low));
   double prevHigh   = MathMax(ht[4].high, MathMax(ht[5].high, ht[6].high));
   double prevLow    = MathMin(ht[4].low,  MathMin(ht[5].low,  ht[6].low));

   bool structBull = (recentHigh > prevHigh && recentLow >= prevLow - avgRange * 0.25 && ht[1].close > ht[2].low);
   bool structBear = (recentLow < prevLow && recentHigh <= prevHigh + avgRange * 0.25 && ht[1].close < ht[2].high);

   if(net3 >= avgRange * 0.65 && (structBull || PA_IsBullish(ht[1])))
      return TREND_BULL;
   if(net3 <= -avgRange * 0.65 && (structBear || PA_IsBearish(ht[1])))
      return TREND_BEAR;

   // Also align with strong active forming candle breakout on M5.
   double liveMove = ht[0].close - ht[0].open;
   if(liveMove >= avgRange * 0.85 && ht[0].close > prevHigh)
      return TREND_BULL;
   if(liveMove <= -avgRange * 0.85 && ht[0].close < prevLow)
      return TREND_BEAR;

   return TREND_NONE;
  }

double ComputeAdaptiveSlDist(const double avgM1Range)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double spread = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minPtsDist = (double)InpInitialStopPts * point;
   double rangeDist  = avgM1Range * InpStopRangeMult;
   return MathMax(MathMax(minPtsDist, rangeDist), spread * 3.5);
  }

double ComputeAdaptiveEntryDist(const double avgM1Range)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double minPtsDist = (double)InpEntryPendingPts * point;
   double rangeDist  = avgM1Range * InpEntryRangeMult;
   return MathMax(GetMinStopDistance(), MathMax(minPtsDist, rangeDist));
  }

double ComputeAdaptiveTrailDist(const double avgM1Range)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double spread = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minPtsDist = (double)InpTrailDistPts * point;
   double rangeDist  = avgM1Range * InpTrailRangeMult;
   return MathMax(MathMax(minPtsDist, rangeDist), spread * 2.5);
  }

bool PlaceStopOrder(const ENUM_ORDER_TYPE oType, const double rawPrice, const double slDist)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDist = GetMinStopDistance();

   double price = PA_NormalizePrice(_Symbol, rawPrice);
   if(oType == ORDER_TYPE_BUY_STOP && price < ask + minDist)
      price = PA_NormalizePrice(_Symbol, ask + minDist);
   if(oType == ORDER_TYPE_SELL_STOP && price > bid - minDist)
      price = PA_NormalizePrice(_Symbol, bid - minDist);

   double sl = (slDist > 0.0)
               ? PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (price - slDist) : (price + slDist))
               : 0.0;
   double tp = (InpHardTakeProfitPts > 0)
               ? PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (price + InpHardTakeProfitPts * point) : (price - InpHardTakeProfitPts * point))
               : 0.0;

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action       = TRADE_ACTION_PENDING;
   req.symbol       = _Symbol;
   req.volume       = NormalizeLot(InpLotSize);
   req.type         = oType;
   req.price        = price;
   req.sl           = sl;
   req.tp           = tp;
   req.deviation    = (ulong)InpSlippagePoints;
   req.magic        = InpMagicNumber;
   req.type_filling = ResolveFillingMode();
   req.type_time    = ORDER_TIME_GTC;
   req.comment      = (oType == ORDER_TYPE_BUY_STOP) ? "PAXAU TF2 BuyStop" : "PAXAU TF2 SellStop";
   return SendRequest(req, res);
  }

bool ModifyStopOrder(const ulong ticket, const ENUM_ORDER_TYPE oType, const double rawPrice, const double slDist)
  {
   if(!OrderSelect(ticket))
      return false;

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDist = GetMinStopDistance();

   double curPrice = OrderGetDouble(ORDER_PRICE_OPEN);
   double newPrice = PA_NormalizePrice(_Symbol, rawPrice);
   if(oType == ORDER_TYPE_BUY_STOP && newPrice < ask + minDist)
      return false;
   if(oType == ORDER_TYPE_SELL_STOP && newPrice > bid - minDist)
      return false;
   if(MathAbs(newPrice - curPrice) < InpTrailStepPts * point)
      return false;

   double sl = (slDist > 0.0)
               ? PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (newPrice - slDist) : (newPrice + slDist))
               : 0.0;
   double tp = (InpHardTakeProfitPts > 0)
               ? PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (newPrice + InpHardTakeProfitPts * point) : (newPrice - InpHardTakeProfitPts * point))
               : 0.0;

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action    = TRADE_ACTION_MODIFY;
   req.order     = ticket;
   req.symbol    = _Symbol;
   req.price     = newPrice;
   req.sl        = sl;
   req.tp        = tp;
   req.magic     = InpMagicNumber;
   req.type_time = ORDER_TIME_GTC;
   return SendRequest(req, res);
  }

// Keep at most one active position per magic on hedging accounts by closing older flipped tickets.
int EnforceSingleActivePosition(ulong &outTicket, ENUM_POSITION_TYPE &outType, double &outOpenPrice, double &outProfit, double &outSl, double &outTp)
  {
   outTicket = 0;
   outType = POSITION_TYPE_BUY;
   outOpenPrice = 0.0;
   outProfit = 0.0;
   outSl = 0.0;
   outTp = 0.0;

   ulong tickets[];
   long openTimes[];
   int count = 0;
   int total = PositionsTotal();

   for(int i = 0; i < total; i++)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;

      ArrayResize(tickets, count + 1);
      ArrayResize(openTimes, count + 1);
      tickets[count] = t;
      openTimes[count] = PositionGetInteger(POSITION_TIME_MSC);
      count++;
     }

   if(count == 0)
      return 0;

   int newestIdx = 0;
   for(int i = 1; i < count; i++)
     {
      if(openTimes[i] > openTimes[newestIdx] || (openTimes[i] == openTimes[newestIdx] && tickets[i] > tickets[newestIdx]))
         newestIdx = i;
     }

   for(int i = 0; i < count; i++)
     {
      if(i != newestIdx)
         ClosePositionByTicket(tickets[i]);
     }

   if(PositionSelectByTicket(tickets[newestIdx]))
     {
      outTicket    = tickets[newestIdx];
      outType      = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      outOpenPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      outProfit    = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      outSl        = PositionGetDouble(POSITION_SL);
      outTp        = PositionGetDouble(POSITION_TP);
      datetime posTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(posTime > g_lastPosOpenTime)
         g_lastPosOpenTime = posTime;
      return 1;
     }
   return 0;
  }

// Persist daily start balance keyed by account login so switching Standard <-> Cent never corrupts daily drawdown.
void EnsureAccountDailyBaseline()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0;
   dt.min = 0;
   dt.sec = 0;
   datetime todayStart = StructToTime(dt);

   string keyPrefix = "PAXAU_TF2_" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_" + IntegerToString((long)InpMagicNumber);
   string keyDay = keyPrefix + "_DAY";
   string keyBal = keyPrefix + "_BAL";

   if(todayStart != g_dayStart || g_dayStartBalance <= 0.0)
     {
      g_dayStart = todayStart;
      if(!MQLInfoInteger(MQL_TESTER) && GlobalVariableCheck(keyDay) && (datetime)GlobalVariableGet(keyDay) == todayStart && GlobalVariableCheck(keyBal) && GlobalVariableGet(keyBal) > 0.0)
        {
         g_dayStartBalance = GlobalVariableGet(keyBal);
        }
      else
        {
         g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
         if(!MQLInfoInteger(MQL_TESTER))
           {
            GlobalVariableSet(keyDay, (double)todayStart);
            GlobalVariableSet(keyBal, g_dayStartBalance);
           }
        }
      g_consecLosses = 0;
      g_cooldownUntil = 0;
     }
  }

// Initialize deal cutoff to the latest existing closed deal so restarting EA never replays historical cooldowns.
void InitDealCutoff()
  {
   g_lastCountedDeal = 0;
   if(!HistorySelect(g_dayStart, TimeCurrent() + 60))
      return;
   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d > g_lastCountedDeal)
         g_lastCountedDeal = d;
     }
  }

int CountTradesLastHour()
  {
   datetime since = TimeCurrent() - 3600;
   if(!HistorySelect(since, TimeCurrent() + 60))
      return 0;
   int count = 0;
   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol)
         continue;
      if((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagicNumber)
         continue;
      if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN)
         count++;
     }
   return count;
  }

void UpdateDailyStatsAndWhipsaw()
  {
   EnsureAccountDailyBaseline();

   if(!HistorySelect(g_dayStart, TimeCurrent() + 60))
      return;

   int deals = HistoryDealsTotal();
   bool triggeredCooldown = false;

   for(int i = 0; i < deals; i++)
     {
      ulong dealTicket = HistoryDealGetTicket(i);
      if(dealTicket == 0 || dealTicket <= g_lastCountedDeal)
         continue;
      if(HistoryDealGetString(dealTicket, DEAL_SYMBOL) != _Symbol)
         continue;
      if((ulong)HistoryDealGetInteger(dealTicket, DEAL_MAGIC) != InpMagicNumber)
         continue;
      ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(dealTicket, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_INOUT && entry != DEAL_ENTRY_OUT_BY)
         continue;

      g_lastCountedDeal = dealTicket;
      double pnl = HistoryDealGetDouble(dealTicket, DEAL_PROFIT)
                 + HistoryDealGetDouble(dealTicket, DEAL_SWAP)
                 + HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);

      if(pnl < 0.0)
        {
         g_consecLosses++;
         if(InpMaxConsecLosses > 0 && g_consecLosses >= InpMaxConsecLosses)
           {
            g_cooldownUntil = TimeCurrent() + InpWhipsawCooldownMin * 60;
            g_consecLosses = 0;
            triggeredCooldown = true;
           }
        }
      else if(pnl > 0.0)
        {
         g_consecLosses = 0;
        }
     }

   if(triggeredCooldown)
     {
      DeleteAllPending();
      Print("TrailingFlip v2 Whipsaw Guard: paused for ", InpWhipsawCooldownMin, " minutes.");
     }
  }

double GetDailyPnLPercent()
  {
   if(g_dayStartBalance <= 0.0)
      return 0.0;

   double realized = 0.0;
   if(HistorySelect(g_dayStart, TimeCurrent() + 60))
     {
      int deals = HistoryDealsTotal();
      for(int i = 0; i < deals; i++)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0 || (ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagicNumber)
            continue;
         ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
         if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT || entry == DEAL_ENTRY_OUT_BY)
            realized += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) + HistoryDealGetDouble(d, DEAL_COMMISSION);
        }
     }

   double floating = 0.0;
   int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;
      floating += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }

   return ((realized + floating) / g_dayStartBalance) * 100.0;
  }

ulong FindPendingByType(const ENUM_ORDER_TYPE oType, double &outPrice)
  {
   outPrice = 0.0;
   int total = OrdersTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || !OrderSelect(ticket))
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagicNumber)
         continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) == oType)
        {
         outPrice = OrderGetDouble(ORDER_PRICE_OPEN);
         return ticket;
        }
     }
   return 0;
  }

void ManageActivePositionTrailingSl(const ulong ticket, const ENUM_POSITION_TYPE posType, const double openPrice, const double curSl, const double curTp, const double avgM1Range)
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   double profitPts = (posType == POSITION_TYPE_BUY) ? ((bid - openPrice) / point) : ((openPrice - ask) / point);
   double desiredSl = curSl;

   if(InpBreakevenPts > 0 && profitPts >= (double)InpBreakevenPts)
     {
      double beLock = (double)InpBreakevenLockPts * point;
      double beSl = (posType == POSITION_TYPE_BUY) ? (openPrice + beLock) : (openPrice - beLock);
      if((posType == POSITION_TYPE_BUY && (desiredSl <= 0.0 || beSl > desiredSl)) ||
         (posType == POSITION_TYPE_SELL && (desiredSl <= 0.0 || beSl < desiredSl)))
         desiredSl = beSl;
     }

   if(InpTrailStartPts > 0 && profitPts >= (double)InpTrailStartPts)
     {
      double trailDist = ComputeAdaptiveTrailDist(avgM1Range);
      double trailSl = (posType == POSITION_TYPE_BUY) ? (bid - trailDist) : (ask + trailDist);
      if((posType == POSITION_TYPE_BUY && trailSl > openPrice && (desiredSl <= 0.0 || trailSl > desiredSl)) ||
         (posType == POSITION_TYPE_SELL && trailSl < openPrice && (desiredSl <= 0.0 || trailSl < desiredSl)))
         desiredSl = trailSl;
     }

   if(desiredSl > 0.0 && MathAbs(desiredSl - curSl) >= InpTrailStepPts * point)
      ModifyPositionSlTp(ticket, desiredSl, curTp);
  }

void DrawLabel(const string name, const int x, const int y, const string text, const color col, const int fontSize, const bool bold = false)
  {
   string obj = g_hudPrefix + name;
   if(ObjectFind(0, obj) < 0)
      ObjectCreate(0, obj, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, obj, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, obj, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, obj, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, obj, OBJPROP_TEXT, text);
   ObjectSetString(0, obj, OBJPROP_FONT, bold ? "Segoe UI Semibold" : "Consolas");
   ObjectSetInteger(0, obj, OBJPROP_FONTSIZE, fontSize);
   ObjectSetInteger(0, obj, OBJPROP_COLOR, col);
   ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
  }

void RenderHud(const int posCount, const ENUM_POSITION_TYPE posType, const double posProfit, const double spreadPts, const double dayPct, const ENUM_TREND_DIR bias, const double effRatio, const int hrTrades, const bool sessOpen, const SNewsSnapshot &news, const string stateText)
  {
   if(!InpShowHud || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
      return;

   string bg = g_hudPrefix + "BG";
   if(ObjectFind(0, bg) < 0)
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 12);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 22);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, 365);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, 198);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'20,24,30');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_COLOR, C'64,74,88');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);

   color txtMain = C'235,240,245';
   color txtMute = C'164,176,190';
   color colBull = C'76,204,148';
   color colBear = C'236,108,114';
   color colWarn = C'238,184,74';

   string modeLabel = (InpExecMode == MODE_TREND_TRAIL_ONLY) ? "TREND-TRAIL" : ((InpExecMode == MODE_STRADDLE_NO_FLIP) ? "STRADDLE" : "SMART-FLIP");
   DrawLabel("T1", 22, 30, "TrailingFlip v2 | " + _Symbol + " [" + modeLabel + "]", txtMain, 10, true);
   DrawLabel("T2", 22, 52, "Spread: " + DoubleToString(spreadPts, 0) + "/" + IntegerToString(InpMaxSpreadPoints) + " pts | Day: " + DoubleToString(dayPct, 2) + "%",
             (spreadPts <= InpMaxSpreadPoints ? colBull : colBear), 8);

   string biasTxt = (bias == TREND_BULL) ? "BULL" : ((bias == TREND_BEAR) ? "BEAR" : "WAIT/FLAT");
   DrawLabel("T3", 22, 70, PA_TfToString(InpBiasTf) + " Bias: " + biasTxt + " | Eff: " + DoubleToString(effRatio, 2) + " | 1h: " + IntegerToString(hrTrades) + "/" + IntegerToString(InpMaxTradesPerHour),
             (bias == TREND_BULL ? colBull : (bias == TREND_BEAR ? colBear : txtMute)), 8);

   string posLine = (posCount > 0)
                    ? ("Pos: " + (posType == POSITION_TYPE_BUY ? "BUY " : "SELL ") + DoubleToString(InpLotSize, 2) + " | PnL: " + DoubleToString(posProfit, 2))
                    : "Pos: FLAT";
   DrawLabel("T4", 22, 88, posLine, (posProfit >= 0.0 ? colBull : colBear), 8);

   double bsP = 0.0, ssP = 0.0;
   ulong bsT = FindPendingByType(ORDER_TYPE_BUY_STOP, bsP);
   ulong ssT = FindPendingByType(ORDER_TYPE_SELL_STOP, ssP);
   int digs = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   string pendLine = "Pending: "
                     + (bsT > 0 ? ("BS@" + DoubleToString(bsP, digs) + " ") : "")
                     + (ssT > 0 ? ("SS@" + DoubleToString(ssP, digs)) : "");
   if(bsT == 0 && ssT == 0) pendLine = "Pending: None";
   DrawLabel("T5", 22, 106, pendLine, txtMute, 8);

   string sessLine = "Session: " + (sessOpen ? "OPEN" : "CLOSED") + " | News: " + ((news.status == NEWS_BLOCKED_BEFORE || news.status == NEWS_BLOCKED_AFTER) ? "BLOCKED" : "CLEAR");
   DrawLabel("T6", 22, 124, sessLine, (sessOpen && news.status != NEWS_BLOCKED_BEFORE && news.status != NEWS_BLOCKED_AFTER) ? colBull : colWarn, 8);

   DrawLabel("T7", 22, 144, "Consec Loss: " + IntegerToString(g_consecLosses) + "/" + IntegerToString(InpMaxConsecLosses), txtMute, 8);
   DrawLabel("T8", 22, 164, "State: " + stateText, colWarn, 8);
   ChartRedraw(0);
  }

int OnInit()
  {
   g_hudPrefix = "PAXAU_TF2_" + IntegerToString((long)InpMagicNumber) + "_";
   ZeroMemory(g_newsCfg);
   g_newsCfg.useNewsFilter           = InpUseNewsFilter;
   g_newsCfg.filterMediumImpact      = InpFilterMediumImpact;
   g_newsCfg.newsMinutesBeforeHigh   = InpNewsBeforeHighMin;
   g_newsCfg.newsMinutesAfterHigh    = InpNewsAfterHighMin;
   g_newsCfg.newsMinutesBeforeMed    = 15;
   g_newsCfg.newsMinutesAfterMed     = 15;
   g_newsCfg.postNewsOpportunityMins = 30;
   g_newsCfg.useForexFactoryWeb      = InpUseForexFactoryWeb;
   g_newsCfg.useInvestingCsv         = InpUseInvestingCsv;
   g_newsCfg.useMt5Calendar          = InpUseMt5Calendar;
   g_newsCfg.newsRefreshMinutes      = InpNewsRefreshMinutes;
   g_newsCfg.unifiedCsvPath          = InpUnifiedCsvPath;
   g_newsCfg.brokerUtcOffsetFallback = InpBrokerUtcOffset;

   g_news.Init(_Symbol, g_newsCfg);
   EnsureAccountDailyBaseline();
   InitDealCutoff();
   EventSetTimer(60);
   Print("PriceActionXAU_TrailingFlip_EA v2.00 initialized on ", _Symbol, " | Account=", AccountInfoInteger(ACCOUNT_LOGIN), " | Lot=", DoubleToString(InpLotSize, 2));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, g_hudPrefix);
  }

void OnTimer()
  {
   g_news.Refresh(false);
  }

void OnTick()
  {
   UpdateDailyStatsAndWhipsaw();

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spreadPts = (point > 0.0) ? ((ask - bid) / point) : 0.0;
   double dayPct = GetDailyPnLPercent();

   double avgM1Range = 0.0;
   double effRatio = 0.0;
   bool isTrending = true;
   EvaluateMarketQuality(avgM1Range, effRatio, isTrending);
   ENUM_TREND_DIR bias = EvaluateMicroTrendBias();
   int hrTrades = CountTradesLastHour();

   bool sessOpen = (!InpUseSessionFilter || PA_IsWithinSessionUtc(InpBrokerUtcOffset, InpSessionStartUtc, InpSessionEndUtc));
   SNewsSnapshot news = g_news.Evaluate();
   bool newsBlocked = (news.status == NEWS_BLOCKED_BEFORE || news.status == NEWS_BLOCKED_AFTER);
   bool spreadOk = (InpMaxSpreadPoints <= 0 || spreadPts <= (double)InpMaxSpreadPoints);
   bool dailyStopped = ((InpDailyMaxLossPct > 0.0 && dayPct <= -InpDailyMaxLossPct) ||
                        (InpDailyProfitTargetPct > 0.0 && dayPct >= InpDailyProfitTargetPct));
   bool inCooldown = (g_cooldownUntil > 0 && TimeCurrent() < g_cooldownUntil);
   bool hourCapped = (InpMaxTradesPerHour > 0 && hrTrades >= InpMaxTradesPerHour);
   bool gapBlocked = (InpMinEntryGapSec > 0 && g_lastPosOpenTime > 0 && (TimeCurrent() - g_lastPosOpenTime) < InpMinEntryGapSec);

   ulong posTicket = 0;
   ENUM_POSITION_TYPE posType = POSITION_TYPE_BUY;
   double posOpen = 0.0, posProfit = 0.0, posSl = 0.0, posTp = 0.0;
   int posCount = EnforceSingleActivePosition(posTicket, posType, posOpen, posProfit, posSl, posTp);

   // Enforce daily stop strictly by removing pending orders and closing exposed positions.
   if(dailyStopped)
     {
      DeleteAllPending();
      if(posCount > 0)
        {
         CloseAllOwnPositions();
         posCount = 0;
        }
     }

   string stateText = "ACTIVE";
   if(dailyStopped)      stateText = "DAILY LIMIT REACHED";
   else if(inCooldown)   stateText = "WHIPSAW COOLDOWN";
   else if(newsBlocked)  stateText = "NEWS BLOCKED";
   else if(!sessOpen)    stateText = "OUTSIDE SESSION";
   else if(!spreadOk)    stateText = "SPREAD TOO WIDE";
   else if(hourCapped)   stateText = "HOURLY TRADE CAP";
   else if(!isTrending)  stateText = "CHOP / SIDEWAYS FILTER";
   else if(gapBlocked)   stateText = "ENTRY GAP WAIT";
   else if(InpExecMode == MODE_TREND_TRAIL_ONLY && bias == TREND_NONE) stateText = "WAITING M5 BIAS";

   bool canPlaceNew = (!dailyStopped && !inCooldown && !newsBlocked && sessOpen && spreadOk && !hourCapped && isTrending && !gapBlocked);

   if(posCount == 0)
     {
      if(!canPlaceNew)
        {
         DeleteAllPending();
         RenderHud(posCount, posType, posProfit, spreadPts, dayPct, bias, effRatio, hrTrades, sessOpen, news, stateText);
         return;
        }

      double entryDist = ComputeAdaptiveEntryDist(avgM1Range);
      double slDist    = ComputeAdaptiveSlDist(avgM1Range);

      bool allowBuyStop  = (InpExecMode != MODE_TREND_TRAIL_ONLY || bias == TREND_BULL);
      bool allowSellStop = (InpExecMode != MODE_TREND_TRAIL_ONLY || bias == TREND_BEAR);

      if(!allowBuyStop)
         DeleteAllPending(ORDER_TYPE_BUY_STOP);
      if(!allowSellStop)
         DeleteAllPending(ORDER_TYPE_SELL_STOP);

      if(allowBuyStop)
        {
         double targetBs = ask + entryDist;
         double curBs = 0.0;
         ulong bsTicket = FindPendingByType(ORDER_TYPE_BUY_STOP, curBs);
         if(bsTicket == 0)
            PlaceStopOrder(ORDER_TYPE_BUY_STOP, targetBs, slDist);
         else if(targetBs < curBs - InpTrailStepPts * point)
            ModifyStopOrder(bsTicket, ORDER_TYPE_BUY_STOP, targetBs, slDist);
        }

      if(allowSellStop)
        {
         double targetSs = bid - entryDist;
         double curSs = 0.0;
         ulong ssTicket = FindPendingByType(ORDER_TYPE_SELL_STOP, curSs);
         if(ssTicket == 0)
            PlaceStopOrder(ORDER_TYPE_SELL_STOP, targetSs, slDist);
         else if(targetSs > curSs + InpTrailStepPts * point)
            ModifyStopOrder(ssTicket, ORDER_TYPE_SELL_STOP, targetSs, slDist);
        }
     }
   else
     {
      // Always manage active trade with real Breakeven & Tight Trailing SL (no double-spread forced flip).
      ManageActivePositionTrailingSl(posTicket, posType, posOpen, posSl, posTp, avgM1Range);

      if(InpExecMode != MODE_SMART_FLIP)
        {
         DeleteAllPending();
        }
      else
        {
         ENUM_ORDER_TYPE sameType = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_BUY_STOP  : ORDER_TYPE_SELL_STOP;
         ENUM_ORDER_TYPE oppType  = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL_STOP : ORDER_TYPE_BUY_STOP;
         DeleteAllPending(sameType);

         // Respect cooldown, hourly cap, chop filter, news, and daily limit strictly in flip mode too.
         bool flipAllowed = (!dailyStopped && !inCooldown && !newsBlocked && !hourCapped && spreadOk && isTrending);
         if(!flipAllowed)
           {
            DeleteAllPending(oppType);
           }
         else
           {
            double trailDist = ComputeAdaptiveTrailDist(avgM1Range);
            double slDist = ComputeAdaptiveSlDist(avgM1Range);
            double curOpp = 0.0;
            ulong oppTicket = FindPendingByType(oppType, curOpp);

            if(posType == POSITION_TYPE_BUY)
              {
               double targetSs = bid - trailDist;
               if(oppTicket == 0)
                  PlaceStopOrder(ORDER_TYPE_SELL_STOP, targetSs, slDist);
               else if(targetSs > curOpp + InpTrailStepPts * point)
                  ModifyStopOrder(oppTicket, ORDER_TYPE_SELL_STOP, targetSs, slDist);
              }
            else
              {
               double targetBs = ask + trailDist;
               if(oppTicket == 0)
                  PlaceStopOrder(ORDER_TYPE_BUY_STOP, targetBs, slDist);
               else if(targetBs < curOpp - InpTrailStepPts * point)
                  ModifyStopOrder(oppTicket, ORDER_TYPE_BUY_STOP, targetBs, slDist);
              }
           }
        }
     }

   RenderHud(posCount, posType, posProfit, spreadPts, dayPct, bias, effRatio, hrTrades, sessOpen, news, stateText);
  }
