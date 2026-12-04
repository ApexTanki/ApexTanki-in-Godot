using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The bot supervisor (<see cref="BotRuntime"/>): <c>/addbot</c> never waits for a worker to start, a worker that dies or
/// misbehaves is replaced (with backoff and a breaker) while its battle goes on, <c>/removebot</c> takes one bot out,
/// and nothing is left behind once the last human leaves.
/// </summary>
public sealed class BotRuntimeTests
{
    private static readonly TimeSpan Bound = TimeSpan.FromSeconds(5);

    [Fact]
    public async Task AddBot_AnswersAtOnce_WhileTheWorkerIsStillStarting_AndTheBotJoinsOnceItRuns()
    {
        await using var bots = await StartAsync();
        bots.Launcher.HoldStarts();

        Assert.Equal("bot_requested", await bots.ChatAsync("/addbot"));
        await WsTest.SendAsync(bots.Host.Socket, MessageTypes.Ping, new { }, bots.Kit.Ct);
        await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.Pong, bots.Kit.Ct).WaitAsync(Bound);

        bots.Launcher.ReleaseStarts();
        var link = await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);
        await link.TickAsync(bots.Kit.Ct).WaitAsync(Bound);
        Assert.Equal("bot_added", await bots.NextChatCodeAsync());
        Assert.Equal(1, bots.SeatedBots());
    }

    [Fact]
    public async Task AWorkerThatDies_LosesItsBots_ThenIsReplacedAndTheBotsAreSeatedAgain()
    {
        await using var bots = await StartAsync();
        var first = await bots.AddBotsAsync(2);

        first.Crash();
        await bots.WaitUntilAsync(() => bots.SeatedBots() == 0);
        Assert.NotNull(bots.Kit.Service<BattleService>().TryGet(bots.Battle));

        var second = await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);
        await second.TickAsync(bots.Kit.Ct).WaitAsync(Bound);
        Assert.Equal(2, bots.SeatedBots());
        Assert.True(first.Disposed);
    }

    [Fact]
    public async Task AWorkerThatWritesSomethingThatIsNotAFrame_IsReplaced()
    {
        await using var bots = await StartAsync();
        var first = await bots.AddBotsAsync(1);

        first.SendRaw("{ this is not a frame");

        var second = await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);
        await second.TickAsync(bots.Kit.Ct).WaitAsync(Bound);
        Assert.Equal(1, bots.SeatedBots());
    }

    [Fact]
    public async Task AWorkerOverItsMemoryLimit_IsReplaced()
    {
        await using var bots = await StartAsync();
        bots.Options.WorkerMemoryLimitMb = 100;
        var first = await bots.AddBotsAsync(1);

        first.Memory = 200L * 1024 * 1024;
        for (var tick = 0; tick < 150 && bots.Launcher.Links.Count < 2; tick++)
        {
            first.Send(new { reports = Array.Empty<object>(), observations = Array.Empty<object>() });
            var reply = await Task.WhenAny(first.NextReplyAsync(bots.Kit.Ct), Task.Delay(Bound, bots.Kit.Ct));
            if (reply.IsFaulted || first.Disposed) break;
        }

        await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);
        Assert.True(first.Disposed);
    }

    [Fact]
    public async Task RepeatedFailures_OpenTheBreaker_AndNoFurtherWorkerIsStarted()
    {
        await using var bots = await StartAsync();
        bots.Options.BreakerFailures = 3;
        var link = await bots.AddBotsAsync(1);

        for (var failure = 0; failure < 3; failure++)
        {
            link.Crash();
            if (failure < 2) link = await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);
        }

        await Task.Delay(TimeSpan.FromMilliseconds(600), bots.Kit.Ct);
        Assert.Equal(3, bots.Launcher.Links.Count);
    }

    [Fact]
    public async Task AFirstStartThatFails_TellsTheRequesterAndGivesUp()
    {
        await using var bots = await StartAsync();
        bots.Launcher.FailNextStarts(1);

        Assert.Equal("bot_requested", await bots.ChatAsync("/addbot"));

        Assert.Equal("bots_unavailable", await bots.NextChatCodeAsync());
        await bots.WaitUntilAsync(() => bots.Kit.Service<BotRuntime>().ActiveSimulations == 0);
        await Task.Delay(TimeSpan.FromMilliseconds(300), bots.Kit.Ct);
        Assert.Equal(1, bots.Launcher.Attempts);
    }

    [Fact]
    public async Task RemoveBot_TakesExactlyOneBotOut()
    {
        await using var bots = await StartAsync();
        var link = await bots.AddBotsAsync(2);

        Assert.Equal("bot_removed", await bots.ChatAsync("/removebot"));

        Assert.Equal(1, bots.SeatedBots());
        await link.TickAsync(bots.Kit.Ct).WaitAsync(Bound);
        Assert.Equal(1, bots.SeatedBots());
    }

    [Fact]
    public async Task WhenTheLastHumanLeaves_TheBotsTheirWorkerAndTheBattlesBotStateAreGone()
    {
        await using var bots = await StartAsync();
        var link = await bots.AddBotsAsync(1);

        await WsTest.SendAsync(bots.Host.Socket, MessageTypes.BattleLeave, new { }, bots.Kit.Ct);
        await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleLeft, bots.Kit.Ct);
        link.Send(new { reports = Array.Empty<object>(), observations = Array.Empty<object>() });

        await bots.WaitUntilAsync(() => bots.Kit.Service<BotRuntime>().ActiveSimulations == 0 && link.Disposed);
        Assert.Equal(0, bots.SeatedBots());
    }

    [Fact]
    public async Task TheRestartWait_Doubles()
    {
        await using var bots = await StartAsync();
        bots.Options.RestartBackoffMs = 150;
        var link = await bots.AddBotsAsync(1);

        link.Crash();
        var crashed = DateTime.UtcNow;
        link = await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);
        var first = DateTime.UtcNow - crashed;
        link.Crash();
        crashed = DateTime.UtcNow;
        await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);
        var second = DateTime.UtcNow - crashed;

        Assert.True(first >= TimeSpan.FromMilliseconds(120), $"first wait {first.TotalMilliseconds} ms");
        Assert.True(second >= first * 1.6, $"second wait {second.TotalMilliseconds} ms after a first of {first.TotalMilliseconds} ms");
    }

    [Fact]
    public async Task AfterTheBreakersPause_RestartsResume()
    {
        await using var bots = await StartAsync();
        bots.Options.BreakerFailures = 2;
        bots.Options.BreakerPauseSeconds = 1;
        var link = await bots.AddBotsAsync(1);
        link.Crash();
        link = await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);

        link.Crash(); // the second failure opens the breaker

        var resumed = await bots.Launcher.NextLinkAsync(bots.Kit.Ct).WaitAsync(Bound);
        Assert.Equal(3, bots.Launcher.Links.Count);
        Assert.False(resumed.Disposed);
    }

    [Fact]
    public async Task AddBot_DuringTheBreakersPause_IsRefusedHonestly()
    {
        await using var bots = await StartAsync();
        bots.Options.BreakerFailures = 1;
        bots.Options.BreakerPauseSeconds = 600;
        var link = await bots.AddBotsAsync(1);
        link.Crash(); // the first failure opens the breaker
        await bots.WaitUntilAsync(() => bots.SeatedBots() == 0);
        await Task.Delay(200, bots.Kit.Ct);

        Assert.Equal("bots_unavailable", await bots.ChatAsync("/addbot"));
    }

    [Fact]
    public async Task ABattleRemovedDuringTheRestartWait_GetsNoNewWorker()
    {
        await using var bots = await StartAsync();
        bots.Options.RestartBackoffMs = 600;
        var link = await bots.AddBotsAsync(1);

        link.Crash();
        await bots.WaitUntilAsync(() => bots.SeatedBots() == 0);
        bots.Kit.Service<BattleService>().Remove(bots.Battle);

        await bots.WaitUntilAsync(() => bots.Kit.Service<BotRuntime>().ActiveSimulations == 0);
        await Task.Delay(800, bots.Kit.Ct);
        Assert.Equal(1, bots.Launcher.Attempts);
    }

    [Fact]
    public async Task AnAddBotBattleWithNoBotLeft_EndsItsIdleWorker()
    {
        await using var bots = await StartAsync();
        bots.Options.IdleWorkerSeconds = 1;
        var link = await bots.AddBotsAsync(1);

        Assert.Equal("bot_removed", await bots.ChatAsync("/removebot"));
        // A worker's frames keep coming, paced like the real one's (its replies are not read here).
        for (var tick = 0; tick < 40 && !link.Disposed; tick++)
        {
            link.Send(new { reports = Array.Empty<object>(), observations = Array.Empty<object>() });
            await Task.Delay(100, bots.Kit.Ct);
        }

        await bots.WaitUntilAsync(() => link.Disposed && bots.Kit.Service<BotRuntime>().ActiveSimulations == 0);
    }

    [Fact]
    public async Task WhenTheLastHumanLeaves_NoBotStateIsLeftInTheGameServices()
    {
        await using var bots = await StartAsync();
        var link = await bots.AddBotsAsync(1);
        var roster = bots.Kit.Service<BattleService>().TryGet(bots.Battle)!;
        var botId = roster.Red.Concat(roster.Blue).Single(p => BotRuntime.IsBotId(p.Id)).Id;

        await WsTest.SendAsync(bots.Host.Socket, MessageTypes.BattleLeave, new { }, bots.Kit.Ct);
        await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleLeft, bots.Kit.Ct);
        link.Send(new { reports = Array.Empty<object>(), observations = Array.Empty<object>() });
        await bots.WaitUntilAsync(() => bots.Kit.Service<BotRuntime>().ActiveSimulations == 0);

        Assert.Null(bots.Kit.Service<CombatService>().TryGetCombatant(botId));
        Assert.Null(bots.Kit.Service<BattleService>().GetBattleIdOf(botId));
        Assert.False(bots.Kit.Service<BotRuntime>().TryGet(bots.Battle, out _));
    }

    /// <summary>
    /// Found on the VDS on 2026-10-02 right after the first deploy of the twenty permanent battles: the supervisor clamped
    /// <c>Bots:MaxSimulations</c> to 8 whatever the setting said, so twelve of the twenty battles never got a worker
    /// ("Bot simulation limit reached"). The setting is the limit.
    /// </summary>
    [Fact]
    public async Task TheSimulationLimit_IsTheSetting_NotACapOfEight()
    {
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, BotWorkerLauncher = new FakeBotWorkerLauncher() };
        var runtime = factory.Services.GetRequiredService<BotRuntime>();
        runtime.Options.Enabled = true;
        runtime.Options.MaxSimulations = 24;
        // Real pinned battles: a supervisor whose battle does not exist gives its slot back at once, which would make the count below race.
        var battles = factory.Services.GetRequiredService<BattleService>();
        var ids = Enumerable.Range(0, 25)
            .Select(i => battles.CreatePinned("system", new Arena.Contracts.Battles.CreateBattleRequest("garadoki_summer", "DM", 8, "SUMMER", false, $"Limit {i}")).Battle!.Id)
            .ToArray();

        foreach (var id in ids.Take(24)) runtime.EnsurePinned(id, "Garadoki/map_garadoki.xml", 6);

        var refused = Assert.Throws<InvalidOperationException>(() => runtime.EnsurePinned(ids[24], "Garadoki/map_garadoki.xml", 6));
        Assert.Equal("Bot simulation limit reached.", refused.Message);
    }

    private static async Task<Harness> StartAsync()
    {
        var launcher = new FakeBotWorkerLauncher();
        var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, BotWorkerLauncher = launcher };
        var kit = new BattleTestKit(factory);
        var options = kit.Service<BotRuntime>().Options;
        options.Enabled = true;
        options.RestartBackoffMs = 20;
        var host = await kit.ConnectAsync("rt_host");
        var battle = await kit.CreateAsync(host, "DM", "garadoki_summer");
        await kit.JoinAsync(host, battle, "red");
        return new Harness(factory, kit, launcher, options, host, battle);
    }

    private sealed record Harness(ArenaWebApplicationFactory Factory, BattleTestKit Kit, FakeBotWorkerLauncher Launcher,
        BotOptions Options, TestPlayer Host, string Battle) : IAsyncDisposable
    {
        private DateTime _lastChat = DateTime.MinValue;

        /// <summary>Sends a battle chat command (spaced past the chat's flood limit) and returns the code of its answer.</summary>
        public async Task<string> ChatAsync(string text)
        {
            var wait = TimeSpan.FromMilliseconds(550) - (DateTime.UtcNow - _lastChat);
            if (wait > TimeSpan.Zero) await Task.Delay(wait, Kit.Ct);
            _lastChat = DateTime.UtcNow;
            await WsTest.SendAsync(Host.Socket, MessageTypes.BattleChatSend, new { text }, Kit.Ct);
            return await NextChatCodeAsync();
        }

        public async Task<string> NextChatCodeAsync()
        {
            var frame = await WsTest.ReceiveTypeAsync(Host.Socket, MessageTypes.BattleChatSystem, Kit.Ct).WaitAsync(Bound);
            return frame.Payload.GetProperty("code").GetString()!;
        }

        /// <summary>Requests <paramref name="count"/> bots and runs the worker until each has joined; returns the worker.</summary>
        public async Task<FakeBotWorkerLink> AddBotsAsync(int count)
        {
            for (var i = 0; i < count; i++) Assert.Equal("bot_requested", await ChatAsync("/addbot"));
            var link = await Launcher.NextLinkAsync(Kit.Ct).WaitAsync(Bound);
            await link.TickAsync(Kit.Ct).WaitAsync(Bound);
            for (var i = 0; i < count; i++) Assert.Equal("bot_added", await NextChatCodeAsync());
            Assert.Equal(count, SeatedBots());
            return link;
        }

        public int SeatedBots()
        {
            var roster = Kit.Service<BattleService>().TryGet(Battle);
            return roster is null ? 0 : roster.Red.Concat(roster.Blue).Count(p => BotRuntime.IsBotId(p.Id));
        }

        public async Task WaitUntilAsync(Func<bool> condition)
        {
            var deadline = DateTime.UtcNow + Bound;
            while (!condition())
            {
                Assert.True(DateTime.UtcNow < deadline, "the condition never became true");
                await Task.Delay(20, Kit.Ct);
            }
        }

        public async ValueTask DisposeAsync()
        {
            await Kit.DisposeAsync();
            await Factory.DisposeAsync();
        }
    }
}
