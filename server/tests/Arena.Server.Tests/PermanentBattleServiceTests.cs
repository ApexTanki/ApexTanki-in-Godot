using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The permanent battle (owner decision of 2026-10-04: the public server keeps ONE Sandbox battle for the bots, the other 19
/// permanent battles of 2026-10-01 / 2026-10-02 were removed): created at startup, pinned, listed, re-created if it disappears,
/// and given its bots — and none of it unless <c>PermanentBattles:Enabled</c>. A configured list still replaces the default.
/// </summary>
public sealed class PermanentBattleServiceTests
{
    private static readonly TimeSpan Bound = TimeSpan.FromSeconds(10);

    /// <summary>
    /// The one permanent battle most of these tests run on: the default list names Garadoki Summer, and the tests that are about the
    /// service (one battle, pinned, listed, announced again, its bots) configure the same battle explicitly (server/maps,
    /// docs/MAP_XML.md). The default list itself is pinned by
    /// <see cref="TheDefaultList_IsExactlyOneSandboxSummerBattle"/>.
    /// </summary>
    private static readonly IReadOnlyDictionary<string, string> GaradokiSummer = new Dictionary<string, string>
    {
        ["PermanentBattles:Battles:0:Name"] = "Garadoki Summer",
        ["PermanentBattles:Battles:0:MapId"] = "garadoki_summer",
        ["PermanentBattles:Battles:0:Theme"] = "SUMMER",
        ["PermanentBattles:Battles:0:Mode"] = "DM",
        ["PermanentBattles:Battles:0:MaxPlayers"] = "8",
        ["PermanentBattles:Battles:0:BotTarget"] = "6",
    };

    [Fact]
    public async Task Disabled_NoPermanentBattleIsCreated()
    {
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        _ = factory.Services;
        await Task.Delay(500);

        Assert.DoesNotContain(factory.Services.GetRequiredService<BattleService>().Snapshot(), b => b.HostPlayerId == "system");
    }

    [Fact]
    public void TheDefaultList_IsExactlyOneSandboxSummerBattle()
    {
        var only = Assert.Single(PermanentBattlesOptions.Defaults);

        Assert.Equal("Sandbox Summer", only.Name);
        Assert.Equal("sandbox_summer", only.MapId);
        Assert.Equal("SUMMER", only.Theme);
        Assert.Equal("DM", only.Mode);
        Assert.Equal(8, only.MaxPlayers);
        Assert.Equal(6, only.BotTarget);
        Assert.Null(only.TimeLimitSeconds);
        Assert.Null(only.ScoreLimit);
    }

    [Fact]
    public void Resolved_KeepsTheDefault_UntilAListIsConfigured()
    {
        var unconfigured = new PermanentBattlesOptions { Enabled = true };
        Assert.Same(PermanentBattlesOptions.Defaults, unconfigured.Resolved());

        var own = new PermanentBattleOptions[]
        {
            new() { Name = "Own", MapId = "serpuhov_summer", Theme = "AUTUMN", Mode = "CTF", MaxPlayers = 20, BotTarget = 12 },
        };
        var configured = new PermanentBattlesOptions { Enabled = true, Battles = own };
        Assert.Same(own, configured.Resolved());

        // An explicit empty list is an explicit "no permanent battles", not the default.
        Assert.Empty(new PermanentBattlesOptions { Enabled = true, Battles = [] }.Resolved());
    }

    [Fact]
    public async Task Enabled_ExactlyOneBattleExists_PinnedAndListed()
    {
        await using var host = Enabled(new FakeBotWorkerLauncher(), GaradokiSummer);
        var battles = host.Services.GetRequiredService<BattleService>();

        await WaitUntilAsync(() => battles.Snapshot().Count(b => b.HostPlayerId == "system") == 1);
        // Several check passes (PermanentBattles:CheckSeconds = 1) later it is still the only battle on the server.
        await Task.Delay(TimeSpan.FromSeconds(2.5));

        var all = battles.Snapshot();
        var only = Assert.Single(all);
        Assert.Equal("system", only.HostPlayerId);
        Assert.Equal("Garadoki Summer", only.Name);
        Assert.Equal("garadoki_summer", only.MapId);
        Assert.Equal(BattleTheme.SUMMER, only.Theme);
        Assert.Equal(BattleMode.DM, only.Mode);
        Assert.Equal(8, only.MaxPlayers);
        // Pinned: the empty-battle sweep leaves it alone.
        battles.RemoveEmptyOlderThan(TimeSpan.Zero, DateTime.UtcNow.AddHours(1));
        Assert.Single(battles.Snapshot());
    }

    /// <summary>
    /// Every other map of the catalog takes a player's battle in each mode its entry offers, with the permanent battle running
    /// beside it. A refused mode must be one the map data cannot play: a capture-the-flag entry without flags or a control-point
    /// entry without points (<see cref="ObjectiveService.Supports"/>).
    /// </summary>
    [Fact]
    public async Task Enabled_EveryOtherCatalogMap_StillTakesAPlayersBattle()
    {
        await using var host = Enabled(new FakeBotWorkerLauncher(), GaradokiSummer);
        var battles = host.Services.GetRequiredService<BattleService>();
        var catalog = host.Services.GetRequiredService<Arena.Server.Maps.MapCatalog>();
        var objectives = host.Services.GetRequiredService<ObjectiveService>();
        await WaitUntilAsync(() => battles.Snapshot().Any(b => b.HostPlayerId == "system"));

        var created = 0;
        foreach (var map in catalog.All.Where(m => m.Id != "garadoki_summer"))
        {
            Assert.DoesNotContain(battles.Snapshot(), b => b.HostPlayerId == "system" && b.MapId == map.Id);
            foreach (var mode in map.Modes)
            {
                var result = battles.Create($"player_{map.Id}_{mode}", map.Id, mode.ToString(), map.MaxPlayers, "SUMMER");
                if (result.ErrorCode is null)
                {
                    Assert.NotNull(result.Battle);
                    created++;
                }
                else
                {
                    Assert.Equal(ErrorCodes.InvalidMode, result.ErrorCode);
                    Assert.False(objectives.Supports(map.Id, mode), $"{map.Id} {mode} was refused although its map data supports it");
                }
            }
        }

        Assert.True(created >= catalog.All.Length - 1);
        Assert.Equal(1, battles.Snapshot().Count(b => b.HostPlayerId == "system"));
    }

    /// <summary>
    /// A list in the configuration (<c>PermanentBattles:Battles</c>) still replaces the default: exactly its battles exist and
    /// the default (Sandbox Summer) one does not.
    /// </summary>
    [Fact]
    public async Task AConfiguredList_ReplacesTheDefault()
    {
        await using var host = Enabled(new FakeBotWorkerLauncher(), new Dictionary<string, string>
        {
            ["PermanentBattles:Battles:0:Name"] = "Garadoki CTF Test",
            ["PermanentBattles:Battles:0:MapId"] = "garadoki_summer",
            ["PermanentBattles:Battles:0:Theme"] = "AUTUMN",
            ["PermanentBattles:Battles:0:Mode"] = "CTF",
            ["PermanentBattles:Battles:0:MaxPlayers"] = "20",
            ["PermanentBattles:Battles:0:BotTarget"] = "12",
            ["PermanentBattles:Battles:1:Name"] = "Garadoki Winter Test",
            ["PermanentBattles:Battles:1:MapId"] = "garadoki_winter",
            ["PermanentBattles:Battles:1:Theme"] = "SUMMER",
            ["PermanentBattles:Battles:1:Mode"] = "DM",
            ["PermanentBattles:Battles:1:MaxPlayers"] = "12",
            ["PermanentBattles:Battles:1:BotTarget"] = "8",
        });
        var battles = host.Services.GetRequiredService<BattleService>();

        await WaitUntilAsync(() => battles.Snapshot().Count(b => b.HostPlayerId == "system") == 2);
        await Task.Delay(TimeSpan.FromSeconds(2.5));

        var permanent = battles.Snapshot().Where(b => b.HostPlayerId == "system").ToArray();
        Assert.Equal(2, permanent.Length);
        Assert.Contains(permanent, b => b.Name == "Garadoki CTF Test" && b.MapId == "garadoki_summer" && b.Theme == BattleTheme.AUTUMN
            && b.Mode == BattleMode.CTF && b.MaxPlayers == 20);
        // Garadoki's winter file has a summer sibling, so it is not a winter-only map: the SUMMER request keeps its theme.
        Assert.Contains(permanent, b => b.Name == "Garadoki Winter Test" && b.MapId == "garadoki_winter" && b.Theme == BattleTheme.SUMMER
            && b.Mode == BattleMode.DM && b.MaxPlayers == 12);
        Assert.DoesNotContain(permanent, b => b.Name == "Sandbox Summer");
        Assert.Equal(2, battles.Snapshot().Count());
    }

    [Fact]
    public async Task AConnectedPlayer_HearsOfAPermanentBattleThatIsCreatedAgain()
    {
        await using var host = Enabled(new FakeBotWorkerLauncher(), GaradokiSummer);
        var battles = host.Services.GetRequiredService<BattleService>();
        await WaitUntilAsync(() => battles.Snapshot().Count(b => b.HostPlayerId == "system") == 1);
        await using var kit = new BattleTestKit(host);
        var player = await kit.ConnectAsync("perm_viewer");
        var gone = battles.Snapshot().First(b => b.HostPlayerId == "system" && b.Name == "Garadoki Summer");

        battles.Remove(gone.Id);

        var upserted = await WsTest.ReceiveUntilAsync(player.Socket, f => f.Type == MessageTypes.BattleUpserted
            && f.Payload.GetProperty("battle").GetProperty("name").GetString() == "Garadoki Summer", kit.Ct).WaitAsync(Bound);
        Assert.NotEqual(gone.Id, upserted.Payload.GetProperty("battle").GetProperty("id").GetString());
        Assert.Equal(1, battles.Snapshot().Count(b => b.HostPlayerId == "system"));
    }

    /// <summary>The one battle gets its bots (target 6) even with nobody inside, from one worker — and no other battle gets any.</summary>
    [Fact]
    public async Task ThePermanentBattleGetsItsBots_EvenWithNobodyInside()
    {
        var launcher = new FakeBotWorkerLauncher();
        await using var host = Enabled(launcher, GaradokiSummer);
        var battles = host.Services.GetRequiredService<BattleService>();
        await WaitUntilAsync(() => battles.Snapshot().Any(b => b.HostPlayerId == "system" && b.Name == "Garadoki Summer"));
        var permanent = battles.Snapshot().First(b => b.HostPlayerId == "system" && b.Name == "Garadoki Summer");
        await WaitUntilAsync(() => launcher.Links.Any(l => l.Start.BattleId == permanent.Id));
        var link = launcher.Links.First(l => l.Start.BattleId == permanent.Id);
        await link.TickAsync(CancellationToken.None).WaitAsync(Bound);

        var roster = battles.TryGet(permanent.Id)!;
        Assert.Equal(6, roster.Red.Concat(roster.Blue).Count(p => BotRuntime.IsBotId(p.Id)));

        // Further passes start no worker for any other battle.
        await Task.Delay(TimeSpan.FromSeconds(2.5));
        Assert.Single(launcher.Links);
        Assert.Equal(1, launcher.Attempts);
    }

    /// <summary>
    /// M2 review (re-graded Important): whatever one pass meets — here a timeout's OperationCanceledException that is no
    /// shutdown — is reported and the next pass runs; an exception escaping the loop would end the service, and with
    /// BackgroundService's default StopHost the whole server.
    /// </summary>
    [Fact]
    public async Task AFailingPass_DoesNotEndTheService()
    {
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        var options = new PermanentBattlesOptions { Enabled = true, CheckSeconds = 1 };
        var service = new PermanentBattleService(options, factory.Services.GetRequiredService<BattleService>(),
            factory.Services.GetRequiredService<Arena.Server.Maps.MapCatalog>(), factory.Services.GetRequiredService<BotRuntime>(),
            new ThrowingServices(), new StartedLifetime(), TimeProvider.System,
            Microsoft.Extensions.Logging.Abstractions.NullLogger<PermanentBattleService>.Instance);

        await service.StartAsync(CancellationToken.None);
        await Task.Delay(1500);

        Assert.False(service.ExecuteTask!.IsCompleted, $"the service ended: {service.ExecuteTask.Exception?.InnerException?.Message}");
        await service.StopAsync(CancellationToken.None);
    }

    private sealed class ThrowingServices : IServiceProvider
    {
        public object? GetService(Type serviceType) => throw new OperationCanceledException("a timeout, not a shutdown");
    }

    private sealed class StartedLifetime : Microsoft.Extensions.Hosting.IHostApplicationLifetime
    {
        public CancellationToken ApplicationStarted => new(true);
        public CancellationToken ApplicationStopping => CancellationToken.None;
        public CancellationToken ApplicationStopped => CancellationToken.None;
        public void StopApplication() { }
    }

    private static ArenaWebApplicationFactory Enabled(FakeBotWorkerLauncher launcher, IReadOnlyDictionary<string, string>? extra = null)
    {
        var settings = new Dictionary<string, string>
        {
            ["PermanentBattles:Enabled"] = "true",
            ["PermanentBattles:CheckSeconds"] = "1",
            ["Bots:Enabled"] = "true",
            ["Bots:MaxSimulations"] = "32",
        };
        foreach (var (key, value) in extra ?? new Dictionary<string, string>()) settings[key] = value;
        return new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, BotWorkerLauncher = launcher, Settings = settings };
    }

    private static async Task WaitUntilAsync(Func<bool> condition)
    {
        var deadline = DateTime.UtcNow + Bound;
        while (!condition())
        {
            Assert.True(DateTime.UtcNow < deadline, "the condition never became true");
            await Task.Delay(50);
        }
    }
}
