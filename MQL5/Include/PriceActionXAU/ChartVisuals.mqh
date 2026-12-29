#ifndef PRICE_ACTION_XAU_CHART_VISUALS_MQH
#define PRICE_ACTION_XAU_CHART_VISUALS_MQH

#include "Types.mqh"
#include "MarketStructure.mqh"
#include "SnrEngine.mqh"
#include "AdvanceSnr.mqh"
#include "TrendlineEngine.mqh"
#include "NewsEngine.mqh"

class CChartVisuals
  {
private:
   string    m_prefix;
   string    m_symbol;
   SEaConfig m_cfg;

   void      DrawRect(const string name, const datetime t1, const double p1, const datetime t2, const double p2, const color col, const bool filled, const string tip) const;
   void      DrawTrendlineObj(const string name, const datetime t1, const double p1, const datetime t2, const double p2, const color col, const ENUM_LINE_STYLE style, const int width) const;
   void      DrawSwingText(const string name, const datetime t, const double price, const string txt, const color col, const ENUM_ANCHOR_POINT anchor) const;
   void      DrawHudLabel(const string name, const int x, const int y, const string text, const color col, const int fontSize, const bool bold = false) const;

public:
             CChartVisuals();
   void      Init(const string symbol, const SEaConfig &cfg);
   void      ClearAll() const;
   void      Render(const SStructureSnapshot &w1Snap,
                    const SStructureSnapshot &d1Snap,
                    const SStructureSnapshot &h4Snap,
                    const SStructureSnapshot &h1Snap,
                    const CMarketStructure &entryMs,
                    const CSnrEngine &snr,
                    const CAdvanceSnr &advSnr,
                    const CTrendlineEngine &tl,
                    const SNewsSnapshot &news,
                    const STradeSetup &lastSetup,
                    const double spreadPts,
                    const double dailyPnlPct,
                    const int openCount) const;
  };

CChartVisuals::CChartVisuals()
  {
   m_prefix = "PAXAU_";
   m_symbol = "";
  }

void CChartVisuals::Init(const string symbol, const SEaConfig &cfg)
  {
   m_symbol = symbol;
   m_cfg = cfg;
   m_prefix = "PAXAU_" + IntegerToString((long)cfg.magicNumber) + "_";
  }

void CChartVisuals::ClearAll() const
  {
   ObjectsDeleteAll(0, m_prefix);
  }

void CChartVisuals::DrawRect(const string name, const datetime t1, const double p1, const datetime t2, const double p2, const color col, const bool filled, const string tip) const
  {
   string obj = m_prefix + name;
   if(ObjectFind(0, obj) < 0)
      ObjectCreate(0, obj, OBJ_RECTANGLE, 0, t1, p1, t2, p2);
   else
     {
      ObjectSetInteger(0, obj, OBJPROP_TIME, 0, t1);
      ObjectSetDouble(0, obj, OBJPROP_PRICE, 0, p1);
      ObjectSetInteger(0, obj, OBJPROP_TIME, 1, t2);
      ObjectSetDouble(0, obj, OBJPROP_PRICE, 1, p2);
     }
   ObjectSetInteger(0, obj, OBJPROP_COLOR, col);
   ObjectSetInteger(0, obj, OBJPROP_FILL, filled);
   ObjectSetInteger(0, obj, OBJPROP_BACK, true);
   ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, obj, OBJPROP_WIDTH, 1);
   ObjectSetString(0, obj, OBJPROP_TOOLTIP, tip);
  }

void CChartVisuals::DrawTrendlineObj(const string name, const datetime t1, const double p1, const datetime t2, const double p2, const color col, const ENUM_LINE_STYLE style, const int width) const
  {
   string obj = m_prefix + name;
   if(ObjectFind(0, obj) < 0)
      ObjectCreate(0, obj, OBJ_TREND, 0, t1, p1, t2, p2);
   else
     {
      ObjectSetInteger(0, obj, OBJPROP_TIME, 0, t1);
      ObjectSetDouble(0, obj, OBJPROP_PRICE, 0, p1);
      ObjectSetInteger(0, obj, OBJPROP_TIME, 1, t2);
      ObjectSetDouble(0, obj, OBJPROP_PRICE, 1, p2);
     }
   ObjectSetInteger(0, obj, OBJPROP_COLOR, col);
   ObjectSetInteger(0, obj, OBJPROP_STYLE, style);
   ObjectSetInteger(0, obj, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, obj, OBJPROP_RAY_RIGHT, true);
   ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
  }

void CChartVisuals::DrawSwingText(const string name, const datetime t, const double price, const string txt, const color col, const ENUM_ANCHOR_POINT anchor) const
  {
   string obj = m_prefix + name;
   if(ObjectFind(0, obj) < 0)
      ObjectCreate(0, obj, OBJ_TEXT, 0, t, price);
   else
     {
      ObjectSetInteger(0, obj, OBJPROP_TIME, 0, t);
      ObjectSetDouble(0, obj, OBJPROP_PRICE, 0, price);
     }
   ObjectSetString(0, obj, OBJPROP_TEXT, txt);
   ObjectSetString(0, obj, OBJPROP_FONT, "Consolas");
   ObjectSetInteger(0, obj, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, obj, OBJPROP_COLOR, col);
   ObjectSetInteger(0, obj, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
  }

void CChartVisuals::DrawHudLabel(const string name, const int x, const int y, const string text, const color col, const int fontSize, const bool bold) const
  {
   string obj = m_prefix + name;
   if(ObjectFind(0, obj) < 0)
      ObjectCreate(0, obj, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, obj, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, obj, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, obj, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, obj, OBJPROP_TEXT, text);
   ObjectSetString(0, obj, OBJPROP_FONT, bold ? "Segoe UI Semibold" : "Consolas");
   ObjectSetInteger(0, obj, OBJPROP_FONTSIZE, fontSize);
   ObjectSetInteger(0, obj, OBJPROP_COLOR, col);
   ObjectSetInteger(0, obj, OBJPROP_SELECTABLE, false);
  }

void CChartVisuals::Render(const SStructureSnapshot &w1Snap,
                           const SStructureSnapshot &d1Snap,
                           const SStructureSnapshot &h4Snap,
                           const SStructureSnapshot &h1Snap,
                           const CMarketStructure &entryMs,
                           const CSnrEngine &snr,
                           const CAdvanceSnr &advSnr,
                           const CTrendlineEngine &tl,
                           const SNewsSnapshot &news,
                           const STradeSetup &lastSetup,
                           const double spreadPts,
                           const double dailyPnlPct,
                           const int openCount) const
  {
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
      return;

   ObjectsDeleteAll(0, m_prefix + "Z_");
   ObjectsDeleteAll(0, m_prefix + "B_");
   ObjectsDeleteAll(0, m_prefix + "S_");
   ObjectsDeleteAll(0, m_prefix + "TL_");

   datetime rightEdge = TimeCurrent() + PeriodSeconds(m_cfg.entryTf) * 24;

   if(m_cfg.drawVisuals)
     {
      // Palette capped to 4 functional roles: emerald (bull/RBS), coral (bear/SBR), amber (Key/Swap), steel blue (Trendline).
      int drawnZones = 0;
      int zCount = snr.GetZoneCount();
      double curPrice = SymbolInfoDouble(m_symbol, SYMBOL_BID);

      for(int i = 0; i < zCount && drawnZones < 12; i++)
        {
         SSnrZone z;
         if(!snr.GetZone(i, z) || z.state == ZSTATE_INVALIDATED)
            continue;

         color col = C'28,92,76';
         string roleTxt = "SUP";
         if(z.isSwapZone || z.role == ROLE_SWAP_BULL || z.role == ROLE_SWAP_BEAR)
           {
            col = C'168,122,28';
            roleTxt = "SWAP";
           }
         else if(z.role == ROLE_RBS)
           {
            col = C'34,125,96';
            roleTxt = "RBS";
           }
         else if(z.role == ROLE_SBR)
           {
            col = C'166,58,64';
            roleTxt = "SBR";
           }
         else if(z.role == ROLE_RESISTANCE || z.midPrice > curPrice)
           {
            col = C'140,52,58';
            roleTxt = "RES";
           }

         string tip = roleTxt + " [" + PA_TfToString(z.tf) + "]"
                      + (z.isKeyLevel ? " KEY" : "")
                      + (z.isValidEngulfSnr ? " VALID-ENGULF" : "")
                      + (z.basePattern != BASE_NONE ? (" " + PA_BaseToString(z.basePattern)) : "")
                      + " T=" + IntegerToString(z.touchCount);

         DrawRect("Z_" + IntegerToString(drawnZones), z.createdTime, z.priceHigh, rightEdge, z.priceLow, col, true, tip);
         drawnZones++;
        }

      int bCount = advSnr.GetBaseCount();
      int drawnBases = 0;
      for(int i = 0; i < bCount && drawnBases < 6; i++)
        {
         SBaseZone bz;
         if(!advSnr.GetBase(i, bz) || bz.isBroken)
            continue;
         color bCol = (bz.direction == TREND_BULL) ? C'46,139,108' : C'178,74,78';
         string bTip = "BASE " + PA_BaseToString(bz.pattern) + " [" + PA_TfToString(bz.tf) + "] Retests=" + IntegerToString(bz.retestCount);
         DrawRect("B_" + IntegerToString(drawnBases), bz.time, bz.priceHigh, rightEdge, bz.priceLow, bCol, false, bTip);
         drawnBases++;
        }

      int swCount = entryMs.GetSwingCount();
      int startSw = MathMax(0, swCount - 10);
      for(int i = startSw; i < swCount; i++)
        {
         SSwingPoint sw;
         if(!entryMs.GetSwing(i, sw) || sw.label == LABEL_NONE)
            continue;
         string lbl = "";
         color c = C'170,178,188';
         ENUM_ANCHOR_POINT anc = (sw.type == SWING_HIGH) ? ANCHOR_LOWER : ANCHOR_UPPER;
         if(sw.label == LABEL_HH)      { lbl = "HH"; c = C'52,199,139'; }
         else if(sw.label == LABEL_HL) { lbl = "HL"; c = C'52,199,139'; }
         else if(sw.label == LABEL_LH) { lbl = "LH"; c = C'224,96,102'; }
         else if(sw.label == LABEL_LL) { lbl = "LL"; c = C'224,96,102'; }
         DrawSwingText("S_" + IntegerToString(i), sw.time, sw.price, lbl, c, anc);
        }

      STrendline bullTl = tl.GetBullLine();
      if(bullTl.isValid)
         DrawTrendlineObj("TL_BULL", bullTl.time1, bullTl.price1, bullTl.time2, bullTl.price2, C'74,158,214', STYLE_SOLID, bullTl.hasSnrConfluence ? 2 : 1);

      STrendline bearTl = tl.GetBearLine();
      if(bearTl.isValid)
         DrawTrendlineObj("TL_BEAR", bearTl.time1, bearTl.price1, bearTl.time2, bearTl.price2, C'212,118,86', STYLE_SOLID, bearTl.hasSnrConfluence ? 2 : 1);
     }

   if(!m_cfg.showHud)
      return;

   string bgName = m_prefix + "HUD_BG";
   if(ObjectFind(0, bgName) < 0)
      ObjectCreate(0, bgName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, bgName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, bgName, OBJPROP_XDISTANCE, 12);
   ObjectSetInteger(0, bgName, OBJPROP_YDISTANCE, 22);
   ObjectSetInteger(0, bgName, OBJPROP_XSIZE, 355);
   ObjectSetInteger(0, bgName, OBJPROP_YSIZE, 232);
   ObjectSetInteger(0, bgName, OBJPROP_BGCOLOR, C'20,24,30');
   ObjectSetInteger(0, bgName, OBJPROP_BORDER_COLOR, C'64,74,88');
   ObjectSetInteger(0, bgName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bgName, OBJPROP_SELECTABLE, false);

   color txtMain = C'235,240,245';
   color txtMute = C'164,176,190';
   color colBull = C'76,204,148';
   color colBear = C'236,108,114';
   color colWarn = C'238,184,74';

   DrawHudLabel("HUD_TITLE", 22, 30, "PriceActionXAU | " + m_symbol + " (" + PA_TfToString(m_cfg.entryTf) + ")", txtMain, 10, true);
   DrawHudLabel("HUD_MTF1",  22, 52, "W1: " + PA_TrendToString(w1Snap.trend) + "  |  D1: " + PA_TrendToString(d1Snap.trend), txtMute, 8);
   DrawHudLabel("HUD_MTF2",  22, 68, "H4: " + PA_TrendToString(h4Snap.trend) + "  |  H1: " + PA_TrendToString(h1Snap.trend),
                (h4Snap.trend == TREND_BULL ? colBull : (h4Snap.trend == TREND_BEAR ? colBear : txtMute)), 8);

   string riskLine = "Spread: " + DoubleToString(spreadPts, 0) + "/" + DoubleToString(m_cfg.maxSpreadPoints, 0)
                     + " pts | Open: " + IntegerToString(openCount)
                     + " | Day: " + DoubleToString(dailyPnlPct, 2) + "%";
   DrawHudLabel("HUD_RISK", 22, 88, riskLine, (dailyPnlPct < 0.0 ? colBear : colBull), 8);

   string srcStatus = "News Src: "
                      + (news.ffLoaded ? "FF:OK " : "FF:-- ")
                      + (news.invCsvLoaded ? "INV:OK " : "INV:-- ")
                      + (news.mt5CalLoaded ? "MT5:OK " : "MT5:-- ")
                      + "(" + IntegerToString(news.totalLoaded) + ")";
   DrawHudLabel("HUD_NSRC", 22, 108, srcStatus, txtMute, 8);

   string newsState = "News Gate: CLEAR";
   color newsCol = colBull;
   if(news.status == NEWS_BLOCKED_BEFORE)
     {
      newsState = "BLOCKED (" + IntegerToString(news.minutesToEvent) + "m): " + news.activeCurrency + " " + StringSubstr(news.activeTitle, 0, 22);
      newsCol = colBear;
     }
   else if(news.status == NEWS_BLOCKED_AFTER)
     {
      newsState = "COOLDOWN (" + IntegerToString(news.minutesToEvent) + "m): " + news.activeCurrency + " " + StringSubstr(news.activeTitle, 0, 20);
      newsCol = colWarn;
     }
   else if(news.status == NEWS_POST_OPPORTUNITY)
     {
      newsState = "POST-NEWS WINDOW: " + news.activeCurrency + " " + StringSubstr(news.activeTitle, 0, 20);
      newsCol = colWarn;
     }
   DrawHudLabel("HUD_NGATE", 22, 126, newsState, newsCol, 8);

   string nextHi = "Next High News: None in window";
   if(news.minutesToNextHigh < 90000)
     {
      int hrs = news.minutesToNextHigh / 60;
      int mins = news.minutesToNextHigh % 60;
      nextHi = "Next High: " + news.nextHighCurrency + " in " + IntegerToString(hrs) + "h " + IntegerToString(mins) + "m (" + news.nextHighSource + ")";
     }
   DrawHudLabel("HUD_NHIGH", 22, 144, nextHi, txtMute, 8);

   string biasStr = "News Bias: NEUTRAL";
   if(news.bias == NBIAS_BULL) biasStr = "News Bias: BULLISH (" + m_symbol + ")";
   if(news.bias == NBIAS_BEAR) biasStr = "News Bias: BEARISH (" + m_symbol + ")";
   DrawHudLabel("HUD_NBIAS", 22, 162, biasStr, (news.bias == NBIAS_BULL ? colBull : (news.bias == NBIAS_BEAR ? colBear : txtMute)), 8);

   string setupStr = lastSetup.valid
                     ? ("Last Signal: " + (lastSetup.direction == TREND_BULL ? "BUY " : "SELL ") + StringSubstr(lastSetup.summary, 0, 32))
                     : "Status: Waiting for Valid Price Action Setup";
   DrawHudLabel("HUD_SETUP", 22, 184, setupStr, lastSetup.valid ? colWarn : txtMute, 8);

   string modeStr = "Mode: " + (m_cfg.followTrendOnly ? "Follow-Trend" : "Flexible")
                    + " | MinScore: " + IntegerToString(m_cfg.minConfluenceScore)
                    + " | RR>=1:" + DoubleToString(m_cfg.minRR, 1);
   DrawHudLabel("HUD_MODE", 22, 204, modeStr, txtMute, 8);

   bool sessOpen = (!m_cfg.useSessionFilter || PA_IsWithinSessionUtc(m_cfg.brokerUtcOffsetFallback, m_cfg.sessionStartHourUtc, m_cfg.sessionEndHourUtc));
   string sessStr = m_cfg.useSessionFilter
                    ? ("Session (UTC): " + (sessOpen ? "OPEN " : "CLOSED ") + "(" + IntegerToString(m_cfg.sessionStartHourUtc) + "-" + IntegerToString(m_cfg.sessionEndHourUtc) + ")")
                    : "Session (UTC): 24H ACTIVE";
   DrawHudLabel("HUD_SESS", 22, 222, sessStr, sessOpen ? colBull : colWarn, 8);

   ChartRedraw(0);
  }

#endif
