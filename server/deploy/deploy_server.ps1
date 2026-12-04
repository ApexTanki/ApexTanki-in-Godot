<#
.SYNOPSIS
Publishes the Arena server for Linux and installs or updates it on the VDS over SSH (server/deploy/README.md).

.DESCRIPTION
1. dotnet publish server\src\Arena.Server for linux-x64, self-contained (no .NET needed on the VDS), into
   %LOCALAPPDATA%\ArenaBuild\server-linux-x64 (outside OneDrive).
2. Uploads it with install.sh, arena.service and Caddyfile to /tmp/arena-upload on the VDS.
3. Runs install.sh there as root: service user, systemd unit, Caddy with a Let's Encrypt certificate for -PublicHost.
4. Checks https://<PublicHost>/health from this machine.

SSH uses the deploy key in %LOCALAPPDATA%\ArenaBuild\keys (arena_vds_ed25519) and its own known_hosts file there.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File server\deploy\deploy_server.ps1 -Address 203.0.113.10 -PublicHost 203-0-113-10.sslip.io
#>
param(
    [Parameter(Mandatory = $true)] [string] $Address,
    [Parameter(Mandatory = $true)] [string] $PublicHost,
    [string] $User = "root",
    [int] $Port = 22,
    [string] $BuildRoot = (Join-Path $env:LOCALAPPDATA "ArenaBuild"),
    [ValidateSet("linux-x64", "linux-arm64")] [string] $Runtime = "linux-x64",
    # Also installs the bot physics worker built by build_bot_worker.ps1 (bot-worker-linux-x64.tar.gz in $BuildRoot), proves it on
    # the VDS with its selftest, and turns bots on for the permanent battles (install.sh).
    [switch] $WithBotWorker
)

$ErrorActionPreference = 'Stop'
# The repository root: this script is server\deploy\deploy_server.ps1.
$Repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Key = Join-Path $BuildRoot "keys\arena_vds_ed25519"
$KnownHosts = Join-Path $BuildRoot "keys\known_hosts"
$Publish = Join-Path $BuildRoot "server-$Runtime"
$Tarball = Join-Path $BuildRoot "arena-server-$Runtime.tar.gz"
$SshOptions = @("-i", $Key, "-p", "$Port", "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes",
    "-o", "StrictHostKeyChecking=accept-new", "-o", "UserKnownHostsFile=$KnownHosts")
$Target = "$User@$Address"
$WorkerTarball = Join-Path $BuildRoot "bot-worker-linux-x64.tar.gz"

function Fail([string] $message) { Write-Host "DEPLOY FAILED: $message" -ForegroundColor Red; exit 1 }
if (-not (Test-Path -LiteralPath $Key)) { Fail "no deploy key at $Key" }
if ($WithBotWorker -and -not (Test-Path -LiteralPath $WorkerTarball)) { Fail "no bot worker at $WorkerTarball (run build_bot_worker.ps1)" }

Write-Host "Publishing the server ($Runtime)"
if (Test-Path -LiteralPath $Publish) { Remove-Item -Recurse -Force -LiteralPath $Publish }
& dotnet publish (Join-Path $Repo "server\src\Arena.Server\Arena.Server.csproj") -c Release -r $Runtime --self-contained true `
    --artifacts-path (Join-Path $BuildRoot "server-artifacts") -o $Publish -p:DebugType=none -nodeReuse:false
if ($LASTEXITCODE -ne 0) { Fail "dotnet publish failed" }
# Development settings never go to the public server.
Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $Publish "appsettings.Development.json")

if (Test-Path -LiteralPath $Tarball) { Remove-Item -Force -LiteralPath $Tarball }
& tar -czf $Tarball -C $Publish .
if ($LASTEXITCODE -ne 0) { Fail "tar failed" }

Write-Host "Uploading to $Target"
& ssh @SshOptions $Target "rm -rf /tmp/arena-upload && mkdir -p /tmp/arena-upload/server"
if ($LASTEXITCODE -ne 0) { Fail "ssh to $Target failed" }
& scp -i $Key -P "$Port" -o IdentitiesOnly=yes -o BatchMode=yes -o "UserKnownHostsFile=$KnownHosts" `
    $Tarball (Join-Path $PSScriptRoot "install.sh") (Join-Path $PSScriptRoot "arena.service") (Join-Path $PSScriptRoot "Caddyfile") "${Target}:/tmp/arena-upload/"
if ($LASTEXITCODE -ne 0) { Fail "scp failed" }
if ($WithBotWorker) {
    Write-Host "Uploading the bot worker"
    & scp -i $Key -P "$Port" -o IdentitiesOnly=yes -o BatchMode=yes -o "UserKnownHostsFile=$KnownHosts" $WorkerTarball "${Target}:/tmp/arena-upload/"
    if ($LASTEXITCODE -ne 0) { Fail "scp of the bot worker failed" }
}

Write-Host "Installing on the VDS"
$tarName = Split-Path -Leaf $Tarball
& ssh @SshOptions $Target "cd /tmp/arena-upload && tar -xzf $tarName -C server && rm $tarName && sed -i 's/\r$//' install.sh && bash install.sh $PublicHost"
if ($LASTEXITCODE -ne 0) { Fail "install.sh failed on the VDS" }

Write-Host "Checking https://$PublicHost/health"
$ok = $false
for ($i = 0; $i -lt 30 -and -not $ok; $i++) {
    try { $ok = ((Invoke-WebRequest -UseBasicParsing -Uri "https://$PublicHost/health" -TimeoutSec 10).StatusCode -eq 200) } catch { Start-Sleep -Seconds 4 }
}
if (-not $ok) { Fail "https://$PublicHost/health does not answer (certificate still pending? check: journalctl -u caddy)" }
Write-Host "Server is live: https://$PublicHost" -ForegroundColor Green
