@echo off
title Matikan Auto News Sync PriceActionXAU
powershell -ExecutionPolicy Bypass -File "%~dp0uninstall_news_autostart.ps1"
pause
