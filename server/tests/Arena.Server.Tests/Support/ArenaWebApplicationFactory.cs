using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Players;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging;

namespace Arena.Server.Tests.Support;

/// <summary>
/// Boots the real <c>Program</c> (top-level statements, <c>public partial class Program</c>) on an in-memory
/// <c>TestServer</c> with a private SQLite file and a fixed JWT secret. The settings are handed to the app as
/// <c>--key=value</c> arguments by <see cref="WebApplicationFactory{TEntryPoint}"/>, so they win over appsettings.json.
/// The database file (plus its WAL/SHM side files) is deleted when the factory is disposed.
/// <para>
/// The <see cref="MapCatalog"/> is replaced with <see cref="TestMaps"/> so the endpoint and hub tests do not depend on
/// which maps happen to ship — see the reasoning on <see cref="TestMaps"/>. Everything else is the real composition
/// root, including the catalog's own registration path, which is simply overridden after it has run.
/// </para>
/// </summary>
public sealed class ArenaWebApplicationFactory : WebApplicationFactory<Program>
{
    /// <summary>64 characters — comfortably above <c>JwtOptions.MinSecretLength</c> (32).</summary>
    public const string JwtSecret = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    private int _cleanedUp;

    /// <summary>
    /// Absolute path of the SQLite file: a fresh temp file per factory unless a test names one — two factories on one
    /// file, the first with <see cref="KeepDatabaseOnDispose"/>, are a server restart (SessionPersistenceTests).
    /// </summary>
    public string DatabasePath { get; init; } = Path.Combine(Path.GetTempPath(), $"arena-tests-{Guid.NewGuid():N}.db");

    /// <summary>
    /// <c>Jwt:Secret</c> handed to the app; null hands none, so Program falls back to the key file next to the database
    /// (SigningKeyStore), exactly as run_server.cmd does.
    /// </summary>
    public string? JwtSecretSetting { get; init; } = JwtSecret;

    /// <summary>Leaves the database and its key file in place on dispose, for a second factory to start on.</summary>
    public bool KeepDatabaseOnDispose { get; init; }

    /// <summary>
    /// <c>Client:MinimumVersion</c>. Empty by default, which turns the WebSocket version gate off, so the suite's sockets
    /// need no version header; the gate's own tests (ClientVersionTests) set one.
    /// </summary>
    public string ClientMinimumVersion { get; init; } = "";

    /// <summary><c>Client:PackageDirectory</c>; empty (no packages) by default.</summary>
    public string ClientPackageDirectory { get; init; } = "";

    /// <summary><c>Client:PackageDirectoryX86_32</c> (the 32-bit package root, 0.2.1); empty (nothing offered for x86_32) by default.</summary>
    public string ClientPackageDirectoryX86_32 { get; init; } = "";

    /// <summary><c>Client:ReleaseNotesFile</c> (0.2.1); empty = <c>&lt;PackageDirectory&gt;/release_notes.json</c>, the server's default.</summary>
    public string ClientReleaseNotesFile { get; init; } = "";

    /// <summary>Exercise Program's production catalog registrations instead of synthetic map fixtures.</summary>
    public bool UseEmbeddedMapCatalogs { get; init; }

    /// <summary>
    /// <c>Battles:AllowRecruitCreate</c> (BATTLE_SPEC.md §8.2). True by default: every account a test registers is a
    /// fresh Recruit, and the reference's Recruit ban would refuse every <c>battle.create</c> the suite sends. A test of
    /// the ban itself builds its own factory with this off.
    /// </summary>
    public bool AllowRecruitCreate { get; init; } = true;

    /// <summary>
    /// <c>Battles:EmptyTtlSeconds</c> for the shared server. The production default is the reference's 20 s
    /// (BattlesGC.java:17), which <c>BattleServiceTests</c> / <c>BattleCreationTests</c> cover on a fake clock; the
    /// integration suite keeps 120 s so a battle an earlier test left empty is not swept — and its <c>battle.removed</c>
    /// broadcast to every socket — in the middle of a later test that reads frames in strict order.
    /// </summary>
    public int EmptyTtlSeconds { get; init; } = 120;

    /// <summary>
    /// goldbox port: the clock of the shared server's <see cref="Arena.Server.Battles.GoldBoxService"/>. It only moves when
    /// a test advances it — so the 28 s announcement and the box's lifetime are driven by the test, while the gold clock
    /// itself (<c>GoldTicker</c>) keeps ticking every 100 ms of real time. Not used with <see cref="UseEmbeddedMapCatalogs"/>.
    /// </summary>
    public ManualClock GoldClock { get; } = new();

    /// <summary>
    /// Supplies rebuild: the supply-crate spawner's <c>random.nextBoolean()</c> for the shared server's gold box. False — no crate
    /// ever falls — unless a crate test sets it (and puts it back), so no test that reads frames in order meets a random crate.
    /// Rolls only happen when a test moves <see cref="GoldClock"/> by 5 s anyway.
    /// </summary>
    public Func<bool> CrateRollDrops { get; set; } = static () => false;

    /// <summary>Supplies rebuild: the spawner's <c>random.nextInt(n)</c> (the crate kind of 5, the count of 4); 0 unless a crate test sets it.</summary>
    public Func<int, int> CrateRollInt { get; set; } = static _ => 0;

    /// <summary>
    /// Owner request of 2026-10-14: whether the shared server's battle fund drops containers. False unless a container test turns
    /// it on (and puts it back), so no test that reads gold events in order meets a container.
    /// </summary>
    public Func<bool> ContainerDrops { get; set; } = static () => false;

    /// <summary>
    /// Supplies rebuild: the clock of the shared server's <see cref="Arena.Server.Battles.MineService"/> — a mine arms 2 000 ms
    /// after it was laid on THIS clock, which only a test moves, while <c>MineTicker</c> keeps looking every 50 ms of real time.
    /// Not used with <see cref="UseEmbeddedMapCatalogs"/>.
    /// </summary>
    public ManualClock MineClock { get; } = new();

    /// <summary>
    /// Tank-versus-tank contact: the clock of the shared server's <see cref="Arena.Server.Battles.TankOverlapMonitor"/> — a pair
    /// of embedded stored poses is hinted only once it has lasted 1 000 ms on THIS clock, which only a test moves, while
    /// <c>TankOverlapTicker</c> keeps looking every 100 ms of real time. So no test that parks two active tanks on one pose
    /// (TankStateTestData's sample pose is one pose for everybody) meets a <c>battle.tank.separate</c> it did not ask for.
    /// Not used with <see cref="UseEmbeddedMapCatalogs"/>.
    /// </summary>
    public ManualClock OverlapClock { get; } = new();

    /// <summary>
    /// The physics-worker launcher the host uses, or null for the real Godot one. A test of the bot plumbing hands in a
    /// <see cref="FakeBotWorkerLauncher"/> and plays the worker's side itself.
    /// </summary>
    public Arena.Server.Bots.IBotWorkerLauncher? BotWorkerLauncher { get; init; }

    /// <summary>Further settings handed to the app, applied after every default above (so they win).</summary>
    public IReadOnlyDictionary<string, string>? Settings { get; init; }

    /// <summary>A log provider the host also writes to (a test that asserts on what the server logged), or null.</summary>
    public Microsoft.Extensions.Logging.ILoggerProvider? LogProvider { get; init; }

    /// <summary>
    /// Smoky's critical roll for the host's <see cref="CombatService"/> (0..1, a critical below
    /// <see cref="CombatService.SmokyCriticalChance"/>), or null for the real random one. When set, the service is built as
    /// Program.cs builds it, with this roll: <c>() =&gt; 0.0</c> makes every smoky hit that may be critical critical (never two
    /// in a row, <c>K/battles/weapons/SmokyWeaponHandler.kt:44-48</c>), <c>() =&gt; 1.0</c> none.
    /// </summary>
    public Func<double>? CombatCritRoll { get; init; }

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseSetting("environment", "Development");
        builder.UseSetting("Logging:EventLog:LogLevel:Default", "None");
        builder.UseSetting("Database:Path", DatabasePath);
        if (JwtSecretSetting is not null)
        {
            builder.UseSetting("Jwt:Secret", JwtSecretSetting);
        }

        builder.UseSetting("Client:MinimumVersion", ClientMinimumVersion);
        builder.UseSetting("Client:PackageDirectory", ClientPackageDirectory);
        builder.UseSetting("Client:PackageDirectoryX86_32", ClientPackageDirectoryX86_32);
        builder.UseSetting("Client:ReleaseNotesFile", ClientReleaseNotesFile);
        builder.UseSetting("Battles:AllowRecruitCreate", AllowRecruitCreate ? "true" : "false");
        builder.UseSetting("Battles:EmptyTtlSeconds", EmptyTtlSeconds.ToString(System.Globalization.CultureInfo.InvariantCulture));
        // The permanent battles are off for every test unless a test turns them on (Settings): appsettings.Development.json
        // or a developer's own settings must not put extra battles into the suite's shared server.
        builder.UseSetting("PermanentBattles:Enabled", "false");
        // 2015 experience: no timed flush, so no profile.updated / profile.rank.up frame lands in a test that reads its frames
        // in strict order; a test of the experience flushes by hand (WebSocketHub.FlushExperienceAsync).
        builder.UseSetting("Experience:FlushIntervalMs", "0");
        foreach (var (key, value) in Settings ?? new Dictionary<string, string>()) builder.UseSetting(key, value);
        if (LogProvider is { } logs) builder.ConfigureLogging(logging => logging.AddProvider(logs));
        if (BotWorkerLauncher is { } launcher)
        {
            builder.ConfigureTestServices(services =>
            {
                services.RemoveAll<Arena.Server.Bots.IBotWorkerLauncher>();
                services.AddSingleton(launcher);
            });
        }

        if (CombatCritRoll is { } critRoll)
        {
            // Program.cs's construction, plus the roll (ICombatScoreSource resolves the service, so it follows).
            builder.ConfigureTestServices(services =>
            {
                services.RemoveAll<CombatService>();
                services.AddSingleton(sp => new CombatService(
                    sp.GetRequiredService<GarageCatalog>(),
                    sp.GetRequiredService<ICombatLoadoutSource>(),
                    sp.GetRequiredService<ILogger<CombatService>>(),
                    sp.GetRequiredService<TimeProvider>(),
                    critRoll: critRoll,
                    tickPress: sp.GetRequiredService<BattlesOptions>().TickPress,
                    ledger: sp.GetRequiredService<ExperienceLedger>(),
                    experience: sp.GetRequiredService<ExperienceOptions>()));
            });
        }

        if (UseEmbeddedMapCatalogs) return;
        builder.ConfigureTestServices(services =>
        {
            services.RemoveAll<MapCatalog>();
            services.AddSingleton(TestMaps.Catalog());
            services.RemoveAll<SpawnPointCatalog>();
            services.AddSingleton(new SpawnPointCatalog(TestMaps.All.Select(m => new MapSpawnDefinition(m.Id,
                [new SpawnPoint(new(-100, 0, 0), 0, Team: Arena.Contracts.Battles.Team.Red),
                 new SpawnPoint(new(100, 0, 0), 0, Team: Arena.Contracts.Battles.Team.Blue),
                 new SpawnPoint(new(0, 0, -100), 0, Mode: Arena.Contracts.Battles.BattleMode.DM)]))));
            services.RemoveAll<ObjectiveMapCatalog>();
            // One in-map kill box per test map: a pit away from every spawn point, flag and control point, so only a test that
            // puts a tank in it (ExperienceWebSocketTests, the penalty-free kill box) meets it.
            services.AddSingleton(new ObjectiveMapCatalog(TestMaps.All.Select(m => new ObjectiveMapDefinition(m.Id,
                new Arena.Contracts.Realtime.Vector3Dto(-100, 0, 0), new Arena.Contracts.Realtime.Vector3Dto(100, 0, 0),
                new[] { new ObjectivePointDefinition("A", new Arena.Contracts.Realtime.Vector3Dto(0, 0, 0)) },
                KillBoxList: [new KillBoxDefinition(new Arena.Contracts.Realtime.Vector3Dto(40, -10, 40), new Arena.Contracts.Realtime.Vector3Dto(60, -2, 60))]))));
            // goldbox port: the test maps' bonus regions (TestMaps.BonusRegions) and the gold box on the test's own clock.
            services.RemoveAll<BonusRegionCatalog>();
            services.AddSingleton(TestMaps.BonusRegions());
            services.RemoveAll<Arena.Server.Battles.GoldBoxService>();
            services.AddSingleton(sp => new Arena.Server.Battles.GoldBoxService(sp.GetRequiredService<BonusRegionCatalog>(), GoldClock,
                random: () => 0.0, nextInt: n => CrateRollInt(n), nextBool: () => CrateRollDrops(), fundDrop: () => ContainerDrops() ? Arena.Contracts.Realtime.BonusKinds.Container : Arena.Contracts.Realtime.BonusKinds.Gold));
            services.RemoveAll<Arena.Server.Battles.MineService>();
            services.AddSingleton(new Arena.Server.Battles.MineService(MineClock));
            services.RemoveAll<Arena.Server.Battles.TankOverlapMonitor>();
            services.AddSingleton(new Arena.Server.Battles.TankOverlapMonitor(OverlapClock));
        });
    }

    public override async ValueTask DisposeAsync()
    {
        await base.DisposeAsync().ConfigureAwait(false);
        CleanupDatabaseFiles();
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        if (disposing)
        {
            CleanupDatabaseFiles();
        }
    }

    private void CleanupDatabaseFiles()
    {
        if (Interlocked.Exchange(ref _cleanedUp, 1) != 0 || KeepDatabaseOnDispose)
        {
            return;
        }

        try
        {
            // Pooled connections keep the file open on Windows until the pool is cleared.
            SqliteConnection.ClearAllPools();
        }
        catch (Exception)
        {
            // best effort
        }

        var files = new[] { "", "-wal", "-shm", "-journal" }.Select(suffix => DatabasePath + suffix)
            .Append(Arena.Server.Auth.SigningKeyStore.KeyPathFor(DatabasePath));
        foreach (var file in files)
        {
            try
            {
                File.Delete(file);
            }
            catch (IOException)
            {
                // still open by a straggling connection; the temp folder is cleaned by the OS eventually
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }
}
