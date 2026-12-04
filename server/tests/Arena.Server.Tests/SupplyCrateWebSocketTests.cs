using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;
using static Arena.Server.Tests.Support.BattleTestKit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild over the real hub (docs/SUPPLIES_SPEC.md §1.8, §2.4 rule 2; docs/DROP_ZONES_SPEC.md §8): a supply crate
/// rolled by the gold clock falls for everyone from its region's release point with the reference lifetime, a late joiner
/// sees it with its age, and the first valid take gives the taker the crate's effect — <c>battle.effect.started</c>
/// {source "bonus"} BEFORE <c>battle.bonus.taken</c> (BonusTakeModel.java:78-86, BattlefieldModel.java:262-266) — a health crate
/// heals through <c>battle.healed</c>, and a crate sets no cooldown lock. The crate rolls are switched on for these tests only
/// (<see cref="ArenaWebApplicationFactory.CrateRollDrops"/>).
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class SupplyCrateWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    /// <summary>A tank standing (pose origin) in the middle of the test maps' medkit region 0 (TestMaps.BonusRegions).</summary>
    private static readonly Vector3Dto OnTheMedkitRegion = new(47.5, 18, 37.5);
    private readonly BattleTestKit _kit = new(factory);
    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        factory.CrateRollDrops = static () => false;
        factory.CrateRollInt = static _ => 0;
        await _kit.DisposeAsync();
    }

    [Fact]
    public async Task ACrate_FallsForEveryone_ALateJoinerSeesItsAge_AndTheTakerGetsItsEffectBeforeTheTakenLine()
    {
        var red = await _kit.ConnectAsync("crate_r");
        var blue = await _kit.ConnectAsync("crate_b");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.JoinAsync(blue, id, "blue");
        await _kit.SpawnAsync(id, red);
        await _kit.SpawnAsync(id, blue);

        var spawned = await RollOneHealthCrateAsync(id, red);
        Assert.Equal((BonusKinds.Health, GoldBoxService.SupplyLifetimeMs, 0), (spawned.Kind, spawned.LifetimeMs, spawned.AgeMs));
        Assert.Equal((0, new Vector3Dto(47.5, 41, 37.5)), (spawned.RegionIndex, spawned.Position)); // released 20 m over the top
        Assert.StartsWith("health_", spawned.BonusId);
        Assert.Equal(spawned.BonusId, Read<BonusSpawnedPayload>(await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleBonusSpawned, Ct)).BonusId);

        // Let it fall to the floor (1.5 m/s on the gold clock), and a joiner sees it where it is.
        factory.GoldClock.Advance(TimeSpan.FromSeconds(16));
        var joiner = await _kit.ConnectAsync("crate_j");
        var state = Read<BonusStatePayload>((await _kit.JoinAsync(joiner, id, "red")).Single(f => f.Type == MessageTypes.BattleBonusState));
        var seen = Assert.Single(state.Bonuses, b => b.BonusId == spawned.BonusId);
        Assert.Equal(16_000, seen.AgeMs);

        // Blue, hurt, drives onto it: the effect, then the taken line with no crystals; the heal follows.
        await _kit.Service<CombatService>().ResolveHitAsync(new CombatHitRequest(id, red.Id, "smoky", 0,
            [new CombatHitTarget(blue.Id, new Vector3Dto(0, 0, 0), 1, 0, false)], null), Ct);
        await _kit.PoseAsync(blue, OnTheMedkitRegion);
        await WsTest.SendAsync(blue.Socket, MessageTypes.BattleBonusTake, new { bonusId = spawned.BonusId }, Ct);
        var frames = new List<WsFrame>();
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(red.Socket, Ct);
            frames.Add(frame);
        }
        while (frame.Type != MessageTypes.BattleEffectEnded);

        var startedAt = frames.FindIndex(f => f.Type == MessageTypes.BattleEffectStarted);
        var takenAt = frames.FindIndex(f => f.Type == MessageTypes.BattleBonusTaken);
        Assert.True(startedAt >= 0 && startedAt < takenAt, string.Join(", ", frames.Select(f => f.Type)));
        Assert.Equal(new BattleEffectStartedPayload(id, blue.Id, EffectIds.RepairKit, 2_500, EffectSources.Bonus),
            Read<BattleEffectStartedPayload>(frames[startedAt]));
        var taken = Read<BonusTakenPayload>(frames[takenAt]);
        Assert.Equal((spawned.BonusId, BonusKinds.Health, blue.Id, 0), (taken.BonusId, taken.Kind, taken.PlayerId, taken.Crystals));
        // The heal goes to blue's health audience (WC-5: the tank, the spectators, its team), not to red, its enemy.
        Assert.DoesNotContain(frames, f => f.Type == MessageTypes.BattleHealed);
        Assert.Equal(blue.Id, (await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleHealed, Ct)).GetString("playerId"));
        Assert.DoesNotContain(frames, f => f.Type == MessageTypes.BattleNotice); // no line for a supply crate (D8)

        // The second take finds nothing; a crate sets no lock: at full health the kit is refused health_full, not too_soon.
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleBonusTake, new { bonusId = spawned.BonusId }, Ct);
        Assert.Equal(ErrorCodes.BonusNotFound, Read<BonusRefusedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusRefused, Ct)).Code);
        await _kit.BuyAsync(blue, "repair_kit", 1);
        Assert.Equal(ErrorCodes.HealthFull, Read<BattleSupplyRefusedPayload>(await _kit.UseAsync(blue, "repair_kit", 1)).Code);
    }

    [Fact]
    public async Task TheFinish_RemovesTheCrate_AndATakeInTheFinishWindowIsNotAnswered()
    {
        var red = await _kit.ConnectAsync("crate_f");
        var id = await _kit.CreateAsync(red, "DM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.SpawnAsync(id, red);
        var spawned = await RollOneHealthCrateAsync(id, red);

        Assert.True(_kit.Service<WebSocketHub>().Rounds.RequestFinish(id));
        var removed = Read<BonusRemovedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusRemoved, Ct));
        Assert.Equal((spawned.BonusId, BonusRemovedReasons.Finish), (removed.BonusId, removed.Reason)); // regions freed too (P3 R1)

        // The take is dropped by the finish window's gate: the ping behind it is answered with nothing in between.
        await _kit.PoseAsync(red, OnTheMedkitRegion);
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleBonusTake, new { bonusId = spawned.BonusId }, Ct);
        await WsTest.SendAsync(red.Socket, MessageTypes.Ping, new { }, Ct);
        var next = await WsTest.ReceiveUntilAsync(red.Socket, f => f.Type is MessageTypes.Pong or MessageTypes.BattleBonusRefused, Ct);
        Assert.Equal(MessageTypes.Pong, next.Type);
    }

    /// <summary>
    /// Waits for the battle's match on the gold clock, switches the crate roll on for one HEALTH roll (the reference's
    /// <c>nextInt(5)</c> = 2) of one crate (<c>nextInt(4)</c> = 1), moves the gold clock 5 s and returns the
    /// <c>battle.bonus.spawned</c> the watcher got.
    /// </summary>
    private async Task<BonusSpawnedPayload> RollOneHealthCrateAsync(string battleId, TestPlayer watcher)
    {
        var gold = _kit.Service<WebSocketHub>().Gold;
        while (!gold.HasMatch(battleId)) await Task.Delay(20, Ct);
        factory.CrateRollInt = static n => n == GoldBoxService.RollKinds.Length ? 2 : 1;
        factory.CrateRollDrops = static () => true;
        try
        {
            factory.GoldClock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.SupplyRollIntervalMs));
            return Read<BonusSpawnedPayload>(await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleBonusSpawned, Ct));
        }
        finally
        {
            factory.CrateRollDrops = static () => false;
        }
    }
}
