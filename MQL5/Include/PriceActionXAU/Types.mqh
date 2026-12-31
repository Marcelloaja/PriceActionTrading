#ifndef PRICE_ACTION_XAU_TYPES_MQH
#define PRICE_ACTION_XAU_TYPES_MQH

#property strict

enum ENUM_TREND_DIR
  {
   TREND_NONE = 0,
   TREND_BULL = 1,
   TREND_BEAR = -1
  };

enum ENUM_SWING_TYPE
  {
   SWING_LOW  = -1,
   SWING_HIGH = 1
  };

enum ENUM_SWING_LABEL
  {
   LABEL_NONE = 0,
   LABEL_HH   = 1,
   LABEL_HL   = 2,
   LABEL_LH   = 3,
   LABEL_LL   = 4
  };

enum ENUM_ZONE_ROLE
  {
   ROLE_SUPPORT    = 1,
   ROLE_RESISTANCE = -1,
   ROLE_RBS        = 2,
   ROLE_SBR        = -2,
   ROLE_SWAP_BULL  = 3,
   ROLE_SWAP_BEAR  = -3
  };

enum ENUM_BASE_PATTERN
  {
   BASE_NONE = 0,
   BASE_RBR  = 1,
   BASE_DBD  = 2,
   BASE_DBR  = 3,
   BASE_RBD  = 4
  };

enum ENUM_ZONE_STATE
  {
   ZSTATE_ACTIVE           = 0,
   ZSTATE_BROKEN_WAIT_PB   = 1,
   ZSTATE_PULLBACK_TESTING = 2,
   ZSTATE_INVALIDATED      = 3
  };

enum ENUM_SETUP_TYPE
  {
   SETUP_NONE              = 0,
   SETUP_RBS_SBR_BASE      = 1,
   SETUP_SWAP_FLIP         = 2,
   SETUP_KEY_SNR_REJECTION = 3,
   SETUP_FAKEOUT_SWEEP     = 4,
   SETUP_TRENDLINE_SNR     = 5
  };

enum ENUM_NEWS_IMPACT
  {
   IMPACT_NONE   = 0,
   IMPACT_LOW    = 1,
   IMPACT_MEDIUM = 2,
   IMPACT_HIGH   = 3
  };

enum ENUM_NEWS_STATUS
  {
   NEWS_CLEAR           = 0,
   NEWS_BLOCKED_BEFORE  = 1,
   NEWS_BLOCKED_AFTER   = 2,
   NEWS_POST_OPPORTUNITY = 3
  };

enum ENUM_NEWS_BIAS
  {
   NBIAS_NEUTRAL = 0,
   NBIAS_BULL    = 1,
   NBIAS_BEAR    = -1
  };

enum ENUM_LOT_MODE
  {
   LOT_RISK_PERCENT = 0,
   LOT_FIXED        = 1
  };

enum ENUM_ENTRY_EXEC_MODE
  {
   ENTRY_MARKET         = 0,
   ENTRY_LIMIT_PULLBACK = 1
  };

struct SSwingPoint
  {
   int              barIndex;
   datetime         time;
   double           price;
   ENUM_SWING_TYPE  type;
   ENUM_SWING_LABEL label;
   bool             engulfConfirmed;
   bool             breakoutConfirmed;
   ENUM_TIMEFRAMES  tf;
  };

struct SSnrZone
  {
   double            priceLow;
   double            priceHigh;
   double            midPrice;
   datetime          createdTime;
   datetime          lastTouchTime;
   datetime          breakoutTime;
   ENUM_TIMEFRAMES   tf;
   ENUM_ZONE_ROLE    role;
   ENUM_ZONE_STATE   state;
   ENUM_BASE_PATTERN basePattern;
   int               touchCount;
   int               retestCount;
   int               strengthScore;
   bool              isValidEngulfSnr;
   bool              isKeyLevel;
   bool              isSwapZone;
   bool              isValidFlip;
   bool              hadSupportTouch;
   bool              hadResistTouch;
  };

struct STrendline
  {
   datetime        time1;
   double          price1;
   datetime        time2;
   double          price2;
   int             shift1;
   int             shift2;
   ENUM_TREND_DIR  direction;
   ENUM_TIMEFRAMES tf;
   int             touchCount;
   double          projectedPrice;
   bool            isValid;
   bool            hasSnrConfluence;
   double          confluenceZoneMid;
  };

struct SFakeoutSignal
  {
   bool            detected;
   ENUM_TREND_DIR  direction;
   datetime        time;
   double          levelPrice;
   double          sweepExtreme;
   double          closePrice;
   bool            atKeyLevel;
   bool            isEngulfingSnap;
   int             strengthBonus;
   string          reason;
  };

struct SNewsEvent
  {
   datetime         timeUtc;
   string           currency;
   string           title;
   ENUM_NEWS_IMPACT impact;
   string           source;
   string           forecastStr;
   string           previousStr;
   string           actualStr;
   bool             hasActual;
   double           actualVal;
   double           forecastVal;
  };

struct SNewsSnapshot
  {
   ENUM_NEWS_STATUS status;
   ENUM_NEWS_BIAS   bias;
   string           activeTitle;
   string           activeCurrency;
   string           activeSource;
   ENUM_NEWS_IMPACT activeImpact;
   datetime         activeEventUtc;
   int              minutesToEvent;
   string           nextHighTitle;
   string           nextHighCurrency;
   string           nextHighSource;
   datetime         nextHighUtc;
   int              minutesToNextHigh;
   int              totalLoaded;
   bool             ffLoaded;
   bool             invCsvLoaded;
   bool             mt5CalLoaded;
  };

struct STradeSetup
  {
   bool              valid;
   ENUM_TREND_DIR    direction;
   ENUM_SETUP_TYPE   setupType;
   ENUM_BASE_PATTERN basePattern;
   int               confluenceScore;
   double            entryPrice;
   double            limitPrice;
   double            stopLoss;
   double            takeProfit;
   double            rrRatio;
   double            zoneLow;
   double            zoneHigh;
   datetime          signalBarTime;
   bool              isCounterTrend;
   bool              postNewsSetup;
   string            setupTag;
   string            summary;
  };

struct SEaConfig
  {
   ENUM_TIMEFRAMES macroTf1;
   ENUM_TIMEFRAMES macroTf2;
   ENUM_TIMEFRAMES structTf;
   ENUM_TIMEFRAMES entryTf;

   int             swingLeftBars;
   int             swingRightBars;
   double          minSwingLegFactor;
   int             maxEngulfBars;
   int             maxBaseCandles;
   double          baseBodyRatio;
   double          impulseMultiplier;
   double          zoneMergeFactor;
   int             maxPullbackRetests;

   bool            followTrendOnly;
   bool            requireD1NonConflict;
   bool            allowCounterTrendAtKeyLevel;
   bool            enableRbsSbrBase;
   bool            enableSwapFlip;
   bool            enableKeySnrRejection;
   bool            enableFakeoutSweep;
   bool            enableTrendlineSnr;
   int             minConfluenceScore;

   bool            useSessionFilter;
   int             sessionStartHourUtc;
   int             sessionEndHourUtc;

   ENUM_LOT_MODE        lotMode;
   ENUM_ENTRY_EXEC_MODE entryExecMode;
   double               limitRetracePct;
   int                  limitExpiryBars;
   double               riskPercent;
   double               maxActualRiskPct;
   double               fixedLot;
   double               minRR;
   double               defaultRR;
   bool                 useMajorTpOnly;
   double               slBufferFactor;
   double               maxSpreadPoints;
   double               dailyMaxLossPct;
   int                  slCooldownBars;
   int                  maxOpenTradesSymbol;
   int                  maxOpenTradesTotal;

   bool                 usePartialTp;
   double               partialTpRR;
   double               partialClosePct;
   bool                 useBreakeven;
   double               breakevenTriggerRR;
   double               breakevenLockPoints;
   double               stepLockTriggerRR;
   double               stepLockProfitRR;
   bool                 useStructureTrailing;
   bool                 useCandleTrailing;
   double               candleTrailStartRR;
   int                  candleTrailLookback;
   double               trailingBufferFactor;

   bool            useNewsFilter;
   bool            filterMediumImpact;
   int             newsMinutesBeforeHigh;
   int             newsMinutesAfterHigh;
   int             newsMinutesBeforeMed;
   int             newsMinutesAfterMed;
   int             postNewsOpportunityMins;
   bool            protectBeforeHighNews;
   int             protectMinutesBefore;
   bool            useNewsBiasAlignment;
   bool            useForexFactoryWeb;
   bool            useInvestingCsv;
   bool            useMt5Calendar;
   int             newsRefreshMinutes;
   string          unifiedCsvPath;
   int             brokerUtcOffsetFallback;

   ulong           magicNumber;
   int             slippagePoints;
   bool            enableTradeJournal;
   string          journalCsvPath;
   bool            drawVisuals;
   bool            showHud;
  };

// Pure OHLC candle range average replaces indicator-based ATR.
double PA_AvgCandleRange(const MqlRates &rates[], const int startIdx, const int count)
  {
   int total = ArraySize(rates);
   if(total <= startIdx || count <= 0)
      return 0.0;

   int endIdx = MathMin(total - 1, startIdx + count - 1);
   double sum = 0.0;
   int n = 0;
   for(int i = startIdx; i <= endIdx; i++)
     {
      double r = rates[i].high - rates[i].low;
      if(r > 0.0)
        {
         sum += r;
         n++;
        }
     }
   return (n > 0) ? (sum / (double)n) : 0.0;
  }

double PA_AvgBodySize(const MqlRates &rates[], const int startIdx, const int count)
  {
   int total = ArraySize(rates);
   if(total <= startIdx || count <= 0)
      return 0.0;

   int endIdx = MathMin(total - 1, startIdx + count - 1);
   double sum = 0.0;
   int n = 0;
   for(int i = startIdx; i <= endIdx; i++)
     {
      sum += MathAbs(rates[i].close - rates[i].open);
      n++;
     }
   return (n > 0) ? (sum / (double)n) : 0.0;
  }

double PA_Body(const MqlRates &bar)
  {
   return MathAbs(bar.close - bar.open);
  }

double PA_Range(const MqlRates &bar)
  {
   return (bar.high - bar.low);
  }

double PA_UpperWick(const MqlRates &bar)
  {
   return bar.high - MathMax(bar.open, bar.close);
  }

double PA_LowerWick(const MqlRates &bar)
  {
   return MathMin(bar.open, bar.close) - bar.low;
  }

bool PA_IsBullish(const MqlRates &bar)
  {
   return (bar.close > bar.open);
  }

bool PA_IsBearish(const MqlRates &bar)
  {
   return (bar.close < bar.open);
  }

// One bearish candle killed by 1..maxEngulfBars consecutive bullish candles.
bool PA_IsBullishEngulfingMulti(const MqlRates &rates[], const int shift, const int maxEngulfBars, int &outBearShift)
  {
   outBearShift = -1;
   int total = ArraySize(rates);
   if(shift < 0 || shift >= total - 2)
      return false;

   if(!PA_IsBullish(rates[shift]))
      return false;

   double finalClose = rates[shift].close;
   int limit = MathMin(maxEngulfBars, total - shift - 2);
   if(limit < 1)
      return false;

   for(int span = 1; span <= limit; span++)
     {
      int bearIdx = shift + span;
      if(!PA_IsBearish(rates[bearIdx]))
         continue;

      bool allBullAfter = true;
      double lowestAfter = rates[shift].low;
      for(int k = shift; k < bearIdx; k++)
        {
         if(!PA_IsBullish(rates[k]))
           {
            allBullAfter = false;
            break;
           }
         if(rates[k].low < lowestAfter)
            lowestAfter = rates[k].low;
        }
      if(!allBullAfter)
         continue;

      double bearBody = PA_Body(rates[bearIdx]);
      double bullMove = finalClose - rates[bearIdx - 1].open;
      double clearTarget = rates[bearIdx].open + PA_UpperWick(rates[bearIdx]) * 0.5;
      if(finalClose > rates[bearIdx].open && finalClose >= clearTarget && bullMove > bearBody * 1.10)
        {
         outBearShift = bearIdx;
         return true;
        }
     }
   return false;
  }

// One bullish candle killed by 1..maxEngulfBars consecutive bearish candles.
bool PA_IsBearishEngulfingMulti(const MqlRates &rates[], const int shift, const int maxEngulfBars, int &outBullShift)
  {
   outBullShift = -1;
   int total = ArraySize(rates);
   if(shift < 0 || shift >= total - 2)
      return false;

   if(!PA_IsBearish(rates[shift]))
      return false;

   double finalClose = rates[shift].close;
   int limit = MathMin(maxEngulfBars, total - shift - 2);
   if(limit < 1)
      return false;

   for(int span = 1; span <= limit; span++)
     {
      int bullIdx = shift + span;
      if(!PA_IsBullish(rates[bullIdx]))
         continue;

      bool allBearAfter = true;
      for(int k = shift; k < bullIdx; k++)
        {
         if(!PA_IsBearish(rates[k]))
           {
            allBearAfter = false;
            break;
           }
        }
      if(!allBearAfter)
         continue;

      double bullBody = PA_Body(rates[bullIdx]);
      double bearMove = rates[bullIdx - 1].open - finalClose;
      double clearTarget = rates[bullIdx].open - PA_LowerWick(rates[bullIdx]) * 0.5;
      if(finalClose < rates[bullIdx].open && finalClose <= clearTarget && bearMove > bullBody * 1.10)
        {
         outBullShift = bullIdx;
         return true;
        }
     }
   return false;
  }

bool PA_IsBullishPinBar(const MqlRates &bar, const double avgRange)
  {
   double range = PA_Range(bar);
   if(range <= 0.0 || (avgRange > 0.0 && range < avgRange * 0.65))
      return false;

   double body = PA_Body(bar);
   double lowerWick = PA_LowerWick(bar);
   double upperWick = PA_UpperWick(bar);
   double closePos = (bar.close - bar.low) / range;

   return (lowerWick >= range * 0.52 &&
           lowerWick >= body * 1.5 &&
           upperWick <= range * 0.25 &&
           closePos >= 0.65);
  }

bool PA_IsBearishPinBar(const MqlRates &bar, const double avgRange)
  {
   double range = PA_Range(bar);
   if(range <= 0.0 || (avgRange > 0.0 && range < avgRange * 0.65))
      return false;

   double body = PA_Body(bar);
   double lowerWick = PA_LowerWick(bar);
   double upperWick = PA_UpperWick(bar);
   double closePos = (bar.high - bar.close) / range;

   return (upperWick >= range * 0.52 &&
           upperWick >= body * 1.5 &&
           lowerWick <= range * 0.25 &&
           closePos >= 0.65);
  }

double PA_NormalizePrice(const string symbol, const double price)
  {
   double tickSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   if(tickSize > 0.0)
      return NormalizeDouble(MathRound(price / tickSize) * tickSize, digits);
   return NormalizeDouble(price, digits);
  }

// Strip Exness suffixes (m, c, r, z, .pro) to isolate base and quote currencies.
void PA_ExtractCurrencies(const string symbol, string &baseOut, string &quoteOut)
  {
   string clean = symbol;
   StringToUpper(clean);

   int dotPos = StringFind(clean, ".");
   if(dotPos > 0)
      clean = StringSubstr(clean, 0, dotPos);

   string known[11] = {"XAU", "XAG", "USD", "EUR", "GBP", "JPY", "CHF", "CAD", "AUD", "NZD", "CNY"};
   baseOut = "";
   quoteOut = "";

   if(StringLen(clean) >= 6)
     {
      string first3 = StringSubstr(clean, 0, 3);
      string next3  = StringSubstr(clean, 3, 3);
      for(int i = 0; i < 11; i++)
        {
         if(first3 == known[i])
            baseOut = first3;
         if(next3 == known[i])
            quoteOut = next3;
        }
     }

   if(baseOut == "" && StringFind(clean, "GOLD") >= 0)
     {
      baseOut = "XAU";
      quoteOut = "USD";
     }
   if(baseOut == "")
      baseOut = SymbolInfoString(symbol, SYMBOL_CURRENCY_BASE);
   if(quoteOut == "")
      quoteOut = SymbolInfoString(symbol, SYMBOL_CURRENCY_PROFIT);

   StringToUpper(baseOut);
   StringToUpper(quoteOut);
  }

bool PA_IsGoldSymbol(const string symbol)
  {
   string baseCcy = "";
   string quoteCcy = "";
   PA_ExtractCurrencies(symbol, baseCcy, quoteCcy);
   return (baseCcy == "XAU" || StringFind(symbol, "GOLD") >= 0);
  }

bool PA_IsWithinSessionUtc(const int brokerUtcOffsetHours, const int startHourUtc, const int endHourUtc)
  {
   datetime utcNow = MQLInfoInteger(MQL_TESTER)
                     ? (datetime)(TimeCurrent() - brokerUtcOffsetHours * 3600)
                     : TimeGMT();
   MqlDateTime dt;
   TimeToStruct(utcNow, dt);
   int h = dt.hour;
   if(startHourUtc <= endHourUtc)
      return (h >= startHourUtc && h <= endHourUtc);
   return (h >= startHourUtc || h <= endHourUtc);
  }

string PA_TrendToString(const ENUM_TREND_DIR dir)
  {
   if(dir == TREND_BULL) return "BULL (HH/HL)";
   if(dir == TREND_BEAR) return "BEAR (LH/LL)";
   return "RANGE";
  }

string PA_BaseToString(const ENUM_BASE_PATTERN pat)
  {
   switch(pat)
     {
      case BASE_RBR: return "RBR";
      case BASE_DBD: return "DBD";
      case BASE_DBR: return "DBR";
      case BASE_RBD: return "RBD";
      default:       return "-";
     }
  }

string PA_SetupToString(const ENUM_SETUP_TYPE st)
  {
   switch(st)
     {
      case SETUP_RBS_SBR_BASE:      return "RBS/SBR + Base";
      case SETUP_SWAP_FLIP:         return "Swap/Flip Zone";
      case SETUP_KEY_SNR_REJECTION: return "Key SNR Valid";
      case SETUP_FAKEOUT_SWEEP:     return "Fakeout Sweep";
      case SETUP_TRENDLINE_SNR:     return "Trendline + SNR";
      default:                      return "None";
     }
  }

string PA_SetupShortCode(const ENUM_SETUP_TYPE st)
  {
   switch(st)
     {
      case SETUP_RBS_SBR_BASE:      return "RBS_BASE";
      case SETUP_SWAP_FLIP:         return "SWAP_FLIP";
      case SETUP_KEY_SNR_REJECTION: return "KEY_SNR";
      case SETUP_FAKEOUT_SWEEP:     return "FAKEOUT";
      case SETUP_TRENDLINE_SNR:     return "TL_SNR";
      default:                      return "NONE";
     }
  }

string PA_TfToString(const ENUM_TIMEFRAMES tf)
  {
   switch(tf)
     {
      case PERIOD_MN1: return "MN1";
      case PERIOD_W1:  return "W1";
      case PERIOD_D1:  return "D1";
      case PERIOD_H4:  return "H4";
      case PERIOD_H1:  return "H1";
      case PERIOD_M30: return "M30";
      case PERIOD_M15: return "M15";
      default:         return EnumToString(tf);
     }
  }

int PA_TfWeight(const ENUM_TIMEFRAMES tf)
  {
   switch(tf)
     {
      case PERIOD_MN1: return 5;
      case PERIOD_W1:  return 4;
      case PERIOD_D1:  return 3;
      case PERIOD_H4:  return 2;
      case PERIOD_H1:  return 1;
      default:         return 1;
     }
  }

#endif
