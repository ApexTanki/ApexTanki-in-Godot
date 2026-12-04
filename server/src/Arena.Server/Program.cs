using Arena.Server.Shop;
using System.Security.Cryptography;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Battles;
using Arena.Server.Chat;
using Arena.Server.Clients;
using Arena.Server.Garage;
using Arena.Server.Http;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Realtime;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Diagnostics;
using Microsoft.AspNetCore.HttpOverrides;

var builder = WebApplication.CreateBuilder(args);

// Environment variables with the ARENA_ prefix override appsettings (e.g. ARENA_Jwt__Secret, ARENA_Urls).
builder.Configuration.AddEnvironmentVariables(prefix: "ARENA_");

// Every REST body is a few hundred bytes of JSON, and the WebSocket frames are capped at 16 KB (WebSocketHub). Kestrel's
// default of 30 MB would let an anonymous client make the server buffer and deserialize tens of MB per sign-in request.
builder.WebHost.ConfigureKestrel(kestrel => kestrel.Limits.MaxRequestBodySize = 64 * 1024);

// ── options ──────────────────────────────────────────────────────────────────────
var jwtOptions = builder.Configuration.GetSection(JwtOptions.SectionName).Get<JwtOptions>() ?? new JwtOptions();
var databaseOptions = builder.Configuration.GetSection(DatabaseOptions.SectionName).Get<DatabaseOptions>() ?? new DatabaseOptions();
var chatOptions = builder.Configuration.GetSection(ChatOptions.SectionName).Get<ChatOptions>() ?? new ChatOptions();
var battlesOptions = builder.Configuration.GetSection(BattlesOptions.SectionName).Get<BattlesOptions>() ?? new BattlesOptions();
var experienceOptions = builder.Configuration.GetSection(ExperienceOptions.SectionName).Get<ExperienceOptions>() ?? new ExperienceOptions();
var realtimeOptions = builder.Configuration.GetSection(RealtimeOptions.SectionName).Get<RealtimeOptions>() ?? new RealtimeOptions();
// The per-connection frame budget is on in Production unless Realtime:MaxInboundFramesPerSecond says otherwise (0 = off).
realtimeOptions.MaxInboundFramesPerSecond ??= builder.Environment.IsProduction() ? 120 : 0;
var garageOptions = builder.Configuration.GetSection(GarageOptions.SectionName).Get<GarageOptions>() ?? new GarageOptions();
// Sale end computed once at startup: configured value normalised to UTC, or "now + 7 days" when not configured.
garageOptions.ResolveSaleEnd(TimeProvider.System.GetUtcNow());
// Throttling of the anonymous sign-in routes: on in Production unless Auth:RateLimit:Enabled says otherwise (Auth/AuthRateLimits.cs).
var authRateLimits = builder.Configuration.GetSection(AuthRateLimitOptions.SectionName).Get<AuthRateLimitOptions>() ?? new AuthRateLimitOptions();
var authRateLimitsOn = authRateLimits.Enabled ?? builder.Environment.IsProduction();

// Chat commands (docs/CHAT_COMMANDS_SPEC.md §2): `Arena.Server set-role <username> <player|admin>` sets players.role
// and exits before the web host is built (no JWT secret, no port). The tests' factory passes only `--key=value` args.
if (RoleCommand.IsInvocation(args))
{
    Environment.ExitCode = await RoleCommand.RunAsync(args, databaseOptions, Console.Out, Console.Error, CancellationToken.None);
    return;
}

// Client version (docs/PROTOCOL.md "Client version"): a minimum that cannot be parsed would refuse every client, so it
// fails startup instead.
var clientOptions = builder.Configuration.GetSection(ClientOptions.SectionName).Get<ClientOptions>() ?? new ClientOptions();
clientOptions.MinimumVersion = clientOptions.MinimumVersion?.Trim() ?? "";
if (clientOptions.MinimumVersion.Length > 0 && !ClientVersion.IsValid(clientOptions.MinimumVersion))
{
    throw new InvalidOperationException(
        $"Client:MinimumVersion '{clientOptions.MinimumVersion}' is not a version number (major.minor.patch with an optional channel, e.g. 1.0.0b).");
}

// JWT secret rule: a configured Jwt:Secret (appsettings, ARENA_Jwt__Secret, user secrets) always wins. Without one,
// Development signs with a key kept in a file next to the database (SigningKeyStore: arena.db -> arena.jwt.key), so a
// restart or a rebuild — every server update — keeps every issued token and session valid. Only an in-memory database
// (":memory:") still gets a per-process key. Every other environment must configure a secret.
var signingKeyPath = "";
var signingKeyCreated = false;
var ephemeralSecret = false;
if (!jwtOptions.HasUsableSecret)
{
    if (builder.Environment.IsDevelopment())
    {
        var databaseFile = SqliteDatabase.ResolvePath(databaseOptions.Path);
        if (databaseFile.StartsWith(':'))
        {
            jwtOptions.Secret = Convert.ToBase64String(RandomNumberGenerator.GetBytes(64));
            ephemeralSecret = true;
        }
        else
        {
            signingKeyPath = SigningKeyStore.KeyPathFor(databaseFile);
            jwtOptions.Secret = SigningKeyStore.LoadOrCreate(signingKeyPath, out signingKeyCreated);
        }
    }
    else
    {
        throw new InvalidOperationException(
            $"Jwt:Secret is missing or shorter than {JwtOptions.MinSecretLength} characters. " +
            "Set it in appsettings.json or via the ARENA_Jwt__Secret environment variable.");
    }
}

var tokenService = new TokenService(jwtOptions, TimeProvider.System);

// ── services ─────────────────────────────────────────────────────────────────────
builder.Services.AddSingleton(jwtOptions);
builder.Services.AddSingleton(databaseOptions);
builder.Services.AddSingleton(chatOptions);
builder.Services.AddSingleton(battlesOptions);
builder.Services.AddSingleton(realtimeOptions);
builder.Services.AddSingleton(garageOptions);
builder.Services.AddSingleton(clientOptions);
builder.Services.AddSingleton(TimeProvider.System);
// ArenaJson.Options is not registered in DI on purpose: ConnectionRegistry / WebSocketHub default to it, and the
// minimal-API pipeline gets the same settings copied onto its own options below.
builder.Services.ConfigureHttpJsonOptions(options => ArenaJson.Apply(options.SerializerOptions));

builder.Services.AddSingleton(tokenService);
builder.Services.AddSingleton<PasswordHasher>();
builder.Services.AddSingleton<SqliteDatabase>();
builder.Services.AddSingleton<PlayerRepository>();
// Launcher sign-in sessions (refresh tokens, log out) and the client update packages (docs/PROTOCOL.md "Sessions",
// "Client version").
builder.Services.AddSingleton<AuthSessionRepository>();
builder.Services.AddSingleton<ClientPackageStore>();
// 0.2.1: the release notes the launcher's "Update history" reads (GET /api/client/notes, Client:ReleaseNotesFile).
builder.Services.AddSingleton<ReleaseNotesStore>();
builder.Services.AddSingleton<ShopCatalog>();
// Registered as an instance on purpose: MapCatalog also has an IEnumerable<MapInfoDto> constructor and the container
// would pick that one (IEnumerable<T> is always resolvable, here as an empty sequence), yielding an empty catalog.
// Constructing it here also parses the embedded map files (server/maps/**/*.xml, Maps/MapRegistry, docs/MAP_XML.md) eagerly, so
// an invalid file fails startup instead of the first /api/maps request. No map files at all is legal: the server starts with an
// empty catalog.
builder.Services.AddSingleton(new MapCatalog());
// Same reasoning: GarageCatalog has an IEnumerable<GarageCatalogItem> constructor, so register the default instance.
builder.Services.AddSingleton(new GarageCatalog());
builder.Services.AddSingleton<GarageRepository>();
// --- containers (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10) -------------------------
// The drop tiers are loaded and checked against the garage catalog when the container is first resolved; GarageService takes
// the catalog as its optional last parameter (the container kinds of GET /api/garage/catalog), so register it first.
builder.Services.AddSingleton(sp => new Arena.Server.Garage.Containers.ContainerCatalog(sp.GetRequiredService<GarageCatalog>()));
builder.Services.AddSingleton<Arena.Server.Garage.Containers.IContainerRandom, Arena.Server.Garage.Containers.SharedContainerRandom>();
builder.Services.AddSingleton<Arena.Server.Garage.Containers.ContainerService>();
// --- end containers --------------------------------------------------------------------------------------------------
builder.Services.AddSingleton<GarageService>();
// --- premium account (owner request of 2026-10-25: the RSC premium, docs/PROTOCOL.md "Premium account") -------------------
// The premium reads and the one grant path; the hub takes it as an optional constructor parameter (the join's premium stamp, the
// ×2 battle crystals, /addprem). The expiry sweep runs every minute and is a singleton too, so a test can run one pass.
builder.Services.AddSingleton<PremiumService>();
builder.Services.AddSingleton<PremiumExpiryService>();
builder.Services.AddHostedService(sp => sp.GetRequiredService<PremiumExpiryService>());
// --- end premium account -----------------------------------------------------------------------------------------------
builder.Services.AddSingleton<ChatService>();
builder.Services.AddSingleton<ConnectionRegistry>();
// The registry owns every session's PingTracker, so it is the server's IPingSource: BattleService stamps the rolling
// round-trip time on each roster entry it publishes (BATTLE_HUD_SPEC.md §3). Registered before BattleService so the
// container resolves the optional constructor parameter instead of falling back to its default.
// Bots have no socket and so no measured ping: the roster asks a source that gives them a believable one.
builder.Services.AddSingleton<IPingSource>(sp => new Arena.Server.Bots.BotAwarePingSource(
    sp.GetRequiredService<ConnectionRegistry>(), sp.GetRequiredService<TimeProvider>()));
// The combat layer (WEAPONS_SPEC.md §5.6). It reads loadouts from the garage and knows nothing about BattleService, so
// BattleService can take it as its ICombatScoreSource — the counters every PlayerRef now carries — with no cycle.
// Registered before BattleService for the same reason IPingSource is: so the optional constructor parameter resolves.
builder.Services.AddSingleton<ICombatLoadoutSource, GarageLoadoutSource>();
// --- 2015 experience (docs/EXPERIENCE_2015.md; owner brief of 2026-10-15) -----------------------------------------------
// Battle score is experience: CombatService hands every positive award to the ledger, ExperienceService writes it into the
// accounts exactly once (a watermark per player and battle), and ExperienceFlusher runs that every Experience:FlushIntervalMs.
// The flusher is registered before the battle tickers so it stops after them and its final flush sees their last awards.
builder.Services.AddSingleton(experienceOptions);
builder.Services.AddSingleton(sp => new ExperienceLedger(sp.GetRequiredService<TimeProvider>()));
builder.Services.AddSingleton<ExperienceService>();
builder.Services.AddHostedService<ExperienceFlusher>();
builder.Services.AddSingleton(sp => new CombatService(
    sp.GetRequiredService<GarageCatalog>(),
    sp.GetRequiredService<ICombatLoadoutSource>(),
    sp.GetRequiredService<ILogger<CombatService>>(),
    sp.GetRequiredService<TimeProvider>(),
    tickPress: battlesOptions.TickPress,
    ledger: sp.GetRequiredService<ExperienceLedger>(),
    experience: experienceOptions)
{
    // Protection modules (protection modules design notes): a battle whose Protection setting is
    // off ignores them. BattleService is resolved per call, not here, so the two singletons never wait on each other.
    ProtectionEnabledFor = battleId => sp.GetRequiredService<BattleService>().SettingsOf(battleId)?.Protection ?? true,
});
// --- supplies rebuild (docs/SUPPLIES_SPEC.md §3; owner request of 2026-09-24: "rebuild entire supplies system") ----------
// The mines of every battle, and the one supply activation path (battle.supply.use and the legacy REST supplies/use) with
// every service it holds a use against: the round clock, the gold box, the mines, the stored poses and the objective map
// (all optional constructor parameters, filled by the container). MineTicker's 50 ms pass arms the mines and publishes them
// (WebSocketHub.PublishMineTicksAsync); the hub takes both services as optional constructor parameters.
builder.Services.AddSingleton<MineService>(services => new MineService(services.GetRequiredService<TimeProvider>()));
builder.Services.AddSingleton<BattleSupplyService>();
builder.Services.AddHostedService<MineTicker>();
// --- end supplies rebuild ------------------------------------------------------------------------------------------------
builder.Services.AddSingleton<ICombatScoreSource>(sp => sp.GetRequiredService<CombatService>());
// The pose of every tank (battle.tank.state): latest state per player for the late-join snapshot, plus the token bucket
// and the sequence rule. Independent of combat and of BattleService; the hub and the battle sweeper share this instance.
// Like MapCatalog, this type also accepts IEnumerable<T> for tests. Register the loaded instance
// explicitly so DI cannot select that constructor with an empty sequence and reject CTF/CP.
builder.Services.AddSingleton(new ObjectiveMapCatalog());
// Respawn port (docs/BATTLE_LIFECYCLE.md "Respawn"): the server-picked spawn points, read from the same embedded map files
// (Maps/MapRegistry), so an invalid file fails startup. An instance
// for the same reason as the catalogs above: the type also has an IEnumerable<T> constructor for tests.
builder.Services.AddSingleton(new SpawnPointCatalog());
// Goldbox port (docs/DROP_ZONES_SPEC.md "Gold box"; owner request of 2026-09-24: TankiVerse parity, DECISIONS X2-X3):
// every map's bonus regions, read from the same embedded map files (Maps/MapRegistry) — an instance for the same reason as
// the catalogs above — and the
// server-driven gold box of every battle. The hub, the supply service and the sweeper take the service as an optional
// constructor parameter; GoldTicker's 100 ms pass drives it (WebSocketHub.PublishGoldTicksAsync).
builder.Services.AddSingleton(new Arena.Server.Maps.BonusRegionCatalog());
builder.Services.AddSingleton<GoldBoxService>(services => new GoldBoxService(
    services.GetRequiredService<Arena.Server.Maps.BonusRegionCatalog>(), services.GetRequiredService<TimeProvider>(),
    fundDrop: GoldBoxService.FundDropRoll(battlesOptions.GoldBoxChance, battlesOptions.ContainerChance)));
builder.Services.AddHostedService<GoldTicker>();
builder.Services.AddSingleton<ObjectiveService>();
// Objectives port (docs/OBJECTIVE_MODES.md "Rounds"; owner request of 2026-09-24: TankiVerse parity): the round clock,
// the battle fund and the finish of every battle. The hub takes it as an optional constructor parameter; ObjectiveTicker's
// 100 ms pass drives it (WebSocketHub.PublishObjectiveTicksAsync), and it forgets a swept battle on that pass.
builder.Services.AddSingleton<BattleRoundService>();
// Objectives fix pass (BATTLE_SPEC.md §8.6): the same instance stamps the round clock on every battle record as
// timeLeftMs, for the lobby countdown; BattleService takes it as an optional constructor parameter.
builder.Services.AddSingleton<IBattleClockSource>(services => services.GetRequiredService<BattleRoundService>());
builder.Services.AddHostedService<ObjectiveTicker>();
builder.Services.AddSingleton<TankStateService>();
// Tank-versus-tank contact (docs/PROTOCOL.md "battle.tank.separate"): the monitor of the stored poses of every battle's
// active tanks, which asks two owners whose tanks have stayed embedded to separate — a hint, never a teleport. The hub
// takes it as an optional constructor parameter; TankOverlapTicker's 100 ms pass drives it
// (WebSocketHub.PublishTankOverlapTicksAsync).
builder.Services.AddSingleton<TankOverlapMonitor>(services => new TankOverlapMonitor(services.GetRequiredService<TimeProvider>()));
builder.Services.AddHostedService<TankOverlapTicker>();
builder.Services.AddSingleton<BattleService>();
builder.Services.AddSingleton<WebSocketHub>();
builder.Services.AddSingleton(builder.Configuration.GetSection("Bots").Get<Arena.Server.Bots.BotOptions>() ?? new());
builder.Services.AddSingleton<Arena.Server.Bots.IBotWorkerLauncher, Arena.Server.Bots.GodotBotWorkerLauncher>();
builder.Services.AddSingleton<Arena.Server.Bots.BotRuntime>();
builder.Services.AddHostedService(sp => sp.GetRequiredService<Arena.Server.Bots.BotRuntime>());
// Registered as a singleton first so tests can resolve the same instance the host runs (HeartbeatService.SendRoundAsync).
builder.Services.AddSingleton<HeartbeatService>();
builder.Services.AddHostedService(sp => sp.GetRequiredService<HeartbeatService>());
builder.Services.AddHostedService<BattleSweeper>();
// The permanent battles (owner decision of 2026-10-01): kept alive with bots; off unless PermanentBattles:Enabled.
builder.Services.AddSingleton(builder.Configuration.GetSection(PermanentBattlesOptions.SectionName).Get<PermanentBattlesOptions>()
                              ?? new PermanentBattlesOptions());
builder.Services.AddHostedService<PermanentBattleService>();
// The vulcan's burn clock (CombatService.TickBurns): idle unless a tank is on fire.
builder.Services.AddHostedService<BurnTicker>();
builder.Services.AddHostedService<RealtimeLifetimeService>();

if (authRateLimitsOn)
{
    builder.Services.AddAuthRateLimits(authRateLimits);
}

builder.Services
    .AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
    .AddJwtBearer(options =>
    {
        options.MapInboundClaims = false;
        options.SaveToken = false;
        options.TokenValidationParameters = tokenService.ValidationParameters;
        options.Events = new JwtBearerEvents
        {
            // Missing / invalid bearer token on a protected route: keep the 401 but give it the ApiError body so the
            // client's REST layer maps it to an error code instead of "bad_response".
            OnChallenge = async context =>
            {
                context.HandleResponse();
                if (!context.Response.HasStarted)
                {
                    context.Response.Headers.WWWAuthenticate = "Bearer";
                    await ApiResults.WriteErrorAsync(context.HttpContext, StatusCodes.Status401Unauthorized, ErrorCodes.Unauthorized);
                }
            },
            // A token that names a session is refused once that session is logged out; OnChallenge then answers 401.
            // Tokens without a sid (issued before sessions existed) pass until they expire.
            OnTokenValidated = async context =>
            {
                var sessionId = context.Principal?.FindFirst(TokenService.SessionClaim)?.Value;
                if (!string.IsNullOrWhiteSpace(sessionId)
                    && !await context.HttpContext.RequestServices.GetRequiredService<AuthSessionRepository>()
                        .IsActiveAsync(sessionId, context.HttpContext.RequestAborted))
                {
                    context.Fail("The session of this token has ended.");
                }
            },
        };
    });
builder.Services.AddAuthorization();

var app = builder.Build();

// The WebSocket handshake validates through TokenService.ValidateAsync, so it refuses ended sessions too.
tokenService.AttachSessionStore(app.Services.GetRequiredService<AuthSessionRepository>());

// Only the path is ever logged, never the key.
if (signingKeyCreated)
{
    app.Logger.LogInformation("Jwt:Secret is not configured; generated a signing key at {Path}", signingKeyPath);
}
else if (signingKeyPath.Length > 0)
{
    app.Logger.LogInformation("Jwt:Secret is not configured; using the signing key at {Path}", signingKeyPath);
}
else if (ephemeralSecret)
{
    app.Logger.LogWarning(
        "Jwt:Secret is not configured and the database is in memory; using an ephemeral secret for this Development run. " +
        "All tokens become invalid on restart. Set Jwt:Secret (>= 32 chars) or ARENA_Jwt__Secret for a stable secret.");
}

await app.Services.GetRequiredService<SqliteDatabase>().InitializeAsync(CancellationToken.None);
// containers (GARAGE_SPEC.md §10): load and check the drop tiers now, so a tier that names a paint the garage does not have fails
// startup instead of the first garage request.
_ = app.Services.GetRequiredService<Arena.Server.Garage.Containers.ContainerCatalog>();
// ── pipeline ─────────────────────────────────────────────────────────────────────
// Behind the Caddy reverse proxy (which ends TLS) every request arrives from 127.0.0.1 over plain http. Take the client's
// address from X-Forwarded-For, so the per-address sign-in limits do not collapse into one bucket, and the scheme from
// X-Forwarded-Proto, so a request the client made over https is seen as https. ForwardedHeadersOptions trusts the local
// proxy only by default (KnownProxies / KnownNetworks are loopback), so a remote client cannot set either header itself.
app.UseForwardedHeaders(new ForwardedHeadersOptions
{
    ForwardedHeaders = ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto,
});
app.UseExceptionHandler(new ExceptionHandlerOptions
{
    // A request Kestrel itself refused (a body past MaxRequestBodySize is a 413, a broken one a 400) is the caller's
    // mistake, not a server fault: it is answered with its own status and is not logged as an unhandled exception.
    SuppressDiagnosticsCallback = diagnostics => diagnostics.Exception is BadHttpRequestException,
    ExceptionHandler = async context =>
    {
        var refused = context.Features.Get<IExceptionHandlerFeature>()?.Error as BadHttpRequestException;
        var code = refused is null ? ErrorCodes.InternalError : ErrorCodes.ValidationFailed;
        context.Response.StatusCode = refused?.StatusCode ?? StatusCodes.Status500InternalServerError;
        await context.Response.WriteAsJsonAsync(
            ApiError.Create(code, ErrorCodes.DefaultMessage(code)),
            ArenaJson.Options,
            context.RequestAborted);
    },
});

app.UseWebSockets(new WebSocketOptions
{
    // Protocol-level ping every 30 s; a peer whose pong does not arrive within 90 s is aborted, so a silently dead
    // client is removed from its team instead of lingering as a ghost until the next broadcast fails.
    KeepAliveInterval = TimeSpan.FromSeconds(30),
    KeepAliveTimeout = TimeSpan.FromSeconds(90),
});

app.UseAuthentication();
app.UseAuthorization();
// The sign-in limits (per address, Auth/AuthRateLimits.cs), only when they are on.
if (authRateLimitsOn)
{
    app.UseRateLimiter();
}

app.MapGet("/health", () => ApiResults.Ok("ok")).AllowAnonymous();
app.MapAuthEndpoints(authRateLimitsOn);
app.MapClientEndpoints();
app.MapPlayerEndpoints();
app.MapPremiumEndpoints();
app.MapMapEndpoints();
app.MapGarageEndpoints();
app.MapShopEndpoints();
app.MapRealtimeEndpoint();

app.Logger.LogInformation("Arena server starting (environment {Environment})", app.Environment.EnvironmentName);

app.Run();

public partial class Program { }
