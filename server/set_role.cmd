@echo off
rem Sets a player's chat-command role (docs/CHAT_COMMANDS_SPEC.md §2): set_role.cmd <username> <player|admin>
rem Uses the dev server's own build and database (server\src\Arena.Server\bin\Debug\net10.0\arena.db).
setlocal
set "BIN=%~dp0src\Arena.Server\bin\Debug\net10.0"
set "EXE=%BIN%\Arena.Server.exe"
if not exist "%EXE%" (
  echo set_role: Arena.Server.exe not found - build the server first ^(run_server.cmd^).
  exit /b 1
)
rem A build older than set-role ignores the bare words and starts the web host. With Production and no secret it
rem stops at once on the JWT rule (Program.cs) instead of binding a port; set-role runs before that rule.
set "ASPNETCORE_ENVIRONMENT=Production"
set "DOTNET_ENVIRONMENT=Production"
set "ARENA_Jwt__Secret="
pushd "%BIN%"
"%EXE%" set-role %*
set "RC=%ERRORLEVEL%"
popd
if %RC% LSS 0 goto stale
rem 5 = set-role ran and reported a database error itself (RoleCommand.ExitDatabaseError): pass it through.
if %RC% EQU 5 exit /b 5
if %RC% GTR 3 goto stale
exit /b %RC%
:stale
echo set_role: this Arena.Server build does not know set-role ^(exit %RC%^) - rebuild the server first: stop it and start run_server.cmd again.
exit /b 4
