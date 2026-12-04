<#
.SYNOPSIS
Builds the bot physics worker for the Linux server (bot plan phase 18) and proves its pack with the worker's selftest.

.DESCRIPTION
1. Exports the "Linux Bot Worker" preset (client/game/export_presets.cfg: the stock Godot 4.7.2 Linux template, its pack
   beside it, never shipped to players) into %LOCALAPPDATA%\ArenaBuild\bot-worker-linux-x64 (outside OneDrive). The export
   runs with a scratch APPDATA holding only a copy of the Linux template, so it never touches this machine's Godot settings.
2. Copies what the worker reads at runtime next to it: maps\ (a maps root, the layout of server\maps: <folder>\<map>.xml, one XML
   file per map; no libraries or previews, the worker loads maps collision-only) and tanks_gltf\ (the converted tank models).
   The original tank data is not needed (client/game/tools/bot_selftest_check.gd).
3. Proves that very pack here: this machine's Godot runs ArenaBotWorker.pck (--main-pack, no scene argument: the pack's main scene
   is the bot world, as on the server) with ARENA_BOT_SELFTEST on every -SelfTestMaps map (a map is named by its catalog MapFile,
   e.g. Garadoki/map_garadoki.xml), reading the build's maps\ and tanks_gltf\; the development tree runs it too. Every run must
   pass with the same tank fingerprint, which goes to selftest.expected for install.sh to compare with the VDS's own selftest.
4. Packs the folder into bot-worker-linux-x64.tar.gz.
   Made on Windows, the tarball carries no Unix modes worth keeping: no execute bit on ArenaBotWorker.x86_64 and
   world-writable entries. Whatever installs it on the server must normalise them as install.sh does for the server
   (chown -R root:root; chmod -R u=rwX,go=rX; chmod 755 ArenaBotWorker.x86_64) before the service runs it.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File server\deploy\build_bot_worker.ps1
#>
param(
    [string] $Godot = "",
    [string] $BuildRoot = (Join-Path $env:LOCALAPPDATA "ArenaBuild"),
    # Default: every map XML of server\maps (the catalog's maps, by their MapFile); the collision in it is all the worker loads
    # (collision-only).
    [string[]] $Maps = @(),
    # The maps the pack is proven on (every one of -Maps would be a Godot start each): Garadoki, summer and winter. install.sh
    # runs the same ones on the server.
    [string[]] $SelfTestMaps = @("Garadoki/map_garadoki.xml", "Garadoki/map_garadoki_winter.xml")
)

$ErrorActionPreference = 'Stop'
# The repository root: this script is server\deploy\build_bot_worker.ps1.
$Repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Client = Join-Path $Repo "client\game"
$Out = Join-Path $BuildRoot "bot-worker-linux-x64"
$Scratch = Join-Path $BuildRoot "bot-worker-scratch"
$Tarball = Join-Path $BuildRoot "bot-worker-linux-x64.tar.gz"
$Version = "4.7.2.stable"
$MapData = Join-Path $Repo "server\maps"

function Fail([string] $message) { Write-Host "BOT WORKER BUILD FAILED: $message" -ForegroundColor Red; exit 1 }

if ($Maps.Count -eq 0) {
    # The XML files are the catalog; a map is named by its path below server\maps with forward slashes, the catalog's MapFile.
    $mapsRoot = $MapData
    $Maps = @(Get-ChildItem -LiteralPath $mapsRoot -Recurse -File -Filter "*.xml" |
        ForEach-Object { $_.FullName.Substring($mapsRoot.Length + 1).Replace("\", "/") } | Sort-Object)
    if ($Maps.Count -eq 0) { Fail "no map XML under $mapsRoot" }
}

if (-not $Godot) {
    $found = Get-ChildItem -Path (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages") -Filter "Godot_v4.7.2-stable_win64_console.exe" `
        -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($found) { $Godot = $found.FullName } else { $Godot = "godot" }
}
$Template = Join-Path $env:APPDATA "Godot\export_templates\$Version\linux_release.x86_64"
if (-not (Test-Path -LiteralPath $Template)) { Fail "no Godot $Version Linux export template at $Template" }

foreach ($folder in @($Out, $Scratch)) { if (Test-Path -LiteralPath $folder) { Remove-Item -Recurse -Force -LiteralPath $folder } }
$ScratchTemplates = Join-Path $Scratch "appdata\Godot\export_templates\$Version"
New-Item -ItemType Directory -Force $Out, $ScratchTemplates | Out-Null
Copy-Item -LiteralPath $Template, (Join-Path (Split-Path -Parent $Template) "version.txt") -Destination $ScratchTemplates

function Invoke-Godot([string[]] $arguments, [hashtable] $environment) {
    $saved = @{}
    $environment["APPDATA"] = Join-Path $Scratch "appdata"
    foreach ($name in $environment.Keys) { $saved[$name] = [Environment]::GetEnvironmentVariable($name); [Environment]::SetEnvironmentVariable($name, $environment[$name]) }
    # Godot writes warnings to stderr; under Windows PowerShell a redirected native stderr line is an error record.
    $ErrorActionPreference = 'Continue'
    try { $output = & $Godot @arguments 2>&1 | Out-String; return @{ Code = $LASTEXITCODE; Output = $output } }
    finally {
        $ErrorActionPreference = 'Stop'
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
}

Write-Host "Exporting the Linux Bot Worker preset"
$binary = Join-Path $Out "ArenaBotWorker.x86_64"
$export = Invoke-Godot @("--headless", "--path", $Client, "--export-release", "Linux Bot Worker", $binary) @{}
$pack = Join-Path $Out "ArenaBotWorker.pck"
if (-not (Test-Path -LiteralPath $binary) -or -not (Test-Path -LiteralPath $pack)) { Write-Host $export.Output; Fail "the export left no binary and pack" }

Write-Host "Copying the maps and tank models"
foreach ($map in $Maps) {
    $relative = $map.Replace("/", "\")
    $xml = Join-Path $MapData $relative
    if (-not (Test-Path -LiteralPath $xml)) { Fail "no map $map" }
    # The whole map is the one XML file: its collision, spawn points and rules (the theme's look and gravity are derived).
    $folder = Join-Path $Out ("maps\" + (Split-Path -Parent $relative))
    New-Item -ItemType Directory -Force $folder | Out-Null
    Copy-Item -LiteralPath $xml -Destination $folder
}
Copy-Item -Recurse -LiteralPath (Join-Path $Repo "client\gamedata\tanks_gltf") -Destination (Join-Path $Out "tanks_gltf")

function Get-Selftest([hashtable] $run, [string] $what) {
    $line = ($run.Output -split "`r?`n") | Where-Object { $_.StartsWith("BOT_SELFTEST ") } | Select-Object -Last 1
    if ($run.Code -ne 0 -or -not $line) { Write-Host $run.Output; Fail "the selftest failed: $what" }
    $result = $line.Substring(13) | ConvertFrom-Json
    Write-Host ("  {0}: ok, {1} parts, {2} nodes, {3} ms" -f $what, $result.parts, $result.nodes, $result.ms)
    return $result.fingerprint
}

Write-Host "Proving the pack"
$empty = Join-Path $Scratch "empty"
New-Item -ItemType Directory -Force $empty | Out-Null
$expected = Get-Selftest (Invoke-Godot @("--headless", "--path", $Client, "res://server_sim/bot_world.tscn") `
    @{ ARENA_BOT_SELFTEST = $SelfTestMaps[0] }) "development tree, $($SelfTestMaps[0])"
foreach ($map in $SelfTestMaps) {
    if ($Maps -notcontains $map) { Fail "the self-test map $map is not among the maps copied" }
    $fingerprint = Get-Selftest (Invoke-Godot @("--headless", "--main-pack", $pack) `
        @{ ARENA_BOT_SELFTEST = $map; ARENA_BOT_MAPS = (Join-Path $Out "maps"); ARENA_BOT_TANK_GLTF = (Join-Path $Out "tanks_gltf");
           ARENA_BOT_TANK_DATA = $empty }) "pack, $map"
    if ($fingerprint -ne $expected) { Fail "the pack's tank fingerprint $fingerprint differs from the development tree's $expected" }
}
Set-Content -LiteralPath (Join-Path $Out "selftest.expected") -Value $expected -NoNewline -Encoding ascii

if (Test-Path -LiteralPath $Tarball) { Remove-Item -Force -LiteralPath $Tarball }
& tar -czf $Tarball -C $Out .
if ($LASTEXITCODE -ne 0) { Fail "tar failed" }
Remove-Item -Recurse -Force -LiteralPath $Scratch
$size = [math]::Round((Get-Item -LiteralPath $Tarball).Length / 1MB, 1)
Write-Host "Bot worker built: $Tarball ($size MB), tank fingerprint $expected" -ForegroundColor Green
