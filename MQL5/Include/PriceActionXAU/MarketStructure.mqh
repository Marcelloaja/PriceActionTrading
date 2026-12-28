#ifndef PRICE_ACTION_XAU_MARKET_STRUCTURE_MQH
#define PRICE_ACTION_XAU_MARKET_STRUCTURE_MQH

#include "Types.mqh"

struct SStructureSnapshot
  {
   ENUM_TIMEFRAMES tf;
   ENUM_TREND_DIR  trend;
   double          lastHigh;
   datetime        lastHighTime;
   double          prevHigh;
   double          lastLow;
   datetime        lastLowTime;
   double          prevLow;
   double          protectedLow;
   double          protectedHigh;
   bool            hasRecentBos;
   ENUM_TREND_DIR  bosDir;
   bool            hasRecentChoch;
   ENUM_TREND_DIR  chochDir;
   int             swingCount;
  };

class CMarketStructure
  {
private:
   string          m_symbol;
   int             m_leftBars;
   int             m_rightBars;
   double          m_minLegFactor;
   SSwingPoint     m_swings[];
   SStructureSnapshot m_snapshot;

   bool            IsPivotHigh(const MqlRates &rates[], const int idx) const;
   bool            IsPivotLow(const MqlRates &rates[], const int idx) const;
   void            NormalizeAlternatingSwings(SSwingPoint &raw[], const double minLeg);
   void            LabelSwings();
   void            EvaluateStructure(const MqlRates &rates[]);

public:
                   CMarketStructure();
   void            Init(const string symbol, const int leftBars, const int rightBars, const double minLegFactor);
   bool            Analyze(const ENUM_TIMEFRAMES tf, const int lookbackBars = 220);

   SStructureSnapshot GetSnapshot() const { return m_snapshot; }
   int             GetSwingCount() const { return ArraySize(m_swings); }
   bool            GetSwing(const int idx, SSwingPoint &outSwing) const;
   bool            GetRecentSwingsByType(const ENUM_SWING_TYPE type, const int maxCount, SSwingPoint &outSwings[]) const;
   double          GetProtectedSwingForTrailing(const ENUM_TREND_DIR posDir) const;
  };

CMarketStructure::CMarketStructure()
  {
   m_symbol = "";
   m_leftBars = 3;
   m_rightBars = 3;
   m_minLegFactor = 1.2;
   ZeroMemory(m_snapshot);
  }

void CMarketStructure::Init(const string symbol, const int leftBars, const int rightBars, const double minLegFactor)
  {
   m_symbol = symbol;
   m_leftBars = MathMax(2, leftBars);
   m_rightBars = MathMax(2, rightBars);
   m_minLegFactor = MathMax(0.5, minLegFactor);
  }

bool CMarketStructure::IsPivotHigh(const MqlRates &rates[], const int idx) const
  {
   double pivot = rates[idx].high;
   for(int i = 1; i <= m_leftBars; i++)
     {
      if(rates[idx + i].high > pivot)
         return false;
     }
   for(int i = 1; i <= m_rightBars; i++)
     {
      if(rates[idx - i].high >= pivot)
         return false;
     }
   return true;
  }

bool CMarketStructure::IsPivotLow(const MqlRates &rates[], const int idx) const
  {
   double pivot = rates[idx].low;
   for(int i = 1; i <= m_leftBars; i++)
     {
      if(rates[idx + i].low < pivot)
         return false;
     }
   for(int i = 1; i <= m_rightBars; i++)
     {
      if(rates[idx - i].low <= pivot)
         return false;
     }
   return true;
  }

// Keep strictly alternating A-shape highs and V-shape lows while merging insignificant noise legs.
void CMarketStructure::NormalizeAlternatingSwings(SSwingPoint &raw[], const double minLeg)
  {
   ArrayResize(m_swings, 0);
   int total = ArraySize(raw);
   if(total == 0)
      return;

   for(int i = 0; i < total; i++)
     {
      int curCount = ArraySize(m_swings);
      if(curCount == 0)
        {
         ArrayResize(m_swings, 1);
         m_swings[0] = raw[i];
         continue;
        }

      SSwingPoint last = m_swings[curCount - 1];
      if(raw[i].type == last.type)
        {
         bool replace = (raw[i].type == SWING_HIGH) ? (raw[i].price > last.price) : (raw[i].price < last.price);
         if(replace)
            m_swings[curCount - 1] = raw[i];
        }
      else
        {
         double dist = MathAbs(raw[i].price - last.price);
         if(dist < minLeg)
            continue;
         ArrayResize(m_swings, curCount + 1);
         m_swings[curCount] = raw[i];
        }
     }
  }

void CMarketStructure::LabelSwings()
  {
   double prevH = 0.0;
   double prevL = 0.0;
   int total = ArraySize(m_swings);

   for(int i = 0; i < total; i++)
     {
      m_swings[i].label = LABEL_NONE;
      if(m_swings[i].type == SWING_HIGH)
        {
         if(prevH > 0.0)
            m_swings[i].label = (m_swings[i].price > prevH) ? LABEL_HH : LABEL_LH;
         prevH = m_swings[i].price;
        }
      else
        {
         if(prevL > 0.0)
            m_swings[i].label = (m_swings[i].price > prevL) ? LABEL_HL : LABEL_LL;
         prevL = m_swings[i].price;
        }
     }
  }

void CMarketStructure::EvaluateStructure(const MqlRates &rates[])
  {
   m_snapshot.trend = TREND_NONE;
   m_snapshot.lastHigh = 0.0;
   m_snapshot.prevHigh = 0.0;
   m_snapshot.lastLow = 0.0;
   m_snapshot.prevLow = 0.0;
   m_snapshot.lastHighTime = 0;
   m_snapshot.lastLowTime = 0;
   m_snapshot.protectedLow = 0.0;
   m_snapshot.protectedHigh = 0.0;
   m_snapshot.hasRecentBos = false;
   m_snapshot.bosDir = TREND_NONE;
   m_snapshot.hasRecentChoch = false;
   m_snapshot.chochDir = TREND_NONE;

   int total = ArraySize(m_swings);
   m_snapshot.swingCount = total;
   if(total < 4)
      return;

   int hFound = 0;
   int lFound = 0;
   for(int i = total - 1; i >= 0 && (hFound < 2 || lFound < 2); i--)
     {
      if(m_swings[i].type == SWING_HIGH && hFound < 2)
        {
         if(hFound == 0)
           {
            m_snapshot.lastHigh = m_swings[i].price;
            m_snapshot.lastHighTime = m_swings[i].time;
           }
         else
            m_snapshot.prevHigh = m_swings[i].price;
         hFound++;
        }
      else if(m_swings[i].type == SWING_LOW && lFound < 2)
        {
         if(lFound == 0)
           {
            m_snapshot.lastLow = m_swings[i].price;
            m_snapshot.lastLowTime = m_swings[i].time;
           }
         else
            m_snapshot.prevLow = m_swings[i].price;
         lFound++;
        }
     }

   if(hFound < 2 || lFound < 2)
      return;

   bool hh = (m_snapshot.lastHigh > m_snapshot.prevHigh);
   bool hl = (m_snapshot.lastLow  > m_snapshot.prevLow);
   bool lh = (m_snapshot.lastHigh < m_snapshot.prevHigh);
   bool ll = (m_snapshot.lastLow  < m_snapshot.prevLow);

   double lastClose = rates[1].close;

   if(hh && hl)
     {
      m_snapshot.trend = TREND_BULL;
      m_snapshot.protectedLow = m_snapshot.lastLow;
     }
   else if(lh && ll)
     {
      m_snapshot.trend = TREND_BEAR;
      m_snapshot.protectedHigh = m_snapshot.lastHigh;
     }
   else
     {
      // Resolve structure transition when close already broke the opposing pivot.
      if(lastClose > m_snapshot.lastHigh && hl)
        {
         m_snapshot.trend = TREND_BULL;
         m_snapshot.protectedLow = m_snapshot.lastLow;
        }
      else if(lastClose < m_snapshot.lastLow && lh)
        {
         m_snapshot.trend = TREND_BEAR;
         m_snapshot.protectedHigh = m_snapshot.lastHigh;
        }
     }

   // Detect BOS and CHoCH on the most recent closed bars.
   int checkBars = MathMin(6, ArraySize(rates) - 2);
   for(int b = 1; b <= checkBars; b++)
     {
      if(m_snapshot.trend == TREND_BULL)
        {
         if(rates[b].close > m_snapshot.lastHigh && rates[b + 1].close <= m_snapshot.lastHigh)
           {
            m_snapshot.hasRecentBos = true;
            m_snapshot.bosDir = TREND_BULL;
           }
         if(m_snapshot.protectedLow > 0.0 && rates[b].close < m_snapshot.protectedLow)
           {
            m_snapshot.hasRecentChoch = true;
            m_snapshot.chochDir = TREND_BEAR;
            m_snapshot.trend = TREND_BEAR;
            m_snapshot.protectedHigh = m_snapshot.lastHigh;
            break;
           }
        }
      else if(m_snapshot.trend == TREND_BEAR)
        {
         if(rates[b].close < m_snapshot.lastLow && rates[b + 1].close >= m_snapshot.lastLow)
           {
            m_snapshot.hasRecentBos = true;
            m_snapshot.bosDir = TREND_BEAR;
           }
         if(m_snapshot.protectedHigh > 0.0 && rates[b].close > m_snapshot.protectedHigh)
           {
            m_snapshot.hasRecentChoch = true;
            m_snapshot.chochDir = TREND_BULL;
            m_snapshot.trend = TREND_BULL;
            m_snapshot.protectedLow = m_snapshot.lastLow;
            break;
           }
        }
     }
  }

bool CMarketStructure::Analyze(const ENUM_TIMEFRAMES tf, const int lookbackBars)
  {
   ZeroMemory(m_snapshot);
   m_snapshot.tf = tf;
   ArrayResize(m_swings, 0);

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_symbol, tf, 0, lookbackBars, rates);
   int minNeeded = m_leftBars + m_rightBars + 10;
   if(copied < minNeeded)
      return false;

   double avgRange = PA_AvgCandleRange(rates, 1, MathMin(50, copied - 2));
   double minLeg = avgRange * m_minLegFactor;

   // Collect chronological pivots oldest -> newest for consistent HH/HL/LH/LL progression.
   SSwingPoint raw[];
   ArrayResize(raw, 0);
   int oldest = copied - 1 - m_leftBars;
   int newest = m_rightBars + 1;

   for(int i = oldest; i >= newest; i--)
     {
      bool isH = IsPivotHigh(rates, i);
      bool isL = IsPivotLow(rates, i);
      if(!isH && !isL)
         continue;

      // On an outside bar that qualifies as both, keep the side aligned with bar direction.
      if(isH && isL)
        {
         if(PA_IsBullish(rates[i]))
            isH = false;
         else
            isL = false;
        }

      int n = ArraySize(raw);
      ArrayResize(raw, n + 1);
      raw[n].barIndex = i;
      raw[n].time = rates[i].time;
      raw[n].price = isH ? rates[i].high : rates[i].low;
      raw[n].type = isH ? SWING_HIGH : SWING_LOW;
      raw[n].label = LABEL_NONE;
      raw[n].engulfConfirmed = false;
      raw[n].breakoutConfirmed = false;
      raw[n].tf = tf;
     }

   NormalizeAlternatingSwings(raw, minLeg);
   LabelSwings();
   EvaluateStructure(rates);
   return true;
  }

bool CMarketStructure::GetSwing(const int idx, SSwingPoint &outSwing) const
  {
   if(idx < 0 || idx >= ArraySize(m_swings))
      return false;
   outSwing = m_swings[idx];
   return true;
  }

bool CMarketStructure::GetRecentSwingsByType(const ENUM_SWING_TYPE type, const int maxCount, SSwingPoint &outSwings[]) const
  {
   ArrayResize(outSwings, 0);
   int total = ArraySize(m_swings);
   for(int i = total - 1; i >= 0 && ArraySize(outSwings) < maxCount; i--)
     {
      if(m_swings[i].type == type)
        {
         int n = ArraySize(outSwings);
         ArrayResize(outSwings, n + 1);
         outSwings[n] = m_swings[i];
        }
     }
   return (ArraySize(outSwings) > 0);
  }

double CMarketStructure::GetProtectedSwingForTrailing(const ENUM_TREND_DIR posDir) const
  {
   if(posDir == TREND_BULL)
      return (m_snapshot.protectedLow > 0.0) ? m_snapshot.protectedLow : m_snapshot.lastLow;
   if(posDir == TREND_BEAR)
      return (m_snapshot.protectedHigh > 0.0) ? m_snapshot.protectedHigh : m_snapshot.lastHigh;
   return 0.0;
  }

#endif
