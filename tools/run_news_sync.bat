@echo off
title PriceActionXAU News Sync (ForexFactory + Investing.com)
cd /d "%~dp0"
python news_sync.py --loop --interval 60
pause
