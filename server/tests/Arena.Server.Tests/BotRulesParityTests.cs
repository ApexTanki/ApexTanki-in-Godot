using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;
using static Arena.Server.Tests.Support.BattleTestKit;

namespace Arena.Server.Tests;

/// <summary>
/// Bots play by a human's rules (bot plan phase 8): a supply goes through the human handler with the same cooldowns and only
/// an unlimited count (never the Gold Box supply); an enemy mine goes off under a bot whose hull touches it, and a CTF flag is
/// touched only when the bot's hull touches the flag's box — the contact rules a human's client applies to itself; every
/// kill feeds the battle fund, the prizes still go to humans only; a gold box a bot takes is gone and credits nobody.
/// </summary>
public sealed class BotRulesParityTests
{
    private static readonly TimeSpan Bound = TimeSpan.FromSeconds(5);
    private static readonly QuaternionDto Upright = new(0, 0, 0, 1);
    private static readonly QuaternionDto Yaw90 = new(0, 0.7071068, 0, 0.7071068);
    private static readonly QuaternionDto Yaw45 = new(0, 0.3826834, 0, 0.9238795);

    // ── supplies ──────────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task ABotsRepairKit_TakesTheHumanPath_ItsEffectReachesTheHuman_AndTheSecondUseIsTooSoon()
    {
        await using var bots = await StartAsync("DM");
        await bots.HitBotAsync(times: 1);

        var first = await bots.Hub.UseBotSupplyAsync(bots.Seat, SupplyRules.RepairKitId, bots.Ct);

        Assert.NotNull(first);
        Assert.Null(first.Error);
        Assert.Null(first.Garage); // no account, no garage row: the count is unlimited
        Assert.NotNull(first.Activation);
        await WsTest.ReceiveUntilAsync(bots.Host.Socket,
            f => f.Type == MessageTypes.BattleEffectStarted && f.GetString("playerId") == bots.Bot, bots.Ct).WaitAsync(Bound);
        var second = await bots.Hub.UseBotSupplyAsync(bots.Seat, SupplyRules.RepairKitId, bots.Ct);
        Assert.Equal(ErrorCodes.TooSoon, second?.Error);
    }

    /// <summary>Bot plan phase 12: a badly hurt bot uses its repair kit on its own, through the human path, and its effect shows.</summary>
    [Fact]
    public async Task ABadlyHurtBot_RepairsItself_AndThePlayersSeeIt()
    {
        await using var bots = await StartAsync("DM");
        var combat = bots.Kit.Service<CombatService>();
        var max = combat.TryGetCombatant(bots.Bot)!.MaxHealth;
        await bots.HitBotAsync(untilBelow: max * .3);

        await bots.DecideAsync(new Vector3Dto(0, 0, 0), health: combat.TryGetCombatant(bots.Bot)!.Health / max);

        var started = await WsTest.ReceiveUntilAsync(bots.Host.Socket,
            f => f.Type == MessageTypes.BattleEffectStarted && f.GetString("playerId") == bots.Bot, bots.Ct).WaitAsync(Bound);
        Assert.Equal(SupplyRules.RepairKitId, started.GetString("effect"));
    }

    /// <summary>Bot plan phase 12: a bot asks for a mine only where the server would lay it (not near a base).</summary>
    [Fact]
    public async Task AMinesPlacement_IsCheckedTheServersOwnWay_BeforeABotAsks()
    {
        await using var bots = await StartAsync("CTF");
        var supplies = bots.Kit.Service<BattleSupplyService>();
        var battle = bots.Kit.Service<BattleService>().TryGet(bots.Battle)!;

        await bots.BotPoseAsync(new Vector3Dto(100, 0, 0)); // the blue flag's base (test maps)
        Assert.Equal(ErrorCodes.MineNearBase, supplies.CheckMinePlacement(battle, bots.Bot));

        await bots.BotPoseAsync(new Vector3Dto(60, 0, 0));
        Assert.Null(supplies.CheckMinePlacement(battle, bots.Bot));
    }

    [Fact]
    public async Task ABot_IsRefusedTheGoldBoxSupply()
    {
        await using var bots = await StartAsync("DM");

        var outcome = await bots.Hub.UseBotSupplyAsync(bots.Seat, "gold", bots.Ct);

        Assert.Equal(ErrorCodes.ItemNotFound, outcome?.Error);
        Assert.Empty(bots.Hub.Gold.Snapshot(bots.Battle)?.Pending ?? []);
    }

    // ── mines ─────────────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task AHumansMine_GoesOffUnderABotOnlyWhenItsHullTouchesIt_AndTheKillFeedsTheFund()
    {
        await using var bots = await StartAsync("DM");
        var mine = await bots.LayHumanMineAsync(new Vector3Dto(20, 0, 20));
        await bots.HitBotAsync(untilBelow: MineService.DamageMin);
        var fundBefore = bots.Hub.Rounds.Snapshot(bots.Battle)!.Fund;

        // 3.5 m off: inside the server's touch tolerance, but no hull reaches 1 m from the mine.
        await bots.BotPoseAsync(new Vector3Dto(23.5, 0, 20));
        Assert.Equal(1, bots.Hub.Mines.CountOf(bots.Battle));

        await bots.BotPoseAsync(new Vector3Dto(20.5, 0, 20));
        var exploded = await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleMineExploded, bots.Ct).WaitAsync(Bound);
        Assert.Equal((mine, bots.Bot), (exploded.GetString("mineId"), exploded.GetString("playerId")));
        var killed = await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleKilled, bots.Ct).WaitAsync(Bound);
        Assert.Equal((bots.Bot, bots.Host.Id, "mine"), (killed.GetString("victimId"), killed.GetString("killerId"), killed.GetString("turretId")));
        Assert.True(bots.Hub.Rounds.Snapshot(bots.Battle)!.Fund > fundBefore, "a kill a bot took part in fed no fund");
    }

    /// <summary>Bot plan phase 11: an armed enemy mine a bot can see (within 15 m) is routed around — its command says so.</summary>
    [Fact]
    public async Task AnEnemyMineTheBotSees_IsInItsRouteAvoidance()
    {
        await using var bots = await StartAsync("DM");
        var mine = await bots.LayHumanMineAsync(new Vector3Dto(20, 0, 20));
        var anchor = bots.Hub.Mines.Snapshot(bots.Battle)!.Mines.Single(m => m.MineId == mine).Position;

        var near = await bots.DecideAsync(new Vector3Dto(20, 0, 30));
        var far = await bots.DecideAsync(new Vector3Dto(20, 0, 60));

        Assert.Contains(near.GetProperty("avoid").EnumerateArray(), p => Math.Abs(p.GetProperty("z").GetDouble() - anchor.Z) < 1e-6);
        Assert.False(far.TryGetProperty("avoid", out var none) && none.ValueKind == System.Text.Json.JsonValueKind.Array && none.GetArrayLength() > 0);
    }

    [Fact]
    public void FindTriggered_ReturnsTheEarliestArmedEnemyMineTheTankTouches()
    {
        var clock = new FakeTimeProvider();
        var mines = new MineService(clock);
        var early = mines.CommitPlacement("b", "enemy", Team.Red, new Vector3Dto(0, 0, 0));
        var late = mines.CommitPlacement("b", "enemy", Team.Red, new Vector3Dto(1, 0, 0));
        Assert.Null(mines.FindTriggered("b", "bot", Team.Blue, teamMode: true, _ => true)); // not armed yet

        clock.AdvanceMilliseconds(MineService.ArmingDelayMs);
        mines.Tick();

        Assert.Equal(early, mines.FindTriggered("b", "bot", Team.Blue, teamMode: true, _ => true));
        Assert.Equal(late, mines.FindTriggered("b", "bot", Team.Blue, teamMode: true, anchor => anchor.X > 0.5));
        Assert.Null(mines.FindTriggered("b", "bot", Team.Blue, teamMode: true, _ => false));
        Assert.Null(mines.FindTriggered("b", "enemy", Team.Red, teamMode: false, _ => true)); // its own
        Assert.Null(mines.FindTriggered("b", "mate", Team.Red, teamMode: true, _ => true));   // a teammate's
        Assert.Equal(early, mines.FindTriggered("b", "rival", null, teamMode: false, _ => true)); // deathmatch: no teams
        Assert.Null(mines.FindTriggered("other", "bot", Team.Blue, teamMode: true, _ => true));
    }

    [Fact]
    public void AMinesTriggerSphere_TouchesTheHullsBox_AsTheHullIsTurned()
    {
        var hunter = HullGeometry.Of("hunter"); // 5.240 long, 3.300 wide, 1.485 high
        var origin = new Vector3Dto(0, 0, 0);
        var centreHeight = hunter.HalfHeight;

        Assert.True(HullGeometry.SphereTouchesHull(origin, Upright, hunter, new Vector3Dto(1.65 + 0.99, centreHeight, 0), 1.0));
        Assert.False(HullGeometry.SphereTouchesHull(origin, Upright, hunter, new Vector3Dto(1.65 + 1.01, centreHeight, 0), 1.0));
        Assert.True(HullGeometry.SphereTouchesHull(origin, Yaw90, hunter, new Vector3Dto(2.62 + 0.99, centreHeight, 0), 1.0));
        Assert.False(HullGeometry.SphereTouchesHull(origin, Upright, hunter, new Vector3Dto(0, 1.485 + 1.01, 0), 1.0));
        Assert.True(HullGeometry.SphereTouchesHull(origin, null, hunter, new Vector3Dto(0, -0.99, 0), 1.0));
    }

    [Fact]
    public void AFlagsBox_TouchesTheHullsBox_OnlyWhereTheTurnedHullReallyIs()
    {
        var hunter = HullGeometry.Of("hunter");
        var origin = new Vector3Dto(0, 0, 0);
        const double half = ObjectiveService.FlagBoxHalfWidth;
        const double halfHeight = ObjectiveService.FlagBoxHeight / 2;

        Assert.True(HullGeometry.HullTouchesBox(origin, Upright, hunter, new Vector3Dto(2.15, halfHeight, 0), half, halfHeight, half));
        Assert.False(HullGeometry.HullTouchesBox(origin, Upright, hunter, new Vector3Dto(2.2, halfHeight, 0), half, halfHeight, half));
        // Turned 45°: inside the turned hull's world-axis bounds both times, but only the nearer box meets the hull itself.
        Assert.True(HullGeometry.HullTouchesBox(origin, Yaw45, hunter, new Vector3Dto(3.0, halfHeight, 0), half, halfHeight, half));
        Assert.False(HullGeometry.HullTouchesBox(origin, Yaw45, hunter, new Vector3Dto(3.4, halfHeight, 0), half, halfHeight, half));
        Assert.False(HullGeometry.HullTouchesBox(origin, Upright, hunter, new Vector3Dto(0, 1.485 + 2.1, 0), half, 2.0, half));
    }

    [Fact]
    public void ATouch_IsSentWhenAContactStarts_ThenOncePerRearm_AndAgainAtOnceAfterTheContactEnds()
    {
        var state = new BotSeatState();

        Assert.True(state.ShouldTouch("mine", "m1", 1_000));
        Assert.False(state.ShouldTouch("mine", "m1", 1_999));
        Assert.True(state.ShouldTouch("mine", "m1", 2_000));
        Assert.True(state.ShouldTouch("mine", "m2", 2_001));      // another mine: a new contact
        Assert.True(state.ShouldTouch("flag:red", "red", 2_001)); // another channel has its own clock
        Assert.False(state.ShouldTouch("mine", null, 2_002));
        Assert.True(state.ShouldTouch("mine", "m2", 2_003));      // the contact ended in between
    }

    // ── CTF flags ─────────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task ABot_TakesTheEnemyFlag_OnlyWhenItsHullTouchesTheFlagsBox()
    {
        await using var bots = await StartAsync("CTF");
        Assert.True(bots.Kit.Service<BattleService>().TryGetTeam(bots.Battle, bots.Bot, out var team));
        Assert.Equal(Team.Blue, team); // the red flag at (-100, 0, 0) is its enemy's

        // 3.5 m from the flag's box: inside the server's touch tolerance, but no hull is that wide.
        await bots.BotPoseAsync(new Vector3Dto(-96.0, 0, 0));
        Assert.Null(bots.RedFlagCarrier());

        await bots.BotPoseAsync(new Vector3Dto(-98.5, 0, 0));
        Assert.Equal(bots.Bot, bots.RedFlagCarrier());
    }

    // ── economy ───────────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task AGoldBoxABotTakes_IsGone_AndNobodyIsCreditedForIt()
    {
        var logs = new CapturedLogs();
        await using var bots = await StartAsync("TDM", logs);
        bots.Hub.Rounds.AddFund(bots.Battle, 4.0); // 168 ≥ any first team threshold
        await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleGoldAnnounced, bots.Ct).WaitAsync(Bound);
        bots.Factory.GoldClock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        var spawned = Read<BonusSpawnedPayload>(
            await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleBonusSpawned, bots.Ct).WaitAsync(Bound));

        await bots.BotPoseAsync(TestMaps.LowGoldPosition, new { id = bots.Bot, type = "pickup", payload = new { bonusId = spawned.BonusId } });

        var taken = Read<BonusTakenPayload>(
            await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleBonusTaken, bots.Ct).WaitAsync(Bound));
        Assert.Equal((spawned.BonusId, bots.Bot), (taken.BonusId, taken.PlayerId));
        Assert.Empty(bots.Hub.Gold.Snapshot(bots.Battle)?.Bonuses ?? []);
        Assert.DoesNotContain(logs.Lines, line => line.Contains("no account row", StringComparison.Ordinal)
            || line.Contains("Crediting the gold box", StringComparison.Ordinal));
    }

    [Fact]
    public async Task TheFund_IsSharedOutAmongTheHumansOnly()
    {
        await using var bots = await StartAsync("DM");
        bots.Hub.Rounds.AddFund(bots.Battle, 10.0);

        Assert.True(bots.Hub.Rounds.RequestFinish(bots.Battle));

        var finished = Read<BattleFinishedPayload>(
            await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleFinished, bots.Ct).WaitAsync(Bound));
        Assert.Equal(0, finished.Players.Single(p => p.Id == bots.Bot).Reward);
        Assert.True(finished.Players.Single(p => p.Id == bots.Host.Id).Reward > 0);
    }

    // ── the gold box (bot plan phase 13) ───────────────────────────────────────────────────────────────────────────────

    /// <summary>The announced box parks its collector outside the footprint; dropped, the worker gets it, the truce and the take.</summary>
    [Fact]
    public async Task AGoldBox_StagesItsCollector_ThenTheWorkerGetsTheBoxTheTruceAndTheOrderToTakeIt()
    {
        await using var bots = await StartAsync("DM");
        bots.Hub.Rounds.AddFund(bots.Battle, 4.0);
        await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleGoldAnnounced, bots.Ct).WaitAsync(Bound);
        var near = new Vector3Dto(TestMaps.LowGoldPosition.X + 25, 0, TestMaps.LowGoldPosition.Z);

        var waiting = await bots.DecideFrameAsync(near);
        Assert.Equal("stage", Command(waiting, bots.Bot).GetProperty("role").GetString());
        Assert.Equal(40, waiting.GetProperty("truce").GetProperty("radius").GetDouble());

        bots.Factory.GoldClock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleBonusSpawned, bots.Ct).WaitAsync(Bound);
        var dropped = await bots.DecideFrameAsync(near);

        Assert.Equal("collect", Command(dropped, bots.Bot).GetProperty("role").GetString());
        Assert.Contains(dropped.GetProperty("bonuses").EnumerateArray(), b => b.GetProperty("kind").GetString() == BonusKinds.Gold);
    }

    /// <summary>A player who hurts a bot while the truce holds is the one it may still fight in or across the zone.</summary>
    [Fact]
    public async Task APlayerWhoHurtsABotDuringTheTruce_IsTheOneItMayStillFight()
    {
        await using var bots = await StartAsync("DM");
        bots.Hub.Rounds.AddFund(bots.Battle, 4.0);
        await WsTest.ReceiveTypeAsync(bots.Host.Socket, MessageTypes.BattleGoldAnnounced, bots.Ct).WaitAsync(Bound);
        var near = new Vector3Dto(TestMaps.LowGoldPosition.X + 25, 0, TestMaps.LowGoldPosition.Z);
        Assert.Empty(Command(await bots.DecideFrameAsync(near), bots.Bot).GetProperty("aggressors").EnumerateArray());

        // The human's hit on the bot, as the hub's damage broadcast reports it to the bots.
        bots.Kit.Service<BotRuntime>().ObserveDamage(bots.Battle, new BattleDamagedPayload(bots.Bot, 700, 940, bots.Host.Id, 240, 0, null, null));
        var command = Command(await bots.DecideFrameAsync(near), bots.Bot);

        Assert.Equal([bots.Host.Id], command.GetProperty("aggressors").EnumerateArray().Select(a => a.GetString()));
    }

    /// <summary>The worker is told the battle's friendly fire: with it off, a splash beside a teammate is no reason to hold fire.</summary>
    [Fact]
    public async Task TheWorker_IsToldTheBattlesFriendlyFire()
    {
        await using var bots = await StartAsync("TDM");

        var reply = await bots.DecideFrameAsync(new Vector3Dto(0, 0, 0));

        Assert.False(reply.GetProperty("friendlyFire").GetBoolean());
    }

    /// <summary>Bot plan phase 14: the map's chokes, high ground and routes the worker found are kept for the battle's planners.</summary>
    [Fact]
    public async Task TheWorkersMapAnnotations_AreKeptForTheBattle()
    {
        await using var bots = await StartAsync("CTF");

        bots.Link.Send(new
        {
            reports = Array.Empty<object>(), observations = Array.Empty<object>(),
            annotations = new[] { new { kind = "choke", position = new { x = 1.0, y = 0.0, z = 2.0 }, score = .5, width = 3.0, rise = 0.0 } },
        });
        await bots.Link.NextReplyAsync(bots.Ct).WaitAsync(Bound);

        Assert.True(bots.Kit.Service<BotRuntime>().TryGet(bots.Battle, out var battle));
        var choke = Assert.Single(battle.Annotations);
        Assert.Equal(("choke", new Vector3Dto(1, 0, 2)), (choke.Kind, choke.Position));
    }

    /// <summary>Bot plan phase 15: a TDM bot with nobody in sight hunts along the busy ways of the worker's tactical map.</summary>
    [Fact]
    public async Task InTdm_ABotWithNobodyInSight_HuntsAlongTheMapsBusyWays()
    {
        await using var bots = await StartAsync("TDM");
        bots.Link.Send(new
        {
            reports = Array.Empty<object>(), observations = Array.Empty<object>(),
            annotations = new[] { new { kind = "route", position = new { x = 60.0, y = 0.0, z = 0.0 }, score = .25, width = 9.0, rise = 0.0 } },
        });
        await bots.Link.NextReplyAsync(bots.Ct).WaitAsync(Bound);

        var command = await bots.DecideAsync(new Vector3Dto(0, 0, 0));

        Assert.Equal(("hunt", "Hunt"), (command.GetProperty("role").GetString(), command.GetProperty("intent").GetString()));
    }

    /// <summary>
    /// Bot plan phase 16: a bot with a flamethrower that has seen long-range guns, once dead, takes a gun that reaches them —
    /// through the same change a player's garage makes, announced to the battle — and only when the battle allows equipment
    /// change.
    /// </summary>
    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task ADeadBotFacingLongRangeGuns_TakesAGunThatReachesThem_WhenTheBattleAllowsIt(bool equipmentChange)
    {
        await using var bots = await StartAsync("DM", equipmentChange: equipmentChange);
        var combat = bots.Kit.Service<CombatService>();
        combat.ChangeLoadout(bots.Battle, bots.Bot, combat.TryGetLoadout(bots.Bot, bots.Battle)! with { TurretId = "firebird", TurretModification = 0 });
        await combat.SpawnActiveForTestsAsync(bots.Battle, bots.Bot, bots.Ct);
        BotVisible[] snipers = [new("e1", new(0, 1, -40), 40, 0, true, TurretId: "railgun"), new("e2", new(10, 1, -40), 41, 0, true, TurretId: "shaft"),
            new("e3", new(-10, 1, -40), 41, 0, true, TurretId: "railgun")];
        await bots.DecideFrameAsync(new Vector3Dto(0, 0, 0), visible: snipers);

        combat.SelfDestruct(bots.Bot);
        await bots.DecideFrameAsync(new Vector3Dto(0, 0, 0));
        // Owner report of 2026-10-03: not while its death is on the players' screens — the re-created tank would cut the
        // wreck short — only once it is over (CombatService.IsBetweenLives).
        Assert.Equal("firebird", combat.TryGetLoadout(bots.Bot, bots.Battle)!.TurretId);
        combat.BackdateDeathForTests(bots.Battle, bots.Bot, CombatService.DeathPresentationMs);
        await bots.DecideFrameAsync(new Vector3Dto(0, 0, 0));

        var turret = combat.TryGetLoadout(bots.Bot, bots.Battle)!.TurretId;
        if (equipmentChange)
            Assert.Contains(BotKnowledge.Load(new Arena.Server.Garage.GarageCatalog()).Turret(turret, 0).Range,
                new[] { BotRangeClass.Medium, BotRangeClass.Long });
        else Assert.Equal("firebird", turret);
    }

    /// <summary>
    /// Milestone 3 review, finding 2: a bot on the field — spawning (newcome) as much as fighting — is never re-equipped,
    /// which would take it off the field again; only a dead one is.
    /// </summary>
    [Theory]
    [InlineData(TankLifeState.Newcome)]
    [InlineData(TankLifeState.Active)]
    public async Task ABotOnTheField_IsNeverReequipped(TankLifeState life)
    {
        await using var bots = await StartAsync("DM");
        var combat = bots.Kit.Service<CombatService>();
        combat.ChangeLoadout(bots.Battle, bots.Bot, combat.TryGetLoadout(bots.Bot, bots.Battle)! with { TurretId = "firebird", TurretModification = 0 });
        await combat.SpawnActiveForTestsAsync(bots.Battle, bots.Bot, bots.Ct);
        BotVisible[] snipers = [new("e1", new(0, 1, -40), 40, 0, true, TurretId: "railgun"), new("e2", new(10, 1, -40), 41, 0, true, TurretId: "shaft"),
            new("e3", new(-10, 1, -40), 41, 0, true, TurretId: "railgun")];
        await bots.DecideFrameAsync(new Vector3Dto(0, 0, 0), visible: snipers);

        combat.SetLifeStateForTests(bots.Battle, bots.Bot, life);
        await bots.DecideFrameAsync(new Vector3Dto(0, 0, 0));

        Assert.Equal(("firebird", life), (combat.TryGetLoadout(bots.Bot, bots.Battle)!.TurretId, combat.LifeStateOf(bots.Battle, bots.Bot)));
    }

    private static System.Text.Json.JsonElement Command(System.Text.Json.JsonElement reply, string bot)
        => reply.GetProperty("commands").EnumerateArray().Single(c => c.GetProperty("id").GetString() == bot);

    // ── harness ───────────────────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>A battle of <paramref name="mode"/> on the test map with one human (red, active) and one seated, active bot.</summary>
    private static async Task<ParityBattle> StartAsync(string mode, CapturedLogs? logs = null, bool equipmentChange = true)
    {
        var launcher = new FakeBotWorkerLauncher();
        var factory = new ArenaWebApplicationFactory { BotWorkerLauncher = launcher, LogProvider = logs };
        var kit = new BattleTestKit(factory);
        kit.Service<BotRuntime>().Options.Enabled = true;
        var host = await kit.ConnectAsync("par_host");
        var battle = await kit.CreateAsync(host, mode, equipmentChange: equipmentChange);
        await kit.JoinAsync(host, battle, "red");
        await WsTest.SendAsync(host.Socket, MessageTypes.BattleChatSend, new { text = "/addbot" }, kit.Ct);
        Assert.Equal("bot_requested", (await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct)).GetString("code"));
        var link = await launcher.NextLinkAsync(kit.Ct).WaitAsync(Bound);
        await link.TickAsync(kit.Ct).WaitAsync(Bound);
        Assert.Equal("bot_added", (await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleChatSystem, kit.Ct)).GetString("code"));
        var roster = kit.Service<BattleService>().TryGet(battle)!;
        var bot = roster.Red.Concat(roster.Blue).Single(p => BotRuntime.IsBotId(p.Id)).Id;
        await kit.SpawnAsync(battle, host);
        await kit.Service<CombatService>().SpawnActiveForTestsAsync(battle, bot, kit.Ct);
        return new ParityBattle(factory, kit, host, battle, link, bot);
    }

    private sealed class ParityBattle(ArenaWebApplicationFactory factory, BattleTestKit kit, TestPlayer host, string battle,
        FakeBotWorkerLink link, string bot) : IAsyncDisposable
    {
        private int _poseSeq;
        private int _supplySeq;

        public ArenaWebApplicationFactory Factory => factory;
        public FakeBotWorkerLink Link => link;
        public BattleTestKit Kit => kit;
        public TestPlayer Host => host;
        public string Battle => battle;
        public string Bot => bot;
        public CancellationToken Ct => kit.Ct;
        public WebSocketHub Hub => kit.Service<WebSocketHub>();

        public BotSeat Seat
        {
            get
            {
                Assert.True(kit.Service<BotRuntime>().TryGet(battle, out var bots));
                return bots.Seats[bot];
            }
        }

        /// <summary>One worker frame: the bot's resting pose at <paramref name="at"/>, then <paramref name="more"/> reports; waits for the reply.</summary>
        public async Task BotPoseAsync(Vector3Dto at, params object[] more)
        {
            var seq = ++_poseSeq;
            var incarnation = kit.Service<CombatService>().TryGetCombatant(bot)!.Incarnation;
            var pose = new
            {
                id = bot,
                type = "pose",
                payload = new
                {
                    seq, incarnation, snap = true, sentMs = seq * 100,
                    position = new { x = at.X, y = at.Y, z = at.Z }, rotation = new { x = 0, y = 0, z = 0, w = 1 },
                    linearVelocity = new { x = 0, y = 0, z = 0 }, angularVelocity = new { x = 0, y = 0, z = 0 },
                    turretYaw = 0, turretRate = 0, throttle = 0, steer = 0,
                },
            };
            link.Send(new { reports = new object[] { pose }.Concat(more).ToArray(), observations = Array.Empty<object>() });
            await link.NextReplyAsync(Ct).WaitAsync(Bound);
        }

        /// <summary>One worker frame with the bot observed at <paramref name="at"/>; returns its command from the reply.</summary>
        public async Task<System.Text.Json.JsonElement> DecideAsync(Vector3Dto at, double health = 1)
            => Command(await DecideFrameAsync(at, health), bot);

        /// <summary>As <see cref="DecideAsync"/>, returning the whole reply.</summary>
        public async Task<System.Text.Json.JsonElement> DecideFrameAsync(Vector3Dto at, double health = 1, IReadOnlyList<BotVisible>? visible = null)
        {
            var incarnation = kit.Service<CombatService>().TryGetCombatant(bot)!.Incarnation;
            var view = new BotObservation(bot, at, 0, 10, true, false, true, true, health, visible ?? [], [new(at.X + 20, 0, at.Z)], null,
                Incarnation: incarnation);
            link.Send(new { reports = Array.Empty<object>(), observations = new[] { view } });
            return System.Text.Json.JsonDocument.Parse(await link.NextReplyAsync(Ct).WaitAsync(Bound)).RootElement;
        }

        /// <summary>The human's smoky hits the bot <paramref name="times"/> times, or until its health is below <paramref name="untilBelow"/>.</summary>
        public async Task HitBotAsync(int times = 500, double untilBelow = double.MaxValue)
        {
            var combat = kit.Service<CombatService>();
            for (var i = 0; i < times && combat.TryGetCombatant(bot)!.Health >= Math.Min(untilBelow, combat.TryGetCombatant(bot)!.MaxHealth); i++)
            {
                await combat.ResolveHitAsync(new CombatHitRequest(battle, host.Id, "smoky", 0,
                    [new CombatHitTarget(bot, new Vector3Dto(0, 0, 0), 1, 0, false)], null), Ct);
            }

            var life = combat.TryGetCombatant(bot)!;
            Assert.True(life.Health > 0 && life.Health < life.MaxHealth, "the bot was not left hurt and alive");
            if (untilBelow < double.MaxValue) Assert.True(life.Health < untilBelow, "the bot was not hurt enough");
        }

        /// <summary>The human lays a mine at <paramref name="at"/>, it arms and the human drives away; returns its id.</summary>
        public async Task<string> LayHumanMineAsync(Vector3Dto at)
        {
            await kit.BuyAsync(host, "mine", 1);
            await kit.PoseAsync(host, at);
            var used = await kit.UseAsync(host, "mine", ++_supplySeq);
            Assert.Equal(MessageTypes.BattleSupplyUsed, used.Type);
            var placed = Read<BattleMinePlacedPayload>(
                await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleMinePlaced, Ct).WaitAsync(Bound));
            factory.MineClock.Advance(TimeSpan.FromMilliseconds(MineService.ArmingDelayMs));
            await WsTest.ReceiveTypeAsync(host.Socket, MessageTypes.BattleMineArmed, Ct).WaitAsync(Bound);
            await kit.PoseAsync(host, new Vector3Dto(-60, 0, -60));
            return placed.MineId;
        }

        public string? RedFlagCarrier()
            => kit.Service<ObjectiveService>().Snapshot(kit.Service<BattleService>().TryGet(battle)!)!
                .Flags.Single(f => f.Team == "red").CarrierId;

        public async ValueTask DisposeAsync()
        {
            await kit.DisposeAsync();
            await factory.DisposeAsync();
        }
    }
}
