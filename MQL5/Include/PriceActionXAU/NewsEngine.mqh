#ifndef PRICE_ACTION_XAU_NEWS_ENGINE_MQH
#define PRICE_ACTION_XAU_NEWS_ENGINE_MQH

#include "Types.mqh"

class CNewsEngine
  {
private:
   string         m_symbol;
   string         m_baseCcy;
   string         m_quoteCcy;
   SEaConfig      m_cfg;
   SNewsEvent     m_events[];
   datetime       m_lastRefreshTime;
   bool           m_ffLoaded;
   bool           m_invCsvLoaded;
   bool           m_mt5CalLoaded;

   bool           IsRelevantCurrency(const string ccy) const;
   ENUM_NEWS_IMPACT ParseImpact(const string raw) const;
   double         ParseNumericValue(const string raw, bool &ok) const;
   datetime       GetCurrentUtcTime() const;
   int            GetBrokerUtcOffsetSeconds() const;
   datetime       ParseIsoUtc(const string isoStr) const;
   void           AddOrMergeEvent(const SNewsEvent &ev);

   bool           LoadUnifiedCsv();
   bool           LoadForexFactoryFeed();
   bool           ParseForexFactoryJson(const string json);
   bool           LoadMt5NativeCalendar();
   bool           IsInverseIndicator(const string title) const;
   ENUM_NEWS_BIAS ComputeFundamentalBias(const datetime nowUtc) const;

public:
                  CNewsEngine();
   void           Init(const string symbol, const SEaConfig &cfg);
   void           Refresh(const bool force = false);
   SNewsSnapshot  Evaluate() const;
   bool           ShouldProtectPositions(string &outReason) const;
  };

CNewsEngine::CNewsEngine()
  {
   m_symbol = "";
   m_baseCcy = "";
   m_quoteCcy = "";
   m_lastRefreshTime = 0;
   m_ffLoaded = false;
   m_invCsvLoaded = false;
   m_mt5CalLoaded = false;
  }

void CNewsEngine::Init(const string symbol, const SEaConfig &cfg)
  {
   m_symbol = symbol;
   m_cfg = cfg;
   PA_ExtractCurrencies(symbol, m_baseCcy, m_quoteCcy);
   m_lastRefreshTime = 0;
   Refresh(true);
  }

bool CNewsEngine::IsRelevantCurrency(const string ccy) const
  {
   string c = ccy;
   StringToUpper(c);
   StringTrimLeft(c);
   StringTrimRight(c);
   if(c == "" || c == "ALL")
      return (c == "ALL");

   if(c == m_baseCcy || c == m_quoteCcy)
      return true;

   // Gold (XAU) reacts directly to USD macro catalysts.
   if(m_baseCcy == "XAU" && c == "USD")
      return true;

   return false;
  }

ENUM_NEWS_IMPACT CNewsEngine::ParseImpact(const string raw) const
  {
   string s = raw;
   StringToUpper(s);
   StringTrimLeft(s);
   StringTrimRight(s);

   if(s == "HIGH" || s == "3" || s == "RED" || StringFind(s, "HIGH") >= 0)
      return IMPACT_HIGH;
   if(s == "MEDIUM" || s == "MODERATE" || s == "2" || s == "ORANGE" || StringFind(s, "MED") >= 0)
      return IMPACT_MEDIUM;
   if(s == "LOW" || s == "1" || s == "YELLOW")
      return IMPACT_LOW;
   return IMPACT_NONE;
  }

double CNewsEngine::ParseNumericValue(const string raw, bool &ok) const
  {
   ok = false;
   string clean = "";
   int len = StringLen(raw);
   double mult = 1.0;

   for(int i = 0; i < len; i++)
     {
      ushort ch = StringGetCharacter(raw, i);
      if((ch >= '0' && ch <= '9') || ch == '.' || ch == '-')
         clean += ShortToString(ch);
      else if(ch == 'K' || ch == 'k')
         mult = 1e3;
      else if(ch == 'M' || ch == 'm')
         mult = 1e6;
      else if(ch == 'B' || ch == 'b')
         mult = 1e9;
     }

   if(clean == "" || clean == "-" || clean == ".")
      return 0.0;

   ok = true;
   return StringToDouble(clean) * mult;
  }

int CNewsEngine::GetBrokerUtcOffsetSeconds() const
  {
   if(MQLInfoInteger(MQL_TESTER))
      return m_cfg.brokerUtcOffsetFallback * 3600;

   datetime serverNow = TimeTradeServer();
   datetime gmtNow = TimeGMT();
   if(serverNow <= 0 || gmtNow <= 0)
      return m_cfg.brokerUtcOffsetFallback * 3600;

   // Snap offset to the nearest 15-minute increment to remove network latency jitter.
   long diff = (long)(serverNow - gmtNow);
   long snapped = (long)MathRound((double)diff / 900.0) * 900;
   return (int)snapped;
  }

datetime CNewsEngine::GetCurrentUtcTime() const
  {
   if(MQLInfoInteger(MQL_TESTER))
      return (datetime)(TimeCurrent() - GetBrokerUtcOffsetSeconds());
   return TimeGMT();
  }

// Parse ISO 8601 timestamps such as 2026-07-22T08:30:00-04:00 into UTC epoch seconds.
datetime CNewsEngine::ParseIsoUtc(const string isoStr) const
  {
   string s = isoStr;
   StringTrimLeft(s);
   StringTrimRight(s);
   if(StringLen(s) < 19)
      return 0;

   string datePart = StringSubstr(s, 0, 10);
   string timePart = StringSubstr(s, 11, 8);
   StringReplace(datePart, "-", ".");

   datetime localTs = StringToTime(datePart + " " + timePart);
   if(localTs <= 0)
      return 0;

   int offsetSec = 0;
   if(StringLen(s) >= 25)
     {
      string tzPart = StringSubstr(s, 19);
      ushort signChar = StringGetCharacter(tzPart, 0);
      if(signChar == '+' || signChar == '-')
        {
         int tzHour = (int)StringToInteger(StringSubstr(tzPart, 1, 2));
         int tzMin  = (int)StringToInteger(StringSubstr(tzPart, 4, 2));
         offsetSec = (tzHour * 3600 + tzMin * 60) * ((signChar == '+') ? 1 : -1);
        }
     }

   // Subtract offset to normalize local timestamp back to UTC.
   return (datetime)(localTs - offsetSec);
  }

void CNewsEngine::AddOrMergeEvent(const SNewsEvent &ev)
  {
   if(ev.timeUtc <= 0 || ev.impact == IMPACT_NONE)
      return;
   if(!IsRelevantCurrency(ev.currency))
      return;

   int total = ArraySize(m_events);
   for(int i = 0; i < total; i++)
     {
      bool sameCcy = (m_events[i].currency == ev.currency);
      bool closeTime = (MathAbs((long)(m_events[i].timeUtc - ev.timeUtc)) <= 600);
      if(!sameCcy || !closeTime)
         continue;

      string t1 = m_events[i].title;
      string t2 = ev.title;
      StringToLower(t1);
      StringToLower(t2);
      bool sameTitle = (t1 == t2 || StringFind(t1, t2) >= 0 || StringFind(t2, t1) >= 0);
      // Keep distinct simultaneous releases from the same provider separate (e.g. NFP + Unemployment Rate).
      bool sameSource = (StringFind(m_events[i].source, ev.source) >= 0);
      if(!sameTitle && (sameSource || m_events[i].timeUtc != ev.timeUtc))
         continue;

      if(ev.impact > m_events[i].impact)
         m_events[i].impact = ev.impact;
      if(StringFind(m_events[i].source, ev.source) < 0)
         m_events[i].source = m_events[i].source + "+" + ev.source;
      if(ev.hasActual && !m_events[i].hasActual)
        {
         m_events[i].hasActual = true;
         m_events[i].actualStr = ev.actualStr;
         m_events[i].actualVal = ev.actualVal;
        }
      if(m_events[i].forecastStr == "" && ev.forecastStr != "")
        {
         m_events[i].forecastStr = ev.forecastStr;
         m_events[i].forecastVal = ev.forecastVal;
        }
      return;
     }

   ArrayResize(m_events, total + 1);
   m_events[total] = ev;
  }

// Read unified CSV generated by tools/news_sync.py combining ForexFactory and Investing.com.
bool CNewsEngine::LoadUnifiedCsv()
  {
   if(!m_cfg.useInvestingCsv)
      return false;

   string path = m_cfg.unifiedCsvPath;
   if(path == "")
      path = "PriceActionXAU\\news_unified.csv";

   int handle = FileOpen(path, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(handle == INVALID_HANDLE)
      handle = FileOpen(path, FILE_READ | FILE_TXT | FILE_ANSI);
   if(handle == INVALID_HANDLE)
      return false;

   int loaded = 0;
   bool firstLine = true;
   while(!FileIsEnding(handle))
     {
      string line = FileReadString(handle);
      StringTrimLeft(line);
      StringTrimRight(line);
      if(line == "")
         continue;
      if(firstLine)
        {
         firstLine = false;
         if(StringFind(line, "timestamp_utc") >= 0)
            continue;
        }

      string cols[];
      int count = StringSplit(line, ';', cols);
      if(count < 5)
         continue;

      SNewsEvent ev;
      ZeroMemory(ev);
      ev.timeUtc = (datetime)StringToInteger(cols[0]);
      ev.currency = cols[1];
      StringToUpper(ev.currency);
      ev.impact = ParseImpact(cols[2]);
      ev.title = cols[3];
      ev.source = cols[4];
      ev.actualStr   = (count > 5) ? cols[5] : "";
      ev.forecastStr = (count > 6) ? cols[6] : "";
      ev.previousStr = (count > 7) ? cols[7] : "";

      bool okA = false;
      bool okF = false;
      ev.actualVal   = ParseNumericValue(ev.actualStr, okA);
      ev.forecastVal = ParseNumericValue(ev.forecastStr, okF);
      ev.hasActual   = (okA && okF);

      AddOrMergeEvent(ev);
      loaded++;
     }

   FileClose(handle);
   return (loaded > 0);
  }

string ExtractJsonStringField(const string obj, const string fieldName)
  {
   string key = "\"" + fieldName + "\":";
   int pos = StringFind(obj, key);
   if(pos < 0)
      return "";

   int start = pos + StringLen(key);
   int len = StringLen(obj);
   while(start < len && (StringGetCharacter(obj, start) == ' ' || StringGetCharacter(obj, start) == '\t'))
      start++;

   if(start >= len || StringGetCharacter(obj, start) != '"')
      return "";

   start++;
   string out = "";
   for(int i = start; i < len; i++)
     {
      ushort ch = StringGetCharacter(obj, i);
      if(ch == '\\' && i + 1 < len)
        {
         ushort nextCh = StringGetCharacter(obj, i + 1);
         out += ShortToString(nextCh);
         i++;
         continue;
        }
      if(ch == '"')
         break;
      out += ShortToString(ch);
     }
   return out;
  }

bool CNewsEngine::ParseForexFactoryJson(const string json)
  {
   int len = StringLen(json);
   if(len < 20 || StringFind(json, "\"title\"") < 0)
      return false;

   int parsed = 0;
   int pos = 0;
   while(pos < len)
     {
      int objStart = StringFind(json, "{", pos);
      if(objStart < 0)
         break;
      int objEnd = StringFind(json, "}", objStart);
      if(objEnd < 0)
         break;

      string obj = StringSubstr(json, objStart, objEnd - objStart + 1);
      pos = objEnd + 1;

      string title   = ExtractJsonStringField(obj, "title");
      string country = ExtractJsonStringField(obj, "country");
      string dateStr = ExtractJsonStringField(obj, "date");
      string impact  = ExtractJsonStringField(obj, "impact");
      string fcst    = ExtractJsonStringField(obj, "forecast");
      string prev    = ExtractJsonStringField(obj, "previous");

      datetime tsUtc = ParseIsoUtc(dateStr);
      if(tsUtc <= 0 || title == "")
         continue;

      SNewsEvent ev;
      ZeroMemory(ev);
      ev.timeUtc = tsUtc;
      ev.currency = country;
      StringToUpper(ev.currency);
      ev.impact = ParseImpact(impact);
      ev.title = title;
      ev.source = "FF";
      ev.forecastStr = fcst;
      ev.previousStr = prev;
      bool okF = false;
      ev.forecastVal = ParseNumericValue(fcst, okF);

      AddOrMergeEvent(ev);
      parsed++;
     }
   return (parsed > 0);
  }

// Cache ForexFactory feed on disk to stay well within FairEconomy's strict IP rate limit.
bool CNewsEngine::LoadForexFactoryFeed()
  {
   if(!m_cfg.useForexFactoryWeb)
      return false;

   string cacheFile = "PriceActionXAU\\ff_calendar_cache.json";
   string metaFile  = "PriceActionXAU\\ff_calendar_meta.txt";
   datetime nowUtc = GetCurrentUtcTime();
   int minCacheSec = MathMax(3600, m_cfg.newsRefreshMinutes * 60);

   bool needDownload = true;
   string cachedJson = "";

   int mHandle = FileOpen(metaFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(mHandle != INVALID_HANDLE)
     {
      datetime lastDl = (datetime)StringToInteger(FileReadString(mHandle));
      FileClose(mHandle);
      if(lastDl > 0 && (nowUtc - lastDl) < minCacheSec)
         needDownload = false;
     }

   if(!MQLInfoInteger(MQL_TESTER) && needDownload)
     {
      string url = "https://nfs.faireconomy.media/ff_calendar_thisweek.json";
      string reqHeaders = "User-Agent: Mozilla/5.0\r\nAccept: application/json\r\n";
      char postData[];
      char result[];
      string resHeaders = "";

      ResetLastError();
      int httpCode = WebRequest("GET", url, reqHeaders, 8000, postData, result, resHeaders);
      if(httpCode == 200 && ArraySize(result) > 50)
        {
         string body = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
         if(StringFind(body, "\"title\"") >= 0)
           {
            cachedJson = body;
            int wHandle = FileOpen(cacheFile, FILE_WRITE | FILE_BIN | FILE_COMMON);
            if(wHandle != INVALID_HANDLE)
              {
               FileWriteArray(wHandle, result);
               FileClose(wHandle);
              }
            int mwHandle = FileOpen(metaFile, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
            if(mwHandle != INVALID_HANDLE)
              {
               FileWriteString(mwHandle, IntegerToString((long)nowUtc));
               FileClose(mwHandle);
              }
           }
        }
      else if(httpCode == -1)
        {
         int err = GetLastError();
         if(err == 4014)
            Print("PriceActionXAU News: Add https://nfs.faireconomy.media to MT5 Allowed WebRequest URLs.");
        }
     }

   if(cachedJson == "")
     {
      int rHandle = FileOpen(cacheFile, FILE_READ | FILE_BIN | FILE_COMMON);
      if(rHandle != INVALID_HANDLE)
        {
         uchar buf[];
         int size = (int)FileSize(rHandle);
         if(size > 20)
           {
            ArrayResize(buf, size);
            FileReadArray(rHandle, buf, 0, size);
            cachedJson = CharArrayToString(buf, 0, WHOLE_ARRAY, CP_UTF8);
           }
         FileClose(rHandle);
        }
     }

   if(cachedJson == "")
      return false;

   return ParseForexFactoryJson(cachedJson);
  }

// Use MT5 built-in economic calendar as real-time actual/forecast source and resilient fallback.
bool CNewsEngine::LoadMt5NativeCalendar()
  {
   if(!m_cfg.useMt5Calendar || MQLInfoInteger(MQL_TESTER))
      return false;

   datetime serverNow = TimeTradeServer();
   if(serverNow <= 0)
      serverNow = TimeCurrent();

   datetime fromTime = serverNow - 86400;
   datetime toTime   = serverNow + 7 * 86400;
   int brokerOffset  = GetBrokerUtcOffsetSeconds();

   MqlCalendarValue values[];
   int count = CalendarValueHistory(values, fromTime, toTime);
   if(count <= 0)
      return false;

   int added = 0;
   for(int i = 0; i < count; i++)
     {
      MqlCalendarEvent evMeta;
      if(!CalendarEventById(values[i].event_id, evMeta))
         continue;

      ENUM_NEWS_IMPACT imp = IMPACT_NONE;
      if(evMeta.importance == CALENDAR_IMPORTANCE_HIGH)
         imp = IMPACT_HIGH;
      else if(evMeta.importance == CALENDAR_IMPORTANCE_MODERATE)
         imp = IMPACT_MEDIUM;
      else if(evMeta.importance == CALENDAR_IMPORTANCE_LOW)
         imp = IMPACT_LOW;
      else
         continue;

      MqlCalendarCountry country;
      if(!CalendarCountryById(evMeta.country_id, country))
         continue;
      if(!IsRelevantCurrency(country.currency))
         continue;

      SNewsEvent ev;
      ZeroMemory(ev);
      ev.timeUtc = (datetime)(values[i].time - brokerOffset);
      ev.currency = country.currency;
      StringToUpper(ev.currency);
      ev.title = evMeta.name;
      ev.impact = imp;
      ev.source = "MT5";

      if(values[i].HasActualValue() && values[i].HasForecastValue())
        {
         ev.hasActual = true;
         ev.actualVal = values[i].GetActualValue();
         ev.forecastVal = values[i].GetForecastValue();
         ev.actualStr = DoubleToString(ev.actualVal, 2);
         ev.forecastStr = DoubleToString(ev.forecastVal, 2);
        }

      AddOrMergeEvent(ev);
      added++;
     }

   return (added > 0);
  }

bool CNewsEngine::IsInverseIndicator(const string title) const
  {
   string t = title;
   StringToLower(t);
   return (StringFind(t, "unemployment") >= 0 ||
           StringFind(t, "jobless") >= 0 ||
           StringFind(t, "claims") >= 0);
  }

// Compute net fundamental directional bias for the traded symbol from recent actual-vs-forecast surprises.
ENUM_NEWS_BIAS CNewsEngine::ComputeFundamentalBias(const datetime nowUtc) const
  {
   int netBias = 0;
   int total = ArraySize(m_events);

   for(int i = 0; i < total; i++)
     {
      if(!m_events[i].hasActual || m_events[i].impact < IMPACT_MEDIUM)
         continue;

      long ageSec = (long)(nowUtc - m_events[i].timeUtc);
      if(ageSec < 0 || ageSec > 6 * 3600)
         continue;

      double diff = m_events[i].actualVal - m_events[i].forecastVal;
      if(MathAbs(diff) <= 1e-9)
         continue;

      int ccyStrong = (diff > 0.0) ? 1 : -1;
      if(IsInverseIndicator(m_events[i].title))
         ccyStrong = -ccyStrong;

      int weight = (m_events[i].impact == IMPACT_HIGH) ? 2 : 1;

      if(m_events[i].currency == m_baseCcy)
         netBias += ccyStrong * weight;
      else if(m_events[i].currency == m_quoteCcy || (m_baseCcy == "XAU" && m_events[i].currency == "USD"))
         netBias -= ccyStrong * weight;
     }

   if(netBias > 0) return NBIAS_BULL;
   if(netBias < 0) return NBIAS_BEAR;
   return NBIAS_NEUTRAL;
  }

void CNewsEngine::Refresh(const bool force)
  {
   if(!m_cfg.useNewsFilter)
      return;

   datetime nowUtc = GetCurrentUtcTime();
   int refreshSec = MathMax(300, m_cfg.newsRefreshMinutes * 60);
   if(!force && m_lastRefreshTime > 0 && (nowUtc - m_lastRefreshTime) < refreshSec)
      return;

   ArrayResize(m_events, 0);
   m_invCsvLoaded = LoadUnifiedCsv();
   m_ffLoaded     = LoadForexFactoryFeed();
   m_mt5CalLoaded = LoadMt5NativeCalendar();
   m_lastRefreshTime = nowUtc;
  }

SNewsSnapshot CNewsEngine::Evaluate() const
  {
   SNewsSnapshot snap;
   ZeroMemory(snap);
   snap.status = NEWS_CLEAR;
   snap.bias = NBIAS_NEUTRAL;
   snap.minutesToEvent = 99999;
   snap.minutesToNextHigh = 99999;
   snap.totalLoaded = ArraySize(m_events);
   snap.ffLoaded = m_ffLoaded;
   snap.invCsvLoaded = m_invCsvLoaded;
   snap.mt5CalLoaded = m_mt5CalLoaded;

   if(!m_cfg.useNewsFilter)
      return snap;

   datetime nowUtc = GetCurrentUtcTime();
   snap.bias = ComputeFundamentalBias(nowUtc);

   int total = ArraySize(m_events);
   for(int i = 0; i < total; i++)
     {
      SNewsEvent ev = m_events[i];
      if(ev.impact < IMPACT_MEDIUM)
         continue;
      if(ev.impact == IMPACT_MEDIUM && !m_cfg.filterMediumImpact)
         continue;

      long diffSec = (long)(ev.timeUtc - nowUtc);
      int diffMin = (int)(diffSec / 60);

      if(ev.impact == IMPACT_HIGH && diffSec >= 0 && diffMin < snap.minutesToNextHigh)
        {
         snap.minutesToNextHigh = diffMin;
         snap.nextHighTitle = ev.title;
         snap.nextHighCurrency = ev.currency;
         snap.nextHighSource = ev.source;
         snap.nextHighUtc = ev.timeUtc;
        }

      int beforeWin = (ev.impact == IMPACT_HIGH) ? m_cfg.newsMinutesBeforeHigh : m_cfg.newsMinutesBeforeMed;
      int afterWin  = (ev.impact == IMPACT_HIGH) ? m_cfg.newsMinutesAfterHigh  : m_cfg.newsMinutesAfterMed;

      if(diffSec >= 0 && diffMin <= beforeWin)
        {
         if(snap.status != NEWS_BLOCKED_BEFORE || ev.impact > snap.activeImpact)
           {
            snap.status = NEWS_BLOCKED_BEFORE;
            snap.activeTitle = ev.title;
            snap.activeCurrency = ev.currency;
            snap.activeSource = ev.source;
            snap.activeImpact = ev.impact;
            snap.activeEventUtc = ev.timeUtc;
            snap.minutesToEvent = diffMin;
           }
        }
      else if(diffSec < 0 && (-diffMin) <= afterWin)
        {
         if(snap.status == NEWS_CLEAR || snap.status == NEWS_POST_OPPORTUNITY || ev.impact > snap.activeImpact)
           {
            snap.status = NEWS_BLOCKED_AFTER;
            snap.activeTitle = ev.title;
            snap.activeCurrency = ev.currency;
            snap.activeSource = ev.source;
            snap.activeImpact = ev.impact;
            snap.activeEventUtc = ev.timeUtc;
            snap.minutesToEvent = diffMin;
           }
        }
      else if(ev.impact == IMPACT_HIGH && diffSec < 0 && (-diffMin) > afterWin && (-diffMin) <= (afterWin + m_cfg.postNewsOpportunityMins))
        {
         if(snap.status == NEWS_CLEAR)
           {
            snap.status = NEWS_POST_OPPORTUNITY;
            snap.activeTitle = ev.title;
            snap.activeCurrency = ev.currency;
            snap.activeSource = ev.source;
            snap.activeImpact = ev.impact;
            snap.activeEventUtc = ev.timeUtc;
            snap.minutesToEvent = diffMin;
           }
        }
     }

   return snap;
  }

bool CNewsEngine::ShouldProtectPositions(string &outReason) const
  {
   outReason = "";
   if(!m_cfg.useNewsFilter || !m_cfg.protectBeforeHighNews)
      return false;

   SNewsSnapshot snap = Evaluate();
   if(snap.minutesToNextHigh >= 0 && snap.minutesToNextHigh <= m_cfg.protectMinutesBefore)
     {
      outReason = snap.nextHighCurrency + " " + snap.nextHighTitle + " in " + IntegerToString(snap.minutesToNextHigh) + "m";
      return true;
     }
   return false;
  }

#endif
