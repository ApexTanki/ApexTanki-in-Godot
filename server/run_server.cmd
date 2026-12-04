@echo off
rem Starts the Arena lobby server (ASP.NET Core) on http://127.0.0.1:5000
setlocal
set "DOTNET=C:\Program Files\dotnet\dotnet.exe"
if not exist "%DOTNET%" set "DOTNET=dotnet"
cd /d "%~dp0"
echo Starting Arena server... (close this window to stop it)
"%DOTNET%" run --project src\Arena.Server
endlocal
