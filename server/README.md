# Arena server

ASP.NET Core (.NET 10) lobby server for the Arena client: accounts, player profiles, general chat,
battle list, battles (combat, supplies, bots) and the garage over REST + one WebSocket per player. Wire contract:
`docs/PROTOCOL.md`.

## Layout

```
server/
├─ Arena.sln, Directory.Build.props
├─ run_server.cmd, set_role.cmd     start the dev server; give an account the admin role
├─ bots.expert.example.json         example bot configuration (docs/BOTS.md)
├─ src/Arena.Contracts/             DTOs, message types, error codes, shared JSON options (no dependencies)
├─ src/Arena.Server/                the web app (minimal APIs, JWT bearer auth, WebSocket hub, SQLite) with its embedded
│                                   JSON catalogs (Shop/catalog.json, Garage/Containers/Container.json …) and the maps
│                                   of maps/ (Maps/MapRegistry.cs)
├─ tests/Arena.Server.Tests/        xUnit tests
├─ maps/                            the game's maps, the ONE copy: one XML file per map, <folder>/<file>.xml, in the
│                                   format of Tanki Online's Flash-era map files, with its preview picture beside it
│                                   (<file>.jpg / .png). Everything the server knows about a map is derived from its
│                                   file (docs/MAP_XML.md). The game client (client/game) and the bot worker read the
│                                   same files; the server embeds them (see *Map catalog*)
├─ tools/                           node scripts (not run by the build):
│  ├─ rsc/, garage/                 the RSC turret/hull tables and the garage tables (skins): Node scripts
│  │                                that also write the client's generated .gd tables in client/game
│  └─ balance/                      the wiki's balance tables
├─ deploy/                          the VDS: deploy_server.ps1, install.sh, arena.service, Caddyfile, and
│                                   build_bot_worker.ps1 (the Linux bot physics worker, exported from client/game)
└─ docs/                            server-authoritative rules and the wire: PROTOCOL.md, BATTLE_LIFECYCLE.md,
                                    CHAT_COMMANDS_SPEC.md, SUPPLIES_SPEC.md, OBJECTIVE_MODES.md, RANKS.md,
                                    RSC_PORT_SPEC.md, BOTS.md, BOT_TACTICS_RESEARCH.md, MAP_XML.md
```

Client-side and project-wide docs (ARCHITECTURE.md, BATTLE_SPEC.md, GARAGE_SPEC.md …) are in `../client/docs`. The
Windows release pipeline, including the update packages the server serves, is in `../client/deploy`.

## Prerequisites

- **.NET 10 SDK** (`dotnet --version` should print `10.x`).

No database server is needed: player data lives in a SQLite file (`arena.db` next to the binary by default).

## Run

```powershell
cd server
dotnet run --project src/Arena.Server
```

or double-click `run_server.cmd` (the same command). `..\play.cmd` at the repository root starts the server and then the
game client.

Defaults: listens on `http://127.0.0.1:5000`, environment `Development` (via `Properties/launchSettings.json`).

**Admin accounts.** `set_role.cmd <username> admin` (and `... player` to take it back) writes the dev server's own
database (`src\Arena.Server\bin\Debug\net10.0\arena.db`) and works while that server runs; exit codes and the server
subcommand behind it are in `docs/CHAT_COMMANDS_SPEC.md` §2.

Smoke test:

```powershell
Invoke-RestMethod http://127.0.0.1:5000/health          # "ok"
Invoke-RestMethod http://127.0.0.1:5000/api/maps        # map catalog
```

## Configuration

All settings live in `src/Arena.Server/appsettings.json` and can be overridden by environment variables with the
prefix `ARENA_` (use `__` for section separators) or by `--Key=Value` command-line arguments.

| Key | Default | Meaning |
|---|---|---|
| `Urls` | `http://127.0.0.1:5000` | Listening address(es). |
| `Jwt:Secret` | *(empty)* | HS256 signing secret, **at least 32 characters**. See below. |
| `Jwt:Issuer` / `Jwt:Audience` | `arena` / `arena-client` | Token issuer / audience. |
| `Jwt:LifetimeHours` | `12` | Access token lifetime. |
| `Jwt:RefreshLifetimeDays` | `30` | How long a launcher session (refresh token) lives unused; every refresh slides it forward. ASSUMPTION: the reference has no refresh model (`docs/PROTOCOL.md` "Sessions"). |
| `Auth:RateLimit:Enabled` | *(unset)* | Throttling of the anonymous sign-in routes (`Auth/AuthRateLimits.cs`, 2026-10-01). Unset: **on in Production, off in every other environment** (Development and the tests sign many accounts in from one address); `true` / `false` forces it either way. A refusal is `429 rate_limited` with `Retry-After` in whole seconds (`docs/PROTOCOL.md` "REST"). |
| `Auth:RateLimit:CredentialPermitLimit` / `SessionPermitLimit` / `WindowSeconds` | `12` / `60` / `60` | Fixed windows per remote address, no queue: `POST /api/auth/login` and `/register` share one bucket of `CredentialPermitLimit` requests (each costs a password hash), `POST /api/auth/refresh` and `/logout` another of `SessionPermitLimit`; every window is `WindowSeconds` long. |
| `Client:MinimumVersion` | `0.1.0` | Oldest game client (`client/game/project.godot` `config/version`) allowed into the game; older or unversioned clients are closed with WebSocket 4426 and the launcher shows **UPDATE**. Empty = no check. A version is `major.minor.patch` and an optional channel letter (`1.0.0b` = the beta, ordered `0.2.4 < 1.0.0b < 1.0.0 < 1.0.1b`). Raise it only when older clients can no longer play — never for a server-only change (`../client/docs/CONVENTIONS.md` "Versioning"); **at the 1.0.0b deploy it must be raised to `1.0.0b`** (the released 0.2.x clients are wire-incompatible; `deploy/README.md` "Client version at the 1.0.0b deploy"). The committed value stays `0.1.0`. |
| `Client:PackageDirectory` | *(empty)* | Folder of the **x86_64** client update packages the launcher downloads (`../client/deploy/windows/publish_client.ps1`): served for `GET /api/client/*` without a query and with `?arch=x86_64`. A manifest here must have **no** `arch` field (`docs/PROTOCOL.md` "Client version"). Empty = none offered. |
| `Client:PackageDirectoryX86_32` | *(empty)* | Folder of the **x86_32** (32-bit) client update packages, served only for `?arch=x86_32` (`../client/deploy/windows/publish_client.ps1 -Arch x86_32`; on the VDS `/var/lib/arena-client/packages-x86_32`, env `ARENA_Client__PackageDirectoryX86_32`). A manifest here must carry `"arch": "x86_32"`; a manifest of the wrong arch in either folder is skipped with a warning. Empty = nothing offered to 32-bit launchers (they then report up to date). Added 2026-09-26 with the 32-bit release. |
| `Client:ReleaseNotesFile` | *(empty)* | The release-notes file served by `GET /api/client/notes` (the launcher's "Update history"). Empty = `<Client:PackageDirectory>/release_notes.json`, where `client/deploy/windows/install_client_package.sh` places it on every publish of either architecture (env `ARENA_Client__ReleaseNotesFile`). Missing or invalid = `404 release_notes_unavailable`. |
| `Database:Path` | `arena.db` | SQLite file; relative paths resolve next to the binary. The JWT key file (below) lives beside it. |
| `Chat:HistorySize` / `Chat:MaxLength` / `Chat:MinIntervalMs` | `100` / `300` / `500` | Chat ring buffer, max message length, per-player send interval. |
| `Chat:OpenDevCommands` | `true` | Whether every player may run `/addcry` and `/addscore`, which set crystals and XP / rank at will (the owner's decision of 2026-09-24, `docs/CHAT_COMMANDS_SPEC.md` §2.4, A2). `false` = only an `admin` may; anyone else is answered as for an unknown command, and `/dropgold` stays admin-only either way. **A public server should set `ARENA_Chat__OpenDevCommands=false`:** left on, any player can mint crystals, XP and rank. |
| `Battles:EmptyTtlSeconds` | `20` | Empty battles older than this are removed by the sweeper (runs every 1 s). The reference's 20 s (`BattlesGC.java:17`); 120 s until 2026-09-24 (`../client/docs/BATTLE_SPEC.md` §8.2). |
| `Battles:AllowRecruitCreate` | `false` (`true` in Development) | Lets a Recruit (rank 1) create battles. Off in `appsettings.json`, as in the reference ("Your rank must be higher than private."). **`appsettings.Development.json` switches it on**, and Development is what `run_server.cmd` / `play.cmd` run (`launchSettings.json`): the game has no way to earn XP yet, so every account is a Recruit and the default local game could otherwise create no battle (ASSUMPTION, `../client/docs/BATTLE_SPEC.md` §8.2; remove the override once battles award XP). The integration tests and `client/game/tools/e2e_multiplayer.ps1` set it explicitly (`ARENA_Battles__AllowRecruitCreate=true`) because their accounts are fresh Recruits. |
| `Battles:GoldBoxChance` | `0.30` | The chance that the battle fund's threshold, once reached, drops a **gold box** (owner request of 2026-10-14, `docs/DROP_ZONES_SPEC.md` §7 and §11; 0..1). The reference dropped one every time (1.0). One roll per trigger: below this a gold box, below this plus `ContainerChance` a container, otherwise nothing — and the fund starts again either way. `/dropgold`, `/dropcont` and the Gold Box supply always drop. Behind the battle's own Goldboxes setting. |
| `Battles:ContainerChance` | `0.15` | The chance that the same trigger drops a **container** instead (0..1; 0 turns containers off): announced with the gold box's whole flow (the siren, 28 s, a gold region, the parachute fall), pays nothing and gives no effect; whoever catches it gets one default container in their garage. |
| `Battles:TickPress` | `Log` | What a held-fire weapon's tick (firebird, freeze, isida, vulcan `battle.hit`) gets when no `battle.shot` press is behind it (audit of 2026-10-13, `docs/PROTOCOL.md` "The press behind a tick"): `Off`, `Log` (resolved as before, the first of each run logged at Information) or `Enforce` (`too_soon`, nothing dealt). `Log` until the log of real battles shows the rule refuses no honest tick; then `ARENA_Battles__TickPress=Enforce`. |
| `Realtime:HeartbeatSeconds` | `3` | Seconds between the round-trip probes sent to every connection (clamped to 1..60). See *Ping*. |
| `Realtime:PingStaleSeconds` | `15` | A session that has not answered for this long publishes no ping (clamped to ≥ 2 intervals, ≤ 600 s). |
| `Realtime:MaxInboundFramesPerSecond` | *(unset)* | Frames per second one WebSocket connection may send (a token bucket, `Realtime/InboundBudget.cs`, 2026-10-01). Unset: **120 in Production, no limit elsewhere** (Development and the tests send bursts); `0` = no limit. A frame over the budget is dropped unanswered. |
| `Realtime:InboundBurstFrames` / `Realtime:InboundAbuseSeconds` | `240` / `10` | The bucket's size — how many frames may arrive at once, never less than the rate — and how long a connection may keep it drained (every frame dropped) before it is closed with WebSocket `1008` "rate limit". |
| `Garage:SaleDiscountPercent` | `50` | Discount applied to every turret, hull and supply while the sale runs (never to paints); `0` disables the sale. Supplies are discounted since the supplies rebuild (owner request of 2026-09-24: TankiVerse parity, `docs/SUPPLIES_SPEC.md` D10). |
| `Garage:SaleEndsAtUtc` | *(unset)* | End of the sale as ISO-8601 UTC (e.g. `2026-09-22T10:00:00Z`). Unset → server start + 7 days, computed once at startup. |

### Request limits (hardening of 2026-10-01)

- **Request bodies are capped at 64 KB** (`Program.cs`, Kestrel `Limits.MaxRequestBodySize`): every REST body is a few
  hundred bytes, and WebSocket frames are capped at 16 KB. A body past the cap is answered `413`, and any other request
  Kestrel itself refuses (`BadHttpRequestException`) with its own status, both with the JSON error `validation_failed`
  rather than a `500` and an unhandled-exception log line (`Program.cs`, `UseExceptionHandler`).
- **`X-Forwarded-For` and `X-Forwarded-Proto` are honoured from the local reverse proxy only** (`Program.cs`,
  `UseForwardedHeaders`; the default `KnownProxies` / `KnownNetworks` are loopback), so behind Caddy the per-address
  sign-in limits see the client's address and a request made over `https` is seen as `https`, and a remote client cannot
  set either header itself.
- **A player keeps at most 10 live sessions** (`Persistence/AuthSessionRepository.cs`): a new sign-in revokes the oldest
  beyond that, with `revoked_reason` `session_limit`.
- **Usernames reject a trailing line break:** the pattern is `^[A-Za-z0-9_]{3,20}\z` (`Auth/Validation.cs`), because `$`
  also matches before a final line feed and `admin` followed by a line feed would have been a look-alike of `admin`.

### JWT secret

- **A configured secret always wins** (`appsettings.json`, `ARENA_Jwt__Secret`, user secrets).
- **Development** without one: the signing key is kept in a file next to the database — `arena.db` →
  `arena.jwt.key`, i.e. `src/Arena.Server/bin/Debug/net10.0/arena.jwt.key` for `run_server.cmd`. The first start
  creates it (64 random bytes, base64; written to a temp file and renamed, so two starts never produce two keys) and
  logs only its **path**; every later start loads it, so a restart, a rebuild or a server update keeps every issued
  token and launcher session valid. Until 2026-09-24 this case generated a new key on every start, which signed every
  remembered launcher account out after each server update. A key file that exists but is empty or shorter than 32
  characters **fails startup** instead of being replaced — replacing it would sign everyone out; restore it from a
  backup, or delete it on purpose to issue a new key (every player then signs in once). The file is secret: it is
  git-ignored (`*.jwt.key`), inherits the folder's ACL on Windows and is created 0600 elsewhere. Keep it with
  `arena.db` when moving or backing up the server; deleting `bin/` loses both. Only an in-memory database
  (`Database:Path=:memory:`) still runs on a per-process key, with a warning.
- **Any other environment** (e.g. `ASPNETCORE_ENVIRONMENT=Production`): startup **fails** without a valid secret.

### Sessions and client updates

Every sign-in (`/api/auth/register`, `/login`) starts a server-side session: the response carries a 12-hour access
token that names it (`sid`) and a refresh token the launcher keeps to renew it (`POST /api/auth/refresh`, rotating the
token each time) until the player logs out (`POST /api/auth/logout`). Only SHA-256 hashes of refresh tokens are stored
(`auth_sessions`, created on the first start of a server that has it); tokens and request bodies are never logged. The
client version gate and the update packages are served from `/api/client/*`. The whole contract is in
`docs/PROTOCOL.md` ("Sessions", "Client version").

Publishing a client update by hand, after exporting the client (Godot → Export → Windows Desktop, which writes
`client/build/windows/`), from the repository root:

```powershell
powershell -ExecutionPolicy Bypass -File client\deploy\windows\publish_client.ps1 -Source client\build\windows -Out C:\arena\packages
$env:ARENA_Client__PackageDirectory = "C:\arena\packages"
```

The version is read from `client/game/project.godot` → `[application] config/version`; a published version is never
overwritten (bump the version, or `-Force` for a test package). Raise `Client:MinimumVersion` to it only when the older
client must not play any more, and only once the package is offered: launchers from 0.2.0 on install any package newer
than their client without it (only the files that changed), a 0.1.0 launcher only below the minimum. `-Include` limits
the package to named files and `-Launcher` adds the launcher executable as the manifest's optional `"launcher"` entry
(served by the same `/api/client/files/` route). The public release's packages come from
`client/deploy/windows/build_release.ps1`, which also signs the manifest (`"signature"`); the server validates both optional
fields (a launcher path obeys the file rules and shares no path with a file; a signature is base64 of at most 2048
characters) and serves them, but never checks the signature - the launcher does (`docs/PROTOCOL.md` "Client
version"). On the VDS the packages live in `/var/lib/arena-client/packages` (`../client/deploy/README.md` "Update packages"). The version must be a strict package version (`major.minor.patch`, optionally
`-pre` / `+build` of letters, digits and dots, no `..`, at most 64 characters) and no file may carry a name the server
refuses to offer (a Windows device name such as `nul.txt`, a name ending in `.` or a space, an 8.3 short name): the
script stops with an error instead of publishing a package the server would skip.

Set it either in `appsettings.json`:

```json
"Jwt": { "Secret": "replace-with-a-long-random-string-of-at-least-32-chars" }
```

or through the environment:

```powershell
$env:ARENA_Jwt__Secret = "replace-with-a-long-random-string-of-at-least-32-chars"
dotnet run --project src/Arena.Server
```

```bash
ARENA_Jwt__Secret="replace-with-a-long-random-string-of-at-least-32-chars" dotnet run --project src/Arena.Server
```

A refresh token that the session has already rotated away (*retired*) and that is presented again revokes the whole
session — reuse detection (`docs/PROTOCOL.md` "Sessions"): the warning `A retired refresh token of session … was
presented again` in the log means a copy of a launcher's token was used by someone else (or two launchers refreshed the
same token at the same instant); both parties sign in again.

**Before exposing the server beyond loopback** (security notes, 2026-09-25):

- **Updates are integrity-checked and, in the public release, authenticated.** The launcher verifies every file's
  SHA-256 against the manifest, and the public launcher accepts only a manifest signed with the release key whose public
  half is pinned in it (since 0.2.0, when the launcher started replacing its own executable). The public server is
  behind Caddy (HTTPS). Packages published with `publish_client.ps1` alone are unsigned: only development launchers
  accept them.
- **Move the database and the signing key out of the synced project folder.** The default `Database:Path` resolves
  next to the binary — for `run_server.cmd` that is `src/Arena.Server/bin/Debug/net10.0/` inside the
  project folder — and the JWT key file `arena.jwt.key` is created beside the database, so both are uploaded to the
  cloud. For a real deployment set `Database:Path` (`ARENA_Database__Path`) to a local, non-synced folder such as
  `%LOCALAPPDATA%\Arena\arena.db` (or configure `Jwt:Secret` from a secret store), and keep the key's folder readable
  by the server account only: on Windows the file inherits its folder's ACL.
- **Log out does not close WebSockets that are already open.** A revoked session (log out, reuse detection) is refused
  at the next REST call, refresh and WebSocket handshake, but a socket connected before the revocation keeps running
  until its access token expires (`Jwt:LifetimeHours`, 12 h, then close `4401`). The in-game log out closes its own
  socket first; a stolen access token that is already connected is cut off only by that expiry.

### Binding for LAN play

The default binds to loopback only. To accept connections from other machines, bind to all interfaces:

```powershell
$env:ARENA_Urls = "http://0.0.0.0:5000"
dotnet run --project src/Arena.Server
```

or `dotnet run --project src/Arena.Server --Urls http://0.0.0.0:5000`, or pick the `Arena.Server (LAN)` launch
profile (`dotnet run --project src/Arena.Server --launch-profile "Arena.Server (LAN)"`).
Then point the client at `http://<server-ip>:5000` / `ws://<server-ip>:5000/ws`
(`client/game/project.godot` → `[game] server/http_base_url`, `server/ws_url`). Open TCP 5000 in the firewall.

## Test

```powershell
cd server
dotnet test
```

While a dev server started from `bin\Debug` is running, its binaries are locked. Build and test into a separate output
folder instead (and delete it afterwards):

```powershell
dotnet test -p:BaseOutputPath=bin-ci\ -nodeReuse:false
Get-ChildItem -Recurse -Directory -Filter bin-ci | Remove-Item -Recurse -Force
```

### Perf tests (excluded from the ordinary run)

`tests/Arena.Server.Tests/Perf/` holds the measurement harnesses of the optimisation pass (research `perf.md` §3.3,
added 2026-09-24):

- **S1** `ObjectiveTickerPerfTests`: µs, allocations and lock contention per pass of the 100 ms objective / round clock
  (`WebSocketHub.PublishObjectiveTicksAsync`) over 50 battles × 8 players, in process on `NullWebSocket`s. It runs two
  scenarios, 5 CP + 5 CTF + 40 DM / TDM battles, and DM / TDM only. The goldbox clock (`PublishGoldTicksAsync`) is
  measured too when the hub has it.
- **S3** `TickerStallCouplingPerfTests`: one stalled peer in a CP battle on real Kestrel sockets with the production 10 s
  send bound. It measures the gaps between `battle.objectives` frames in a second battle — bounded by the last frame
  before the stall and by the end of the observation, so a clock that stops at the stall shows its whole silence — the
  frames received against the 100 ms clock's count, and the respawn latency in a third. (Before the 2026-09-24
  performance pass it showed one stalled peer freezing the objective / round clock of every battle for up to the 10 s
  bound: docs/FRAME_RATE.md. The clocks no longer wait for a peer; the default suite's `ClockFanOutTests` guards that.)
- **S4** `PoseRelayLoadPerfTests`: 16 real WebSocket clients streaming poses at 20 Hz for 10 s. It measures relay latency
  (p50 / p95 / p99, from each pose's exact send time, not the wire's integer `sentMs`), process CPU, allocations, lock
  contentions and GC collections.
- **S4, server side** `PoseServerPathPerfTests` (added by the 2026-09-24 performance pass): µs and bytes allocated per
  inbound `battle.tank.state` on the server alone — the receive loop's UTF-8 step and `WebSocketHub.DispatchAsync`, the
  relay to 15 peers on `NullWebSocket`s included — because `PoseRelayLoadPerfTests`' process figures include its
  in-process clients.
- **S5** `CombatClockPerfTests` (same pass): µs and bytes per pass of the 50 ms combat clock (`BurnTicker.TickOnceAsync`)
  over 50 battles × 8 combatants, idle and with a respawn pending in every battle.

They print what they measure and assert only that the harness ran. They carry `[Trait("Category", "Perf")]`.
`tests/Arena.Server.Tests/default.runsettings` (wired as the project's `RunSettingsFilePath`) filters them out with
`Category!=Perf`, so `dotnet test`, with or without `--filter`, never runs them: a command-line filter is AND-ed with
that one. To run them, replace the settings file, build in **Release** (research `perf.md` §2.4 S6: Debug disables the
JIT optimiser), and point `ARENA_PERF_OUT` at a folder to get one JSON file per measurement:

```powershell
$env:Logging__EventLog__LogLevel__Default = "None"
$env:ARENA_PERF_OUT = "C:\shots\perf\server"
dotnet test tests/Arena.Server.Tests/Arena.Server.Tests.csproj -c Release --artifacts-path .artifacts\perf `
  --settings tests/Arena.Server.Tests/Perf/perf.runsettings --logger "console;verbosity=normal"
```

The whole run takes about a minute: S3 alone runs about 25 s, because it waits out the production send bound. The
figures are process-wide where the test says so: S4's clients run in the same process as the server.

## Endpoints (summary)

| Method & path | Auth | Notes |
|---|---|---|
| `POST /api/auth/register` | – | `{ username, password }` → `{ accessToken, expiresAtUtc, player }` |
| `POST /api/auth/login` | – | same response |
| `GET /api/players/me` | Bearer | PlayerProfile |
| `GET /api/maps` | – | MapInfo[] — the map catalog (155 entries), see *Map catalog* |
| `GET /api/garage/catalog` | – | `{ items: GarageItem[], serverTimeUtc }` — static catalog with the current sale stamped on turrets/hulls/supplies |
| `GET /api/garage/me` | Bearer | GarageState `{ items, equipped, supplies, containers, skins }` (default loadout and the 5 starter containers created on first access; the last two are docs/GARAGE_2017_2019_SPEC.md §6.2) |
| `POST /api/garage/buy` | Bearer | `{ itemId }` → `{ player, garage }`; turrets/hulls at M0, paints; supplies rejected with `400 invalid_payload` |
| `POST /api/garage/upgrade` | Bearer | `{ itemId, expectedModification? }` → next modification of an owned turret/hull (409 `upgrade_state_changed` when the optional `expectedModification` is not the owned one); always at the next modification's price (`../client/docs/GARAGE_2017_2019_SPEC.md` §2.4) |
| `POST /api/garage/equip` | Bearer | `{ itemId }` → equips an owned turret/hull/paint |
| `POST /api/garage/skins/buy` | Bearer | `{ skinId }` → buys a skin for its listed crystal price (no rank, no sale, the item need not be owned); `404 item_not_found`, `409 skin_owned` / `not_enough_crystals` (`../client/docs/GARAGE_2017_2019_SPEC.md` §4.3, §6.3) |
| `POST /api/garage/kits/buy` | Bearer | `{ kitId, expectedPrice? }` → buys a product kit (items + supplies at a discount, `../client/docs/KITS_SPEC.md`) for its price of the moment; the catalog carries `kits`, the garage state `kits` (the offers); `404 item_not_found`, `409 kit_unavailable` / `rank_too_low` / `kit_price_changed` / `not_enough_crystals`, `400 invalid_quantity` |
| `POST /api/garage/skins/mount` | Bearer | `{ itemId, skinId \| null }` → the one skin a turret/hull wears, `null` = the standard look; `409 skin_not_owned` for a skin the player has not got or a skin of another item; never refused in a battle |
| `POST /api/garage/supplies/buy` | Bearer | `{ itemId, quantity }` (1..9999) → adds units at the (sale) unit price; `409 rank_too_low` below the supply's rank |
| `POST /api/garage/supplies/use` | Bearer | `{ itemId }` → legacy wrapper of the WebSocket `battle.supply.use` (same service, same rules); `409 not_in_battle` outside a battle, `409 no_supplies` when the player holds none |
| `POST /api/garage/containers/open` | Bearer | `{ containerId, count: 1\|5\|15, requestId }` → `{ player, garage, opening, replayed }`; one transaction, the same `requestId` replays the stored opening (`../client/docs/GARAGE_SPEC.md` §10) |
| `GET /api/garage/containers/pending` | Bearer | `{ openings }` — openings whose reveal was not acknowledged |
| `POST /api/garage/containers/ack` | Bearer | `{ requestId }` → `{ ok: true }` (idempotent) |
| `GET /api/client/version` / `manifest` / `files/{version}/{path}` | – | The launcher's update endpoints (`docs/PROTOCOL.md` "Client version"). Since 0.2.1 all three take `?arch=x86_64\|x86_32` (`Client:PackageDirectory` / `Client:PackageDirectoryX86_32`); no query = `x86_64` (0.2.0 launchers), anything else `400 validation_failed` |
| `GET /api/client/notes` | – | The validated `release_notes.json` (`Client:ReleaseNotesFile`) for the launcher's Update history (0.2.1); `404 release_notes_unavailable` without one |
| `GET /health` | – | `"ok"` |
| `GET /ws` | Bearer header (or `?access_token=`) | WebSocket; invalid token → `401` before upgrade. Spectator mode (0.2.1): `battle.spectate` is admin-only (`../client/docs/BATTLE_SPEC.md` §8.9) |

WebSocket close codes: `4401` token invalid/expired, `4409` replaced by a newer connection of the same player,
`1001` server shutting down, `1008` connection over its frame budget for `Realtime:InboundAbuseSeconds` (see *Configuration*), `1009` message larger than 16 KB.

## Progression (ranks)

Specification: `docs/RANKS.md`. Rank is derived from the stored **total xp** (`players.total_xp`); there are no
separate levels any more.

- **Ladder** (`Players/Progression.cs`): 31 ranks `recruit` (0 xp) … `generalissimo` (1 400 000) … `legend`
  (2 000 000), the top rank — there are no numbered Legends.
  `Thresholds` / `RankIds` hold the ladder, `RankIndexForTotalXp`, `MeetsRank(totalXp, minRankId)`
  and `BuildProfile` are pure and unit-tested.
- **Wire shape** (`PlayerProfile`): `level` = rank index 1..31, `xp` = xp inside the current rank,
  `xpForNextLevel` = width of the current rank (`xp` and `xpForNextLevel` are both 0 at Legend, which has no next rank),
  `totalXp`, `rank = { id, name, legendLevel }` (`legendLevel` 0 below Legend, 1 at Legend; `name` is the plain rank name).
- **Migration**: `SqliteDatabase.InitializeAsync` adds `players.total_xp` when it is missing and back-fills it once from
  the legacy `level` / `xp` columns with the old curve (`Σ_{l=1}^{level−1} (100 + (l−1)·50) + xp`). The old columns stay
  in the table but are never read or written again. A second one-time migration (2026-10-15) raises every account that
  redeemed `UNLOCK` and stands in [1 600 000, 2 000 000) xp to 2 000 000, so it stays Legend on the re-laid ladder
  (marker grant `migration:unlock_legend_2026_10_15`; docs/RANKS.md §2).
- **Starting values**: `total_xp` 0 (recruit), crystals 5000, stars 0.

## Map catalog

Specification: `../client/docs/BATTLE_SPEC.md` §1. The server is authoritative for the list of maps; the client only resolves
the files and previews on its own machine.

- **Data** (`server/maps`; the format and every derivation rule are in `docs/MAP_XML.md`): one XML file per map,
  `maps/<folder>/<file>.xml`, with its preview picture beside it (`<file>.jpg`, else `.png`). There is no list, no
  per-map settings file and no JSON: `Maps/MapRegistry.cs` is the one reader, and it derives everything from the file —
  the catalog entry, the spawn points, the flag bases, the control points, the lower death zone and the bonus regions — by
  the rules of MAP_XML.md (theme from the props' libraries or an optional `<map-settings>`, ids from the file name,
  modes from what the file has, 20 players and ranks 1..31 unless `<map-settings>` says otherwise). The existing consumer
  types are views of the registry's four lists: `MapCatalog` (the MapInfo entries), `SpawnPointCatalog`,
  `ObjectiveMapCatalog` and `BonusRegionCatalog`. Everything is converted to Godot space, metres: a Tanki point
  (x, y, z) is (x, z, −y) × 0.01. The entries are in relative-path order. MapInfo fields: `id`
  (`<key>_<summer|winter|night|space|halloween>`, `key` = `mapKey` without `map_`, the suffix not repeated when the key
  already ends with it), `mapKey` (`map_<key>`: the file name without `.xml` and a trailing theme word, so a map's summer
  and winter files share it), `theme` (`SUMMER`, `WINTER`, `SUMMER_NIGHT`, `SPACE`, `HALLOWEEN`), `name`
  (English; `BattleDto.mapName` uses it), `names { en, ru }` (the same string), `modes` (in the order `DM, TDM, CTF, CP`;
  DM when the file has deathmatch spawn points, TDM when it has red and blue ones, CTF when it also has both flags, CP when
  it also has a keypoint), `maxPlayers` (even), `minRank` / `maxRank` (enforced, BATTLE_SPEC.md §8), `mapFile` (the XML
  relative to `server/maps`, e.g. `Garadoki/map_garadoki.xml`) and `preview` (the picture beside it, relative to the same
  root, e.g. `Garadoki/map_garadoki.jpg`; empty when there is none). There is no `previewFallback` any more.
- **Spawn points**: a `type="dm"` point is a deathmatch one; a `red` / `blue` one belongs to that team in every team mode; a
  respawn picks uniformly among the points whose mode tag is empty or the battle's mode and whose team tag is empty or the
  player's team (`SpawnPointCatalog.Choose`; docs/BATTLE_LIFECYCLE.md "Respawn"). **Objectives**: the flag bases come from
  `<ctf-flags>` (a map without both flags has no capture the flag: its `modes` lack `CTF` and
  `ObjectiveService.Supports` refuses it) and the control points from `<dom-keypoints>` (the `name` attribute when
  every keypoint has its own, else A, B, C…; a reach of 10 m each). **Bonus regions** are the file's `<bonus-region>`s in
  document order (the client names its drop zones `Bonus_%03d` in the same order): a region is gold when its types contain
  `crystal_100` (mapped to `gold`), holds a supply crate of any kind it lists (`medkit` → `health`, `armorup` →
  `double_armor`, `damageup` → `double_damage`, `nitro`) and is used only in the battle modes it lists (`dm`, `tdm`,
  `ctf`, `dom`/`cp` → `CP`); `crystal` has no consumer.
- **Loading**: `maps/**/*.xml` and the pictures `maps/**/*.jpg` / `*.png` are compiled into the assembly as embedded resources
  straight from `server/maps` (Arena.Server.csproj; no copy, so the client, which reads the same files from disk, and the
  server cannot drift) and parsed once by `MapRegistry.Embedded` when `Program.cs` registers the singletons. Each file is
  streamed once (the props are only counted), so a hundred 1-2 MB files cost startup time, not memory; they do cost
  assembly size. The server reads nothing from disk at run time, so a deploy ships no map folder. Startup **fails** if a file
  is not well-formed XML, has no `<map>` root, has no spawn points for DM or TDM, has a number that is not one, an odd or
  < 2 `max-players`, an unknown `theme`, or two files give the same id. No map files at all is legal: the server starts
  with an empty catalog. The `IEnumerable<…>` constructors (same validation) exist for tests; `MapRegistry.Parse` takes
  the files' text.
- **Battle rules** are unchanged: the map id must exist (exact, case-sensitive), the mode must be one of the map's
  modes and `maxPlayers` must be even within `2..map.maxPlayers`.
- **Adding or changing a map**: drop `<folder>/<file>.xml` (and its picture) into `server/maps`, rebuild the server and run
  the tests (`MapCatalogTests` and `MapRegistryTests` re-derive their expectations from the files on disk). To say what a
  file cannot (a name, a theme, a player or rank limit, a kill height) add a `<map-settings .../>` element to it. The
  The bot worker takes the XML files from `server/maps` through `deploy/build_bot_worker.ps1`;
  `Bots:MapsPath` / `ARENA_BOT_MAPS` names a maps folder (default beside a packaged worker: `maps/`).

## Garage

Specification: `../client/docs/GARAGE_SPEC.md`. The server is authoritative for the catalog, prices, ownership and crystals.

- **Catalog** (`Garage/GarageCatalog.cs`): 12 turrets (the striker's row is `GarageCatalog.Striker.cs`, its numbers generated into `GarageCatalog.Striker.g.cs`), 7 hulls, 657 paints (47 of the shop and 610 container-only paints of the owner's paints folder, `GarageCatalog.FolderPaints.g.cs`, generated from `tools/garage/paints_folder.json`), 6 supplies with `en`/`ru` names and
  descriptions. Turrets and hulls have four modifications (M0–M3) with monotonically improving stats, rising prices and rank
  requirements (`minRankId` is always an id from `docs/RANKS.md`; gates compare the player's total xp against the
  rank's threshold); paints and supplies have a single level 0.
  A hull's `armor` stat is its max health, the TankiVerse `server-main/hulls/<hull>.cfg` "hp" per modification (Hunter M0
  1 440; DECISIONS H1, table and id mapping in `../client/docs/GARAGE_SPEC.md` §1); `CombatService` starts a tank at it. The six
  supplies (`repair_kit`, `double_armor`, `double_damage`, `nitro`, `mine`, `gold`) carry the reference inventory.json names,
  descriptions, prices and ranks (`docs/SUPPLIES_SPEC.md` §1.1).
- **Sale**: `Garage:SaleDiscountPercent` applies to every turret, hull and supply (never to paints) until
  `Garage:SaleEndsAtUtc`. Price paid = `ceil(price * (100 - d) / 100)` of the listed price of the level being bought
  (buy = level 0, upgrade to M*n* = the full listed price of M*n*, a supply = that per unit). When the sale is over,
  `discountPercent` and `discountEndsAtUtc` are `null` in the catalog.
- **Buying supplies**: 1..9999 units per purchase (`400 invalid_quantity` outside), the stack capped at 99 999, refused with
  `409 rank_too_low` below the supply's rank (checked before the crystals), all in the one transaction.
- **Starting crystals**: `Progression.StartingCrystals` = `5000` (placeholder so the garage is usable right away).
- **Default loadout**: `smoky` M0, `wasp` M0, `green`, all equipped — created at registration and lazily on the first
  garage request of players registered before the garage existed.
- **Micro-upgrades: removed 2026-10-19** (owner request). Hammer, vulcan and the striker fight as their stock M0–M3 rows; the catalog, the garage state and a tank's `loadout` carry no upgrade data, and a start of the server drops the table `garage_item_upgrades` without a refund (`SqliteDatabase.RemoveMicroUpgradesAsync`). The old system is in git history and `../client/docs/GARAGE_2017_2019_SPEC.md`.
- **Skins** (`Garage/GarageCatalog.Skins.cs`, `Garage/GarageCatalog.Skins.g.cs`, `Garage/GarageService.Skins.cs`,
  `Persistence/GarageSkinSql.cs`; `../client/docs/GARAGE_2017_2019_SPEC.md` §4, §6): 39 skins in three types — XT for all 18 turrets and hulls,
  Legacy for 12 and Tanki X XT (type `tx`, id `<item>_tx`) for 9 of them: the hulls wasp, hornet, hunter, viking, titan and
  the turrets smoky, twins, railgun, thunder (what the owner's resource folders hold). **Changed 2026-10-15** (owner request:
  "on weapons and tanks, in the skin selection leave only Legacy, XT and Tanki X XT skins"): the 26 Prime, Demonic, Ultra and
  Dark skins of 2026-10-06 left the catalog, `pr` / `dc` / `ut` / `dk` are no wire type any more, and the Tanki X XT
  type is new; the first start of this server refunds every owner of a removed skin its list price and clears it
  (`SqliteDatabase.RetiredSkinRefunds`, `RemoveRetiredSkinsAsync`; see *Persistence*). A skin changes the look only, needs no
  rank and fits every modification; one is mounted per item, none is the standard look. The table is
  `server/tools/garage/skins.json` (ids, texts, prices, texture sources with their SHA-256, the mesh each skin is built
  on — or, for the 9 Tanki X XT skins, the model of its own: `modelSource`, `tracksSource`), and
  `node server/tools/garage/generate_garage.js` writes `GarageCatalog.Skins.g.cs` from it (`--check` fails on a
  stale file, `--verify-sources` re-hashes the sources, `--skins-only` leaves the other generated files alone); the client's skin GLBs are built from the same file. Prices are
  TankiVerse's — XT 5 000, Legacy 2 000 — and, for Tanki X XT, the XT type's 5 000 (assumption A-SK-8), and are never
  discounted. The catalog lists a
  turret's or hull's skins on its record (`skins[]: { id, type, name, description, price }`), the state the owned ids and
  the mounted one per item (`skins: { owned, mounted }`), and a tank's `loadout` the two it wears (`turretSkinId`,
  `hullSkinId`, omitted when none). Skins are never gated by a battle's settings, and mounting one during a battle is not
  an equipment change: no self-destruct, the look arrives with the tank's next spawn. The containers grant the pool's 12
  XT skins (reward kind `skin`; one already owned is rerolled, or paid as a duplicate with half its price); no
  Legacy or Tanki X XT skin is in a pool.
- **Persistence**: tables `garage_items (player_id, item_id, modification)`, `garage_equipped (player_id, turret_id,
  hull_id, paint_id)`, `garage_supplies (player_id, item_id, quantity)`,
  `garage_skins (player_id, skin_id, item_id, mounted)`, one row per owned skin. Two removals of weapon alterations left
  a table behind in older databases, and the first start of this server refunds each, once, and drops it (the way the
  retired paints are refunded): the 44 turret alterations of 2026-10-09 (`garage_alterations`: every owner is credited the
  list price of each alteration they bought, `SqliteDatabase.RetiredAlterationRefunds`, 20 000 … 200 000 crystals by the
  rank that unlocked it; `RemoveRetiredAlterationsAsync`) and Zenith and Cinder, the two striker alterations of 2026-10-14
  removed again on 2026-10-15 (`garage_weapon_alterations`: 85 000 and 55 000 crystals,
  `SqliteDatabase.RetiredWeaponAlterationRefunds`; `RemoveRetiredWeaponAlterationsAsync`). There are no alterations in
  the game. The skins removed on 2026-10-15 are the one removal that leaves a living table: `RemoveRetiredSkinsAsync` (after
  the two above, at every start while a `garage_skins` row names one of the 26 ids of `SqliteDatabase.RetiredSkinRefunds` —
  Prime 5 500 × 7, Demonic 2 500 × 8, Ultra 7 500 × 7, Dark 7 500 × 4) credits each owner the frozen list price of every
  such skin (summed, capped at `int.MaxValue`) and deletes the rows in one transaction; `mounted` is on the same row, so a
  worn removed skin falls back to the standard look, and XT / Legacy / Tanki X XT rows are not touched. Never reuse a retired id
  for a new skin. Every mutation runs in one `BEGIN IMMEDIATE` transaction that re-reads the player's crystals and total xp before validating, so parallel requests
  cannot overspend.
- **Using a supply**: in a battle, over the WebSocket (`battle.supply.use`, see *Supplies, effects and mines*).
  `POST /api/garage/supplies/use` is kept as a legacy wrapper of the same `BattleSupplyService` path: the same checks, one
  unit spent in one transaction (two parallel uses of the last unit cannot both win), crystals untouched, an emptied stack
  gone from `garage.supplies`; its effect / mine / gold broadcasts leave from the battle clocks.
- **Error mapping** (`error.code`): `400` `invalid_payload` / `invalid_quantity` / `not_upgradable` / `not_equippable` /
  `supplies_disabled` / `validation_failed` (malformed JSON); `404` `item_not_found`; `409` `already_owned` /
  `max_modification` / `not_owned` / `not_enough_crystals` / `rank_too_low` / `no_supplies` / `not_in_battle` / `not_alive` /
  `too_soon` / `health_full` / `no_gold_region` / `stale_pose` / `mine_near_base` / `equipment_change_disabled` /
  `upgrade_state_changed` / `skin_owned` /
  `skin_not_owned` / `not_for_sale` / `kit_unavailable` / `kit_price_changed`; `401`
  `unauthorized` (bad token or missing player row).

## Supplies, effects and mines

Specification: `docs/SUPPLIES_SPEC.md` (the reference numbers, the wire, the server design, the deviations and the
assumptions); wire shapes in `docs/PROTOCOL.md`; crates in `../client/docs/DROP_ZONES_SPEC.md` §8.

- **Activation** (`Battles/BattleSupplyService.cs`): the one path for `battle.supply.use` and the legacy REST use — PRO,
  battle, finish window and catalog checks, a reservation in `CombatService` (tank active, no effect of the type running,
  cooldown over, repair not at full health), the mine's pose / base-distance or the Gold Box's region check, the unit spent,
  then the commit (cooldowns, effect, mine or gold drop). Nothing is spent on a refusal.
- **Rules** (`Battles/SupplyRules.cs`): the reference client's cooldown table (own + dependent, 300 ms tolerance, none in
  PARKOUR), the effect times (repair 2 s, the others 60 s) and the repair heal (200 HP every 100 ms, at most 20 ticks).
- **Effects** (`Battles/CombatEffects.cs`, part of `CombatService`): per tank the running effects, the six cooldown locks and
  one open reservation; double armour halves the damage a tank takes, double damage doubles what it deals (not with mines);
  crate effects replace a running one and set no lock; every effect clears on death, equipment change, round restart and
  joining, and runs on through the round's finish. Expiries come from the 50 ms combat clock.
- **Mines** (`Battles/MineService.cs`, hosted `MineTicker` every 50 ms): laid at the owner's stored pose, armed after 2 s,
  800..1800 damage and an 18 000 N·s impulse (the victim is thrown: impulse / mass, up to 7 m/s) on a validated touch (one winner), removed on the owner's death, leave, equipment
  change or team switch, cleared silently at the finish / restart.
- **Supply crates** (`Battles/GoldBoxService.cs`, `Maps/BonusRegionCatalog.SupplyRegions`): the reference roll every 5 s per
  battle with bonuses, crates held until taken; a take gives the drop effect and no crystals.
- **Hub** (`Realtime/WebSocketHub.Supplies.cs`, `WebSocketHub.Mines.cs`): the handlers, one publish gate per feature, the
  cleanup hooks at every kill site, and the late joiner's `battle.mine.state` / `battle.effect.state`.
- **Tests**: `SupplyRulesTests`, `SupplyEffectsTests`, `CombatMultiplierTests`, `SupplyPayloadTests`, `SupplyWebSocketTests`,
  `MineServiceTests`, `MineWebSocketTests`, `MineProductionRegistrationTests`, `SupplyCrateTests`, `SupplyCrateWebSocketTests`
  (helpers in `Support/BattleTestKit.cs`). The shared test factory turns crate rolls off by default (`CrateRollDrops`) and
  gives mines their own clock (`MineClock`).
- **Closed 2026-10-15**: battles award experience now (docs/EXPERIENCE_2015.md). Was: battles award no XP yet, so a fresh account can buy only the Gold Box until it is ranked up (`/addscore`) or
  receives supplies from containers (`docs/SUPPLIES_SPEC.md` D41).

## Ping

Specification: `../client/docs/BATTLE_HUD_SPEC.md` §3, wire shape in `docs/PROTOCOL.md`.

- **Measured by the server**, never reported by the client: `HeartbeatService` sends a `heartbeat { id, pingMs,
  intervalMs }` to every connection every `Realtime:HeartbeatSeconds`, the client answers `heartbeat.ack { id }`, and
  `PingTracker` closes the round trip. The `ping`/`pong` pair is unrelated (the client's own keepalive).
- **Per session, not per account**: the tracker lives on `PlayerConnection`, so a reconnect or a `4409` replacement
  starts from scratch and an offline player has no ping at all. Lobby players are probed exactly like battle players.
- **Rolling**: the published value is the mean of the last 5 round trips (`PingTracker.SampleWindow`), so one spiky
  sample cannot move the scoreboard much. Nothing is published once the newest sample is older than
  `Realtime:PingStaleSeconds`, and the first answer after such a silence starts a new window — a player who never
  answers simply has no ping, and a frozen number is never shown.
- **Monotonic**: both ends of a round trip and the staleness test read `TimeProvider.GetTimestamp()`, never the wall
  clock, so an NTP correction landing mid round trip cannot be recorded as a 4 s ping (or a 0 ms one), and a backward
  step cannot make a dead session look fresh. `PingTracker.LastSampleAtUtc` is the only wall-clock value there and
  nothing is computed from it.
- **Ack hygiene**: an ack is untrusted wire input. An id the session never handed out (`id <= 0` or above the newest
  probe) is rejected before the outstanding queue is touched — draining the queue for it would leave the genuine acks
  that follow with nothing to match, and that session would answer every heartbeat and still publish no ping.
- **Published with the roster**: `ConnectionRegistry` is the server's `IPingSource`; `BattleService` stamps
  `PlayerRef.pingMs` on every roster it builds, so `battles.snapshot`, `battle.upserted` and `battle.created` all carry
  fresh values and every player in a battle sees everyone's ping. A `null` is omitted from the JSON.

## Operational notes

- One WebSocket per player: a second login closes the first socket with `4409`.
- Every non-2xx REST response has the body `{ "error": { "code", "message" } }` — including the `401` for a missing or
  invalid bearer token (`code` = `unauthorized`) and the `401` of the `/ws` handshake.
- A token that expires mid-session closes the socket with `4401` at the expiry instant (no client message needed).
- Keep-alive: the server pings every 30 s and aborts a peer whose pong is missing for 90 s; a peer that does not read a
  broadcast within 10 s is dropped as well. Either way the player is removed from their team (`battle.upserted`).
- All timestamps are serialised as UTC ISO-8601 with millisecond precision and a `Z` suffix.
- Logs go through `ILogger`; adjust levels in `appsettings.Development.json`.
- The SQLite file uses WAL mode; `*.db`, `*.db-wal`, `*.db-shm` are git-ignored.
- The War: Domination event was removed on 2026-10-03. A database an older build ran it on is cleaned once at startup
  (`Persistence/SqliteDatabase.cs`, `RemoveWarLeftoversAsync`): every member gets back the crystals the event's join
  cost, a war paint still equipped becomes `green`, the four war paints leave the garage, and the 15 `war_*` tables are
  dropped. A database without them is only read.
- The paints `purple`, `carbon` and `cobalt` were deleted on 2026-10-06, and so were the 513 TLVK paints of 1.0.3b that the paints folder did not keep
  (`client/docs/GARAGE_SPEC.md` §12). At startup (`Persistence/SqliteDatabase.cs`, `RemoveRetiredPaintsAsync`) every owner is credited the frozen price (1 200 / 4 000 / 5 000 crystals
  for the three, 400 / 1 500 / 5 000 / 25 000 for a TLVK paint; `tools/garage/retired_paints.json`), a player wearing one is
  set back to `green` and the rows are deleted. Idempotent: a database without them is only read.
- The container (`Garage/Containers`) is the one of December 2018: one random prize per opening from a flat weighted list — crystal packs, supply sets, Premium days (stored in `player_premium`), gold boxes, paints, XT skins (`ContainerPrizes.cs`; `client/docs/CONTAINERS_2018.md`, `client/docs/GARAGE_SPEC.md` §10.2). Regenerate the catalog after any of the
  garage JSON files changes: `node server/tools/garage/generate_garage.js` (the folder import is `tools/garage/import_paints_folder.js`, §12.2 of that spec).
- Admin chat command `/addpaint <player> <paint>` gives a paint (a container-only one too) to a player: `docs/CHAT_COMMANDS_SPEC.md` §3.7.
- Admin chat command `/addcont <player> <count>` adds containers to a player: `docs/CHAT_COMMANDS_SPEC.md` §3.8.
- Chat command `/unlockgarage` (every player, not only admins) gives the sender every paint of the garage, container-only ones included: `docs/CHAT_COMMANDS_SPEC.md` §3.9.
