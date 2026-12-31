#ifndef PRICE_ACTION_XAU_COMMON_EXEC_MQH
#define PRICE_ACTION_XAU_COMMON_EXEC_MQH

#include "Types.mqh"
#include "NewsEngine.mqh"

// Normalize gold to $0.10/pip across 2-digit and 3-digit brokers.
double CE_GetPipSize(const string symbol)
  {
   if(PA_IsGoldSymbol(symbol))
      return 0.10;

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   return (digits == 3 || digits == 5) ? (point * 10.0) : point;
  }

double CE_GetSpreadPips(const string symbol)
  {
   double pip = CE_GetPipSize(symbol);
   if(pip <= 0.0)
      return 0.0;
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   return (ask - bid) / pip;
  }

double CE_GetMinStopDistance(const string symbol)
  {
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   int stopsPts  = (int)SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
   int freezePts = (int)SymbolInfoInteger(symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   double spread = SymbolInfoDouble(symbol, SYMBOL_ASK) - SymbolInfoDouble(symbol, SYMBOL_BID);
   return MathMax((double)MathMax(stopsPts, freezePts) * point, spread * 1.5) + 10.0 * point;
  }

ENUM_ORDER_TYPE_FILLING CE_ResolveFillingMode(const string symbol)
  {
   long fillFlags = SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);
   if((fillFlags & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;
   if((fillFlags & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;
   return ORDER_FILLING_RETURN;
  }

double CE_NormalizeLot(const string symbol, const double rawLot)
  {
   double minLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
   if(stepLot <= 0.0)
      stepLot = 0.01;

   double clamped = MathMax(minLot, MathMin(maxLot, rawLot));
   double steps = MathFloor((clamped + 1e-9) / stepLot);
   double norm = MathMax(minLot, steps * stepLot);
   return NormalizeDouble(norm, 2);
  }

// Returns 0.0 when min-lot clamping pushes actual risk past maxActualRiskPct.
double CE_CalculateLotSize(const string symbol,
                           const ENUM_LOT_MODE lotMode,
                           const double fixedLot,
                           const double riskPct,
                           const double maxActualRiskPct,
                           const double slDistPrice,
                           double &outActualRiskPct)
  {
   outActualRiskPct = 0.0;
   double tickSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickVal  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickVal <= 0.0)
      tickVal = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);

   double equity = MathMin(AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoDouble(ACCOUNT_EQUITY));

   if(lotMode == LOT_FIXED || slDistPrice <= 0.0 || tickSize <= 0.0 || tickVal <= 0.0 || equity <= 0.0)
     {
      double fLot = CE_NormalizeLot(symbol, fixedLot);
      if(slDistPrice > 0.0 && tickSize > 0.0 && tickVal > 0.0 && equity > 0.0)
         outActualRiskPct = (((slDistPrice / tickSize) * tickVal * fLot) / equity) * 100.0;
      return fLot;
     }

   double lossPerLot = (slDistPrice / tickSize) * tickVal;
   if(lossPerLot <= 0.0)
      return CE_NormalizeLot(symbol, fixedLot);

   double riskMoney = equity * (riskPct / 100.0);
   double lot = CE_NormalizeLot(symbol, riskMoney / lossPerLot);
   outActualRiskPct = ((lot * lossPerLot) / equity) * 100.0;

   if(maxActualRiskPct > 0.0 && outActualRiskPct > maxActualRiskPct)
      return 0.0;

   return lot;
  }

bool CE_SendRequest(MqlTradeRequest &req, MqlTradeResult &res)
  {
   ZeroMemory(res);
   MqlTradeCheckResult check;
   ZeroMemory(check);
   if(!OrderCheck(req, check))
     {
      Print("CE OrderCheck rejected: action=", req.action, " retcode=", check.retcode, " comment=", check.comment);
      return false;
     }

   bool ok = OrderSend(req, res);
   if(ok && (res.retcode == TRADE_RETCODE_DONE ||
             res.retcode == TRADE_RETCODE_PLACED ||
             res.retcode == TRADE_RETCODE_DONE_PARTIAL))
      return true;

   if(res.retcode != TRADE_RETCODE_REQUOTE &&
      res.retcode != TRADE_RETCODE_PRICE_CHANGED &&
      res.retcode != TRADE_RETCODE_PRICE_OFF)
      Print("CE OrderSend failed: retcode=", res.retcode, " comment=", res.comment);

   return false;
  }

bool CE_OpenMarket(const string symbol,
                   const ulong magic,
                   const int slippagePts,
                   const ENUM_TREND_DIR dir,
                   const double lot,
                   const double sl,
                   const double tp,
                   const string comment,
                   ulong &outTicket)
  {
   outTicket = 0;
   if(lot <= 0.0 || (dir != TREND_BULL && dir != TREND_BEAR))
      return false;

   double minStopDist = CE_GetMinStopDistance(symbol);
   double normSl = (sl > 0.0) ? PA_NormalizePrice(symbol, sl) : 0.0;
   double normTp = (tp > 0.0) ? PA_NormalizePrice(symbol, tp) : 0.0;

   for(int attempt = 0; attempt < 3; attempt++)
     {
      double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
      double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
      double price = (dir == TREND_BULL) ? ask : bid;

      if(dir == TREND_BULL)
        {
         if(normSl > 0.0 && normSl >= bid - minStopDist)
            return false;
         if(normTp > 0.0 && normTp <= ask + minStopDist)
            return false;
        }
      else
        {
         if(normSl > 0.0 && normSl <= ask + minStopDist)
            return false;
         if(normTp > 0.0 && normTp >= bid - minStopDist)
            return false;
        }

      MqlTradeRequest req;
      MqlTradeResult res;
      ZeroMemory(req);
      req.action       = TRADE_ACTION_DEAL;
      req.symbol       = symbol;
      req.volume       = lot;
      req.type         = (dir == TREND_BULL) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      req.price        = price;
      req.sl           = normSl;
      req.tp           = normTp;
      req.deviation    = (ulong)MathMax(5, slippagePts);
      req.magic        = magic;
      req.type_filling = CE_ResolveFillingMode(symbol);
      req.comment      = comment;

      if(CE_SendRequest(req, res))
        {
         outTicket = (res.order > 0) ? res.order : res.deal;
         return true;
        }

      if(res.retcode != TRADE_RETCODE_REQUOTE &&
         res.retcode != TRADE_RETCODE_PRICE_CHANGED &&
         res.retcode != TRADE_RETCODE_PRICE_OFF)
         return false;
     }

   return false;
  }

bool CE_PlaceLimit(const string symbol,
                   const ulong magic,
                   const ENUM_TREND_DIR dir,
                   const double lot,
                   const double limitPrice,
                   const double sl,
                   const double tp,
                   const datetime expiryTime,
                   const string comment,
                   ulong &outTicket)
  {
   outTicket = 0;
   if(lot <= 0.0 || (dir != TREND_BULL && dir != TREND_BEAR))
      return false;

   double minStopDist = CE_GetMinStopDistance(symbol);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double normEntry = PA_NormalizePrice(symbol, limitPrice);
   double normSl = (sl > 0.0) ? PA_NormalizePrice(symbol, sl) : 0.0;
   double normTp = (tp > 0.0) ? PA_NormalizePrice(symbol, tp) : 0.0;

   if(dir == TREND_BULL)
     {
      if(normEntry >= ask - minStopDist)
         return false;
      if(normSl > 0.0 && normSl >= normEntry - minStopDist)
         return false;
      if(normTp > 0.0 && normTp <= normEntry + minStopDist)
         return false;
     }
   else
     {
      if(normEntry <= bid + minStopDist)
         return false;
      if(normSl > 0.0 && normSl <= normEntry + minStopDist)
         return false;
      if(normTp > 0.0 && normTp >= normEntry - minStopDist)
         return false;
     }

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action       = TRADE_ACTION_PENDING;
   req.symbol       = symbol;
   req.volume       = lot;
   req.type         = (dir == TREND_BULL) ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_SELL_LIMIT;
   req.price        = normEntry;
   req.sl           = normSl;
   req.tp           = normTp;
   req.magic        = magic;
   req.type_filling = CE_ResolveFillingMode(symbol);
   req.comment      = comment;

   if(expiryTime > TimeCurrent() + 60)
     {
      req.type_time  = ORDER_TIME_SPECIFIED;
      req.expiration = expiryTime;
     }
   else
     {
      req.type_time  = ORDER_TIME_GTC;
     }

   if(CE_SendRequest(req, res))
     {
      outTicket = res.order;
      return true;
     }

   return false;
  }

bool CE_ModifyPositionSlTp(const string symbol,
                           const ulong magic,
                           const ulong ticket,
                           const double newSl,
                           const double newTp)
  {
   if(!PositionSelectByTicket(ticket))
      return false;

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   double curSl = PositionGetDouble(POSITION_SL);
   double curTp = PositionGetDouble(POSITION_TP);
   double normSl = (newSl > 0.0) ? PA_NormalizePrice(symbol, newSl) : 0.0;
   double normTp = (newTp > 0.0) ? PA_NormalizePrice(symbol, newTp) : 0.0;

   if(MathAbs(normSl - curSl) < point && MathAbs(normTp - curTp) < point)
      return false;

   ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   double minStopDist = CE_GetMinStopDistance(symbol);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);

   if(posType == POSITION_TYPE_BUY)
     {
      if(normSl > 0.0 && normSl >= bid - minStopDist)
         return false;
      if(normTp > 0.0 && normTp <= ask + minStopDist)
         return false;
     }
   else
     {
      if(normSl > 0.0 && normSl <= ask + minStopDist)
         return false;
      if(normTp > 0.0 && normTp >= bid - minStopDist)
         return false;
     }

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action   = TRADE_ACTION_SLTP;
   req.position = ticket;
   req.symbol   = symbol;
   req.magic    = magic;
   req.sl       = normSl;
   req.tp       = normTp;
   return CE_SendRequest(req, res);
  }

bool CE_ClosePosition(const string symbol,
                      const ulong magic,
                      const int slippagePts,
                      const ulong ticket,
                      const string comment)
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
      req.symbol       = symbol;
      req.volume       = vol;
      req.type         = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
      req.price        = (posType == POSITION_TYPE_BUY)
                         ? SymbolInfoDouble(symbol, SYMBOL_BID)
                         : SymbolInfoDouble(symbol, SYMBOL_ASK);
      req.deviation    = (ulong)MathMax(5, slippagePts);
      req.magic        = magic;
      req.type_filling = CE_ResolveFillingMode(symbol);
      req.comment      = comment;

      if(CE_SendRequest(req, res))
         return true;

      if(res.retcode != TRADE_RETCODE_REQUOTE &&
         res.retcode != TRADE_RETCODE_PRICE_CHANGED &&
         res.retcode != TRADE_RETCODE_PRICE_OFF)
         return false;
     }

   return false;
  }

bool CE_DeletePending(const string symbol, const ulong magic, const ulong ticket)
  {
   if(!OrderSelect(ticket))
      return false;
   // Skip orders already transitioning state to avoid invalid request logs.
   if((ENUM_ORDER_STATE)OrderGetInteger(ORDER_STATE) != ORDER_STATE_PLACED)
      return false;

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   double spread = ask - bid;
   int freezePts = (int)SymbolInfoInteger(symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   ENUM_ORDER_TYPE oType = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
   double curPrice = OrderGetDouble(ORDER_PRICE_OPEN);
   double marketPrice = (oType == ORDER_TYPE_BUY_LIMIT || oType == ORDER_TYPE_BUY_STOP) ? ask : bid;

   if(MathAbs(curPrice - marketPrice) <= MathMax((double)freezePts * point, spread * 1.5))
      return false;

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action = TRADE_ACTION_REMOVE;
   req.order  = ticket;
   req.symbol = symbol;
   req.magic  = magic;
   return CE_SendRequest(req, res);
  }

void CE_DeleteAllPending(const string symbol, const ulong magic)
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || !OrderSelect(ticket))
         continue;
      if(OrderGetString(ORDER_SYMBOL) != symbol)
         continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != magic)
         continue;
      CE_DeletePending(symbol, magic, ticket);
     }
  }

void CE_CloseAllPositions(const string symbol, const ulong magic, const int slippagePts, const string comment)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != magic)
         continue;
      CE_ClosePosition(symbol, magic, slippagePts, ticket, comment);
     }
  }

int CE_CountPositions(const string symbol, const ulong magic)
  {
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) == symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC) == magic)
         count++;
     }
   return count;
  }

int CE_CountPendings(const string symbol, const ulong magic)
  {
   int count = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0 || !OrderSelect(ticket))
         continue;
      if(OrderGetString(ORDER_SYMBOL) == symbol &&
         (ulong)OrderGetInteger(ORDER_MAGIC) == magic)
         count++;
     }
   return count;
  }

datetime CE_GetUtcNow(const int brokerUtcOffsetFallback)
  {
   if(MQLInfoInteger(MQL_TESTER))
      return (datetime)(TimeCurrent() - brokerUtcOffsetFallback * 3600);
   return TimeGMT();
  }

int CE_GetUtcDayKey(const datetime utcTime)
  {
   return (int)((long)utcTime / 86400);
  }

datetime CE_GetUtcDayStartServer(const datetime utcNow, const int brokerUtcOffsetFallback)
  {
   long dayStartUtc = ((long)utcNow / 86400) * 86400;
   return (datetime)(dayStartUtc + brokerUtcOffsetFallback * 3600);
  }

int CE_CountTodayEntries(const string symbol, const ulong magic, const datetime dayStartServer)
  {
   if(!HistorySelect(dayStartServer, TimeCurrent() + 60))
      return 0;

   int count = 0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0)
         continue;
      if(HistoryDealGetString(deal, DEAL_SYMBOL) != symbol)
         continue;
      if((ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != magic)
         continue;
      if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY) == DEAL_ENTRY_IN)
         count++;
     }
   return count;
  }

double CE_ComputeDailyPnlPct(const ulong magic, const datetime dayStartServer, const double dayStartBalance)
  {
   if(dayStartBalance <= 0.0)
      return 0.0;

   double realized = 0.0;
   if(HistorySelect(dayStartServer, TimeCurrent() + 60))
     {
      int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++)
        {
         ulong deal = HistoryDealGetTicket(i);
         if(deal == 0 || (ulong)HistoryDealGetInteger(deal, DEAL_MAGIC) != magic)
            continue;
         ENUM_DEAL_ENTRY entryType = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(deal, DEAL_ENTRY);
         if(entryType == DEAL_ENTRY_OUT || entryType == DEAL_ENTRY_OUT_BY || entryType == DEAL_ENTRY_INOUT)
           {
            realized += HistoryDealGetDouble(deal, DEAL_PROFIT)
                      + HistoryDealGetDouble(deal, DEAL_SWAP)
                      + HistoryDealGetDouble(deal, DEAL_COMMISSION);
           }
        }
     }

   double floating = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != magic)
         continue;
      floating += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }

   return ((realized + floating) / dayStartBalance) * 100.0;
  }

void CE_BuildNewsConfig(SEaConfig &cfg,
                        const bool useNewsFilter,
                        const bool filterMed,
                        const int beforeHigh,
                        const int afterHigh,
                        const int beforeMed,
                        const int afterMed,
                        const bool protectBefore,
                        const int protectMin,
                        const bool useFfWeb,
                        const bool useInvCsv,
                        const bool useMt5Cal,
                        const int refreshMin,
                        const string csvPath,
                        const int brokerUtcOffset)
  {
   ZeroMemory(cfg);
   cfg.useNewsFilter           = useNewsFilter;
   cfg.filterMediumImpact      = filterMed;
   cfg.newsMinutesBeforeHigh   = beforeHigh;
   cfg.newsMinutesAfterHigh    = afterHigh;
   cfg.newsMinutesBeforeMed    = beforeMed;
   cfg.newsMinutesAfterMed     = afterMed;
   cfg.postNewsOpportunityMins = 30;
   cfg.protectBeforeHighNews   = protectBefore;
   cfg.protectMinutesBefore    = protectMin;
   cfg.useForexFactoryWeb      = useFfWeb;
   cfg.useInvestingCsv         = useInvCsv;
   cfg.useMt5Calendar          = useMt5Cal;
   cfg.newsRefreshMinutes      = refreshMin;
   cfg.unifiedCsvPath          = csvPath;
   cfg.brokerUtcOffsetFallback = brokerUtcOffset;
  }

void CE_ProtectPositionsBeforeNews(const string symbol, const ulong magic, const double lockPips)
  {
   double pip = CE_GetPipSize(symbol);
   double lockDist = MathMax(0.0, lockPips) * pip;
   double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != magic)
         continue;

      ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double curSl = PositionGetDouble(POSITION_SL);
      double curTp = PositionGetDouble(POSITION_TP);

      if(posType == POSITION_TYPE_BUY && bid > openPrice + lockDist)
        {
         double targetSl = PA_NormalizePrice(symbol, openPrice + lockDist);
         if(curSl < targetSl)
            CE_ModifyPositionSlTp(symbol, magic, ticket, targetSl, curTp);
        }
      else if(posType == POSITION_TYPE_SELL && ask < openPrice - lockDist)
        {
         double targetSl = PA_NormalizePrice(symbol, openPrice - lockDist);
         if(curSl <= 0.0 || curSl > targetSl)
            CE_ModifyPositionSlTp(symbol, magic, ticket, targetSl, curTp);
        }
     }
  }

void CE_LogJournal(const bool enabled,
                   const string csvPath,
                   const string eaTag,
                   const string symbol,
                   const string dirStr,
                   const string setupTag,
                   const double entryPrice,
                   const double sl,
                   const double tp,
                   const double lot,
                   const double rr,
                   const string note)
  {
   if(!enabled || csvPath == "")
      return;

   int handle = FileOpen(csvPath, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(handle == INVALID_HANDLE)
      return;

   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   if(FileSize(handle) == 0)
      FileWriteString(handle, "time_server;ea;symbol;dir;setup;entry;sl;tp;lot;rr;note\r\n");

   FileSeek(handle, 0, SEEK_END);
   string row = TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS) + ";" +
                eaTag + ";" +
                symbol + ";" +
                dirStr + ";" +
                setupTag + ";" +
                DoubleToString(entryPrice, digits) + ";" +
                DoubleToString(sl, digits) + ";" +
                DoubleToString(tp, digits) + ";" +
                DoubleToString(lot, 2) + ";" +
                DoubleToString(rr, 2) + ";" +
                note + "\r\n";
   FileWriteString(handle, row);
   FileClose(handle);
  }

void CE_ClearObjects(const string prefix)
  {
   ObjectsDeleteAll(0, prefix);
  }

// Verified WCAG AA palette: bg #14181E, border #404A58, primary #EBF0F5.
void CE_DrawHud(const string prefix,
                const string title,
                const string l1,
                const string l2,
                const string l3,
                const string l4,
                const string l5,
                const string l6,
                const color c1,
                const color c2,
                const color c3,
                const color c4,
                const color c5,
                const color c6)
  {
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
      return;

   string bgName = prefix + "HUD_BG";
   if(ObjectFind(0, bgName) < 0)
     {
      ObjectCreate(0, bgName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, bgName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, bgName, OBJPROP_XDISTANCE, 12);
      ObjectSetInteger(0, bgName, OBJPROP_YDISTANCE, 24);
      ObjectSetInteger(0, bgName, OBJPROP_XSIZE, 330);
      ObjectSetInteger(0, bgName, OBJPROP_YSIZE, 146);
      ObjectSetInteger(0, bgName, OBJPROP_BGCOLOR, C'20,24,30');
      ObjectSetInteger(0, bgName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, bgName, OBJPROP_COLOR, C'64,74,88');
      ObjectSetInteger(0, bgName, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, bgName, OBJPROP_HIDDEN, true);
     }

   string lines[7];
   color colors[7];
   lines[0] = title; colors[0] = C'235,240,245';
   lines[1] = l1;    colors[1] = c1;
   lines[2] = l2;    colors[2] = c2;
   lines[3] = l3;    colors[3] = c3;
   lines[4] = l4;    colors[4] = c4;
   lines[5] = l5;    colors[5] = c5;
   lines[6] = l6;    colors[6] = c6;

   for(int i = 0; i < 7; i++)
     {
      string nm = prefix + "HUD_L" + IntegerToString(i);
      if(ObjectFind(0, nm) < 0)
        {
         ObjectCreate(0, nm, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, nm, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, nm, OBJPROP_XDISTANCE, 22);
         ObjectSetInteger(0, nm, OBJPROP_YDISTANCE, 34 + i * 18);
         ObjectSetInteger(0, nm, OBJPROP_FONTSIZE, (i == 0) ? 9 : 8);
         ObjectSetString(0, nm, OBJPROP_FONT, "Consolas");
         ObjectSetInteger(0, nm, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, nm, OBJPROP_HIDDEN, true);
        }
      ObjectSetString(0, nm, OBJPROP_TEXT, lines[i]);
      ObjectSetInteger(0, nm, OBJPROP_COLOR, colors[i]);
     }
  }

// Simple True Range mean over series-indexed rates[] starting at shift.
double CE_CalcATR(const MqlRates &rates[], const int shift, const int period)
  {
   int total = ArraySize(rates);
   if(period <= 0 || shift < 0 || shift + period >= total)
      return 0.0;

   double sum = 0.0;
   for(int i = shift; i < shift + period; i++)
     {
      double highLow = rates[i].high - rates[i].low;
      double highPrev = MathAbs(rates[i].high - rates[i + 1].close);
      double lowPrev = MathAbs(rates[i].low - rates[i + 1].close);
      sum += MathMax(highLow, MathMax(highPrev, lowPrev));
     }
   return sum / (double)period;
  }

// Seed SMA on oldest available window, then step EMA forward to shift.
double CE_CalcEMA(const MqlRates &rates[], const int shift, const int period)
  {
   int total = ArraySize(rates);
   if(period <= 0 || shift < 0 || shift + period >= total)
      return 0.0;

   int seedEnd = MathMin(total - 1, shift + period * 3 - 1);
   int seedStart = seedEnd - period + 1;
   if(seedStart < shift)
      seedStart = shift;

   double sma = 0.0;
   int count = 0;
   for(int i = seedEnd; i >= seedStart; i--)
     {
      sma += rates[i].close;
      count++;
     }
   if(count == 0)
      return 0.0;

   double ema = sma / (double)count;
   double mult = 2.0 / ((double)period + 1.0);
   for(int i = seedStart - 1; i >= shift; i--)
      ema = (rates[i].close - ema) * mult + ema;

   return ema;
  }

// Wilder-smoothed RSI computed chronologically down to shift.
double CE_CalcRSI(const MqlRates &rates[], const int shift, const int period)
  {
   int total = ArraySize(rates);
   if(period <= 1 || shift < 0 || shift + period + 1 >= total)
      return 50.0;

   int startBar = MathMin(total - 2, shift + period * 4);
   if(startBar < shift + period)
      startBar = shift + period;

   double avgGain = 0.0;
   double avgLoss = 0.0;
   for(int i = startBar; i > startBar - period; i--)
     {
      double diff = rates[i].close - rates[i + 1].close;
      if(diff > 0.0)
         avgGain += diff;
      else
         avgLoss += -diff;
     }
   avgGain /= (double)period;
   avgLoss /= (double)period;

   for(int i = startBar - period; i >= shift; i--)
     {
      double diff = rates[i].close - rates[i + 1].close;
      double gain = (diff > 0.0) ? diff : 0.0;
      double loss = (diff < 0.0) ? -diff : 0.0;
      avgGain = (avgGain * (double)(period - 1) + gain) / (double)period;
      avgLoss = (avgLoss * (double)(period - 1) + loss) / (double)period;
     }

   if(avgLoss <= 1e-12)
      return 100.0;
   double rs = avgGain / avgLoss;
   return 100.0 - (100.0 / (1.0 + rs));
  }

bool CE_CalcDonchian(const MqlRates &rates[], const int startShift, const int period, double &outHigh, double &outLow)
  {
   int total = ArraySize(rates);
   if(period <= 0 || startShift < 0 || startShift + period > total)
      return false;

   outHigh = rates[startShift].high;
   outLow = rates[startShift].low;
   for(int i = startShift + 1; i < startShift + period; i++)
     {
      if(rates[i].high > outHigh)
         outHigh = rates[i].high;
      if(rates[i].low < outLow)
         outLow = rates[i].low;
     }
   return (outHigh > outLow);
  }

#endif
