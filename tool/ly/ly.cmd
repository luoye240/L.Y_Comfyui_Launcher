@echo off
setlocal
if exist "%~dp0..\nai-agent\node.exe" (
  "%~dp0..\nai-agent\node.exe" "%~dp0ly.mjs" %*
) else (
  node "%~dp0ly.mjs" %*
)
exit /b %errorlevel%
