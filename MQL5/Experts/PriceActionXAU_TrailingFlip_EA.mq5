#property copyright "PriceActionXAU Trailing Stop-Order Flip EA"
#property version   "1.00"
#property description "M1 Trailing BUY STOP / SELL STOP + Stop-and-Reverse Flip Scalper with Exness Hedge support, Whipsaw Cooldown, Session Filter, and News Protection."
#property strict

#include <PriceActionXAU\Types.mqh>
#include <PriceActionXAU\NewsEngine.mqh>

input group "1. Core Trailing Pending & Flip Settings"
input double          InpLotSize               = 0.01;        // Fixed Lot Size per Order
input int             InpEntryPendingPts       = 600;         // Straddle Pending Distance When Flat (Points, 3-digit Gold: 600=$0.60)
input int             InpFlipTrailDistPts      = 800;         // Opposing Pending Trail Distance Behind Price (Points)
input int             InpProfitTightTrailPts   = 550;         // Tighter Trail Distance Once In Profit (Points)
input int             InpProfitTightTriggerPts = 900;         // Profit Threshold to Switch to Tighter Trail (Points)
input int             InpTrailStepPts          = 80;          // Minimum Move Before Modifying Pending Order (Points)
input int             InpHardStopLossPts       = 2500;        // Disaster Hard Stop Loss (Points, 0 = Off)
input int             InpHardTakeProfitPts     = 0;           // Optional Hard Take Profit (Points, 0 = Ride Trend via Trail)
input bool            InpFlipOnLoss            = true;        // Keep Opposing Stop Active Even Before Profit (Exact Video Style)

input group "2. Whipsaw, Spread & Daily Risk Guards"
input int             InpMaxSpreadPoints       = 300;         // Max Allowed Spread (Points, 3-digit XAUUSDm: 300=$0.30)
input int             InpMaxConsecLosses       = 3;           // Pause After N Consecutive Losses (Whipsaw Guard, 0 = Off)
input int             InpWhipsawCooldownMin    = 15;          // Cooldown Minutes After Consecutive Losses
input double          InpDailyMaxLossPct       = 3.0;         // Stop Trading for Day at -X% Loss (0 = Off)
input double          InpDailyProfitTargetPct  = 0.0;         // Optional Stop Trading for Day at +X% Profit (0 = Off)

input group "3. Session & News Filter (ForexFactory + CSV + MT5)"
input bool            InpUseSessionFilter      = true;        // Trade Active London/NY Session Only
input int             InpSessionStartUtc       = 7;           // Session Start Hour (UTC, Exness Server = UTC+0)
input int             InpSessionEndUtc         = 17;          // Session End Hour Inclusive (UTC)
input bool            InpUseNewsFilter         = true;        // Pause & Clear Pending Orders Around High-Impact News
input bool            InpFilterMediumImpact    = false;       // Also Block Medium-Impact News
input int             InpNewsBeforeHighMin     = 30;          // Minutes Before High-Impact News
input int             InpNewsAfterHighMin      = 30;          // Minutes After High-Impact News
input bool            InpUseForexFactoryWeb    = true;        // Fetch ForexFactory Feed Directly
input bool            InpUseInvestingCsv       = true;        // Load Unified CSV from Common/Files
input bool            InpUseMt5Calendar        = true;        // Use MT5 Native Economic Calendar
input int             InpNewsRefreshMinutes    = 60;          // News Refresh Interval (Minutes)
input string          InpUnifiedCsvPath        = "PriceActionXAU\\news_unified.csv"; // Unified CSV Path
input int             InpBrokerUtcOffset       = 0;           // Strategy Tester Broker UTC Offset (Exness = 0)

input group "4. Execution & HUD"
input ulong           InpMagicNumber           = 260420;      // EA Magic Number (Keep Separate from Main PA EA)
input int             InpSlippagePoints        = 40;          // Max Slippage (Points)
input bool            InpShowHud               = true;        // Show Compact Telemetry HUD

CNewsEngine g_news;
SEaConfig   g_newsCfg;
datetime    g_dayStart = 0;
double      g_dayStartBalance = 0.0;
int         g_consecLosses = 0;
datetime    g_cooldownUntil = 0;
ulong       g_lastCountedDeal = 0;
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
   return MathMax((double)MathMax(stopsPts, freezePts) * point, spread) + 10.0 * point;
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
   req.comment      = "PAXAU Flip Close";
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

bool PlaceStopOrder(const ENUM_ORDER_TYPE oType, const double rawPrice)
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

   double sl = 0.0;
   double tp = 0.0;
   if(InpHardStopLossPts > 0)
      sl = PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (price - InpHardStopLossPts * point) : (price + InpHardStopLossPts * point));
   if(InpHardTakeProfitPts > 0)
      tp = PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (price + InpHardTakeProfitPts * point) : (price - InpHardTakeProfitPts * point));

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
   req.comment      = (oType == ORDER_TYPE_BUY_STOP) ? "PAXAU TrailBuyStop" : "PAXAU TrailSellStop";
   return SendRequest(req, res);
  }

bool ModifyStopOrder(const ulong ticket, const ENUM_ORDER_TYPE oType, const double rawPrice)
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

   double sl = 0.0;
   double tp = 0.0;
   if(InpHardStopLossPts > 0)
      sl = PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (newPrice - InpHardStopLossPts * point) : (newPrice + InpHardStopLossPts * point));
   if(InpHardTakeProfitPts > 0)
      tp = PA_NormalizePrice(_Symbol, (oType == ORDER_TYPE_BUY_STOP) ? (newPrice + InpHardTakeProfitPts * point) : (newPrice - InpHardTakeProfitPts * point));

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action   = TRADE_ACTION_MODIFY;
   req.order    = ticket;
   req.symbol   = _Symbol;
   req.price    = newPrice;
   req.sl       = sl;
   req.tp       = tp;
   req.magic    = InpMagicNumber;
   req.type_time = ORDER_TIME_GTC;
   return SendRequest(req, res);
  }

// On Exness Hedging accounts, close the older opposing position immediately when a flip order triggers.
int EnforceSingleActivePosition(ulong &outTicket, ENUM_POSITION_TYPE &outType, double &outOpenPrice, double &outProfit)
  {
   outTicket = 0;
   outType = POSITION_TYPE_BUY;
   outOpenPrice = 0.0;
   outProfit = 0.0;

   ulong tickets[];
   datetime openTimes[];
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
      openTimes[count] = (datetime)PositionGetInteger(POSITION_TIME_MSC);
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

   // Close any older position left open by hedging flip execution.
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
      return 1;
     }
   return 0;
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
            Print("TrailingFlip Whipsaw Guard: paused for ", InpWhipsawCooldownMin, " minutes.");
           }
        }
      else if(pnl > 0.0)
        {
         g_consecLosses = 0;
        }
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

void RenderHud(const int posCount, const ENUM_POSITION_TYPE posType, const double posProfit, const double spreadPts, const double dayPct, const bool sessOpen, const SNewsSnapshot &news, const string stateText)
  {
   if(!InpShowHud || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE)))
      return;

   string bg = g_hudPrefix + "BG";
   if(ObjectFind(0, bg) < 0)
      ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, 12);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, 22);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, 340);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, 166);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, C'20,24,30');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_COLOR, C'64,74,88');
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);

   color txtMain = C'235,240,245';
   color txtMute = C'164,176,190';
   color colBull = C'76,204,148';
   color colBear = C'236,108,114';
   color colWarn = C'238,184,74';

   DrawLabel("T1", 22, 30, "TrailingFlip EA | " + _Symbol + " (" + PA_TfToString((ENUM_TIMEFRAMES)_Period) + ")", txtMain, 10, true);
   DrawLabel("T2", 22, 52, "Spread: " + DoubleToString(spreadPts, 0) + "/" + IntegerToString(InpMaxSpreadPoints) + " pts | Day: " + DoubleToString(dayPct, 2) + "%",
             (spreadPts <= InpMaxSpreadPoints ? colBull : colBear), 8);

   string posLine = (posCount > 0)
                    ? ("Pos: " + (posType == POSITION_TYPE_BUY ? "BUY " : "SELL ") + DoubleToString(InpLotSize, 2) + " | PnL: " + DoubleToString(posProfit, 2))
                    : "Pos: FLAT (Watching Straddle)";
   DrawLabel("T3", 22, 70, posLine, (posProfit >= 0.0 ? colBull : colBear), 8);

   double bsP = 0.0, ssP = 0.0;
   ulong bsT = FindPendingByType(ORDER_TYPE_BUY_STOP, bsP);
   ulong ssT = FindPendingByType(ORDER_TYPE_SELL_STOP, ssP);
   int digs = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   string pendLine = "Pending: "
                     + (bsT > 0 ? ("BS@" + DoubleToString(bsP, digs) + " ") : "")
                     + (ssT > 0 ? ("SS@" + DoubleToString(ssP, digs)) : "");
   if(bsT == 0 && ssT == 0) pendLine = "Pending: None";
   DrawLabel("T4", 22, 88, pendLine, txtMute, 8);

   string sessLine = "Session: " + (sessOpen ? "OPEN" : "CLOSED") + " | News: " + ((news.status == NEWS_BLOCKED_BEFORE || news.status == NEWS_BLOCKED_AFTER) ? "BLOCKED" : "CLEAR");
   DrawLabel("T5", 22, 106, sessLine, (sessOpen && news.status != NEWS_BLOCKED_BEFORE && news.status != NEWS_BLOCKED_AFTER) ? colBull : colWarn, 8);

   DrawLabel("T6", 22, 126, "Consec Loss: " + IntegerToString(g_consecLosses) + "/" + IntegerToString(InpMaxConsecLosses), txtMute, 8);
   DrawLabel("T7", 22, 146, "State: " + stateText, colWarn, 8);
   ChartRedraw(0);
  }

int OnInit()
  {
   g_hudPrefix = "PAXAU_TF_" + IntegerToString((long)InpMagicNumber) + "_";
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
   UpdateDailyStatsAndWhipsaw();
   EventSetTimer(60);
   Print("PriceActionXAU_TrailingFlip_EA initialized on ", _Symbol, " | Lot=", DoubleToString(InpLotSize, 2));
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

   bool sessOpen = (!InpUseSessionFilter || PA_IsWithinSessionUtc(InpBrokerUtcOffset, InpSessionStartUtc, InpSessionEndUtc));
   SNewsSnapshot news = g_news.Evaluate();
   bool newsBlocked = (news.status == NEWS_BLOCKED_BEFORE || news.status == NEWS_BLOCKED_AFTER);
   bool spreadOk = (InpMaxSpreadPoints <= 0 || spreadPts <= (double)InpMaxSpreadPoints);
   bool dailyStopped = ((InpDailyMaxLossPct > 0.0 && dayPct <= -InpDailyMaxLossPct) ||
                        (InpDailyProfitTargetPct > 0.0 && dayPct >= InpDailyProfitTargetPct));
   bool inCooldown = (g_cooldownUntil > 0 && TimeCurrent() < g_cooldownUntil);

   ulong posTicket = 0;
   ENUM_POSITION_TYPE posType = POSITION_TYPE_BUY;
   double posOpen = 0.0;
   double posProfit = 0.0;
   int posCount = EnforceSingleActivePosition(posTicket, posType, posOpen, posProfit);

   string stateText = "ACTIVE";
   if(dailyStopped)      stateText = "DAILY LIMIT REACHED";
   else if(inCooldown)   stateText = "WHIPSAW COOLDOWN";
   else if(newsBlocked)  stateText = "NEWS BLOCKED";
   else if(!sessOpen)    stateText = "OUTSIDE SESSION";
   else if(!spreadOk)    stateText = "SPREAD TOO WIDE";

   bool canOpenNew = (!dailyStopped && !inCooldown && !newsBlocked && sessOpen && spreadOk);

   if(posCount == 0)
     {
      if(!canOpenNew)
        {
         DeleteAllPending();
         RenderHud(posCount, posType, posProfit, spreadPts, dayPct, sessOpen, news, stateText);
         return;
        }

      double dist = MathMax(GetMinStopDistance(), InpEntryPendingPts * point);
      double targetBuyStop  = ask + dist;
      double targetSellStop = bid - dist;

      double curBsPrice = 0.0;
      ulong bsTicket = FindPendingByType(ORDER_TYPE_BUY_STOP, curBsPrice);
      if(bsTicket == 0)
         PlaceStopOrder(ORDER_TYPE_BUY_STOP, targetBuyStop);
      else if(targetBuyStop < curBsPrice - InpTrailStepPts * point)
         ModifyStopOrder(bsTicket, ORDER_TYPE_BUY_STOP, targetBuyStop);

      double curSsPrice = 0.0;
      ulong ssTicket = FindPendingByType(ORDER_TYPE_SELL_STOP, curSsPrice);
      if(ssTicket == 0)
         PlaceStopOrder(ORDER_TYPE_SELL_STOP, targetSellStop);
      else if(targetSellStop > curSsPrice + InpTrailStepPts * point)
         ModifyStopOrder(ssTicket, ORDER_TYPE_SELL_STOP, targetSellStop);
     }
   else
     {
      // Keep only the single opposing stop order and trail it tightly behind profitable price movement.
      ENUM_ORDER_TYPE sameType = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_BUY_STOP  : ORDER_TYPE_SELL_STOP;
      ENUM_ORDER_TYPE oppType  = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL_STOP : ORDER_TYPE_BUY_STOP;
      DeleteAllPending(sameType);

      double profitPts = (posType == POSITION_TYPE_BUY) ? ((bid - posOpen) / point) : ((posOpen - ask) / point);
      bool allowOppStop = (InpFlipOnLoss || profitPts >= (double)InpFlipTrailDistPts);

      if(!allowOppStop || dailyStopped || newsBlocked)
        {
         DeleteAllPending(oppType);
        }
      else if(spreadOk)
        {
         int activePts = (profitPts >= (double)InpProfitTightTriggerPts) ? InpProfitTightTrailPts : InpFlipTrailDistPts;
         double trailDist = MathMax(GetMinStopDistance(), activePts * point);

         double curOppPrice = 0.0;
         ulong oppTicket = FindPendingByType(oppType, curOppPrice);

         if(posType == POSITION_TYPE_BUY)
           {
            double targetSs = bid - trailDist;
            if(oppTicket == 0)
               PlaceStopOrder(ORDER_TYPE_SELL_STOP, targetSs);
            else if(targetSs > curOppPrice + InpTrailStepPts * point)
               ModifyStopOrder(oppTicket, ORDER_TYPE_SELL_STOP, targetSs);
           }
         else
           {
            double targetBs = ask + trailDist;
            if(oppTicket == 0)
               PlaceStopOrder(ORDER_TYPE_BUY_STOP, targetBs);
            else if(targetBs < curOppPrice - InpTrailStepPts * point)
               ModifyStopOrder(oppTicket, ORDER_TYPE_BUY_STOP, targetBs);
           }
        }
     }

   RenderHud(posCount, posType, posProfit, spreadPts, dayPct, sessOpen, news, stateText);
  }
