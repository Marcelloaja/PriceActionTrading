#ifndef PRICE_ACTION_XAU_SNR_ENGINE_MQH
#define PRICE_ACTION_XAU_SNR_ENGINE_MQH

#include "Types.mqh"
#include "MarketStructure.mqh"

class CSnrEngine
  {
private:
   string   m_symbol;
   int      m_leftBars;
   int      m_rightBars;
   int      m_maxEngulfBars;
   double   m_zoneMergeFactor;
   SSnrZone m_zones[];

   bool     CheckValidSupportAtPivot(const MqlRates &rates[], const int pivotIdx, const double avgRange, double &zoneLow, double &zoneHigh) const;
   bool     CheckValidResistanceAtPivot(const MqlRates &rates[], const int pivotIdx, const double avgRange, double &zoneLow, double &zoneHigh) const;
   void     ExtractTimeframeZones(const ENUM_TIMEFRAMES tf, const int lookbackBars, const double mergeDist, const double maxPivotBand);
   void     AddOrMergeZone(const SSnrZone &candidate, const double mergeDist);
   void     ScoreAndClassifyZones(const MqlRates &structRates[], const double avgEntryRange);

public:
            CSnrEngine();
   void     Init(const string symbol, const int leftBars, const int rightBars, const int maxEngulfBars, const double zoneMergeFactor);
   bool     Rebuild(const ENUM_TIMEFRAMES macroTf1, const ENUM_TIMEFRAMES macroTf2, const ENUM_TIMEFRAMES structTf, const ENUM_TIMEFRAMES entryTf);

   int      GetZoneCount() const { return ArraySize(m_zones); }
   bool     GetZone(const int idx, SSnrZone &outZone) const;
   bool     SetZone(const int idx, const SSnrZone &updated);
   bool     FindNearestOpposingZone(const ENUM_TREND_DIR dir, const double refPrice, SSnrZone &outZone, const bool majorOnly = false) const;
   bool     FindZoneNearPrice(const double price, const double tolerance, const bool keyOnly, SSnrZone &outZone) const;
  };

CSnrEngine::CSnrEngine()
  {
   m_symbol = "";
   m_leftBars = 3;
   m_rightBars = 3;
   m_maxEngulfBars = 3;
   m_zoneMergeFactor = 0.65;
  }

void CSnrEngine::Init(const string symbol, const int leftBars, const int rightBars, const int maxEngulfBars, const double zoneMergeFactor)
  {
   m_symbol = symbol;
   m_leftBars = MathMax(2, leftBars);
   m_rightBars = MathMax(2, rightBars);
   m_maxEngulfBars = MathMax(1, MathMin(5, maxEngulfBars));
   m_zoneMergeFactor = MathMax(0.2, zoneMergeFactor);
  }

// Valid support requires single or multi-candle bullish engulfing followed by a close above nearest minor resistance.
bool CSnrEngine::CheckValidSupportAtPivot(const MqlRates &rates[], const int pivotIdx, const double avgRange, double &zoneLow, double &zoneHigh) const
  {
   int total = ArraySize(rates);
   if(pivotIdx < 4 || pivotIdx >= total - 5)
      return false;

   double nearestResist = 0.0;
   int searchLeft = MathMin(total - 2, pivotIdx + 14);
   for(int i = pivotIdx + 1; i <= searchLeft; i++)
     {
      if(rates[i].high > nearestResist)
         nearestResist = rates[i].high;
      if(i >= pivotIdx + 2 && rates[i].high > rates[i - 1].high && rates[i].high >= rates[i + 1].high)
        {
         nearestResist = rates[i].high;
         break;
        }
     }
   if(nearestResist <= rates[pivotIdx].low)
      return false;

   bool hasEngulf = false;
   int engulfShift = -1;
   int maxCheck = MathMax(1, pivotIdx - 3);
   for(int s = pivotIdx; s >= maxCheck; s--)
     {
      int bearShift = -1;
      if(PA_IsBullishEngulfingMulti(rates, s, m_maxEngulfBars, bearShift))
        {
         hasEngulf = true;
         engulfShift = s;
         break;
        }
     }
   if(!hasEngulf)
      return false;

   bool brokeResist = false;
   int breakWindowEnd = MathMax(1, engulfShift - 10);
   for(int b = engulfShift; b >= breakWindowEnd; b--)
     {
      if(rates[b].close > nearestResist)
        {
         brokeResist = true;
         break;
        }
     }

   zoneLow = rates[pivotIdx].low;
   double bodyBottom = MathMin(rates[pivotIdx].open, rates[pivotIdx].close);
   zoneHigh = MathMin(rates[pivotIdx].low + avgRange * 0.55, MathMax(bodyBottom, rates[pivotIdx].low + avgRange * 0.25));
   if(zoneHigh <= zoneLow)
      zoneHigh = zoneLow + avgRange * 0.25;

   return brokeResist;
  }

// Valid resistance requires single or multi-candle bearish engulfing followed by a close below nearest minor support.
bool CSnrEngine::CheckValidResistanceAtPivot(const MqlRates &rates[], const int pivotIdx, const double avgRange, double &zoneLow, double &zoneHigh) const
  {
   int total = ArraySize(rates);
   if(pivotIdx < 4 || pivotIdx >= total - 5)
      return false;

   double nearestSupport = DBL_MAX;
   int searchLeft = MathMin(total - 2, pivotIdx + 14);
   for(int i = pivotIdx + 1; i <= searchLeft; i++)
     {
      if(rates[i].low < nearestSupport)
         nearestSupport = rates[i].low;
      if(i >= pivotIdx + 2 && rates[i].low < rates[i - 1].low && rates[i].low <= rates[i + 1].low)
        {
         nearestSupport = rates[i].low;
         break;
        }
     }
   if(nearestSupport == DBL_MAX || nearestSupport >= rates[pivotIdx].high)
      return false;

   bool hasEngulf = false;
   int engulfShift = -1;
   int maxCheck = MathMax(1, pivotIdx - 3);
   for(int s = pivotIdx; s >= maxCheck; s--)
     {
      int bullShift = -1;
      if(PA_IsBearishEngulfingMulti(rates, s, m_maxEngulfBars, bullShift))
        {
         hasEngulf = true;
         engulfShift = s;
         break;
        }
     }
   if(!hasEngulf)
      return false;

   bool brokeSupport = false;
   int breakWindowEnd = MathMax(1, engulfShift - 10);
   for(int b = engulfShift; b >= breakWindowEnd; b--)
     {
      if(rates[b].close < nearestSupport)
        {
         brokeSupport = true;
         break;
        }
     }

   zoneHigh = rates[pivotIdx].high;
   double bodyTop = MathMax(rates[pivotIdx].open, rates[pivotIdx].close);
   zoneLow = MathMax(rates[pivotIdx].high - avgRange * 0.55, MathMin(bodyTop, rates[pivotIdx].high - avgRange * 0.25));
   if(zoneLow >= zoneHigh)
      zoneLow = zoneHigh - avgRange * 0.25;

   return brokeSupport;
  }

void CSnrEngine::AddOrMergeZone(const SSnrZone &candidate, const double mergeDist)
  {
   int total = ArraySize(m_zones);
   for(int i = 0; i < total; i++)
     {
      bool overlaps = (candidate.priceLow <= m_zones[i].priceHigh + mergeDist &&
                       candidate.priceHigh >= m_zones[i].priceLow - mergeDist);
      if(!overlaps)
         continue;

      m_zones[i].priceLow  = MathMin(m_zones[i].priceLow, candidate.priceLow);
      m_zones[i].priceHigh = MathMax(m_zones[i].priceHigh, candidate.priceHigh);
      m_zones[i].midPrice  = 0.5 * (m_zones[i].priceLow + m_zones[i].priceHigh);
      m_zones[i].touchCount += 1;

      if(candidate.createdTime < m_zones[i].createdTime)
         m_zones[i].createdTime = candidate.createdTime;
      if(candidate.lastTouchTime > m_zones[i].lastTouchTime)
         m_zones[i].lastTouchTime = candidate.lastTouchTime;

      if(PA_TfWeight(candidate.tf) > PA_TfWeight(m_zones[i].tf))
         m_zones[i].tf = candidate.tf;

      if(candidate.isValidEngulfSnr)
         m_zones[i].isValidEngulfSnr = true;

      if(candidate.hadSupportTouch)
         m_zones[i].hadSupportTouch = true;
      if(candidate.hadResistTouch)
         m_zones[i].hadResistTouch = true;

      // Zone acted as both floor and ceiling historically, marking a Swap / Key Level candidate.
      if(m_zones[i].hadSupportTouch && m_zones[i].hadResistTouch)
         m_zones[i].isSwapZone = true;

      return;
     }

   ArrayResize(m_zones, total + 1);
   m_zones[total] = candidate;
  }

void CSnrEngine::ExtractTimeframeZones(const ENUM_TIMEFRAMES tf, const int lookbackBars, const double mergeDist, const double maxPivotBand)
  {
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_symbol, tf, 0, lookbackBars, rates);
   int minNeeded = m_leftBars + m_rightBars + 10;
   if(copied < minNeeded)
      return;

   double avgRange = PA_AvgCandleRange(rates, 1, MathMin(50, copied - 2));
   if(avgRange <= 0.0)
      return;
   double bandCap = (maxPivotBand > 0.0) ? MathMin(avgRange * 0.45, maxPivotBand) : (avgRange * 0.45);

   int oldest = copied - 1 - m_leftBars;
   int newest = m_rightBars + 1;

   for(int i = oldest; i >= newest; i--)
     {
      bool isPivotH = true;
      bool isPivotL = true;
      for(int k = 1; k <= m_leftBars; k++)
        {
         if(rates[i + k].high > rates[i].high) isPivotH = false;
         if(rates[i + k].low  < rates[i].low)  isPivotL = false;
        }
      for(int k = 1; k <= m_rightBars; k++)
        {
         if(rates[i - k].high >= rates[i].high) isPivotH = false;
         if(rates[i - k].low  <= rates[i].low)  isPivotL = false;
        }

      if(isPivotL)
        {
         double zLow = rates[i].low;
         double zHigh = MathMin(rates[i].low + bandCap, MathMin(rates[i].open, rates[i].close));
         if(zHigh <= zLow)
            zHigh = zLow + bandCap * 0.55;

         double validLow = zLow;
         double validHigh = zHigh;
         bool validSnr = CheckValidSupportAtPivot(rates, i, avgRange, validLow, validHigh);
         if(validSnr && (validHigh - validLow) > bandCap)
            validHigh = validLow + bandCap;

         SSnrZone z;
         ZeroMemory(z);
         z.priceLow = validSnr ? validLow : zLow;
         z.priceHigh = validSnr ? validHigh : zHigh;
         z.midPrice = 0.5 * (z.priceLow + z.priceHigh);
         z.createdTime = rates[i].time;
         z.lastTouchTime = rates[i].time;
         z.tf = tf;
         z.role = ROLE_SUPPORT;
         z.state = ZSTATE_ACTIVE;
         z.basePattern = BASE_NONE;
         z.touchCount = 1;
         z.isValidEngulfSnr = validSnr;
         z.hadSupportTouch = true;
         AddOrMergeZone(z, mergeDist);
        }

      if(isPivotH)
        {
         double zHigh = rates[i].high;
         double zLow = MathMax(rates[i].high - bandCap, MathMax(rates[i].open, rates[i].close));
         if(zLow >= zHigh)
            zLow = zHigh - bandCap * 0.55;

         double validLow = zLow;
         double validHigh = zHigh;
         bool validSnr = CheckValidResistanceAtPivot(rates, i, avgRange, validLow, validHigh);
         if(validSnr && (validHigh - validLow) > bandCap)
            validLow = validHigh - bandCap;

         SSnrZone z;
         ZeroMemory(z);
         z.priceLow = validSnr ? validLow : zLow;
         z.priceHigh = validSnr ? validHigh : zHigh;
         z.midPrice = 0.5 * (z.priceLow + z.priceHigh);
         z.createdTime = rates[i].time;
         z.lastTouchTime = rates[i].time;
         z.tf = tf;
         z.role = ROLE_RESISTANCE;
         z.state = ZSTATE_ACTIVE;
         z.basePattern = BASE_NONE;
         z.touchCount = 1;
         z.isValidEngulfSnr = validSnr;
         z.hadResistTouch = true;
         AddOrMergeZone(z, mergeDist);
        }
     }
  }

void CSnrEngine::ScoreAndClassifyZones(const MqlRates &structRates[], const double avgEntryRange)
  {
   int total = ArraySize(m_zones);
   int bars = ArraySize(structRates);
   if(total == 0 || bars < 5)
      return;

   double curPrice = structRates[1].close;

   for(int i = 0; i < total; i++)
     {
      // Cap zone thickness relative to entry TF range so SL distances stay realistic on Gold and Forex.
      double maxWidth = avgEntryRange * 0.90;
      if(maxWidth > 0.0 && (m_zones[i].priceHigh - m_zones[i].priceLow) > maxWidth)
        {
         double half = maxWidth * 0.5;
         m_zones[i].priceLow  = m_zones[i].midPrice - half;
         m_zones[i].priceHigh = m_zones[i].midPrice + half;
        }

      // Count historical reactions on the structural timeframe for accurate Key Level ranking.
      int extraTouches = 0;
      int lastReactionBar = 9999;
      for(int b = bars - 2; b >= 1; b--)
        {
         if(structRates[b].time < m_zones[i].createdTime)
            continue;
         if(lastReactionBar - b < 3)
            continue;

         bool touchedFromAbove = (structRates[b].low <= m_zones[i].priceHigh &&
                                  structRates[b].close >= m_zones[i].priceLow &&
                                  structRates[b].open >= m_zones[i].priceLow);
         bool touchedFromBelow = (structRates[b].high >= m_zones[i].priceLow &&
                                  structRates[b].close <= m_zones[i].priceHigh &&
                                  structRates[b].open <= m_zones[i].priceHigh);

         if(touchedFromAbove)
           {
            m_zones[i].hadSupportTouch = true;
            extraTouches++;
            lastReactionBar = b;
            m_zones[i].lastTouchTime = structRates[b].time;
           }
         else if(touchedFromBelow)
           {
            m_zones[i].hadResistTouch = true;
            extraTouches++;
            lastReactionBar = b;
            m_zones[i].lastTouchTime = structRates[b].time;
           }
        }

      if(extraTouches > m_zones[i].touchCount)
         m_zones[i].touchCount = extraTouches;

      if(m_zones[i].hadSupportTouch && m_zones[i].hadResistTouch)
         m_zones[i].isSwapZone = true;

      int tfW = PA_TfWeight(m_zones[i].tf);
      int score = tfW * 2 + MathMin(5, m_zones[i].touchCount);
      if(m_zones[i].isValidEngulfSnr) score += 2;
      if(m_zones[i].isSwapZone)       score += 2;
      m_zones[i].strengthScore = score;

      m_zones[i].isKeyLevel = (tfW >= 3 || (m_zones[i].touchCount >= 3 && tfW >= 2) || (m_zones[i].isSwapZone && m_zones[i].touchCount >= 2));

      if(curPrice >= m_zones[i].priceHigh)
         m_zones[i].role = m_zones[i].isSwapZone ? ROLE_SWAP_BULL : ROLE_SUPPORT;
      else if(curPrice <= m_zones[i].priceLow)
         m_zones[i].role = m_zones[i].isSwapZone ? ROLE_SWAP_BEAR : ROLE_RESISTANCE;
     }

   // Sort strongest zones first so lookups and chart visuals prioritize key levels.
   for(int i = 0; i < total - 1; i++)
     {
      for(int j = i + 1; j < total; j++)
        {
         if(m_zones[j].strengthScore > m_zones[i].strengthScore)
           {
            SSnrZone tmp = m_zones[i];
            m_zones[i] = m_zones[j];
            m_zones[j] = tmp;
           }
        }
     }

   if(total > 36)
      ArrayResize(m_zones, 36);
  }

bool CSnrEngine::Rebuild(const ENUM_TIMEFRAMES macroTf1, const ENUM_TIMEFRAMES macroTf2, const ENUM_TIMEFRAMES structTf, const ENUM_TIMEFRAMES entryTf)
  {
   ArrayResize(m_zones, 0);

   MqlRates structRates[];
   ArraySetAsSeries(structRates, true);
   int copied = CopyRates(m_symbol, structTf, 0, 220, structRates);
   if(copied < 30)
      return false;

   // Keep SNR zone clustering on H1+ even when entry triggers run on M15 to avoid noisy micro-zones.
   ENUM_TIMEFRAMES zoneAnchorTf = (entryTf < PERIOD_H1) ? PERIOD_H1 : entryTf;
   MqlRates anchorRates[];
   ArraySetAsSeries(anchorRates, true);
   int copiedAnchor = CopyRates(m_symbol, zoneAnchorTf, 0, 80, anchorRates);
   double avgAnchorRange = (copiedAnchor >= 25) ? PA_AvgCandleRange(anchorRates, 1, 35) : PA_AvgCandleRange(structRates, 1, 35);
   if(avgAnchorRange <= 0.0)
      return false;

   double mergeDist = avgAnchorRange * m_zoneMergeFactor;
   double pivotBandCap = avgAnchorRange * 0.70;

   ExtractTimeframeZones(macroTf1, 100, mergeDist, pivotBandCap);
   ExtractTimeframeZones(macroTf2, 160, mergeDist, pivotBandCap);
   ExtractTimeframeZones(structTf, 220, mergeDist, pivotBandCap);
   if(zoneAnchorTf != structTf)
      ExtractTimeframeZones(zoneAnchorTf, 160, mergeDist * 0.75, pivotBandCap * 0.85);

   ScoreAndClassifyZones(structRates, avgAnchorRange);
   return (ArraySize(m_zones) > 0);
  }

bool CSnrEngine::GetZone(const int idx, SSnrZone &outZone) const
  {
   if(idx < 0 || idx >= ArraySize(m_zones))
      return false;
   outZone = m_zones[idx];
   return true;
  }

bool CSnrEngine::SetZone(const int idx, const SSnrZone &updated)
  {
   if(idx < 0 || idx >= ArraySize(m_zones))
      return false;
   m_zones[idx] = updated;
   return true;
  }

bool CSnrEngine::FindNearestOpposingZone(const ENUM_TREND_DIR dir, const double refPrice, SSnrZone &outZone, const bool majorOnly) const
  {
   bool found = false;
   double bestDist = DBL_MAX;
   int total = ArraySize(m_zones);

   for(int i = 0; i < total; i++)
     {
      if(m_zones[i].strengthScore < 3)
         continue;
      // Ignore minor H1 zones in runner mode so TP targets institutional HTF Key Levels.
      if(majorOnly && PA_TfWeight(m_zones[i].tf) < 2 && !m_zones[i].isKeyLevel && m_zones[i].strengthScore < 7)
         continue;

      if(dir == TREND_BULL && m_zones[i].priceLow > refPrice)
        {
         double d = m_zones[i].priceLow - refPrice;
         if(d < bestDist)
           {
            bestDist = d;
            outZone = m_zones[i];
            found = true;
           }
        }
      else if(dir == TREND_BEAR && m_zones[i].priceHigh < refPrice)
        {
         double d = refPrice - m_zones[i].priceHigh;
         if(d < bestDist)
           {
            bestDist = d;
            outZone = m_zones[i];
            found = true;
           }
        }
     }
   return found;
  }

bool CSnrEngine::FindZoneNearPrice(const double price, const double tolerance, const bool keyOnly, SSnrZone &outZone) const
  {
   bool found = false;
   int bestScore = -1;
   int total = ArraySize(m_zones);

   for(int i = 0; i < total; i++)
     {
      if(keyOnly && !m_zones[i].isKeyLevel)
         continue;
      if(price >= m_zones[i].priceLow - tolerance && price <= m_zones[i].priceHigh + tolerance)
        {
         if(m_zones[i].strengthScore > bestScore)
           {
            bestScore = m_zones[i].strengthScore;
            outZone = m_zones[i];
            found = true;
           }
        }
     }
   return found;
  }

#endif
