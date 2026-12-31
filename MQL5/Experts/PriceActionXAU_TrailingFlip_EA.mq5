#property copyright "PriceActionXAU TrailingFlip EA"
#property version   "2.10"
#property description "Spread-0.30-resilient breakout straddle and trailing SL/flip EA with locked-profit flip guard, daily trade cap, pip-normalized distances, pure OHLC volatility filter, HTF structure filter, session filter, and news shield."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\MarketStructure.mqh>
#include <PriceActionXAU\NewsEngine.mqh>

enum ENUM_FLIP_MODE
  {
   FLIP_TRAIL_SL_ONLY = 0, // Breakout entry + trailing Hard SL only (no forced reverse flip)
   FLIP_PROFIT_ONLY   = 1, // Opposing flip stop activates only inside locked profit
   FLIP_ALWAYS        = 2  // Opposing flip stop stays active immediately on entry
  };

input group "1. Breakout Straddle & TrailingFlip (in Pips)"
input ENUM_LOT_MODE   InpLotMode                = LOT_FIXED;          // Lot sizing mode
input double          InpFixedLot               = 0.01;               // Fixed lot size
input double          InpRiskPercent            = 1.0;                // Risk % per trade (uses Hard SL pips)
input ENUM_FLIP_MODE  InpFlipMode               = FLIP_TRAIL_SL_ONLY; // Exit and flip execution mode
input bool            InpUseRangeBreakout       = true;               // Anchor straddle outside recent N-bar box
input ENUM_TIMEFRAMES InpFilterTf               = PERIOD_M15;         // Breakout box and volatility timeframe
input int             InpBreakoutLookback       = 4;                  // Completed bars for breakout High/Low box
input double          InpBreakoutBufferPips     = 5.0;                // Buffer beyond breakout box (pips)
input double          InpMinEntryDistPips       = 20.0;               // Min pending distance from Bid/Ask (pips)
input double          InpTrailDistancePips      = 26.0;               // Trailing stop distance (pips)
input double          InpFlipActivateProfitPips = 15.0;               // Profit before trailing/flip activates (pips)
input double          InpProfitTightTriggerPips = 32.0;               // Profit threshold to tighten trail (pips)
input double          InpProfitTightTrailPips   = 16.0;               // Tighter trail distance in profit (pips)
input double          InpTrailStepPips          = 3.0;                // Min move before modifying pending/SL (pips)
input int             InpModifyCooldownMs       = 1000;               // Min live ms between pending modifications

input group "2. Hard SL, Breakeven & Volatility Anti-Sideways"
input double          InpHardStopLossPips       = 25.0;               // Disaster hard SL on every order (pips, 0 = Off)
input double          InpHardTakeProfitPips     = 0.0;                // Optional hard TP (pips, 0 = Ride trend)
input bool            InpUseBreakeven           = true;               // Move hard SL to breakeven + lock
input double          InpBreakevenTriggerPips   = 16.0;               // Profit trigger for breakeven (pips)
input double          InpBreakevenLockPips      = 4.0;                // Profit lock above entry (pips)
input bool            InpUseVolatilityFilter    = true;               // Skip dead sideways chop (pure OHLC range)
input double          InpMinVolatilityPips      = 14.0;               // Min avg bar range on Filter TF (pips)
input bool            InpUseHtfTrendFilter      = true;               // Filter direction via HTF MarketStructure
input ENUM_TIMEFRAMES InpHtfTrendTf             = PERIOD_H1;          // HTF structure trend timeframe

input group "3. Spread, Whipsaw & Daily Drawdown Shields"
input double          InpMaxSpreadPips          = 4.5;                // Max allowed spread (pips)
input int             InpMaxConsecLosses        = 2;                  // Pause after N consecutive losses (0 = Off)
input int             InpWhipsawCooldownMin     = 30;                 // Cooldown minutes after whipsaw trigger
input int             InpMaxTradesPerDay        = 8;                  // Max new trades per day (0 = Off)
input double          InpDailyMaxLossPct        = 3.0;                // Stop trading for day at -X% (0 = Off)
input double          InpDailyProfitTargetPct   = 3.0;                // Optional daily target at +X% (0 = Off)

input group "4. Session & News Filter (ForexFactory + CSV + MT5)"
input bool            InpUseSessionFilter       = true;               // Trade London/NY session only
input int             InpSessionStartUtc        = 10;                 // Session start hour (UTC)
input int             InpSessionEndUtc          = 17;               // Session end hour inclusive (UTC)
input bool            InpUseNewsFilter          = true;             // Clear pendings around High-Impact news
input bool            InpFilterMediumImpact     = false;            // Also block Medium-Impact news
input int             InpNewsBeforeHighMin      = 30;               // Minutes before High-Impact news
input int             InpNewsAfterHighMin       = 30;               // Minutes after High-Impact news
input bool            InpProtectBeforeNews      = true;             // Lock profitable SL before High-Impact news
input int             InpProtectBeforeMin       = 15;               // Minutes before High-Impact news to protect
input bool            InpUseForexFactoryWeb     = true;             // Fetch ForexFactory JSON feed
input bool            InpUseInvestingCsv        = true;             // Load unified CSV from Common/Files
input bool            InpUseMt5Calendar         = true;             // Use MT5 native economic calendar
input int             InpNewsRefreshMinutes     = 60;               // News refresh interval (minutes)
input string          InpUnifiedCsvPath         = "PriceActionXAU\\news_unified.csv"; // Unified CSV path
input int             InpBrokerUtcOffset        = 0;                // Strategy Tester broker UTC offset (Exness = 0)

input group "5. Execution & HUD"
input ulong           InpMagicNumber            = 260420;           // EA magic number
input int             InpSlippagePoints         = 40;               // Max slippage (points)
input bool            InpShowHud                = true;             // Show compact telemetry HUD

CNewsEngine      g_news;
CMarketStructure g_htfMs;
SEaConfig        g_newsCfg;
datetime         g_dayStart = 0;
double           g_dayStartBalance = 0.0;
int              g_consecLosses = 0;
datetime         g_cooldownUntil = 0;
ulong            g_lastCountedDeal = 0;
ulong            g_lastModifyMs = 0;
datetime         g_lastHtfBarTime = 0;
ENUM_TREND_DIR   g_htfTrend = TREND_NONE;
string           g_hudPrefix = "";

// Normalize gold to $0.10/pip across 2-digit and 3-digit brokers so inputs stay consistent.
double GetPipSize()
  {
   if(PA_IsGoldSymbol(_Symbol))
      return 0.10;

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   return (digits == 3 || digits == 5) ? (point * 10.0) : point;
  }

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
   if(stepLot <= 0.0)
      stepLot = 0.01;

   double clamped = MathMax(minLot, MathMin(maxLot, rawLot));
   double steps = MathFloor((clamped + 1e-9) / stepLot);
   double norm = MathMax(minLot, steps * stepLot);
   return NormalizeDouble(norm, 2);
  }

double CalculateLotSize(const double slDistPrice)
  {
   if(InpLotMode == LOT_FIXED || InpHardStopLossPips <= 0.0 || slDistPrice <= 0.0)
      return NormalizeLot(InpFixedLot);

   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickVal  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickVal <= 0.0)
      tickVal = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);

   double equity = MathMin(AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoDouble(ACCOUNT_EQUITY));
   if(tickSize <= 0.0 || tickVal <= 0.0 || equity <= 0.0)
      return NormalizeLot(InpFixedLot);

   double lossPerLot = (slDistPrice / tickSize) * tickVal;
   if(lossPerLot <= 0.0)
      return NormalizeLot(InpFixedLot);

   double riskMoney = equity * (InpRiskPercent / 100.0);
   return NormalizeLot(riskMoney / lossPerLot);
  }

double GetMinStopDistance()
  {
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   int stopsPts  = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   int freezePts = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   double spread = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   return MathMax((double)MathMax(stopsPts, freezePts) * point, spread * 1.5) + 10.0 * point;
  }

bool CanSendModifyNow()
  {
   if(InpModifyCooldownMs <= 0 || MQLInfoInteger(MQL_TESTER))
      return true;
   return ((GetTickCount64() - g_lastModifyMs) >= (ulong)InpModifyCooldownMs);
  }

bool SendRequest(MqlTradeRequest &req, MqlTradeResult &res)
  {
   ZeroMemory(res);
   MqlTradeCheckResult check;
   ZeroMemory(check);
   if(!OrderCheck(req, check))
      return false;

   bool ok = OrderSend(req, res);
   return (ok && (res.retcode == TRADE_RETCODE_DONE ||
                  res.retcode == TRADE_RETCODE_PLACED ||
                  res.retcode == TRADE_RETCODE_DONE_PARTIAL));
  }

bool ClosePositionByTicket(const ulong ticket)
  {
   if(!PositionSelectByTicket(ticket))
      return false;

   ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   double vol = PositionGetDouble(POSITION_VOLUME);

   for(int attempt = 0; attempt < 3; attempt++)
     {
      MqlTradeRequest req;
      MqlTradeResult res;
      ZeroMemory(req);
      req.action       = TRADE_ACTION_DEAL;
      req.position     = ticket;
      req.symbol       = _Symbol;
      req.volume       = vol;
      req.type         = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
      req.price        = (posType == POSITION_TYPE_BUY)
                         ? SymbolInfoDouble(_Symbol, SYMBOL_BID)
                         : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      req.deviation    = (ulong)InpSlippagePoints;
      req.magic        = InpMagicNumber;
      req.type_filling = ResolveFillingMode();
      req.comment      = "PAXAU Flip Close";

      if(SendRequest(req, res))
         return true;

      if(res.retcode != TRADE_RETCODE_REQUOTE &&
         res.retcode != TRADE_RETCODE_PRICE_CHANGED &&
         res.retcode != TRADE_RETCODE_PRICE_OFF)
         return false;
     }

   return false;
  }

bool DeletePendingOrder(const ulong ticket)
  {
   if(!OrderSelect(ticket))
      return false;
   // Skip orders already being triggered or canceled to avoid invalid request logs.
   if((ENUM_ORDER_STATE)OrderGetInteger(ORDER_STATE) != ORDER_STATE_PLACED)
      return false;

   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spread = ask - bid;
   int freezePts = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   ENUM_ORDER_TYPE oType = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
   double curPrice = OrderGetDouble(ORDER_PRICE_OPEN);
   double marketPrice = (oType == ORDER_TYPE_BUY_STOP) ? ask : bid;

   if(MathAbs(curPrice - marketPrice) <= MathMax((double)freezePts * point, spread * 1.5))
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

bool PlaceStopOrder(const ENUM_ORDER_TYPE oType, const double rawPrice)
  {
   double pip = GetPipSize();
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDist = GetMinStopDistance();

   double price = PA_NormalizePrice(_Symbol, rawPrice);
   if(oType == ORDER_TYPE_BUY_STOP && price < ask + minDist)
      price = PA_NormalizePrice(_Symbol, ask + minDist);
   if(oType == ORDER_TYPE_SELL_STOP && price > bid - minDist)
      price = PA_NormalizePrice(_Symbol, bid - minDist);

   double slDist = InpHardStopLossPips * pip;
   double tpDist = InpHardTakeProfitPips * pip;
   double sl = 0.0;
   double tp = 0.0;
   if(slDist > 0.0)
      sl = PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (price - slDist) : (price + slDist));
   if(tpDist > 0.0)
      tp = PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (price + tpDist) : (price - tpDist));

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action       = TRADE_ACTION_PENDING;
   req.symbol       = _Symbol;
   req.volume       = CalculateLotSize(slDist);
   req.type         = oType;
   req.price        = price;
   req.sl           = sl;
   req.tp           = tp;
   req.deviation    = (ulong)InpSlippagePoints;
   req.magic        = InpMagicNumber;
   req.type_filling = ResolveFillingMode();
   req.type_time    = ORDER_TIME_GTC;
   req.comment      = (oType == ORDER_TYPE_BUY_STOP) ? "PAXAU TF2 BuyStop" : "PAXAU TF2 SellStop";

   if(SendRequest(req, res))
     {
      g_lastModifyMs = GetTickCount64();
      return true;
     }
   return false;
  }

bool ModifyStopOrder(const ulong ticket, const ENUM_ORDER_TYPE oType, const double rawPrice)
  {
   if(!CanSendModifyNow() || !OrderSelect(ticket))
      return false;
   if((ENUM_ORDER_STATE)OrderGetInteger(ORDER_STATE) != ORDER_STATE_PLACED)
      return false;

   double pip = GetPipSize();
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spread = ask - bid;
   double minDist = GetMinStopDistance();
   int freezePts = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);

   double curPrice = OrderGetDouble(ORDER_PRICE_OPEN);
   double marketPrice = (oType == ORDER_TYPE_BUY_STOP) ? ask : bid;
   if(MathAbs(curPrice - marketPrice) <= MathMax((double)freezePts * point, spread * 1.5))
      return false;

   double newPrice = PA_NormalizePrice(_Symbol, rawPrice);
   if(oType == ORDER_TYPE_BUY_STOP && newPrice < ask + minDist)
      return false;
   if(oType == ORDER_TYPE_SELL_STOP && newPrice > bid - minDist)
      return false;
   if(MathAbs(newPrice - curPrice) < InpTrailStepPips * pip)
      return false;

   double slDist = InpHardStopLossPips * pip;
   double tpDist = InpHardTakeProfitPips * pip;
   double sl = 0.0;
   double tp = 0.0;
   if(slDist > 0.0)
      sl = PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (newPrice - slDist) : (newPrice + slDist));
   if(tpDist > 0.0)
      tp = PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (newPrice + tpDist) : (newPrice - tpDist));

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

   if(SendRequest(req, res))
     {
      g_lastModifyMs = GetTickCount64();
      return true;
     }
   return false;
  }

// On Exness Hedging accounts, close older opposing positions immediately when a flip triggers.
int EnforceSingleActivePosition(ulong &outTicket, ENUM_POSITION_TYPE &outType, double &outOpenPrice, double &outSl, double &outTp, double &outProfit)
  {
   outTicket = 0;
   outType = POSITION_TYPE_BUY;
   outOpenPrice = 0.0;
   outSl = 0.0;
   outTp = 0.0;
   outProfit = 0.0;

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
      if(openTimes[i] > openTimes[newestIdx] ||
         (openTimes[i] == openTimes[newestIdx] && tickets[i] > tickets[newestIdx]))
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
      outSl        = PositionGetDouble(POSITION_SL);
      outTp        = PositionGetDouble(POSITION_TP);
      outProfit    = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      return 1;
     }
   return 0;
  }

void ManageActivePositionSl(const ulong ticket, const ENUM_POSITION_TYPE posType, const double openPrice, const double curSl, const double curTp, const bool newsProtect)
  {
   double pip = GetPipSize();
   double point = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double minDist = GetMinStopDistance();

   double profitPips = (posType == POSITION_TYPE_BUY) ? ((bid - openPrice) / pip) : ((openPrice - ask) / pip);
   double lockDist = InpBreakevenLockPips * pip;
   double stepPrice = InpTrailStepPips * pip;
   bool hasTarget = false;
   double targetSl = 0.0;

   bool triggerBe = (InpUseBreakeven && profitPips >= InpBreakevenTriggerPips);
   bool triggerNews = (newsProtect && profitPips >= InpBreakevenLockPips * 2.0);
   if(triggerBe || triggerNews)
     {
      targetSl = PA_NormalizePrice(_Symbol, (posType == POSITION_TYPE_BUY) ? (openPrice + lockDist) : (openPrice - lockDist));
      hasTarget = true;
     }

   // Trail Hard SL directly inside locked profit when forced reverse flips are disabled.
   if(InpFlipMode == FLIP_TRAIL_SL_ONLY && profitPips >= InpFlipActivateProfitPips)
     {
      double activeTrailPips = (profitPips >= InpProfitTightTriggerPips) ? InpProfitTightTrailPips : InpTrailDistancePips;
      double trailDist = MathMax(minDist, activeTrailPips * pip);
      if(posType == POSITION_TYPE_BUY)
        {
         double trailSl = PA_NormalizePrice(_Symbol, bid - trailDist);
         if(trailSl >= openPrice + lockDist && (curSl <= 0.0 || trailSl >= curSl + stepPrice))
           {
            if(!hasTarget || trailSl > targetSl)
               targetSl = trailSl;
            hasTarget = true;
           }
        }
      else
        {
         double trailSl = PA_NormalizePrice(_Symbol, ask + trailDist);
         if(trailSl <= openPrice - lockDist && (curSl <= 0.0 || trailSl <= curSl - stepPrice))
           {
            if(!hasTarget || trailSl < targetSl)
               targetSl = trailSl;
            hasTarget = true;
           }
        }
     }

   if(!hasTarget)
      return;

   if(posType == POSITION_TYPE_BUY)
     {
      if(bid - targetSl <= minDist)
         return;
      if(curSl > 0.0 && targetSl <= curSl + point)
         return;
     }
   else
     {
      if(targetSl - ask <= minDist)
         return;
      if(curSl > 0.0 && targetSl >= curSl - point)
         return;
     }

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action   = TRADE_ACTION_SLTP;
   req.position = ticket;
   req.symbol   = _Symbol;
   req.sl       = targetSl;
   req.tp       = curTp;
   req.magic    = InpMagicNumber;
   SendRequest(req, res);
  }

// Read pure OHLC volatility and completed N-bar breakout box without technical indicators.
bool GetBreakoutContext(double &outAvgRangePips, double &outBoxHigh, double &outBoxLow)
  {
   outAvgRangePips = 0.0;
   outBoxHigh = 0.0;
   outBoxLow = 0.0;

   int lookback = MathMax(2, InpBreakoutLookback);
   int barsToCopy = MathMax(20, lookback + 2);
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(_Symbol, InpFilterTf, 1, barsToCopy, rates);
   if(copied < lookback + 1)
      return false;

   double pip = GetPipSize();
   double avgRange = PA_AvgCandleRange(rates, 0, MathMin(20, copied));
   outAvgRangePips = (pip > 0.0) ? (avgRange / pip) : 0.0;

   double hi = rates[0].high;
   double lo = rates[0].low;
   for(int i = 1; i < lookback; i++)
     {
      if(rates[i].high > hi) hi = rates[i].high;
      if(rates[i].low < lo)  lo = rates[i].low;
     }
   outBoxHigh = hi;
   outBoxLow = lo;
   return true;
  }

void RefreshHtfTrend()
  {
   if(!InpUseHtfTrendFilter)
     {
      g_htfTrend = TREND_NONE;
      return;
     }

   datetime barTime = iTime(_Symbol, InpHtfTrendTf, 0);
   if(barTime <= 0 || barTime == g_lastHtfBarTime)
      return;

   g_lastHtfBarTime = barTime;
   if(g_htfMs.Analyze(InpHtfTrendTf, 180))
      g_htfTrend = g_htfMs.GetSnapshot().trend;
  }

void UpdateDailyStatsAndWhipsaw()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0;
   dt.min = 0;
   dt.sec = 0;
   datetime todayStart = StructToTime(dt);

   if(todayStart != g_dayStart || g_dayStartBalance <= 0.0)
     {
      g_dayStart = todayStart;
      g_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      g_consecLosses = 0;
      g_cooldownUntil = 0;
     }

   if(!HistorySelect(g_dayStart, TimeCurrent() + 60))
      return;

   int deals = HistoryDealsTotal();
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
            DeleteAllPending();
            Print("TrailingFlip v2 Whipsaw Guard: paused for ", InpWhipsawCooldownMin, " minutes.");
           }
        }
      else if(pnl > 0.0)
        {
         g_consecLosses = 0;
        }
     }
  }

int CountTradesToday()
  {
   if(!HistorySelect(g_dayStart, TimeCurrent() + 60))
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
            realized += HistoryDealGetDouble(d, DEAL_PROFIT)
                      + HistoryDealGetDouble(d, DEAL_SWAP)
                      + HistoryDealGetDouble(d, DEAL_COMMISSION);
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

void RenderHud(const int posCount, const ENUM_POSITION_TYPE posType, const double posProfit, const double spreadPips, const double avgRangePips, const double dayPct, const bool sessOpen, const SNewsSnapshot &news, const int tradesToday, const string stateText)
  {
   if(!InpShowHud || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
      return;

   string bg = g_hudPrefix + "BG";
   if(ObjectFind(0, bg) < 0)
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 12);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 22);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, 360);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, 196);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'20,24,30');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_COLOR, C'64,74,88');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);

   color txtMain = C'235,240,245';
   color txtMute = C'164,176,190';
   color colBull = C'76,204,148';
   color colBear = C'236,108,114';
   color colWarn = C'238,184,74';

   string modeTag = (InpFlipMode == FLIP_TRAIL_SL_ONLY) ? "TRAIL" : ((InpFlipMode == FLIP_PROFIT_ONLY) ? "PROFIT" : "ALWAYS");
   DrawLabel("L1", 24, 32, "TrailingFlip v2.1 | " + _Symbol + " (" + PA_TfToString(InpFilterTf) + ")", txtMain, 10, true);
   DrawLabel("L2", 24, 54, "Spread: " + DoubleToString(spreadPips, 1) + "/" + DoubleToString(InpMaxSpreadPips, 1) + "p | Day: " + DoubleToString(dayPct, 2) + "%",
             (InpMaxSpreadPips <= 0.0 || spreadPips <= InpMaxSpreadPips) ? colBull : colBear, 8);
   DrawLabel("L3", 24, 72, "Vol(" + PA_TfToString(InpFilterTf) + "): " + DoubleToString(avgRangePips, 1) + "/" + DoubleToString(InpMinVolatilityPips, 1) + "p | Mode: " + modeTag,
             (!InpUseVolatilityFilter || avgRangePips >= InpMinVolatilityPips) ? colBull : colWarn, 8);

   string posLine = (posCount > 0)
                    ? ("Pos: " + (posType == POSITION_TYPE_BUY ? "BUY " : "SELL ") + "PnL: " + DoubleToString(posProfit, 2))
                    : ("Pos: FLAT | Box: " + (InpUseRangeBreakout ? "ON" : "OFF"));
   DrawLabel("L4", 24, 90, posLine, (posCount == 0 ? txtMute : (posProfit >= 0.0 ? colBull : colBear)), 8);

   double bsP = 0.0, ssP = 0.0;
   ulong bsT = FindPendingByType(ORDER_TYPE_BUY_STOP, bsP);
   ulong ssT = FindPendingByType(ORDER_TYPE_SELL_STOP, ssP);
   int digs = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   string pendLine = "Pending: "
                     + (bsT > 0 ? ("BS@" + DoubleToString(bsP, digs) + " ") : "")
                     + (ssT > 0 ? ("SS@" + DoubleToString(ssP, digs)) : "");
   if(bsT == 0 && ssT == 0)
      pendLine = "Pending: None";
   DrawLabel("L5", 24, 108, pendLine, txtMute, 8);

   string htfLine = InpUseHtfTrendFilter ? ("HTF(" + PA_TfToString(InpHtfTrendTf) + "): " + PA_TrendToString(g_htfTrend)) : "HTF Trend: OFF";
   DrawLabel("L6", 24, 126, htfLine, txtMute, 8);

   bool newsBlocked = (news.status == NEWS_BLOCKED_BEFORE || news.status == NEWS_BLOCKED_AFTER);
   DrawLabel("L7", 24, 144, "Session: " + (sessOpen ? "OPEN" : "CLOSED") + " | News: " + (newsBlocked ? "BLOCKED" : "CLEAR"),
             (sessOpen && !newsBlocked) ? colBull : colWarn, 8);
   DrawLabel("L8", 24, 162, "Loss: " + IntegerToString(g_consecLosses) + "/" + IntegerToString(InpMaxConsecLosses) + " | Trades: " + IntegerToString(tradesToday) + "/" + IntegerToString(InpMaxTradesPerDay), txtMute, 8);
   DrawLabel("L9", 24, 180, "State: " + stateText, (stateText == "ACTIVE" ? colBull : colWarn), 8);

   ChartRedraw(0);
  }

int OnInit()
  {
   if(InpBreakoutLookback < 2 || InpTrailDistancePips <= 0.0 || InpMinEntryDistPips <= 0.0)
     {
      Print("TrailingFlip v2 Init Error: invalid lookback or pip distance.");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_hudPrefix = "PAXAU_TF2_" + IntegerToString((long)InpMagicNumber) + "_";
   ZeroMemory(g_newsCfg);
   g_newsCfg.useNewsFilter           = InpUseNewsFilter;
   g_newsCfg.filterMediumImpact      = InpFilterMediumImpact;
   g_newsCfg.newsMinutesBeforeHigh   = InpNewsBeforeHighMin;
   g_newsCfg.newsMinutesAfterHigh    = InpNewsAfterHighMin;
   g_newsCfg.newsMinutesBeforeMed    = 15;
   g_newsCfg.newsMinutesAfterMed     = 15;
   g_newsCfg.postNewsOpportunityMins = 30;
   g_newsCfg.protectBeforeHighNews   = InpProtectBeforeNews;
   g_newsCfg.protectMinutesBefore    = InpProtectBeforeMin;
   g_newsCfg.useForexFactoryWeb      = InpUseForexFactoryWeb;
   g_newsCfg.useInvestingCsv         = InpUseInvestingCsv;
   g_newsCfg.useMt5Calendar          = InpUseMt5Calendar;
   g_newsCfg.newsRefreshMinutes      = InpNewsRefreshMinutes;
   g_newsCfg.unifiedCsvPath          = InpUnifiedCsvPath;
   g_newsCfg.brokerUtcOffsetFallback = InpBrokerUtcOffset;

   g_news.Init(_Symbol, g_newsCfg);
   g_htfMs.Init(_Symbol, 3, 3, 1.2);
   g_lastHtfBarTime = 0;
   RefreshHtfTrend();
   UpdateDailyStatsAndWhipsaw();

   EventSetTimer(60);
   Print("TrailingFlip v2.1 initialized on ", _Symbol,
         " | Digits=", (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS),
         " | PipSize=", DoubleToString(GetPipSize(), (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)),
         " | Trail=", DoubleToString(InpTrailDistancePips, 1), "p",
         " | HardSL=", DoubleToString(InpHardStopLossPips, 1), "p");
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
   RefreshHtfTrend();

   double pip = GetPipSize();
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spreadPips = (pip > 0.0) ? ((ask - bid) / pip) : 0.0;
   double minDist = GetMinStopDistance();
   double stepPrice = InpTrailStepPips * pip;
   double dayPct = GetDailyPnLPercent();
   int tradesToday = CountTradesToday();

   double avgRangePips = 0.0;
   double boxHigh = 0.0;
   double boxLow = 0.0;
   bool hasBox = GetBreakoutContext(avgRangePips, boxHigh, boxLow);

   bool sessOpen = (!InpUseSessionFilter || PA_IsWithinSessionUtc(InpBrokerUtcOffset, InpSessionStartUtc, InpSessionEndUtc));
   SNewsSnapshot news = g_news.Evaluate();
   bool newsBlocked = (news.status == NEWS_BLOCKED_BEFORE || news.status == NEWS_BLOCKED_AFTER);
   string newsReason = "";
   bool newsProtect = g_news.ShouldProtectPositions(newsReason);
   bool spreadOk = (InpMaxSpreadPips <= 0.0 || spreadPips <= InpMaxSpreadPips);
   bool volOk = (!InpUseVolatilityFilter || (hasBox && avgRangePips >= InpMinVolatilityPips));
   bool dailyStopped = ((InpDailyMaxLossPct > 0.0 && dayPct <= -InpDailyMaxLossPct) ||
                        (InpDailyProfitTargetPct > 0.0 && dayPct >= InpDailyProfitTargetPct));
   bool maxTradesReached = (InpMaxTradesPerDay > 0 && tradesToday >= InpMaxTradesPerDay);
   bool inCooldown = (g_cooldownUntil > 0 && TimeCurrent() < g_cooldownUntil);

   ulong posTicket = 0;
   ENUM_POSITION_TYPE posType = POSITION_TYPE_BUY;
   double posOpen = 0.0;
   double posSl = 0.0;
   double posTp = 0.0;
   double posProfit = 0.0;
   int posCount = EnforceSingleActivePosition(posTicket, posType, posOpen, posSl, posTp, posProfit);

   string stateText = "ACTIVE";
   if(dailyStopped)                                    stateText = "DAILY LIMIT REACHED";
   else if(maxTradesReached)                           stateText = "MAX TRADES TODAY";
   else if(inCooldown)                                 stateText = "WHIPSAW COOLDOWN";
   else if(newsBlocked)                                stateText = "NEWS BLOCKED";
   else if(!sessOpen)                                  stateText = "OUTSIDE SESSION";
   else if(!spreadOk)                                  stateText = "SPREAD TOO WIDE";
   else if(!volOk)                                     stateText = "LOW VOL (SIDEWAYS)";
   else if(InpUseHtfTrendFilter && g_htfTrend == TREND_NONE) stateText = "HTF RANGING";

   bool canOpenNew = (!dailyStopped && !maxTradesReached && !inCooldown && !newsBlocked && sessOpen && spreadOk && volOk);

   if(posCount == 0)
     {
      if(!canOpenNew || (InpUseHtfTrendFilter && g_htfTrend == TREND_NONE))
        {
         DeleteAllPending();
         RenderHud(posCount, posType, posProfit, spreadPips, avgRangePips, dayPct, sessOpen, news, tradesToday, stateText);
         return;
        }

      bool allowBuy  = (!InpUseHtfTrendFilter || g_htfTrend == TREND_BULL);
      bool allowSell = (!InpUseHtfTrendFilter || g_htfTrend == TREND_BEAR);
      if(!allowBuy)  DeleteAllPending(ORDER_TYPE_BUY_STOP);
      if(!allowSell) DeleteAllPending(ORDER_TYPE_SELL_STOP);

      double entryFloorDist = MathMax(minDist, InpMinEntryDistPips * pip);
      double targetBuyStop  = ask + entryFloorDist;
      double targetSellStop = bid - entryFloorDist;

      if(InpUseRangeBreakout && hasBox)
        {
         double buf = InpBreakoutBufferPips * pip;
         targetBuyStop  = MathMax(targetBuyStop, boxHigh + buf);
         targetSellStop = MathMin(targetSellStop, boxLow - buf);
        }

      if(allowBuy)
        {
         double curBsPrice = 0.0;
         ulong bsTicket = FindPendingByType(ORDER_TYPE_BUY_STOP, curBsPrice);
         if(bsTicket == 0)
            PlaceStopOrder(ORDER_TYPE_BUY_STOP, targetBuyStop);
         else if(targetBuyStop <= curBsPrice - stepPrice)
            ModifyStopOrder(bsTicket, ORDER_TYPE_BUY_STOP, targetBuyStop);
        }

      if(allowSell)
        {
         double curSsPrice = 0.0;
         ulong ssTicket = FindPendingByType(ORDER_TYPE_SELL_STOP, curSsPrice);
         if(ssTicket == 0)
            PlaceStopOrder(ORDER_TYPE_SELL_STOP, targetSellStop);
         else if(targetSellStop >= curSsPrice + stepPrice)
            ModifyStopOrder(ssTicket, ORDER_TYPE_SELL_STOP, targetSellStop);
        }
     }
   else
     {
      ManageActivePositionSl(posTicket, posType, posOpen, posSl, posTp, newsProtect);

      ENUM_ORDER_TYPE sameType = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_BUY_STOP  : ORDER_TYPE_SELL_STOP;
      ENUM_ORDER_TYPE oppType  = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL_STOP : ORDER_TYPE_BUY_STOP;
      DeleteAllPending(sameType);

      if(InpFlipMode == FLIP_TRAIL_SL_ONLY)
        {
         DeleteAllPending(oppType);
        }
      else
        {
         double profitPips = (posType == POSITION_TYPE_BUY) ? ((bid - posOpen) / pip) : ((posOpen - ask) / pip);
         double lockDist = InpBreakevenLockPips * pip;
         bool flipAllowed = (InpFlipMode == FLIP_ALWAYS || profitPips >= InpFlipActivateProfitPips);
         if(InpUseHtfTrendFilter)
           {
            ENUM_TREND_DIR oppDir = (posType == POSITION_TYPE_BUY) ? TREND_BEAR : TREND_BULL;
            if(g_htfTrend != oppDir)
               flipAllowed = false;
           }

         if(!flipAllowed || dailyStopped || maxTradesReached || newsBlocked || inCooldown)
           {
            DeleteAllPending(oppType);
           }
         else if(spreadOk)
           {
            double activePips = (profitPips >= InpProfitTightTriggerPips) ? InpProfitTightTrailPips : InpTrailDistancePips;
            double trailDist = MathMax(minDist, activePips * pip);
            double curOppPrice = 0.0;
            ulong oppTicket = FindPendingByType(oppType, curOppPrice);

            if(posType == POSITION_TYPE_BUY)
              {
               double targetSs = bid - trailDist;
               // In FLIP_PROFIT_ONLY mode, never place a flip stop below locked profit.
               if(InpFlipMode == FLIP_PROFIT_ONLY && targetSs < posOpen + lockDist)
                  DeleteAllPending(oppType);
               else if(oppTicket == 0)
                  PlaceStopOrder(ORDER_TYPE_SELL_STOP, targetSs);
               else if(targetSs >= curOppPrice + stepPrice)
                  ModifyStopOrder(oppTicket, ORDER_TYPE_SELL_STOP, targetSs);
              }
            else
              {
               double targetBs = ask + trailDist;
               if(InpFlipMode == FLIP_PROFIT_ONLY && targetBs > posOpen - lockDist)
                  DeleteAllPending(oppType);
               else if(oppTicket == 0)
                  PlaceStopOrder(ORDER_TYPE_BUY_STOP, targetBs);
               else if(targetBs <= curOppPrice - stepPrice)
                  ModifyStopOrder(oppTicket, ORDER_TYPE_BUY_STOP, targetBs);
              }
           }
        }
     }

   RenderHud(posCount, posType, posProfit, spreadPips, avgRangePips, dayPct, sessOpen, news, tradesToday, stateText);
  }
