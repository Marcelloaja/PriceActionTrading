#ifndef PRICE_ACTION_XAU_ADVANCE_SNR_MQH
#define PRICE_ACTION_XAU_ADVANCE_SNR_MQH

#include "Types.mqh"
#include "SnrEngine.mqh"

struct SBaseZone
  {
   double            priceLow;
   double            priceHigh;
   datetime          time;
   ENUM_TIMEFRAMES   tf;
   ENUM_BASE_PATTERN pattern;
   ENUM_TREND_DIR    direction;
   int               retestCount;
   bool              isFresh;
   bool              isBroken;
   bool              alignsWithSnr;
  };

class CAdvanceSnr
  {
private:
   string    m_symbol;
   int       m_maxBaseCandles;
   double    m_baseBodyRatio;
   double    m_impulseMult;
   int       m_maxPullbackRetests;
   SBaseZone m_bases[];

   void      ScanBasesOnTf(const ENUM_TIMEFRAMES tf, const int lookbackBars, const CSnrEngine &snr);
   void      EvaluateFlipsAndPullbacks(const ENUM_TIMEFRAMES structTf, const ENUM_TIMEFRAMES entryTf, CSnrEngine &snr);

public:
             CAdvanceSnr();
   void      Init(const string symbol, const int maxBaseCandles, const double baseBodyRatio, const double impulseMult, const int maxPullbackRetests);
   bool      Analyze(const ENUM_TIMEFRAMES structTf, const ENUM_TIMEFRAMES entryTf, CSnrEngine &snr);

   int       GetBaseCount() const { return ArraySize(m_bases); }
   bool      GetBase(const int idx, SBaseZone &outBase) const;
   bool      FindActiveBaseAtPrice(const ENUM_TREND_DIR dir, const double priceLow, const double priceHigh, const double tolerance, SBaseZone &outBase) const;
   bool      FindPullbackSnrZone(const ENUM_TREND_DIR dir, const double barLow, const double barHigh, const double barClose, const double tolerance, const CSnrEngine &snr, SSnrZone &outZone) const;
  };

CAdvanceSnr::CAdvanceSnr()
  {
   m_symbol = "";
   m_maxBaseCandles = 4;
   m_baseBodyRatio = 0.55;
   m_impulseMult = 1.6;
   m_maxPullbackRetests = 3;
  }

void CAdvanceSnr::Init(const string symbol, const int maxBaseCandles, const double baseBodyRatio, const double impulseMult, const int maxPullbackRetests)
  {
   m_symbol = symbol;
   m_maxBaseCandles = MathMax(1, MathMin(6, maxBaseCandles));
   m_baseBodyRatio = MathMax(0.25, MathMin(0.85, baseBodyRatio));
   m_impulseMult = MathMax(1.1, impulseMult);
   m_maxPullbackRetests = MathMax(1, MathMin(4, maxPullbackRetests));
  }

// Detect institutional Base zones (RBR, DBD, DBR, RBD) formed between impulsive legs.
void CAdvanceSnr::ScanBasesOnTf(const ENUM_TIMEFRAMES tf, const int lookbackBars, const CSnrEngine &snr)
  {
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_symbol, tf, 0, lookbackBars, rates);
   if(copied < 25)
      return;

   double avgRange = PA_AvgCandleRange(rates, 1, MathMin(50, copied - 2));
   if(avgRange <= 0.0)
      return;

   int i = 3;
   int maxScan = copied - 8;
   while(i < maxScan)
     {
      // Check departure impulse from bar i..i-2 moving toward bar 1.
      double depMove = rates[i - 2].close - rates[i].open;
      double singleDep = rates[i - 1].close - rates[i - 1].open;
      double strongMove = (MathAbs(singleDep) > MathAbs(depMove)) ? singleDep : depMove;

      if(MathAbs(strongMove) < avgRange * m_impulseMult)
        {
         i++;
         continue;
        }

      ENUM_TREND_DIR depDir = (strongMove > 0.0) ? TREND_BULL : TREND_BEAR;

      // Walk backwards from bar i to count consecutive small-bodied base candles.
      int baseCount = 0;
      double bLow = DBL_MAX;
      double bHigh = 0.0;
      int baseEndIdx = i;
      int baseStartIdx = i;

      for(int k = 0; k < m_maxBaseCandles && (i + k) < maxScan; k++)
        {
         int idx = i + k;
         if(PA_Body(rates[idx]) <= avgRange * m_baseBodyRatio)
           {
            baseCount++;
            baseStartIdx = idx;
            if(rates[idx].low < bLow)   bLow = rates[idx].low;
            if(rates[idx].high > bHigh) bHigh = rates[idx].high;
           }
         else
            break;
        }

      if(baseCount == 0 || bLow == DBL_MAX || bHigh <= bLow)
        {
         i++;
         continue;
        }

      // Inspect arrival leg just before the base to distinguish RBR/DBD vs DBR/RBD.
      int legStart = MathMin(copied - 2, baseStartIdx + 3);
      int legEnd   = MathMin(copied - 2, baseStartIdx + 1);
      double arrivalMove = rates[legEnd].close - rates[legStart].open;
      if(MathAbs(arrivalMove) < avgRange * 0.9)
        {
         i = baseStartIdx + 1;
         continue;
        }

      ENUM_TREND_DIR arrDir = (arrivalMove > 0.0) ? TREND_BULL : TREND_BEAR;
      ENUM_BASE_PATTERN pattern = BASE_NONE;
      if(arrDir == TREND_BULL && depDir == TREND_BULL)      pattern = BASE_RBR;
      else if(arrDir == TREND_BEAR && depDir == TREND_BEAR) pattern = BASE_DBD;
      else if(arrDir == TREND_BEAR && depDir == TREND_BULL) pattern = BASE_DBR;
      else if(arrDir == TREND_BULL && depDir == TREND_BEAR) pattern = BASE_RBD;

      // Track retests and invalidations between base formation and current bar.
      int retests = 0;
      bool broken = false;
      int lastRetestBar = baseEndIdx;
      for(int b = baseEndIdx - 2; b >= 1; b--)
        {
         if(depDir == TREND_BULL)
           {
            if(rates[b].close < bLow - avgRange * 0.15)
              {
               broken = true;
               break;
              }
            if(rates[b].low <= bHigh && rates[b].close >= bLow && (lastRetestBar - b) >= 2)
              {
               retests++;
               lastRetestBar = b;
              }
           }
         else
           {
            if(rates[b].close > bHigh + avgRange * 0.15)
              {
               broken = true;
               break;
              }
            if(rates[b].high >= bLow && rates[b].close <= bHigh && (lastRetestBar - b) >= 2)
              {
               retests++;
               lastRetestBar = b;
              }
           }
        }

      if(!broken && retests <= m_maxPullbackRetests)
        {
         SSnrZone nearSnr;
         bool aligns = snr.FindZoneNearPrice(0.5 * (bLow + bHigh), avgRange * 0.65, false, nearSnr);

         int n = ArraySize(m_bases);
         ArrayResize(m_bases, n + 1);
         m_bases[n].priceLow = bLow;
         m_bases[n].priceHigh = bHigh;
         m_bases[n].time = rates[baseEndIdx].time;
         m_bases[n].tf = tf;
         m_bases[n].pattern = pattern;
         m_bases[n].direction = depDir;
         m_bases[n].retestCount = retests;
         m_bases[n].isFresh = (retests == 0);
         m_bases[n].isBroken = false;
         m_bases[n].alignsWithSnr = aligns;
        }

      i = baseStartIdx + 1;
     }
  }

// Track Breakout -> Pullback -> Entry lifecycle and validate RBS/SBR flips on every SNR zone.
void CAdvanceSnr::EvaluateFlipsAndPullbacks(const ENUM_TIMEFRAMES structTf, const ENUM_TIMEFRAMES entryTf, CSnrEngine &snr)
  {
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_symbol, entryTf, 0, 320, rates);
   if(copied < 30)
      return;

   double avgRange = PA_AvgCandleRange(rates, 1, MathMin(50, copied - 2));
   if(avgRange <= 0.0)
      return;

   int zoneCount = snr.GetZoneCount();
   for(int zIdx = 0; zIdx < zoneCount; zIdx++)
     {
      SSnrZone z;
      if(!snr.GetZone(zIdx, z))
         continue;

      // Locate most recent impulsive breakout close across this zone.
      int breakBar = -1;
      ENUM_TREND_DIR breakDir = TREND_NONE;
      double maxDisplacement = 0.0;

      for(int b = copied - 5; b >= 2; b--)
        {
         if(rates[b].time <= z.createdTime)
            continue;

         bool brokeUp = (rates[b + 1].close <= z.priceHigh &&
                         rates[b].close > z.priceHigh &&
                         PA_Body(rates[b]) >= avgRange * 0.55);
         bool brokeDown = (rates[b + 1].close >= z.priceLow &&
                           rates[b].close < z.priceLow &&
                           PA_Body(rates[b]) >= avgRange * 0.55);

         if(brokeUp)
           {
            breakBar = b;
            breakDir = TREND_BULL;
           }
         else if(brokeDown)
           {
            breakBar = b;
            breakDir = TREND_BEAR;
           }
        }

      if(breakBar < 2 || breakDir == TREND_NONE)
         continue;

      // Measure displacement and count pullback retests after the breakout bar.
      int retests = 0;
      bool invalidated = false;
      int lastTestBar = breakBar;
      bool awayFromZone = false;

      for(int b = breakBar; b >= 1; b--)
        {
         if(breakDir == TREND_BULL)
           {
            double disp = rates[b].high - z.priceHigh;
            if(disp > maxDisplacement)
               maxDisplacement = disp;
            if(disp >= avgRange * 1.1)
               awayFromZone = true;

            if(rates[b].close < z.priceLow - avgRange * 0.25)
              {
               invalidated = true;
               break;
              }
            if(awayFromZone && rates[b].low <= z.priceHigh + avgRange * 0.25 && rates[b].close >= z.priceLow && (lastTestBar - b) >= 2)
              {
               retests++;
               lastTestBar = b;
              }
           }
         else
           {
            double disp = z.priceLow - rates[b].low;
            if(disp > maxDisplacement)
               maxDisplacement = disp;
            if(disp >= avgRange * 1.1)
               awayFromZone = true;

            if(rates[b].close > z.priceHigh + avgRange * 0.25)
              {
               invalidated = true;
               break;
              }
            if(awayFromZone && rates[b].high >= z.priceLow - avgRange * 0.25 && rates[b].close <= z.priceHigh && (lastTestBar - b) >= 2)
              {
               retests++;
               lastTestBar = b;
              }
           }
        }

      bool validDisplacement = (maxDisplacement >= avgRange * 1.25);
      if(invalidated)
        {
         z.state = ZSTATE_INVALIDATED;
         z.isValidFlip = false;
        }
      else if(validDisplacement)
        {
         z.breakoutTime = rates[breakBar].time;
         z.retestCount = retests;
         z.isValidFlip = true;
         z.role = (breakDir == TREND_BULL)
                  ? (z.isSwapZone ? ROLE_SWAP_BULL : ROLE_RBS)
                  : (z.isSwapZone ? ROLE_SWAP_BEAR : ROLE_SBR);

         // Link matching Base pattern (RBR/DBR for RBS, DBD/RBD for SBR) if present near this flip.
         SBaseZone matchedBase;
         if(FindActiveBaseAtPrice(breakDir, z.priceLow, z.priceHigh, avgRange * 0.85, matchedBase))
            z.basePattern = matchedBase.pattern;

         bool testingNow = (breakDir == TREND_BULL)
                           ? (rates[1].low <= z.priceHigh + avgRange * 0.30 && rates[1].close >= z.priceLow - avgRange * 0.15)
                           : (rates[1].high >= z.priceLow - avgRange * 0.30 && rates[1].close <= z.priceHigh + avgRange * 0.15);

         if(testingNow && retests <= m_maxPullbackRetests)
            z.state = ZSTATE_PULLBACK_TESTING;
         else if(retests <= m_maxPullbackRetests)
            z.state = ZSTATE_BROKEN_WAIT_PB;
         else
            z.state = ZSTATE_INVALIDATED;
        }

      snr.SetZone(zIdx, z);
     }
  }

bool CAdvanceSnr::Analyze(const ENUM_TIMEFRAMES structTf, const ENUM_TIMEFRAMES entryTf, CSnrEngine &snr)
  {
   // Scan Base and Flip lifecycles on H1+ even in M15 Sniper mode to preserve HTF zone quality.
   ENUM_TIMEFRAMES scanTf = (entryTf < PERIOD_H1) ? PERIOD_H1 : entryTf;
   ArrayResize(m_bases, 0);
   ScanBasesOnTf(structTf, 160, snr);
   if(scanTf != structTf)
      ScanBasesOnTf(scanTf, 140, snr);

   EvaluateFlipsAndPullbacks(structTf, scanTf, snr);
   return true;
  }

bool CAdvanceSnr::GetBase(const int idx, SBaseZone &outBase) const
  {
   if(idx < 0 || idx >= ArraySize(m_bases))
      return false;
   outBase = m_bases[idx];
   return true;
  }

bool CAdvanceSnr::FindActiveBaseAtPrice(const ENUM_TREND_DIR dir, const double priceLow, const double priceHigh, const double tolerance, SBaseZone &outBase) const
  {
   bool found = false;
   int bestTfWeight = -1;
   int total = ArraySize(m_bases);

   for(int i = 0; i < total; i++)
     {
      if(m_bases[i].isBroken || m_bases[i].direction != dir)
         continue;
      if(m_bases[i].retestCount > m_maxPullbackRetests)
         continue;

      bool overlaps = (m_bases[i].priceLow <= priceHigh + tolerance &&
                       m_bases[i].priceHigh >= priceLow - tolerance);
      if(!overlaps)
         continue;

      int w = PA_TfWeight(m_bases[i].tf) + (m_bases[i].isFresh ? 2 : 0) + (m_bases[i].alignsWithSnr ? 1 : 0);
      if(w > bestTfWeight)
        {
         bestTfWeight = w;
         outBase = m_bases[i];
         found = true;
        }
     }
   return found;
  }

bool CAdvanceSnr::FindPullbackSnrZone(const ENUM_TREND_DIR dir, const double barLow, const double barHigh, const double barClose, const double tolerance, const CSnrEngine &snr, SSnrZone &outZone) const
  {
   bool found = false;
   int bestScore = -1;
   int total = snr.GetZoneCount();

   for(int i = 0; i < total; i++)
     {
      SSnrZone z;
      if(!snr.GetZone(i, z))
         continue;
      if(z.state == ZSTATE_INVALIDATED || !z.isValidFlip)
         continue;
      if(z.retestCount > m_maxPullbackRetests)
         continue;

      bool dirMatch = (dir == TREND_BULL && (z.role == ROLE_RBS || z.role == ROLE_SWAP_BULL)) ||
                      (dir == TREND_BEAR && (z.role == ROLE_SBR || z.role == ROLE_SWAP_BEAR));
      if(!dirMatch)
         continue;

      bool touched = (dir == TREND_BULL)
                     ? (barLow <= z.priceHigh + tolerance && barClose >= z.priceLow - tolerance * 0.4)
                     : (barHigh >= z.priceLow - tolerance && barClose <= z.priceHigh + tolerance * 0.4);
      if(!touched)
         continue;

      int score = z.strengthScore + (z.basePattern != BASE_NONE ? 3 : 0) + (z.isSwapZone ? 2 : 0);
      if(score > bestScore)
        {
         bestScore = score;
         outZone = z;
         found = true;
        }
     }
   return found;
  }

#endif
