#ifndef PRICE_ACTION_XAU_TRADE_MANAGER_MQH
#define PRICE_ACTION_XAU_TRADE_MANAGER_MQH

#include "Types.mqh"
#include "MarketStructure.mqh"
#include "NewsEngine.mqh"

class CTradeManager
  {
private:
   string    m_symbol;
   SEaConfig m_cfg;
   datetime  m_dayStart;
   double    m_dayStartBalance;

   ENUM_ORDER_TYPE_FILLING ResolveFillingMode() const;
   double    NormalizeVolume(const double rawLot) const;
   double    CalculateLotSize(const double entryPrice, const double slPrice, double &outActualRiskPct) const;
   bool      SendOrderWithRetry(MqlTradeRequest &req, MqlTradeResult &res) const;
   bool      ModifyPositionSlTp(const ulong ticket, const double newSl, const double newTp) const;
   bool      ClosePartialPosition(const ulong ticket, const ENUM_POSITION_TYPE posType, const double closeVol) const;
   void      SaveInitialRisk(const ulong ticket, const double riskDist) const;
   double    LoadInitialRisk(const ulong ticket, const double openPrice, const double curSl) const;
   bool      IsPartialDone(const ulong ticket) const;
   void      MarkPartialDone(const ulong ticket) const;
   void      UpdateDailyBaseline();

public:
             CTradeManager();
   void      Init(const string symbol, const SEaConfig &cfg);
   int       CountOpenPositions(const bool currentSymbolOnly) const;
   double    GetDailyPnLPercent();
   bool      IsSpreadAcceptable(double &outSpreadPts) const;
   bool      IsDailyDrawdownExceeded();
   bool      ExecuteSetup(const STradeSetup &setup);
   void      ManageOpenPositions(const CMarketStructure &entryStruct, const CMarketStructure &higherStruct, const CNewsEngine &news);
  };

CTradeManager::CTradeManager()
  {
   m_symbol = "";
   m_dayStart = 0;
   m_dayStartBalance = 0.0;
  }

void CTradeManager::Init(const string symbol, const SEaConfig &cfg)
  {
   m_symbol = symbol;
   m_cfg = cfg;
   UpdateDailyBaseline();
  }

// Match Exness account filling rules automatically so market orders never fail with INVALID_FILL.
ENUM_ORDER_TYPE_FILLING CTradeManager::ResolveFillingMode() const
  {
   long fillFlags = SymbolInfoInteger(m_symbol, SYMBOL_FILLING_MODE);
   if((fillFlags & SYMBOL_FILLING_IOC) == SYMBOL_FILLING_IOC)
      return ORDER_FILLING_IOC;
   if((fillFlags & SYMBOL_FILLING_FOK) == SYMBOL_FILLING_FOK)
      return ORDER_FILLING_FOK;
   return ORDER_FILLING_RETURN;
  }

double CTradeManager::NormalizeVolume(const double rawLot) const
  {
   double minLot  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MAX);
   double stepLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);
   if(stepLot <= 0.0) stepLot = 0.01;

   double clamped = MathMax(minLot, MathMin(maxLot, rawLot));
   double steps = MathFloor((clamped + 1e-9) / stepLot);
   double normalized = steps * stepLot;
   if(normalized < minLot)
      normalized = minLot;
   return NormalizeDouble(normalized, 2);
  }

double CTradeManager::CalculateLotSize(const double entryPrice, const double slPrice, double &outActualRiskPct) const
  {
   outActualRiskPct = 0.0;
   double riskDist = MathAbs(entryPrice - slPrice);
   double tickSize = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickVal  = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickVal <= 0.0)
      tickVal = SymbolInfoDouble(m_symbol, SYMBOL_TRADE_TICK_VALUE);

   double equity = MathMin(AccountInfoDouble(ACCOUNT_BALANCE), AccountInfoDouble(ACCOUNT_EQUITY));
   double lossPerLot = (tickSize > 0.0 && tickVal > 0.0) ? ((riskDist / tickSize) * tickVal) : 0.0;

   double lot = NormalizeVolume(m_cfg.fixedLot);
   if(m_cfg.lotMode == LOT_RISK_PERCENT && lossPerLot > 0.0 && equity > 0.0)
     {
      double riskMoney = equity * (m_cfg.riskPercent / 100.0);
      lot = NormalizeVolume(riskMoney / lossPerLot);
     }

   if(lossPerLot > 0.0 && equity > 0.0)
      outActualRiskPct = ((lossPerLot * lot) / equity) * 100.0;

   return lot;
  }

bool CTradeManager::SendOrderWithRetry(MqlTradeRequest &req, MqlTradeResult &res) const
  {
   for(int attempt = 0; attempt < 3; attempt++)
     {
      ZeroMemory(res);
      if(req.action == TRADE_ACTION_DEAL)
        {
         req.price = (req.type == ORDER_TYPE_BUY)
                     ? SymbolInfoDouble(m_symbol, SYMBOL_ASK)
                     : SymbolInfoDouble(m_symbol, SYMBOL_BID);
        }

      MqlTradeCheckResult check;
      ZeroMemory(check);
      if(!OrderCheck(req, check))
        {
         Print("PriceActionXAU OrderCheck rejected: retcode=", check.retcode, " comment=", check.comment);
         return false;
        }

      bool sent = OrderSend(req, res);
      if(sent && (res.retcode == TRADE_RETCODE_DONE || res.retcode == TRADE_RETCODE_DONE_PARTIAL || res.retcode == TRADE_RETCODE_PLACED))
         return true;

      if(res.retcode == TRADE_RETCODE_REQUOTE || res.retcode == TRADE_RETCODE_PRICE_CHANGED || res.retcode == TRADE_RETCODE_PRICE_OFF)
        {
         Sleep(150);
         continue;
        }

      Print("PriceActionXAU OrderSend failed: retcode=", res.retcode, " comment=", res.comment);
      return false;
     }
   return false;
  }

bool CTradeManager::ModifyPositionSlTp(const ulong ticket, const double newSl, const double newTp) const
  {
   if(!PositionSelectByTicket(ticket))
      return false;

   double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
   int freezePts = (int)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   int stopsPts  = (int)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minDist = (double)MathMax(freezePts, stopsPts) * point;

   ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   double curSl = PositionGetDouble(POSITION_SL);
   double curTp = PositionGetDouble(POSITION_TP);
   double normSl = PA_NormalizePrice(m_symbol, newSl);
   double normTp = PA_NormalizePrice(m_symbol, newTp);

   if(MathAbs(normSl - curSl) < point && MathAbs(normTp - curTp) < point)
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
   req.symbol   = m_symbol;
   req.sl       = normSl;
   req.tp       = normTp;
   req.magic    = m_cfg.magicNumber;

   return SendOrderWithRetry(req, res);
  }

bool CTradeManager::ClosePartialPosition(const ulong ticket, const ENUM_POSITION_TYPE posType, const double closeVol) const
  {
   double minLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   double vol = NormalizeVolume(closeVol);
   if(vol < minLot)
      return false;

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action       = TRADE_ACTION_DEAL;
   req.position     = ticket;
   req.symbol       = m_symbol;
   req.volume       = vol;
   req.type         = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   req.deviation    = (ulong)m_cfg.slippagePoints;
   req.magic        = m_cfg.magicNumber;
   req.type_filling = ResolveFillingMode();
   req.comment      = "PAXAU PartialTP";

   return SendOrderWithRetry(req, res);
  }

void CTradeManager::SaveInitialRisk(const ulong ticket, const double riskDist) const
  {
   string key = "PAXAU_R_" + IntegerToString((long)m_cfg.magicNumber) + "_" + IntegerToString((long)ticket);
   GlobalVariableSet(key, riskDist);
  }

double CTradeManager::LoadInitialRisk(const ulong ticket, const double openPrice, const double curSl) const
  {
   string key = "PAXAU_R_" + IntegerToString((long)m_cfg.magicNumber) + "_" + IntegerToString((long)ticket);
   if(GlobalVariableCheck(key))
     {
      double val = GlobalVariableGet(key);
      if(val > 0.0)
         return val;
     }
   double fallback = (curSl > 0.0) ? MathAbs(openPrice - curSl) : 0.0;
   if(fallback > 0.0)
      SaveInitialRisk(ticket, fallback);
   return fallback;
  }

bool CTradeManager::IsPartialDone(const ulong ticket) const
  {
   string key = "PAXAU_P_" + IntegerToString((long)m_cfg.magicNumber) + "_" + IntegerToString((long)ticket);
   return (GlobalVariableCheck(key) && GlobalVariableGet(key) > 0.5);
  }

void CTradeManager::MarkPartialDone(const ulong ticket) const
  {
   string key = "PAXAU_P_" + IntegerToString((long)m_cfg.magicNumber) + "_" + IntegerToString((long)ticket);
   GlobalVariableSet(key, 1.0);
  }

void CTradeManager::UpdateDailyBaseline()
  {
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0;
   dt.min = 0;
   dt.sec = 0;
   datetime todayStart = StructToTime(dt);

   if(todayStart != m_dayStart || m_dayStartBalance <= 0.0)
     {
      m_dayStart = todayStart;
      m_dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
     }
  }

int CTradeManager::CountOpenPositions(const bool currentSymbolOnly) const
  {
   int count = 0;
   int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magicNumber)
         continue;
      if(currentSymbolOnly && PositionGetString(POSITION_SYMBOL) != m_symbol)
         continue;
      count++;
     }
   return count;
  }

double CTradeManager::GetDailyPnLPercent()
  {
   UpdateDailyBaseline();
   if(m_dayStartBalance <= 0.0)
      return 0.0;

   double realized = 0.0;
   if(HistorySelect(m_dayStart, TimeCurrent() + 60))
     {
      int deals = HistoryDealsTotal();
      for(int i = 0; i < deals; i++)
        {
         ulong dealTicket = HistoryDealGetTicket(i);
         if(dealTicket == 0)
            continue;
         if((ulong)HistoryDealGetInteger(dealTicket, DEAL_MAGIC) != m_cfg.magicNumber)
            continue;
         ENUM_DEAL_ENTRY entryType = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(dealTicket, DEAL_ENTRY);
         if(entryType == DEAL_ENTRY_OUT || entryType == DEAL_ENTRY_INOUT || entryType == DEAL_ENTRY_OUT_BY)
           {
            realized += HistoryDealGetDouble(dealTicket, DEAL_PROFIT)
                      + HistoryDealGetDouble(dealTicket, DEAL_SWAP)
                      + HistoryDealGetDouble(dealTicket, DEAL_COMMISSION);
           }
        }
     }

   double floating = 0.0;
   int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magicNumber)
         continue;
      floating += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }

   return ((realized + floating) / m_dayStartBalance) * 100.0;
  }

bool CTradeManager::IsSpreadAcceptable(double &outSpreadPts) const
  {
   double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
   double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   outSpreadPts = (point > 0.0) ? ((ask - bid) / point) : 0.0;
   if(m_cfg.maxSpreadPoints <= 0.0)
      return true;
   return (outSpreadPts <= m_cfg.maxSpreadPoints);
  }

bool CTradeManager::IsDailyDrawdownExceeded()
  {
   if(m_cfg.dailyMaxLossPct <= 0.0)
      return false;
   return (GetDailyPnLPercent() <= -m_cfg.dailyMaxLossPct);
  }

bool CTradeManager::ExecuteSetup(const STradeSetup &setup)
  {
   if(!setup.valid)
      return false;

   double spreadPts = 0.0;
   if(!IsSpreadAcceptable(spreadPts))
     {
      Print("PriceActionXAU blocked by spread guard: ", DoubleToString(spreadPts, 1), " pts > ", DoubleToString(m_cfg.maxSpreadPoints, 1));
      return false;
     }

   if(IsDailyDrawdownExceeded())
     {
      Print("PriceActionXAU blocked by daily drawdown limit.");
      return false;
     }

   if(CountOpenPositions(true) >= m_cfg.maxOpenTradesSymbol)
      return false;
   if(CountOpenPositions(false) >= m_cfg.maxOpenTradesTotal)
      return false;

   double actualRiskPct = 0.0;
   double lot = CalculateLotSize(setup.entryPrice, setup.stopLoss, actualRiskPct);
   if(m_cfg.lotMode == LOT_RISK_PERCENT && m_cfg.maxActualRiskPct > 0.0 && actualRiskPct > m_cfg.maxActualRiskPct)
     {
      Print("PriceActionXAU skipped: min-lot actual risk ", DoubleToString(actualRiskPct, 2),
            "% exceeds cap ", DoubleToString(m_cfg.maxActualRiskPct, 2), "%");
      return false;
     }

   MqlTradeRequest req;
   MqlTradeResult res;
   ZeroMemory(req);
   req.action       = TRADE_ACTION_DEAL;
   req.symbol       = m_symbol;
   req.volume       = lot;
   req.type         = (setup.direction == TREND_BULL) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   req.sl           = setup.stopLoss;
   req.tp           = setup.takeProfit;
   req.deviation    = (ulong)m_cfg.slippagePoints;
   req.magic        = m_cfg.magicNumber;
   req.type_filling = ResolveFillingMode();
   req.comment      = StringSubstr("PAXAU " + PA_SetupToString(setup.setupType), 0, 31);

   if(!SendOrderWithRetry(req, res))
      return false;

   // Persist initial risk distance against the exact newly opened position ticket.
   double riskDist = MathAbs(res.price - setup.stopLoss);
   if(riskDist <= 0.0)
      riskDist = MathAbs(setup.entryPrice - setup.stopLoss);

   bool savedTicket = false;
   if(res.order > 0 && PositionSelectByTicket(res.order))
     {
      SaveInitialRisk(res.order, riskDist);
      savedTicket = true;
     }

   if(!savedTicket)
     {
      int total = PositionsTotal();
      for(int i = total - 1; i >= 0; i--)
        {
         ulong posTicket = PositionGetTicket(i);
         if(posTicket == 0 || !PositionSelectByTicket(posTicket))
            continue;
         if(PositionGetString(POSITION_SYMBOL) == m_symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == m_cfg.magicNumber)
           {
            string key = "PAXAU_R_" + IntegerToString((long)m_cfg.magicNumber) + "_" + IntegerToString((long)posTicket);
            if(!GlobalVariableCheck(key))
              {
               SaveInitialRisk(posTicket, riskDist);
               break;
              }
           }
        }
     }

   Print("PriceActionXAU Opened ", (setup.direction == TREND_BULL ? "BUY" : "SELL"),
         " lot=", DoubleToString(lot, 2),
         " price=", DoubleToString(res.price, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
         " SL=", DoubleToString(setup.stopLoss, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
         " TP=", DoubleToString(setup.takeProfit, (int)SymbolInfoInteger(m_symbol, SYMBOL_DIGITS)),
         " RR=1:", DoubleToString(setup.rrRatio, 2),
         " | ", setup.summary);
   return true;
  }

void CTradeManager::ManageOpenPositions(const CMarketStructure &entryStruct, const CMarketStructure &higherStruct, const CNewsEngine &news)
  {
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_symbol, m_cfg.entryTf, 0, 30, rates);
   double avgRange = (copied >= 15) ? PA_AvgCandleRange(rates, 1, 20) : 0.0;
   double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   double minLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_MIN);
   double stepLot = SymbolInfoDouble(m_symbol, SYMBOL_VOLUME_STEP);

   string newsReason = "";
   bool newsProtect = news.ShouldProtectPositions(newsReason);

   int total = PositionsTotal();
   for(int i = total - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetString(POSITION_SYMBOL) != m_symbol)
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != m_cfg.magicNumber)
         continue;

      ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      ENUM_TREND_DIR posDir = (posType == POSITION_TYPE_BUY) ? TREND_BULL : TREND_BEAR;
      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double curPrice  = PositionGetDouble(POSITION_PRICE_CURRENT);
      double curSl     = PositionGetDouble(POSITION_SL);
      double curTp     = PositionGetDouble(POSITION_TP);
      double curVol    = PositionGetDouble(POSITION_VOLUME);

      double initialRisk = LoadInitialRisk(ticket, openPrice, curSl);
      if(initialRisk <= point * 5.0)
         continue;

      double profitDist = (posType == POSITION_TYPE_BUY) ? (curPrice - openPrice) : (openPrice - curPrice);
      double currentRR  = profitDist / initialRisk;
      double desiredSl  = curSl;

      // Partial TP closes a configured slice once price hits partialTpRR and moves SL to breakeven.
      if(m_cfg.usePartialTp && !IsPartialDone(ticket) && currentRR >= m_cfg.partialTpRR)
        {
         double rawClose = curVol * (m_cfg.partialClosePct / 100.0);
         double closeVol = NormalizeVolume(rawClose);
         double remainVol = NormalizeVolume(curVol - closeVol);

         if(closeVol >= minLot && remainVol >= minLot && stepLot > 0.0)
           {
            if(ClosePartialPosition(ticket, posType, closeVol))
              {
               MarkPartialDone(ticket);
               double beLock = m_cfg.breakevenLockPoints * point;
               double bePrice = (posType == POSITION_TYPE_BUY) ? (openPrice + beLock) : (openPrice - beLock);
               if((posType == POSITION_TYPE_BUY && (desiredSl <= 0.0 || bePrice > desiredSl)) ||
                  (posType == POSITION_TYPE_SELL && (desiredSl <= 0.0 || bePrice < desiredSl)))
                  desiredSl = bePrice;
              }
           }
         else
            MarkPartialDone(ticket);
        }

      // Breakeven protection once price hits trigger R:R or before High-Impact news when in profit.
      bool hitBeTrigger = (m_cfg.useBreakeven && currentRR >= m_cfg.breakevenTriggerRR);
      bool hitNewsGuard = (newsProtect && currentRR >= 0.45);
      if(hitBeTrigger || hitNewsGuard)
        {
         double beLock = m_cfg.breakevenLockPoints * point;
         double bePrice = (posType == POSITION_TYPE_BUY) ? (openPrice + beLock) : (openPrice - beLock);
         if((posType == POSITION_TYPE_BUY && (desiredSl <= 0.0 || bePrice > desiredSl)) ||
            (posType == POSITION_TYPE_SELL && (desiredSl <= 0.0 || bePrice < desiredSl)))
            desiredSl = bePrice;
        }

      // Step-lock secures a fraction of R before a slower H1 HL/LH swing pivot confirms.
      if(m_cfg.stepLockTriggerRR > 0.0 && m_cfg.stepLockProfitRR > 0.0 && currentRR >= m_cfg.stepLockTriggerRR)
        {
         double lockDist = initialRisk * m_cfg.stepLockProfitRR;
         double stepSl = (posType == POSITION_TYPE_BUY) ? (openPrice + lockDist) : (openPrice - lockDist);
         if((posType == POSITION_TYPE_BUY && stepSl < curPrice && (desiredSl <= 0.0 || stepSl > desiredSl)) ||
            (posType == POSITION_TYPE_SELL && stepSl > curPrice && (desiredSl <= 0.0 || stepSl < desiredSl)))
            desiredSl = stepSl;
        }

      // Pure Price Action trailing moves SL behind newly confirmed HL (buy) or LH (sell).
      if(m_cfg.useStructureTrailing && currentRR >= 1.0 && avgRange > 0.0)
        {
         double swingRef = entryStruct.GetProtectedSwingForTrailing(posDir);
         if(swingRef <= 0.0)
            swingRef = higherStruct.GetProtectedSwingForTrailing(posDir);

         if(swingRef > 0.0)
           {
            double trailBuf = avgRange * m_cfg.trailingBufferFactor;
            if(posType == POSITION_TYPE_BUY)
              {
               double candidateSl = swingRef - trailBuf;
               if(candidateSl > openPrice && candidateSl < curPrice - avgRange * 0.25 && (desiredSl <= 0.0 || candidateSl > desiredSl))
                  desiredSl = candidateSl;
              }
            else
              {
               double candidateSl = swingRef + trailBuf;
               if(candidateSl < openPrice && candidateSl > curPrice + avgRange * 0.25 && (desiredSl <= 0.0 || candidateSl < desiredSl))
                  desiredSl = candidateSl;
              }
           }
        }

      if(desiredSl > 0.0 && MathAbs(desiredSl - curSl) >= point * 5.0)
         ModifyPositionSlTp(ticket, desiredSl, curTp);
     }
  }

#endif
