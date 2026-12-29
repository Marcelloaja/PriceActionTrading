#!/usr/bin/env python3
"""Sync ForexFactory and Investing.com economic calendars into MT5 Common/Files CSV."""

from __future__ import annotations

import argparse
import datetime as dt
import html
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from html.parser import HTMLParser
from pathlib import Path
from typing import Dict, List, Optional, Tuple


FF_JSON_URL = "https://nfs.faireconomy.media/ff_calendar_thisweek.json"
INV_AJAX_URL = "https://www.investing.com/economic-calendar/Service/getCalendarFilteredData"
USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/131.0.0.0 Safari/537.36"
)

# Investing.com country IDs covering major Forex currencies and Gold catalysts.
INV_COUNTRY_IDS = ["5", "72", "22", "17", "35", "25", "12", "6", "4", "43", "37"]


@dataclass
class NewsItem:
    timestamp_utc: int
    currency: str
    impact: str
    title: str
    source: str
    actual: str = ""
    forecast: str = ""
    previous: str = ""


def clean_field(text: str) -> str:
    cleaned = html.unescape(text or "").replace(";", ",").replace("\r", " ").replace("\n", " ")
    return re.sub(r"\s+", " ", cleaned).strip()


def normalize_impact(raw: str) -> str:
    s = (raw or "").strip().lower()
    if s in ("high", "3", "red") or "high" in s:
        return "HIGH"
    if s in ("medium", "moderate", "2", "orange") or "med" in s:
        return "MEDIUM"
    if s in ("low", "1", "yellow") or "low" in s:
        return "LOW"
    return "NONE"


def impact_rank(impact: str) -> int:
    return {"NONE": 0, "LOW": 1, "MEDIUM": 2, "HIGH": 3}.get(impact.upper(), 0)


def parse_iso_to_utc_epoch(iso_str: str) -> Optional[int]:
    if not iso_str:
        return None
    s = iso_str.strip()
    try:
        if s.endswith("Z"):
            s = s[:-1] + "+00:00"
        parsed = dt.datetime.fromisoformat(s)
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=dt.timezone.utc)
        return int(parsed.astimezone(dt.timezone.utc).timestamp())
    except ValueError:
        return None


def parse_forexfactory_json(raw_json: str) -> List[NewsItem]:
    items: List[NewsItem] = []
    data = json.loads(raw_json)
    if not isinstance(data, list):
        return items

    for row in data:
        if not isinstance(row, dict):
            continue
        ts = parse_iso_to_utc_epoch(str(row.get("date", "")))
        impact = normalize_impact(str(row.get("impact", "")))
        ccy = clean_field(str(row.get("country", ""))).upper()
        title = clean_field(str(row.get("title", "")))
        if not ts or impact == "NONE" or not ccy or not title:
            continue

        items.append(
            NewsItem(
                timestamp_utc=ts,
                currency=ccy,
                impact=impact,
                title=title,
                source="FF",
                actual=clean_field(str(row.get("actual", ""))),
                forecast=clean_field(str(row.get("forecast", ""))),
                previous=clean_field(str(row.get("previous", ""))),
            )
        )
    return items


class InvestingCalendarParser(HTMLParser):
    """Extract event rows from Investing.com AJAX calendar HTML table fragments."""

    def __init__(self) -> None:
        super().__init__()
        self.items: List[NewsItem] = []
        self._in_tr = False
        self._tr_datetime = ""
        self._cur_td_class = ""
        self._cur_text: List[str] = []
        self._row_ccy = ""
        self._row_title = ""
        self._row_actual = ""
        self._row_forecast = ""
        self._row_previous = ""
        self._bull_count = 0

    def handle_starttag(self, tag: str, attrs: List[Tuple[str, Optional[str]]]) -> None:
        attr_map = {k.lower(): (v or "") for k, v in attrs}
        if tag == "tr" and "js-event-item" in attr_map.get("class", ""):
            self._in_tr = True
            self._tr_datetime = attr_map.get("data-event-datetime", "")
            self._row_ccy = ""
            self._row_title = ""
            self._row_actual = ""
            self._row_forecast = ""
            self._row_previous = ""
            self._bull_count = 0
        elif self._in_tr and tag == "td":
            self._cur_td_class = attr_map.get("class", "")
            self._cur_text = []
        elif self._in_tr and tag == "i":
            cls = attr_map.get("class", "")
            if "grayFullBullishIcon" in cls or "redFont" in cls:
                self._bull_count += 1

    def handle_data(self, data: str) -> None:
        if self._in_tr and self._cur_td_class:
            self._cur_text.append(data)

    def handle_endtag(self, tag: str) -> None:
        if not self._in_tr:
            return
        if tag == "td" and self._cur_td_class:
            val = clean_field("".join(self._cur_text))
            cls = self._cur_td_class
            if "flagCur" in cls:
                match = re.search(r"\b([A-Z]{3})\b", val.upper())
                if match:
                    self._row_ccy = match.group(1)
            elif "event" in cls and "left" in cls:
                self._row_title = val
            elif "act" in cls:
                self._row_actual = val
            elif "fore" in cls:
                self._row_forecast = val
            elif "prev" in cls:
                self._row_previous = val
            self._cur_td_class = ""
            self._cur_text = []
        elif tag == "tr":
            self._finalize_row()
            self._in_tr = False

    def _finalize_row(self) -> None:
        if not self._tr_datetime or not self._row_ccy or not self._row_title:
            return
        ts = self._parse_investing_utc(self._tr_datetime)
        if not ts:
            return
        impact = "LOW"
        if self._bull_count >= 3:
            impact = "HIGH"
        elif self._bull_count == 2:
            impact = "MEDIUM"
        self.items.append(
            NewsItem(
                timestamp_utc=ts,
                currency=self._row_ccy,
                impact=impact,
                title=self._row_title,
                source="INV",
                actual=self._row_actual,
                forecast=self._row_forecast,
                previous=self._row_previous,
            )
        )

    @staticmethod
    def _parse_investing_utc(raw_dt: str) -> Optional[int]:
        for fmt in ("%Y/%m/%d %H:%M:%S", "%Y-%m-%d %H:%M:%S"):
            try:
                parsed = dt.datetime.strptime(raw_dt.strip(), fmt).replace(tzinfo=dt.timezone.utc)
                return int(parsed.timestamp())
            except ValueError:
                continue
        return None


def parse_investing_html(html_fragment: str) -> List[NewsItem]:
    parser = InvestingCalendarParser()
    parser.feed(html_fragment or "")
    return parser.items


def http_get_text(url: str, timeout: int = 15) -> str:
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": "application/json, text/plain, */*",
        },
        method="GET",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8", errors="replace")


def fetch_forexfactory(cache_path: Path, min_cache_sec: int = 3300) -> Tuple[List[NewsItem], str]:
    now = time.time()
    if cache_path.exists():
        age = now - cache_path.stat().st_mtime
        if age < min_cache_sec:
            raw = cache_path.read_text(encoding="utf-8", errors="replace")
            items = parse_forexfactory_json(raw)
            return items, f"FF cached ({len(items)} events, age {int(age // 60)}m)"

    try:
        raw = http_get_text(FF_JSON_URL, timeout=15)
        items = parse_forexfactory_json(raw)
        if items:
            cache_path.parent.mkdir(parents=True, exist_ok=True)
            cache_path.write_text(raw, encoding="utf-8")
            return items, f"FF live ({len(items)} events)"
        return [], "FF returned empty payload"
    except Exception as exc:
        if cache_path.exists():
            raw = cache_path.read_text(encoding="utf-8", errors="replace")
            items = parse_forexfactory_json(raw)
            return items, f"FF fallback cache ({len(items)} events; live error: {exc})"
        return [], f"FF error: {exc}"


def fetch_investing(days_back: int = 1, days_ahead: int = 7) -> Tuple[List[NewsItem], str]:
    today = dt.datetime.now(dt.timezone.utc).date()
    date_from = (today - dt.timedelta(days=days_back)).strftime("%Y-%m-%d")
    date_to = (today + dt.timedelta(days=days_ahead)).strftime("%Y-%m-%d")

    form_pairs: List[Tuple[str, str]] = [
        ("dateFrom", date_from),
        ("dateTo", date_to),
        ("timeZone", "55"),
        ("timeFilter", "timeOnly"),
        ("currentTab", "custom"),
        ("submitFilters", "1"),
        ("limit_from", "0"),
    ]
    for cid in INV_COUNTRY_IDS:
        form_pairs.append(("country[]", cid))
    for imp in ("2", "3"):
        form_pairs.append(("importance[]", imp))

    headers = {
        "User-Agent": USER_AGENT,
        "X-Requested-With": "XMLHttpRequest",
        "Referer": "https://www.investing.com/economic-calendar/",
        "Origin": "https://www.investing.com",
        "Accept": "application/json, text/javascript, */*; q=0.01",
        "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
    }

    encoded = urllib.parse.urlencode(form_pairs).encode("utf-8")
    req = urllib.request.Request(INV_AJAX_URL, data=encoded, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            body = resp.read().decode("utf-8", errors="replace")
            payload = json.loads(body)
            items = parse_investing_html(payload.get("data", ""))
            return items, f"Investing live ({len(items)} events)"
    except urllib.error.HTTPError as exc:
        hint = " (blocked by Cloudflare WAF on VPS/automated HTTP; FF + MT5 Calendar stay active)" if exc.code == 403 else ""
        return [], f"Investing HTTP {exc.code}{hint}"
    except Exception as exc:
        return [], f"Investing error: {exc}"


def merge_events(events: List[NewsItem]) -> List[NewsItem]:
    merged: List[NewsItem] = []
    for ev in sorted(events, key=lambda x: (x.timestamp_utc, x.currency, -impact_rank(x.impact))):
        matched = False
        for existing in merged:
            if existing.currency != ev.currency:
                continue
            if abs(existing.timestamp_utc - ev.timestamp_utc) > 600:
                continue
            t1 = existing.title.lower()
            t2 = ev.title.lower()
            same_title = (t1 == t2 or t1 in t2 or t2 in t1)
            same_source = ev.source in existing.source.split("+")
            if same_title or (not same_source and existing.timestamp_utc == ev.timestamp_utc):
                if impact_rank(ev.impact) > impact_rank(existing.impact):
                    existing.impact = ev.impact
                if not same_source:
                    existing.source = f"{existing.source}+{ev.source}"
                if ev.actual and not existing.actual:
                    existing.actual = ev.actual
                if ev.forecast and not existing.forecast:
                    existing.forecast = ev.forecast
                if ev.previous and not existing.previous:
                    existing.previous = ev.previous
                matched = True
                break
        if not matched:
            merged.append(ev)
    return merged


def write_unified_csv(path: Path, events: List[NewsItem]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".csv.tmp")
    lines = ["timestamp_utc;currency;impact;title;source;actual;forecast;previous"]
    for ev in events:
        lines.append(
            f"{ev.timestamp_utc};{ev.currency};{ev.impact};{clean_field(ev.title)};"
            f"{ev.source};{clean_field(ev.actual)};{clean_field(ev.forecast)};{clean_field(ev.previous)}"
        )
    tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def detect_mt5_common_csv() -> Optional[Path]:
    appdata = os.environ.get("APPDATA")
    if not appdata:
        return None
    common_dir = Path(appdata) / "MetaQuotes" / "Terminal" / "Common" / "Files"
    return common_dir / "PriceActionXAU" / "news_unified.csv"


def run_once(workspace_dir: Path, custom_output: Optional[Path], with_investing: bool) -> int:
    cache_path = workspace_dir / "data" / "ff_cache.json"
    ff_items, ff_msg = fetch_forexfactory(cache_path)
    if with_investing:
        inv_items, inv_msg = fetch_investing()
    else:
        inv_items, inv_msg = [], "Investing skipped (use --with-investing to enable)"

    combined = merge_events(ff_items + inv_items)
    now_str = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    print(f"[{now_str}] {ff_msg} | {inv_msg} | Merged={len(combined)}")

    if not combined:
        print("Warning: No events fetched from external sources; existing CSV files kept untouched.")
        return 1

    targets: List[Path] = [workspace_dir / "data" / "news_unified.csv"]
    mt5_common = detect_mt5_common_csv()
    if mt5_common:
        targets.append(mt5_common)
    if custom_output:
        targets.append(custom_output)

    for target in targets:
        try:
            write_unified_csv(target, combined)
            print(f"  -> Wrote {len(combined)} events to {target}")
        except OSError as exc:
            print(f"  -> Failed writing {target}: {exc}")

    return 0


def run_self_test(workspace_dir: Path) -> int:
    sample_ff = json.dumps(
        [
            {
                "title": "Non-Farm Employment Change",
                "country": "USD",
                "date": "2026-12-04T08:30:00-05:00",
                "impact": "High",
                "forecast": "180K",
                "previous": "150K",
            },
            {
                "title": "Unemployment Rate",
                "country": "USD",
                "date": "2026-12-04T08:30:00-05:00",
                "impact": "High",
                "forecast": "4.1%",
                "previous": "4.2%",
            },
            {
                "title": "Core CPI m/m",
                "country": "USD",
                "date": "2026-12-10T08:30:00-05:00",
                "impact": "High",
                "forecast": "0.3%",
                "previous": "0.3%",
            },
        ]
    )
    sample_inv = """
    <table>
      <tr class="js-event-item" data-event-datetime="2026/12/04 13:30:00">
        <td class="left flagCur noWrap"><span></span> USD</td>
        <td class="left textNum sentiment noWrap">
          <i class="grayFullBullishIcon"></i>
          <i class="grayFullBullishIcon"></i>
          <i class="grayFullBullishIcon"></i>
        </td>
        <td class="left event"><a href="#">Non-Farm Employment Change</a></td>
        <td class="bold act">210K</td>
        <td class="fore">180K</td>
        <td class="prev">150K</td>
      </tr>
    </table>
    """
    ff_items = parse_forexfactory_json(sample_ff)
    inv_items = parse_investing_html(sample_inv)
    merged = merge_events(ff_items + inv_items)

    assert len(ff_items) == 3, f"Expected 3 FF items, got {len(ff_items)}"
    assert len(inv_items) == 1, f"Expected 1 INV item, got {len(inv_items)}"
    assert len(merged) == 3, f"Expected 3 distinct events (NFP+Unemployment kept separate), got {len(merged)}"
    nfp = [m for m in merged if "Non-Farm" in m.title][0]
    assert nfp.source == "FF+INV", f"Expected FF+INV merge, got {nfp.source}"
    assert nfp.actual == "210K", f"Expected actual 210K from Investing, got {nfp.actual}"

    test_csv = workspace_dir / "data" / "news_selftest.csv"
    write_unified_csv(test_csv, merged)
    content = test_csv.read_text(encoding="utf-8")
    assert "FF+INV;210K;180K;150K" in content
    test_csv.unlink(missing_ok=True)
    print("Self-test PASSED: ForexFactory JSON, Investing.com HTML, UTC normalization, dedup merge, and CSV writer verified.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync ForexFactory and Investing.com news for PriceActionXAU MT5 EA.")
    parser.add_argument("--once", action="store_true", help="Fetch once and exit.")
    parser.add_argument("--loop", action="store_true", help="Keep refreshing on a schedule.")
    parser.add_argument("--interval", type=int, default=60, help="Refresh interval in minutes (minimum 30).")
    parser.add_argument("--output", type=str, default="", help="Optional extra CSV output path.")
    parser.add_argument("--with-investing", action="store_true", help="Also query Investing.com (may return HTTP 403 on VPS IPs).")
    parser.add_argument("--self-test", action="store_true", help="Run offline parser and merge unit tests.")
    args = parser.parse_args()

    workspace_dir = Path(__file__).resolve().parent.parent
    if args.self_test:
        return run_self_test(workspace_dir)

    custom_out = Path(args.output) if args.output else None

    if args.loop and not args.once:
        interval_min = max(30, args.interval)
        print(f"PriceActionXAU News Sync started (interval={interval_min}m). Press Ctrl+C to stop.")
        while True:
            try:
                run_once(workspace_dir, custom_out, args.with_investing)
            except KeyboardInterrupt:
                print("Stopped by user.")
                return 0
            except Exception as exc:
                print(f"Unexpected sync error: {exc}")
            time.sleep(interval_min * 60)
    else:
        return run_once(workspace_dir, custom_out, args.with_investing)


if __name__ == "__main__":
    sys.exit(main())
