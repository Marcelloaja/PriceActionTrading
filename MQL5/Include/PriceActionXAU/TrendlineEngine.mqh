#ifndef PRICE_ACTION_XAU_TRENDLINE_ENGINE_MQH
#define PRICE_ACTION_XAU_TRENDLINE_ENGINE_MQH

#include "Types.mqh"
#include "MarketStructure.mqh"
#include "SnrEngine.mqh"

class CTrendlineEngine
  {
private:
   string     m_symbol;
   STrendline m_bullLine;
   STrendline m_bearLine;

   double     ProjectLine(const int shift1, const double price1, const int shift2, const double price2, const int targetShift) const;
   bool       BuildBestLine(const ENUM_TIMEFRAMES tf, const ENUM_TREND_DIR dir, const CMarketStructure &ms, const CSnrEngine &snr, STrendline &outLine) const;

public:
              CTrendlineEngine();
   void       Init(const string symbol);
   bool       Analyze(const ENUM_TIMEFRAMES tf, const CMarketStructure &ms, const CSnrEngine &snr);

   STrendline GetBullLine() const { return m_bullLine; }
   STrendline GetBearLine() const { return m_bearLine; }
   bool       IsTouchingTrendline(const ENUM_TREND_DIR dir, const double barLow, const double barHigh, const double barClose, const double tolerance, STrendline &outLine) const;
  };

CTrendlineEngine::CTrendlineEngine()
  {
   m_symbol = "";
   ZeroMemory(m_bullLine);
   ZeroMemory(m_bearLine);
  }

void CTrendlineEngine::Init(const string symbol)
  {
   m_symbol = symbol;
  }

double CTrendlineEngine::ProjectLine(const int shift1, const double price1, const int shift2, const double price2, const int targetShift) const
  {
   if(shift1 == shift2)
      return price2;
   double slopePerBar = (price2 - price1) / (double)(shift1 - shift2);
   return price1 + slopePerBar * (double)(shift1 - targetShift);
  }

// Construct an objective swing trendline with zero body violations between anchors and check SNR intersection.
bool CTrendlineEngine::BuildBestLine(const ENUM_TIMEFRAMES tf, const ENUM_TREND_DIR dir, const CMarketStructure &ms, const CSnrEngine &snr, STrendline &outLine) const
  {
   ZeroMemory(outLine);

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_symbol, tf, 0, 200, rates);
   if(copied < 30)
      return false;

   double avgRange = PA_AvgCandleRange(rates, 1, 40);
   if(avgRange <= 0.0)
      return false;

   SSwingPoint swings[];
   ENUM_SWING_TYPE targetType = (dir == TREND_BULL) ? SWING_LOW : SWING_HIGH;
   if(!ms.GetRecentSwingsByType(targetType, 6, swings) || ArraySize(swings) < 2)
      return false;

   int sCount = ArraySize(swings);
   int bestScore = -1;
   STrendline best;
   ZeroMemory(best);

   for(int newerIdx = 0; newerIdx < sCount - 1; newerIdx++)
     {
      for(int olderIdx = newerIdx + 1; olderIdx < sCount; olderIdx++)
        {
         SSwingPoint p1 = swings[olderIdx];
         SSwingPoint p2 = swings[newerIdx];

         if(p1.barIndex <= p2.barIndex + 3 || p1.barIndex >= copied - 1)
            continue;

         // Bullish trendline must slope upward; bearish trendline must slope downward.
         if(dir == TREND_BULL && p2.price <= p1.price)
            continue;
         if(dir == TREND_BEAR && p2.price >= p1.price)
            continue;

         bool violated = false;
         int touches = 2;
         double tol = avgRange * 0.25;
         int lastTouchBar = p1.barIndex;

         for(int b = p1.barIndex - 1; b >= 1; b--)
           {
            double lineP = ProjectLine(p1.barIndex, p1.price, p2.barIndex, p2.price, b);
            double bodyLow = MathMin(rates[b].open, rates[b].close);
            double bodyHigh = MathMax(rates[b].open, rates[b].close);

            if(dir == TREND_BULL)
              {
               if(bodyLow < lineP - avgRange * 0.30)
                 {
                  violated = true;
                  break;
                 }
               if(b != p2.barIndex && MathAbs(rates[b].low - lineP) <= tol && (lastTouchBar - b) >= 4)
                 {
                  touches++;
                  lastTouchBar = b;
                 }
              }
            else
              {
               if(bodyHigh > lineP + avgRange * 0.30)
                 {
                  violated = true;
                  break;
                 }
               if(b != p2.barIndex && MathAbs(rates[b].high - lineP) <= tol && (lastTouchBar - b) >= 4)
                 {
                  touches++;
                  lastTouchBar = b;
                 }
              }
           }

         if(violated)
            continue;

         double projNow = ProjectLine(p1.barIndex, p1.price, p2.barIndex, p2.price, 1);
         SSnrZone confZone;
         bool hasConf = snr.FindZoneNearPrice(projNow, avgRange * 0.70, false, confZone);

         int score = touches * 3 + (hasConf ? 3 : 0);
         if(score > bestScore)
           {
            bestScore = score;
            best.time1 = p1.time;
            best.price1 = p1.price;
            best.time2 = p2.time;
            best.price2 = p2.price;
            best.shift1 = p1.barIndex;
            best.shift2 = p2.barIndex;
            best.direction = dir;
            best.tf = tf;
            best.touchCount = touches;
            best.projectedPrice = projNow;
            best.isValid = true;
            best.hasSnrConfluence = hasConf;
            best.confluenceZoneMid = hasConf ? confZone.midPrice : 0.0;
           }
        }
     }

   if(best.isValid)
     {
      outLine = best;
      return true;
     }
   return false;
  }

bool CTrendlineEngine::Analyze(const ENUM_TIMEFRAMES tf, const CMarketStructure &ms, const CSnrEngine &snr)
  {
   ZeroMemory(m_bullLine);
   ZeroMemory(m_bearLine);

   bool b1 = BuildBestLine(tf, TREND_BULL, ms, snr, m_bullLine);
   bool b2 = BuildBestLine(tf, TREND_BEAR, ms, snr, m_bearLine);
   return (b1 || b2);
  }

bool CTrendlineEngine::IsTouchingTrendline(const ENUM_TREND_DIR dir, const double barLow, const double barHigh, const double barClose, const double tolerance, STrendline &outLine) const
  {
   if(dir == TREND_BULL && m_bullLine.isValid)
     {
      if(barLow <= m_bullLine.projectedPrice + tolerance && barClose >= m_bullLine.projectedPrice - tolerance * 0.35)
        {
         outLine = m_bullLine;
         return true;
        }
     }
   else if(dir == TREND_BEAR && m_bearLine.isValid)
     {
      if(barHigh >= m_bearLine.projectedPrice - tolerance && barClose <= m_bearLine.projectedPrice + tolerance * 0.35)
        {
         outLine = m_bearLine;
         return true;
        }
     }
   return false;
  }

#endif
