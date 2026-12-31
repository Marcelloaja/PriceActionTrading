#ifndef PRICE_ACTION_XAU_SIGNAL_ENGINE_MQH
#define PRICE_ACTION_XAU_SIGNAL_ENGINE_MQH

#include "Types.mqh"
#include "MarketStructure.mqh"
#include "SnrEngine.mqh"
#include "AdvanceSnr.mqh"
#include "FakeoutEngine.mqh"
#include "TrendlineEngine.mqh"
#include "NewsEngine.mqh"

class CSignalEngine
  {
private:
   string    m_symbol;
   SEaConfig m_cfg;

   bool      HasReversalConfirmation(const ENUM_TREND_DIR dir, const MqlRates &rates[], const double avgRange, bool &isEngulf, bool &isPin) const;
   bool      IsCloseNearZone(const ENUM_TREND_DIR dir, const double barClose, const double zLow, const double zHigh, const double avgRange) const;
   bool      IsCounterImpulseTrap(const ENUM_TREND_DIR dir, const MqlRates &rates[], const SStructureSnapshot &entryH1, const double avgRange) const;
   bool      BuildRiskReward(const ENUM_TREND_DIR dir, const double slAnchor, const double avgRange, const MqlRates &rates[], const SStructureSnapshot &entryH1, const CSnrEngine &snr, const double zLow, const double zHigh, double &outEntry, double &outSl, double &outTp, double &outRR, double &outLimitPrice) const;
   bool      CheckTrendPermission(const ENUM_TREND_DIR dir, const SStructureSnapshot &macroSnap, const SStructureSnapshot &structSnap, const bool atKeyLevel, bool &isCounterTrend) const;

public:
             CSignalEngine();
   void      Init(const string symbol, const SEaConfig &cfg);
   bool      Evaluate(const SStructureSnapshot &macroD1,
                      const SStructureSnapshot &structH4,
                      const SStructureSnapshot &entryH1,
                      const CSnrEngine &snr,
                      const CAdvanceSnr &advSnr,
                      const CFakeoutEngine &fakeout,
                      const CTrendlineEngine &trendline,
                      const SNewsSnapshot &news,
                      STradeSetup &outSetup) const;
  };

CSignalEngine::CSignalEngine()
  {
   m_symbol = "";
  }

void CSignalEngine::Init(const string symbol, const SEaConfig &cfg)
  {
   m_symbol = symbol;
   m_cfg = cfg;
  }

bool CSignalEngine::HasReversalConfirmation(const ENUM_TREND_DIR dir, const MqlRates &rates[], const double avgRange, bool &isEngulf, bool &isPin) const
  {
   isEngulf = false;
   isPin = false;
   int oppShift = -1;

   double range = PA_Range(rates[1]);
   if(range <= 0.0)
      return false;

   // Reject oversized climax/exhaustion candles that force wide stops and chase late moves.
   if(avgRange > 0.0 && range > avgRange * 2.15)
      return false;

   if(dir == TREND_BULL)
     {
      if(!PA_IsBullish(rates[1]))
         return false;
      double closePos = (rates[1].close - rates[1].low) / range;
      if(closePos < 0.55)
         return false;
      isEngulf = PA_IsBullishEngulfingMulti(rates, 1, m_cfg.maxEngulfBars, oppShift);
      isPin    = PA_IsBullishPinBar(rates[1], avgRange);
      return (isEngulf || isPin);
     }
   if(dir == TREND_BEAR)
     {
      if(!PA_IsBearish(rates[1]))
         return false;
      double closePos = (rates[1].high - rates[1].close) / range;
      if(closePos < 0.55)
         return false;
      isEngulf = PA_IsBearishEngulfingMulti(rates, 1, m_cfg.maxEngulfBars, oppShift);
      isPin    = PA_IsBearishPinBar(rates[1], avgRange);
      return (isEngulf || isPin);
     }
   return false;
  }

// Prevent chasing moves that already closed far away from the SNR or Base zone.
bool CSignalEngine::IsCloseNearZone(const ENUM_TREND_DIR dir, const double barClose, const double zLow, const double zHigh, const double avgRange) const
  {
   double maxAway = avgRange * 1.05;
   if(dir == TREND_BULL)
      return (barClose >= zLow && (barClose - zHigh) <= maxAway);
   if(dir == TREND_BEAR)
      return (barClose <= zHigh && (zLow - barClose) <= maxAway);
   return false;
  }

// Block entries directly against a screaming opposing H1 impulsive breakout wave.
bool CSignalEngine::IsCounterImpulseTrap(const ENUM_TREND_DIR dir, const MqlRates &rates[], const SStructureSnapshot &entryH1, const double avgRange) const
  {
   if(ArraySize(rates) < 8 || avgRange <= 0.0)
      return false;

   if(dir == TREND_BEAR)
     {
      double rally3 = rates[2].close - rates[5].open;
      int bullBars = 0;
      for(int k = 2; k <= 5; k++)
         if(PA_IsBullish(rates[k])) bullBars++;

      bool strongH1Rally = (rally3 >= avgRange * 2.6 && bullBars >= 3);
      bool h1BullBreak = (entryH1.trend == TREND_BULL && entryH1.hasRecentBos);
      if(strongH1Rally && (h1BullBreak || rates[1].close > rates[2].low))
         return true;
     }
   else if(dir == TREND_BULL)
     {
      double drop3 = rates[5].open - rates[2].close;
      int bearBars = 0;
      for(int k = 2; k <= 5; k++)
         if(PA_IsBearish(rates[k])) bearBars++;

      bool strongH1Drop = (drop3 >= avgRange * 2.6 && bearBars >= 3);
      bool h1BearBreak = (entryH1.trend == TREND_BEAR && entryH1.hasRecentBos);
      if(strongH1Drop && (h1BearBreak || rates[1].close < rates[2].high))
         return true;
     }
   return false;
  }

bool CSignalEngine::CheckTrendPermission(const ENUM_TREND_DIR dir, const SStructureSnapshot &macroSnap, const SStructureSnapshot &structSnap, const bool atKeyLevel, bool &isCounterTrend) const
  {
   isCounterTrend = false;

   // Block follow-trend entries that fight an established opposing D1 macro trend.
   if(m_cfg.followTrendOnly && m_cfg.requireD1NonConflict && macroSnap.trend != TREND_NONE && macroSnap.trend != dir)
     {
      isCounterTrend = true;
      return (m_cfg.allowCounterTrendAtKeyLevel && atKeyLevel);
     }

   // Primary trend follows H4 structure; when H4 is ranging, defer to D1 macro trend.
   ENUM_TREND_DIR activeTrend = (structSnap.trend != TREND_NONE) ? structSnap.trend : macroSnap.trend;

   if(activeTrend == dir)
      return true;

   if(activeTrend == TREND_NONE)
      return atKeyLevel;

   isCounterTrend = true;
   if(m_cfg.followTrendOnly)
      return (m_cfg.allowCounterTrendAtKeyLevel && atKeyLevel);

   return true;
  }

// Compute tight structural SL beyond rejection wick/zone and target major opposing SNR or runner R:R.
bool CSignalEngine::BuildRiskReward(const ENUM_TREND_DIR dir, const double slAnchor, const double avgRange, const MqlRates &rates[], const SStructureSnapshot &entryH1, const CSnrEngine &snr, const double zLow, const double zHigh, double &outEntry, double &outSl, double &outTp, double &outRR, double &outLimitPrice) const
  {
   double ask = SymbolInfoDouble(m_symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(m_symbol, SYMBOL_BID);
   double point = SymbolInfoDouble(m_symbol, SYMBOL_POINT);
   double spread = ask - bid;
   int stopsLevel = (int)SymbolInfoInteger(m_symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double minStopDist = MathMax((double)stopsLevel * point, spread * 1.5) + 5.0 * point;

   double buffer = avgRange * m_cfg.slBufferFactor;
   outEntry = (dir == TREND_BULL) ? ask : bid;
   outLimitPrice = 0.0;

   // Anchor SL tightly to the rejection swing so wide merged zones never bloat SL distance.
   double candleExtreme = (dir == TREND_BULL)
                          ? MathMin(rates[1].low, rates[2].low)
                          : MathMax(rates[1].high, rates[2].high);
   double boundedAnchor = slAnchor;
   if(dir == TREND_BULL && (candleExtreme - slAnchor) > avgRange * 0.85)
      boundedAnchor = candleExtreme;
   if(dir == TREND_BEAR && (slAnchor - candleExtreme) > avgRange * 0.85)
      boundedAnchor = candleExtreme;

   if(m_cfg.entryExecMode == ENTRY_LIMIT_PULLBACK)
     {
      double retrace = PA_Range(rates[1]) * (m_cfg.limitRetracePct / 100.0);
      if(dir == TREND_BULL)
        {
         double rawLimit = rates[1].close - retrace;
         double floorLim = MathMax(zLow + buffer * 0.25, boundedAnchor + minStopDist);
         double ceilLim  = ask - minStopDist;
         if(ceilLim > floorLim)
           {
            outLimitPrice = MathMax(floorLim, MathMin(ceilLim, rawLimit));
            outEntry = outLimitPrice;
           }
         else
            return false;
        }
      else
        {
         double rawLimit = rates[1].close + retrace;
         double ceilLim  = MathMin(zHigh - buffer * 0.25, boundedAnchor - minStopDist);
         double floorLim = bid + minStopDist;
         if(ceilLim > floorLim)
           {
            outLimitPrice = MathMin(ceilLim, MathMax(floorLim, rawLimit));
            outEntry = outLimitPrice;
           }
         else
            return false;
        }
     }

   if(dir == TREND_BULL)
     {
      outSl = boundedAnchor - buffer;
      if(outEntry - outSl < minStopDist)
         outSl = outEntry - minStopDist;
     }
   else
     {
      outSl = boundedAnchor + buffer + spread;
      if(outSl - outEntry < minStopDist)
         outSl = outEntry + minStopDist;
     }

   double risk = MathAbs(outEntry - outSl);
   if(risk <= point * 10.0)
      return false;

   if(avgRange > 0.0 && risk > avgRange * 2.5)
      return false;

   // Avoid entering directly into a fresh nearby swing floor/ceiling without blocking valid trend runners.
   double localLow = DBL_MAX;
   double localHigh = 0.0;
   int localBars = MathMin(24, ArraySize(rates) - 1);
   for(int k = 2; k <= localBars; k++)
     {
      if(rates[k].low < localLow)   localLow = rates[k].low;
      if(rates[k].high > localHigh) localHigh = rates[k].high;
     }
   if(dir == TREND_BEAR)
     {
      double floorRef = (entryH1.lastLow > 0.0 && entryH1.lastLow < outEntry) ? MathMax(entryH1.lastLow, localLow) : localLow;
      if(floorRef < outEntry && (outEntry - floorRef) < risk * 0.90)
         return false;
     }
   else
     {
      double ceilRef = (entryH1.lastHigh > 0.0 && entryH1.lastHigh > outEntry) ? MathMin(entryH1.lastHigh, localHigh) : localHigh;
      if(ceilRef > outEntry && (ceilRef - outEntry) < risk * 0.90)
         return false;
     }

   double defaultTp = (dir == TREND_BULL) ? (outEntry + risk * m_cfg.defaultRR) : (outEntry - risk * m_cfg.defaultRR);
   outTp = defaultTp;

   SSnrZone opposing;
   if(snr.FindNearestOpposingZone(dir, outEntry, opposing, m_cfg.useMajorTpOnly))
     {
      double oppTarget = (dir == TREND_BULL) ? (opposing.priceLow - buffer * 0.25) : (opposing.priceHigh + buffer * 0.25);
      double distToOpp = (dir == TREND_BULL) ? (oppTarget - outEntry) : (outEntry - oppTarget);

      if(distToOpp < risk * m_cfg.minRR)
         return false;

      if(distToOpp <= risk * (m_cfg.defaultRR + 1.5))
         outTp = oppTarget;
     }

   outEntry = PA_NormalizePrice(m_symbol, outEntry);
   if(outLimitPrice > 0.0)
      outLimitPrice = PA_NormalizePrice(m_symbol, outLimitPrice);
   outSl = PA_NormalizePrice(m_symbol, outSl);
   outTp = PA_NormalizePrice(m_symbol, outTp);

   double finalRisk = MathAbs(outEntry - outSl);
   double finalReward = MathAbs(outTp - outEntry);
   if(finalRisk <= 0.0)
      return false;

   outRR = finalReward / finalRisk;
   return (outRR >= m_cfg.minRR);
  }

bool CSignalEngine::Evaluate(const SStructureSnapshot &macroD1,
                             const SStructureSnapshot &structH4,
                             const SStructureSnapshot &entryH1,
                             const CSnrEngine &snr,
                             const CAdvanceSnr &advSnr,
                             const CFakeoutEngine &fakeout,
                             const CTrendlineEngine &trendline,
                             const SNewsSnapshot &news,
                             STradeSetup &outSetup) const
  {
   ZeroMemory(outSetup);

   if(news.status == NEWS_BLOCKED_BEFORE || news.status == NEWS_BLOCKED_AFTER)
      return false;

   if(m_cfg.useSessionFilter && !PA_IsWithinSessionUtc(m_cfg.brokerUtcOffsetFallback, m_cfg.sessionStartHourUtc, m_cfg.sessionEndHourUtc))
      return false;

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_symbol, m_cfg.entryTf, 0, 60, rates);
   if(copied < 30)
      return false;

   double avgRange = PA_AvgCandleRange(rates, 1, 25);
   if(avgRange <= 0.0)
      return false;

   double zoneTol = (m_cfg.entryTf < PERIOD_H1) ? (avgRange * 0.50) : (avgRange * 0.35);
   bool isPostNews = (news.status == NEWS_POST_OPPORTUNITY);

   SFakeoutSignal fakeSig;
   bool hasFakeout = m_cfg.enableFakeoutSweep && fakeout.Detect(m_cfg.entryTf, snr, fakeSig);

   STradeSetup best;
   ZeroMemory(best);
   int bestScore = -1;

   ENUM_TREND_DIR dirs[2] = {TREND_BULL, TREND_BEAR};

   for(int d = 0; d < 2; d++)
     {
      ENUM_TREND_DIR dir = dirs[d];

      if(m_cfg.useNewsBiasAlignment && news.bias != NBIAS_NEUTRAL)
        {
         if((dir == TREND_BULL && news.bias == NBIAS_BEAR) || (dir == TREND_BEAR && news.bias == NBIAS_BULL))
            continue;
        }

      bool isEngulf = false;
      bool isPin = false;
      bool hasConfirm = HasReversalConfirmation(dir, rates, avgRange, isEngulf, isPin);
      bool counterImpulse = IsCounterImpulseTrap(dir, rates, entryH1, avgRange);

      // Candidate 1 & 2: RBS/SBR + Base (RBR/DBD/DBR/RBD) or Swap/Flip Zone pullback.
      SSnrZone pbZone;
      bool hasPbZone = advSnr.FindPullbackSnrZone(dir, rates[1].low, rates[1].high, rates[1].close, zoneTol, snr, pbZone);
      SBaseZone activeBase;
      bool hasBase = advSnr.FindActiveBaseAtPrice(dir, rates[1].low, rates[1].high, zoneTol, activeBase);

      if(hasConfirm && !counterImpulse && (hasPbZone || hasBase))
        {
         double zLowCheck  = hasPbZone ? pbZone.priceLow  : activeBase.priceLow;
         double zHighCheck = hasPbZone ? pbZone.priceHigh : activeBase.priceHigh;
         if(IsCloseNearZone(dir, rates[1].close, zLowCheck, zHighCheck, avgRange))
           {
            bool atKey = hasPbZone ? (pbZone.isKeyLevel || pbZone.isSwapZone) : activeBase.alignsWithSnr;
            bool isCounter = false;
            if(CheckTrendPermission(dir, macroD1, structH4, atKey, isCounter))
              {
               ENUM_SETUP_TYPE sType = SETUP_NONE;
               ENUM_BASE_PATTERN bPat = hasBase ? activeBase.pattern : (hasPbZone ? pbZone.basePattern : BASE_NONE);

               if(m_cfg.enableRbsSbrBase && bPat != BASE_NONE)
                  sType = SETUP_RBS_SBR_BASE;
               else if(m_cfg.enableSwapFlip && hasPbZone && (pbZone.isSwapZone || pbZone.isValidFlip))
                  sType = SETUP_SWAP_FLIP;

               if(sType != SETUP_NONE)
                 {
                  int score = 0;
                  if(!isCounter) score += 2;
                  if(macroD1.trend == dir) score += 1;
                  if(entryH1.trend == dir || entryH1.hasRecentBos || entryH1.hasRecentChoch) score += 1;
                  if(isEngulf) score += 2; else if(isPin) score += 1;
                  if(bPat != BASE_NONE) score += 2;
                  if(hasPbZone && pbZone.isSwapZone) score += 2;
                  if(hasPbZone && pbZone.isKeyLevel) score += 2;
                  if(hasPbZone && pbZone.isValidEngulfSnr) score += 1;

                  STrendline tl;
                  if(trendline.IsTouchingTrendline(dir, rates[1].low, rates[1].high, rates[1].close, zoneTol * 1.2, tl))
                     score += 2;
                  if(hasFakeout && fakeSig.direction == dir)
                     score += 2;
                  if(isPostNews)
                     score += 1;

                  int reqScore = m_cfg.minConfluenceScore + (isCounter ? 2 : 0);
                  if(score >= reqScore && score > bestScore)
                    {
                     double slAnchor = (dir == TREND_BULL) ? MathMin(rates[1].low, zLowCheck) : MathMax(rates[1].high, zHighCheck);

                     double ent = 0.0, sl = 0.0, tp = 0.0, rr = 0.0, lim = 0.0;
                     if(BuildRiskReward(dir, slAnchor, avgRange, rates, entryH1, snr, zLowCheck, zHighCheck, ent, sl, tp, rr, lim))
                       {
                        bestScore = score;
                        best.valid = true;
                        best.direction = dir;
                        best.setupType = sType;
                        best.basePattern = bPat;
                        best.confluenceScore = score;
                        best.entryPrice = ent;
                        best.limitPrice = lim;
                        best.stopLoss = sl;
                        best.takeProfit = tp;
                        best.rrRatio = rr;
                        best.zoneLow = zLowCheck;
                        best.zoneHigh = zHighCheck;
                        best.signalBarTime = rates[1].time;
                        best.isCounterTrend = isCounter;
                        best.postNewsSetup = isPostNews;
                        best.setupTag = PA_SetupShortCode(sType) + "|" + PA_BaseToString(bPat) + "|S" + IntegerToString(score);
                        best.summary = PA_SetupToString(sType) + " [" + PA_BaseToString(bPat) + "] Score=" + IntegerToString(score);
                       }
                    }
                 }
              }
           }
        }

      // Candidate 3: Fakeout (False Breakout / Liquidity Sweep) at Significant SNR or Key Level.
      if(hasFakeout && fakeSig.direction == dir && PA_Range(rates[1]) <= avgRange * 2.3)
        {
         bool isCounter = false;
         if(CheckTrendPermission(dir, macroD1, structH4, fakeSig.atKeyLevel, isCounter))
           {
            int score = 3 + fakeSig.strengthBonus;
            if(!isCounter) score += 2;
            if(macroD1.trend == dir) score += 1;
            if(fakeSig.isEngulfingSnap) score += 2;
            if(isPostNews) score += 2;

            STrendline tl;
            if(trendline.IsTouchingTrendline(dir, rates[1].low, rates[1].high, rates[1].close, zoneTol * 1.2, tl))
               score += 1;

            int reqScore = m_cfg.minConfluenceScore + (isCounter ? 2 : 0);
            if(score >= reqScore && score > bestScore)
              {
               double slAnchor = fakeSig.sweepExtreme;
               double zLowF = MathMin(fakeSig.levelPrice, fakeSig.sweepExtreme);
               double zHighF = MathMax(fakeSig.levelPrice, fakeSig.sweepExtreme);
               double ent = 0.0, sl = 0.0, tp = 0.0, rr = 0.0, lim = 0.0;
               if(BuildRiskReward(dir, slAnchor, avgRange, rates, entryH1, snr, zLowF, zHighF, ent, sl, tp, rr, lim))
                 {
                  bestScore = score;
                  best.valid = true;
                  best.direction = dir;
                  best.setupType = SETUP_FAKEOUT_SWEEP;
                  best.basePattern = BASE_NONE;
                  best.confluenceScore = score;
                  best.entryPrice = ent;
                  best.limitPrice = lim;
                  best.stopLoss = sl;
                  best.takeProfit = tp;
                  best.rrRatio = rr;
                  best.zoneLow = zLowF;
                  best.zoneHigh = zHighF;
                  best.signalBarTime = rates[1].time;
                  best.isCounterTrend = isCounter;
                  best.postNewsSetup = isPostNews;
                  best.setupTag = PA_SetupShortCode(SETUP_FAKEOUT_SWEEP) + "|-|S" + IntegerToString(score);
                  best.summary = fakeSig.reason + " Score=" + IntegerToString(score);
                 }
              }
           }
        }

      // Candidate 4: Trendline Power + SNR Confluence Bounce.
      STrendline touchTl;
      if(m_cfg.enableTrendlineSnr && hasConfirm && !counterImpulse && trendline.IsTouchingTrendline(dir, rates[1].low, rates[1].high, rates[1].close, zoneTol * 1.15, touchTl))
        {
         if(touchTl.hasSnrConfluence && IsCloseNearZone(dir, rates[1].close, touchTl.projectedPrice - zoneTol, touchTl.projectedPrice + zoneTol, avgRange))
           {
            bool isCounter = false;
            if(CheckTrendPermission(dir, macroD1, structH4, true, isCounter))
              {
               int score = 3;
               if(!isCounter) score += 2;
               if(macroD1.trend == dir) score += 1;
               if(touchTl.touchCount >= 3) score += 2;
               if(isEngulf) score += 2; else if(isPin) score += 1;
               if(isPostNews) score += 1;

               int reqScore = m_cfg.minConfluenceScore + (isCounter ? 2 : 0);
               if(score >= reqScore && score > bestScore)
                 {
                  double slAnchor = (dir == TREND_BULL) ? MathMin(rates[1].low, touchTl.projectedPrice) : MathMax(rates[1].high, touchTl.projectedPrice);
                  double zLowT = touchTl.projectedPrice - zoneTol;
                  double zHighT = touchTl.projectedPrice + zoneTol;
                  double ent = 0.0, sl = 0.0, tp = 0.0, rr = 0.0, lim = 0.0;
                  if(BuildRiskReward(dir, slAnchor, avgRange, rates, entryH1, snr, zLowT, zHighT, ent, sl, tp, rr, lim))
                    {
                     bestScore = score;
                     best.valid = true;
                     best.direction = dir;
                     best.setupType = SETUP_TRENDLINE_SNR;
                     best.basePattern = BASE_NONE;
                     best.confluenceScore = score;
                     best.entryPrice = ent;
                     best.limitPrice = lim;
                     best.stopLoss = sl;
                     best.takeProfit = tp;
                     best.rrRatio = rr;
                     best.zoneLow = zLowT;
                     best.zoneHigh = zHighT;
                     best.signalBarTime = rates[1].time;
                     best.isCounterTrend = isCounter;
                     best.postNewsSetup = isPostNews;
                     best.setupTag = PA_SetupShortCode(SETUP_TRENDLINE_SNR) + "|-|S" + IntegerToString(score);
                     best.summary = "Trendline Power (" + IntegerToString(touchTl.touchCount) + "T) + SNR Score=" + IntegerToString(score);
                    }
                 }
              }
           }
        }

      // Candidate 5: Significant Valid SNR / Key Level Rejection (strict engulfing on true Key Level).
      if(m_cfg.enableKeySnrRejection && hasConfirm && isEngulf && !counterImpulse)
        {
         double touchRef = (dir == TREND_BULL) ? rates[1].low : rates[1].high;
         SSnrZone keyZone;
         if(snr.FindZoneNearPrice(touchRef, zoneTol, true, keyZone) && keyZone.isKeyLevel && keyZone.isValidEngulfSnr)
           {
            bool validTouch = (dir == TREND_BULL)
                              ? (rates[1].low <= keyZone.priceHigh + zoneTol && rates[1].close >= keyZone.priceLow)
                              : (rates[1].high >= keyZone.priceLow - zoneTol && rates[1].close <= keyZone.priceHigh);
            bool nearClose = IsCloseNearZone(dir, rates[1].close, keyZone.priceLow, keyZone.priceHigh, avgRange);
            bool isCounter = false;
            if(validTouch && nearClose && CheckTrendPermission(dir, macroD1, structH4, keyZone.isKeyLevel, isCounter))
              {
               int score = 2;
               if(!isCounter) score += 2;
               if(macroD1.trend == dir) score += 1;
               if(keyZone.isKeyLevel) score += 2;
               if(keyZone.isValidEngulfSnr) score += 2;
               if(keyZone.isSwapZone) score += 1;
               if(isEngulf) score += 2; else if(isPin) score += 1;
               if(isPostNews) score += 1;

               int reqScore = m_cfg.minConfluenceScore + (isCounter ? 2 : 0);
               if(score >= reqScore && score > bestScore)
                 {
                  double slAnchor = (dir == TREND_BULL) ? MathMin(rates[1].low, keyZone.priceLow) : MathMax(rates[1].high, keyZone.priceHigh);
                  double ent = 0.0, sl = 0.0, tp = 0.0, rr = 0.0, lim = 0.0;
                  if(BuildRiskReward(dir, slAnchor, avgRange, rates, entryH1, snr, keyZone.priceLow, keyZone.priceHigh, ent, sl, tp, rr, lim))
                    {
                     bestScore = score;
                     best.valid = true;
                     best.direction = dir;
                     best.setupType = SETUP_KEY_SNR_REJECTION;
                     best.basePattern = BASE_NONE;
                     best.confluenceScore = score;
                     best.entryPrice = ent;
                     best.limitPrice = lim;
                     best.stopLoss = sl;
                     best.takeProfit = tp;
                     best.rrRatio = rr;
                     best.zoneLow = keyZone.priceLow;
                     best.zoneHigh = keyZone.priceHigh;
                     best.signalBarTime = rates[1].time;
                     best.isCounterTrend = isCounter;
                     best.postNewsSetup = isPostNews;
                     best.setupTag = PA_SetupShortCode(SETUP_KEY_SNR_REJECTION) + "|-|S" + IntegerToString(score);
                     best.summary = "Key/Valid SNR (" + PA_TfToString(keyZone.tf) + ") Score=" + IntegerToString(score);
                    }
                 }
              }
           }
        }
     }

   if(best.valid)
     {
      outSetup = best;
      return true;
     }
   return false;
  }

#endif
