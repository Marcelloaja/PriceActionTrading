#ifndef PRICE_ACTION_XAU_FAKEOUT_ENGINE_MQH
#define PRICE_ACTION_XAU_FAKEOUT_ENGINE_MQH

#include "Types.mqh"
#include "SnrEngine.mqh"

class CFakeoutEngine
  {
private:
   string m_symbol;
   int    m_maxEngulfBars;

public:
          CFakeoutEngine();
   void   Init(const string symbol, const int maxEngulfBars);
   bool   Detect(const ENUM_TIMEFRAMES entryTf, const CSnrEngine &snr, SFakeoutSignal &outSignal) const;
  };

CFakeoutEngine::CFakeoutEngine()
  {
   m_symbol = "";
   m_maxEngulfBars = 3;
  }

void CFakeoutEngine::Init(const string symbol, const int maxEngulfBars)
  {
   m_symbol = symbol;
   m_maxEngulfBars = MathMax(1, MathMin(5, maxEngulfBars));
  }

// Detect false breakouts (liquidity sweeps) where price pierces a significant SNR or Key Level then snaps back inside.
bool CFakeoutEngine::Detect(const ENUM_TIMEFRAMES entryTf, const CSnrEngine &snr, SFakeoutSignal &outSignal) const
  {
   ZeroMemory(outSignal);

   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_symbol, entryTf, 0, 40, rates);
   if(copied < 15)
      return false;

   double avgRange = PA_AvgCandleRange(rates, 1, 25);
   if(avgRange <= 0.0)
      return false;

   double minSweep = avgRange * 0.15;
   double maxSweep = avgRange * 1.85;
   int zoneCount = snr.GetZoneCount();

   int bestScore = -1;
   SFakeoutSignal best;
   ZeroMemory(best);

   for(int i = 0; i < zoneCount; i++)
     {
      SSnrZone z;
      if(!snr.GetZone(i, z))
         continue;
      if(z.strengthScore < 6)
         continue;

      // Bear trap (bullish fakeout): bar 1 or bar 2 pierced below support, bar 1 closed cleanly back above.
      double lowestSweep = MathMin(rates[1].low, rates[2].low);
      double sweepDepthBull = z.priceLow - lowestSweep;
      bool bullSnapClose = (rates[1].close > z.priceLow && PA_IsBullish(rates[1]));

      if(sweepDepthBull >= minSweep && sweepDepthBull <= maxSweep && bullSnapClose)
        {
         bool bar2FakeBreak = (rates[2].close < z.priceLow && rates[3].close >= z.priceLow);
         bool bar1WickSweep = (rates[1].low < z.priceLow && PA_LowerWick(rates[1]) >= avgRange * 0.45);
         int engulfBearIdx = -1;
         bool engulfSnap = PA_IsBullishEngulfingMulti(rates, 1, m_maxEngulfBars, engulfBearIdx);
         bool pinSnap = PA_IsBullishPinBar(rates[1], avgRange);

         if((bar2FakeBreak && (engulfSnap || rates[1].close > rates[2].open)) || (bar1WickSweep && (pinSnap || engulfSnap)))
           {
            int sc = z.strengthScore + (z.isKeyLevel ? 3 : 0) + (engulfSnap ? 2 : 0) + (bar2FakeBreak ? 2 : 1);
            if(sc > bestScore)
              {
               bestScore = sc;
               best.detected = true;
               best.direction = TREND_BULL;
               best.time = rates[1].time;
               best.levelPrice = z.priceLow;
               best.sweepExtreme = lowestSweep;
               best.closePrice = rates[1].close;
               best.atKeyLevel = z.isKeyLevel;
               best.isEngulfingSnap = engulfSnap;
               best.strengthBonus = z.isKeyLevel ? 3 : 2;
               best.reason = bar2FakeBreak ? "2-Bar Bullish Fakeout Trap" : "Wick Liquidity Sweep at Support";
              }
           }
        }

      // Bull trap (bearish fakeout): bar 1 or bar 2 pierced above resistance, bar 1 closed cleanly back below.
      double highestSweep = MathMax(rates[1].high, rates[2].high);
      double sweepDepthBear = highestSweep - z.priceHigh;
      bool bearSnapClose = (rates[1].close < z.priceHigh && PA_IsBearish(rates[1]));

      if(sweepDepthBear >= minSweep && sweepDepthBear <= maxSweep && bearSnapClose)
        {
         bool bar2FakeBreak = (rates[2].close > z.priceHigh && rates[3].close <= z.priceHigh);
         bool bar1WickSweep = (rates[1].high > z.priceHigh && PA_UpperWick(rates[1]) >= avgRange * 0.45);
         int engulfBullIdx = -1;
         bool engulfSnap = PA_IsBearishEngulfingMulti(rates, 1, m_maxEngulfBars, engulfBullIdx);
         bool pinSnap = PA_IsBearishPinBar(rates[1], avgRange);

         if((bar2FakeBreak && (engulfSnap || rates[1].close < rates[2].open)) || (bar1WickSweep && (pinSnap || engulfSnap)))
           {
            int sc = z.strengthScore + (z.isKeyLevel ? 3 : 0) + (engulfSnap ? 2 : 0) + (bar2FakeBreak ? 2 : 1);
            if(sc > bestScore)
              {
               bestScore = sc;
               best.detected = true;
               best.direction = TREND_BEAR;
               best.time = rates[1].time;
               best.levelPrice = z.priceHigh;
               best.sweepExtreme = highestSweep;
               best.closePrice = rates[1].close;
               best.atKeyLevel = z.isKeyLevel;
               best.isEngulfingSnap = engulfSnap;
               best.strengthBonus = z.isKeyLevel ? 3 : 2;
               best.reason = bar2FakeBreak ? "2-Bar Bearish Fakeout Trap" : "Wick Liquidity Sweep at Resistance";
              }
           }
        }
     }

   if(best.detected)
     {
      outSignal = best;
      return true;
     }
   return false;
  }

#endif
