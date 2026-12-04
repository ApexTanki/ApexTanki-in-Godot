using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Pinned (permanent) bot battles: never swept, kept at their target number of tanks by bots, their worker paused while
/// no human is inside and woken by the first one, and a human always finds a seat — a bot makes room.
/// </summary>
public sealed class BotPinnedBattleTests
{
    private static readonly TimeSpan Bound = TimeSpan.FromSeconds(5);

    [Fact]
    public async Task APinnedBattle_IsNeverSwept_WhileAnOrdinaryEmptyOneIs()
    {
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        var battles = factory.Services.GetRequiredService<BattleService>();
        var pinned = battles.CreatePinned("system", new CreateBattleRequest("garadoki_summer", "DM", 8, "SUMMER", false, "Garadoki Summer"));
        var ordinary = battles.Create("someone", new CreateBattleRequest("garadoki_summer", "DM", 8, "SUMMER", false));

        battles.RemoveEmptyOlderThan(TimeSpan.Zero, DateTime.UtcNow.AddHours(1));

        Assert.NotNull(battles.TryGet(pinned.Battle!.Id));
        Assert.Null(battles.TryGet(ordinary.Battle!.Id));
    }

    [Fact]
    public async Task AnEmptyPinnedBattle_IsFilledToItsTarget_AndItsWorkerIsPaused()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 6);

        var reply = await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        Assert.True(IsPaused(reply), "an empty pinned battle's worker should be paused");
        Assert.Equal(6, pinned.Bots().Length);
    }

    [Fact]
    public async Task AHumanWhoJoins_WakesTheWorker_AndOneBotMakesRoom()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 6);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        var human = await pinned.Kit.ConnectAsync("pin_human");
        await pinned.Kit.JoinAsync(human, pinned.Battle, "red");
        var reply = await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        Assert.False(IsPaused(reply), "a human inside wakes the worker");
        Assert.Equal(5, pinned.Bots().Length);
    }

    [Fact]
    public async Task WhenTheHumansLeave_ThePinnedBattleRefillsAndPausesAgain()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 6);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        var human = await pinned.Kit.ConnectAsync("pin_leaver");
        await pinned.Kit.JoinAsync(human, pinned.Battle, "red");
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        await WsTest.SendAsync(human.Socket, MessageTypes.BattleLeave, new { }, pinned.Kit.Ct);
        await WsTest.ReceiveTypeAsync(human.Socket, MessageTypes.BattleLeft, pinned.Kit.Ct);
        var reply = await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        Assert.True(IsPaused(reply));
        Assert.Equal(6, pinned.Bots().Length);
        Assert.NotNull(pinned.Kit.Service<BattleService>().TryGet(pinned.Battle));
    }

    [Fact]
    public async Task AHumanWhoMeetsAFullBattle_TakesABotsSeat()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 8);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        Assert.Equal(7, pinned.Bots().Length); // the last seat stays open

        var first = await pinned.Kit.ConnectAsync("pin_first");
        await pinned.Kit.JoinAsync(first, pinned.Battle, "red"); // takes the open seat: the battle is full now
        var second = await pinned.Kit.ConnectAsync("pin_second");
        await pinned.Kit.JoinAsync(second, pinned.Battle, "red"); // no tick in between: a bot must make room at once

        var roster = pinned.Kit.Service<BattleService>().TryGet(pinned.Battle)!;
        Assert.Contains(roster.Red.Concat(roster.Blue), p => p.Id == second.Id);
        Assert.Equal(6, pinned.Bots().Length);
    }

    [Fact]
    public async Task TheBotThatMakesRoom_IsOneThatIsNotOnTheField_BeforeOneThatIs()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 2);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        var bots = pinned.Bots();
        await pinned.Kit.Service<CombatService>().SpawnActiveForTestsAsync(pinned.Battle, bots[1], pinned.Kit.Ct);

        var human = await pinned.Kit.ConnectAsync("pin_order");
        await pinned.Kit.JoinAsync(human, pinned.Battle, "red");
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        Assert.Equal([bots[1]], pinned.Bots());
    }

    [Fact]
    public async Task TheBotThatMakesRoom_IsNeverTheFlagCarrier()
    {
        await using var pinned = await PinnedAsync("CTF", "garadoki_summer", maxPlayers: 10, target: 8);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        var service = pinned.Kit.Service<BattleService>();
        var blue = service.TryGet(pinned.Battle)!.Blue.Select(p => p.Id).Where(BotRuntime.IsBotId).ToArray();
        Assert.Equal(4, blue.Length);
        var carrier = blue[0];
        var hull = HullGeometry.Of("hunter");
        var redBase = new ObjectiveMapCatalog().Find("garadoki_summer")!.RedBase!;
        var touched = pinned.Kit.Service<ObjectiveService>().TouchFlag(service.TryGet(pinned.Battle)!,
            new ObjectiveToucher(carrier, Team.Blue, HullGeometry.Centre(redBase, null, hull), hull.BoundingRadius, true), "red");
        Assert.Equal(FlagTouchOutcome.Taken, touched);

        var human = await pinned.Kit.ConnectAsync("pin_ctf");
        await pinned.Kit.JoinAsync(human, pinned.Battle, "blue");
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        var blueBots = service.TryGet(pinned.Battle)!.Blue.Select(p => p.Id).Where(BotRuntime.IsBotId).ToArray();
        Assert.Equal(3, blueBots.Length);
        Assert.Contains(carrier, blueBots);
    }

    /// <summary>
    /// M2 review, Important 2 (plan row 5, review focus 1): when the only bot that can make room for a human is the flag
    /// carrier, it goes — and the flag it carried is dropped, the drop reaching the humans as it does for a player who leaves.
    /// </summary>
    [Fact]
    public async Task ACarrierEvictedForAHuman_DropsTheFlag()
    {
        await using var pinned = await PinnedAsync("CTF", "garadoki_summer", maxPlayers: 4, target: 4);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        var service = pinned.Kit.Service<BattleService>();
        var carrier = Assert.Single(service.TryGet(pinned.Battle)!.Blue.Select(p => p.Id).Where(BotRuntime.IsBotId));
        var hull = HullGeometry.Of("hunter");
        var redBase = new ObjectiveMapCatalog().Find("garadoki_summer")!.RedBase!;
        var objectives = pinned.Kit.Service<ObjectiveService>();
        Assert.Equal(FlagTouchOutcome.Taken, objectives.TouchFlag(service.TryGet(pinned.Battle)!,
            new ObjectiveToucher(carrier, Team.Blue, HullGeometry.Centre(redBase, null, hull), hull.BoundingRadius, true), "red"));

        // Two humans for the blue side before any tick: the second finds the team full, and the carrier is the only bot there.
        var first = await pinned.Kit.ConnectAsync("pin_evict_a");
        await pinned.Kit.JoinAsync(first, pinned.Battle, "blue");
        var second = await pinned.Kit.ConnectAsync("pin_evict_b");
        await pinned.Kit.JoinAsync(second, pinned.Battle, "blue");

        var roster = service.TryGet(pinned.Battle)!;
        Assert.DoesNotContain(carrier, roster.Blue.Select(p => p.Id));
        Assert.Contains(second.Id, roster.Blue.Select(p => p.Id));
        var red = objectives.Snapshot(roster)!.Flags.Single(f => f.Team == "red");
        Assert.Equal(("dropped", (string?)null), (red.State, red.CarrierId));
        var seen = await WsTest.ReceiveUntilAsync(first.Socket, f => f.Type == MessageTypes.BattleObjectives
            && f.Payload.GetProperty("flags").EnumerateArray().Any(flag => flag.GetProperty("team").GetString() == "red"
                && flag.GetProperty("state").GetString() == "dropped"), pinned.Kit.Ct).WaitAsync(Bound);
        Assert.NotNull(seen);
    }

    /// <summary>
    /// M2 review, Important 4 (owner decision of 2026-10-01: bot ranks follow the humans inside, their median ±3): the bots
    /// that filled an empty battle from the idle band make way, between lives, for bots of the humans' band once humans
    /// are inside — never one that is on the field.
    /// </summary>
    [Fact]
    public async Task OnceHumansAreInside_BotsOutsideTheirRankBand_AreReplacedBetweenLives()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 4);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        Assert.All(pinned.Ranks(), rank => Assert.InRange(rank, 8, 16)); // the idle band
        var onField = pinned.Bots()[0];
        await pinned.Kit.Service<CombatService>().SpawnActiveForTestsAsync(pinned.Battle, onField, pinned.Kit.Ct);

        var human = await pinned.Kit.ConnectAsync("pin_rank"); // a Recruit: rank 1, band 1..4
        await pinned.Kit.JoinAsync(human, pinned.Battle, "red");
        for (var tick = 0; tick < 6; tick++) await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        var roster = pinned.Kit.Service<BattleService>().TryGet(pinned.Battle)!;
        var bots = roster.Red.Concat(roster.Blue).Where(p => BotRuntime.IsBotId(p.Id)).ToArray();
        Assert.Equal(3, bots.Length);
        Assert.Contains(onField, bots.Select(b => b.Id));
        Assert.All(bots.Where(b => b.Id != onField), bot => Assert.InRange(bot.Rank ?? 0, 1, 4));
    }

    /// <summary>
    /// Owner report of 2026-10-03 (bots sometimes die with no explosion): a bot outside the humans' band that has just been
    /// killed keeps its seat while its death is on the players' screens — its explosion comes 110 ms after the kill, its
    /// wreck stands until 3 s (<see cref="CombatService.DeathPresentationMs"/>) — and makes way once it is over.
    /// </summary>
    [Fact]
    public async Task AFreshlyKilledBotOutsideTheBand_KeepsItsSeatWhileItsDeathShows_AndMakesWayAfter()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 3);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        var combat = pinned.Kit.Service<CombatService>();
        foreach (var bot in pinned.Bots()) await combat.SpawnActiveForTestsAsync(pinned.Battle, bot, pinned.Kit.Ct);
        var human = await pinned.Kit.ConnectAsync("pin_corpse"); // a Recruit: rank 1, band 1..4; every idle-band bot is out of it
        await pinned.Kit.JoinAsync(human, pinned.Battle, "red");
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound); // the plan has one bot fewer now: an active one leaves
        var victim = pinned.Bots()[0];
        Assert.Equal(2, pinned.Bots().Length);

        Assert.NotNull(combat.SelfDestruct(victim));
        for (var tick = 0; tick < 4; tick++) await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        Assert.Contains(victim, pinned.Bots());
        Assert.False(combat.IsBetweenLives(pinned.Battle, victim));

        combat.BackdateDeathForTests(pinned.Battle, victim, CombatService.DeathPresentationMs);
        Assert.True(combat.IsBetweenLives(pinned.Battle, victim));
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        var roster = pinned.Kit.Service<BattleService>().TryGet(pinned.Battle)!;
        var bots = roster.Red.Concat(roster.Blue).Where(p => BotRuntime.IsBotId(p.Id)).ToArray();
        Assert.DoesNotContain(victim, bots.Select(b => b.Id));
        Assert.Equal(2, bots.Length); // its successor joined in the same pass, with a rank that fits
        Assert.Single(bots, b => b.Rank is >= 1 and <= 4);
    }

    /// <summary>
    /// A spawn-protected (newcome) bot is on the field, half-transparent and driving: one outside the humans' band never
    /// makes way, which would make it vanish before everybody's eyes.
    /// </summary>
    [Fact]
    public async Task ANewcomeBotOutsideTheBand_IsOnTheField_AndKeepsItsSeat()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 3);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        var combat = pinned.Kit.Service<CombatService>();
        var seated = pinned.Bots();
        foreach (var bot in seated) await combat.SpawnActiveForTestsAsync(pinned.Battle, bot, pinned.Kit.Ct);
        var phantom = seated[0];
        combat.SetLifeStateForTests(pinned.Battle, phantom, TankLifeState.Newcome);
        var human = await pinned.Kit.ConnectAsync("pin_newcome");
        await pinned.Kit.JoinAsync(human, pinned.Battle, "red");

        for (var tick = 0; tick < 6; tick++) await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);

        Assert.Contains(phantom, pinned.Bots());
        Assert.Equal(TankLifeState.Newcome, combat.LifeStateOf(pinned.Battle, phantom));
    }

    /// <summary>
    /// A human who meets a full battle still gets a seat at once, whatever the bots' lives: a bot whose death is over goes
    /// first, then one still dying (every client lets that corpse play its death out), and only then one on the field.
    /// </summary>
    [Fact]
    public async Task AHumanWhoMeetsAFullBattle_TakesASeatAtOnce_FromAShownDeathThenAFreshCorpse()
    {
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 8);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        var combat = pinned.Kit.Service<CombatService>();
        var seated = pinned.Bots();
        Assert.Equal(7, seated.Length);
        foreach (var bot in seated) await combat.SpawnActiveForTestsAsync(pinned.Battle, bot, pinned.Kit.Ct);
        var shown = seated[0]; // the older: the newest-first rule alone would take the fresh corpse first
        var fresh = seated[1];
        Assert.NotNull(combat.SelfDestruct(fresh));
        Assert.NotNull(combat.SelfDestruct(shown));
        combat.BackdateDeathForTests(pinned.Battle, shown, CombatService.DeathPresentationMs);

        var first = await pinned.Kit.ConnectAsync("pin_full_a");
        await pinned.Kit.JoinAsync(first, pinned.Battle, "red"); // the open seat: the battle is full now
        var second = await pinned.Kit.ConnectAsync("pin_full_b");
        await pinned.Kit.JoinAsync(second, pinned.Battle, "red");
        Assert.DoesNotContain(shown, pinned.Bots());
        Assert.Contains(fresh, pinned.Bots());

        var third = await pinned.Kit.ConnectAsync("pin_full_c");
        await pinned.Kit.JoinAsync(third, pinned.Battle, "red");
        Assert.DoesNotContain(fresh, pinned.Bots());
        Assert.Equal(5, pinned.Bots().Length);
        var roster = pinned.Kit.Service<BattleService>().TryGet(pinned.Battle)!;
        Assert.Contains(roster.Red.Concat(roster.Blue), p => p.Id == third.Id);
    }

    [Fact]
    public async Task APinnedBattlesWorkerThatCannotStart_IsTriedAgain()
    {
        var launcher = new FakeBotWorkerLauncher();
        launcher.FailNextStarts(1);
        await using var pinned = await PinnedAsync("DM", "garadoki_summer", maxPlayers: 8, target: 2, launcher);

        Assert.Equal(2, launcher.Attempts);
        await pinned.Link.TickAsync(pinned.Kit.Ct).WaitAsync(Bound);
        Assert.Equal(2, pinned.Bots().Length);
    }

    private static bool IsPaused(string reply)
        => JsonDocument.Parse(reply).RootElement.TryGetProperty("pause", out var pause) && pause.GetBoolean();

    private static async Task<Pinned> PinnedAsync(string mode, string mapId, int maxPlayers, int target,
        FakeBotWorkerLauncher? launcher = null)
    {
        launcher ??= new FakeBotWorkerLauncher();
        var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true, BotWorkerLauncher = launcher };
        var kit = new BattleTestKit(factory);
        var runtime = kit.Service<BotRuntime>();
        runtime.Options.Enabled = true;
        runtime.Options.RestartBackoffMs = 20;
        runtime.Options.FillAddIntervalMs = 0;
        var created = kit.Service<BattleService>().CreatePinned("system", new CreateBattleRequest(mapId, mode, maxPlayers, "SUMMER", false));
        Assert.Null(created.ErrorCode);
        var battle = created.Battle!.Id;
        Assert.True(kit.Service<MapCatalog>().TryGet(mapId, out var map));
        runtime.EnsurePinned(battle, map.MapFile, target);
        var link = await launcher.NextLinkAsync(kit.Ct).WaitAsync(TimeSpan.FromSeconds(10));
        return new Pinned(factory, kit, battle, link);
    }

    private sealed record Pinned(ArenaWebApplicationFactory Factory, BattleTestKit Kit, string Battle, FakeBotWorkerLink Link)
        : IAsyncDisposable
    {
        public string[] Bots()
        {
            var roster = Kit.Service<BattleService>().TryGet(Battle);
            return roster is null ? [] : roster.Red.Concat(roster.Blue).Select(p => p.Id).Where(BotRuntime.IsBotId).ToArray();
        }

        public int[] Ranks()
        {
            var roster = Kit.Service<BattleService>().TryGet(Battle);
            return roster is null ? [] : roster.Red.Concat(roster.Blue).Where(p => BotRuntime.IsBotId(p.Id)).Select(p => p.Rank ?? 0).ToArray();
        }

        public async ValueTask DisposeAsync()
        {
            await Kit.DisposeAsync();
            await Factory.DisposeAsync();
        }
    }
}
