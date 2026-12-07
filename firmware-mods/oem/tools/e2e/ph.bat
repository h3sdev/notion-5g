@echo off
set PATH=C:\Users\diego\AppData\Local\Android\Sdk\platform-tools;%PATH%
adb forward tcp:9222 localabstract:chrome_devtools_remote >nul
node C:\Users\diego\cdp.mjs * "%~1"
