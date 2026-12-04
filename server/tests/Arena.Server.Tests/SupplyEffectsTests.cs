using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild (docs/SUPPLIES_SPEC.md §1.2-§1.3, §3.2): the supply half of <see cref="CombatService"/> on a fake clock —
/// the reservation and its refusals in order, the reference client's cooldown table enforced on the server (own, dependent
/// only when held, the 300 ms extend tolerance, the 150 ms accept slack, none in PARKOUR), the effects and their end
/// (expiry, the repair kit's heal loop, clearEffects at every trigger, kept through a finish, dropped silently by a leave),
/// the crate's replace rule and the joiner's snapshot.
/// </summary>
public sealed class SupplyEffectsTests
{
    private const string Battle = "battle";
    private const string Player = "player";
    private const string Enemy = "enemy";
    private static readonly Vector3Dto Origin = new(0, 0, 0);
    private readonly FakeTimeProvider _clock = new();
    private readonly CombatService _combat;

    /// <summary>What the player holds after a spend: one of everything, so every dependent cooldown starts.</summary>
    private static readonly IReadOnlyDictionary<string, int> HoldsAll =
        SupplyRules.SlotOrder.ToDictionary(id => id, _ => 1);

    public SupplyEffectsTests()
    {
        _combat = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        _combat.SeedCombatant(Battle, Player, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
        _combat.SeedCombatant(Battle, Enemy, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
    }

    // ── the reservation's refusals, in order (CombatEffects.ReserveSupply) ─────────────────────────────────────────

    [Fact]
    public async Task Reserve_RefusesInTheDesignsOrder()
    {
        Assert.Equal(ErrorCodes.NotInBattle, _combat.ReserveSupply("elsewhere", Player, "nitro", false, out _));
        Assert.Equal(ErrorCodes.NotInBattle, _combat.ReserveSupply(Battle, "nobody", "nitro", false, out _));

        // Open reservation first (one per player, design D36), then the running effect, then the lock.
        Assert.Null(_combat.ReserveSupply(Battle, Player, "nitro", false, out var open));
        Assert.Equal(ErrorCodes.TooSoon, _combat.ReserveSupply(Battle, Player, "double_armor", false, out _));
        Assert.NotNull(_combat.CommitSupply(open!, HoldsAll, false));
        Assert.Equal(ErrorCodes.TooSoon, _combat.ReserveSupply(Battle, Player, "nitro", false, out _));        // effect running
        Assert.Equal(ErrorCodes.TooSoon, _combat.ReserveSupply(Battle, Player, "double_armor", false, out _)); // dependent lock

        // A repair kit at full health: health_full (design D26), nothing held.
        Assert.Equal(ErrorCodes.HealthFull, _combat.ReserveSupply(Battle, Player, "repair_kit", false, out var none));
        Assert.Null(none);
        await Hit(Player);
        Assert.Null(_combat.ReserveSupply(Battle, Player, "repair_kit", false, out var repair));
        _combat.ReleaseSupply(repair!);

        // A finished round, then a dead tank: not_alive.
        _combat.FinishBattle(Battle);
        Assert.Equal(ErrorCodes.NotAlive, _combat.ReserveSupply(Battle, Player, "gold", false, out _));
        _combat.RestartBattle(Battle);
        Assert.Equal(ErrorCodes.NotAlive, _combat.ReserveSupply(Battle, Player, "gold", false, out _));
    }

    [Fact]
    public void Reserve_IsRefused_ForAJoiningADeadAndAPhantomTank()
    {
        _combat.AwaitFirstSpawn(Battle, Player);
        Assert.Equal(ErrorCodes.NotAlive, _combat.ReserveSupply(Battle, Player, "gold", false, out _));   // joining
        Assert.NotNull(_combat.SelfDestruct(Enemy));
        Assert.Equal(ErrorCodes.NotAlive, _combat.ReserveSupply(Battle, Enemy, "gold", false, out _));    // dead
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        _combat.TickRespawns();
        Assert.Equal(TankLifeState.Newcome, _combat.LifeStateOf(Battle, Enemy));
        Assert.Equal(ErrorCodes.NotAlive, _combat.ReserveSupply(Battle, Enemy, "gold", false, out _));    // phantom
    }

    [Fact]
    public void AReleasedReservation_SpendsNothing_AndLocksNothing()
    {
        Assert.Null(_combat.ReserveSupply(Battle, Player, "nitro", false, out var reservation));
        _combat.ReleaseSupply(reservation!);
        _combat.ReleaseSupply(reservation!); // a second release is harmless
        Assert.Empty(_combat.TakeEffectEvents());
        Assert.Null(_combat.ReserveSupply(Battle, Player, "double_armor", false, out var next));
        Assert.NotNull(_combat.CommitSupply(next!, HoldsAll, false));
    }

    // ── cooldowns (ServerInventoryModel.as:85-118, CooldownController.as:195-235) ──────────────────────────────────────

    [Fact]
    public void Commit_StartsTheOwnCooldownFirst_ThenTheDependentsOnHeldSlotsOnly()
    {
        var all = Use("double_armor", HoldsAll)!;
        Assert.Equal([("double_armor", 60_000, false), ("double_damage", 30_000, true), ("nitro", 15_000, true)], Cooldowns(all));
        Assert.Equal(45_000, all.EffectMs);

        // ASSUMPTION A1: a dependent only on a slot the player still holds (InventoryPanelSlot.as:377-385).
        var other = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock);
        other.SeedCombatant(Battle, Player, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
        Assert.Null(other.ReserveSupply(Battle, Player, "double_armor", false, out var reservation));
        var onlyNitroHeld = other.CommitSupply(reservation!, new Dictionary<string, int> { ["nitro"] = 3, ["double_damage"] = 0 }, false)!;
        Assert.Equal([("double_armor", 60_000, false), ("nitro", 15_000, true)], Cooldowns(onlyNitroHeld));
        Assert.Null(other.ReserveSupply(Battle, Player, "double_damage", false, out _)); // not locked: it was not held
    }

    [Fact]
    public async Task ADependentCooldown_ExtendsARunningOne_OnlyWhenItEndsMoreThan300msLater()
    {
        await Hit(Player);
        Use("nitro", HoldsAll); // armour and damage locked until +15 000
        _clock.AdvanceMilliseconds(200);
        // The repair kit's dependents on armour and damage end only 200 ms later: unchanged, not sent.
        var repair = Use("repair_kit", HoldsAll)!;
        Assert.Equal([("repair_kit", 30_000, false), ("mine", 15_000, true)], Cooldowns(repair));

        var other = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        other.SeedCombatant(Battle, Player, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
        other.SeedCombatant(Battle, Enemy, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
        await other.ResolveHitAsync(new CombatHitRequest(Battle, Enemy, "smoky", 0, [new CombatHitTarget(Player, Origin, 1, 0, false)], null),
            CancellationToken.None);
        Assert.Null(other.ReserveSupply(Battle, Player, "nitro", false, out var nitro));
        other.CommitSupply(nitro!, HoldsAll, false);
        _clock.AdvanceMilliseconds(301);
        Assert.Null(other.ReserveSupply(Battle, Player, "repair_kit", false, out var kit));
        var extended = other.CommitSupply(kit!, HoldsAll, false)!;
        Assert.Equal([("repair_kit", 30_000, false), ("mine", 15_000, true), ("double_armor", 15_000, true), ("double_damage", 15_000, true)],
            Cooldowns(extended));
    }

    [Fact]
    public void ALock_AcceptsAUse150msBeforeItsEnd_ButNotEarlier()
    {
        Use("gold", HoldsAll); // gold: own 1 000 ms, no effect
        _clock.AdvanceMilliseconds(1_000 - SupplyRules.AcceptSlackMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, _combat.ReserveSupply(Battle, Player, "gold", false, out _));
        _clock.AdvanceMilliseconds(1);
        Assert.Null(_combat.ReserveSupply(Battle, Player, "gold", false, out _));
    }

    [Fact]
    public void Parkour_StartsNoCooldownAtAll()
    {
        Assert.Null(_combat.ReserveSupply(Battle, Player, "gold", parkour: true, out var first));
        var used = _combat.CommitSupply(first!, HoldsAll, parkour: true)!;
        Assert.Empty(used.Cooldowns);
        Assert.Equal(0, used.EffectMs);
        Assert.Null(_combat.ReserveSupply(Battle, Player, "gold", parkour: true, out var second));
        _combat.ReleaseSupply(second!);
        Assert.Null(_combat.ReserveSupply(Battle, Player, "mine", parkour: true, out _));
        Assert.Equal(100, SupplyRules.SlotEffectMs("mine", parkour: true));
    }

    // ── effects: start, expiry, the repair kit's loop ──────────────────────────────────────────────────────────────

    [Fact]
    public void ATimedEffect_StartsWithItsUse_AndExpiresAtExactly45000ms()
    {
        Use("double_damage", HoldsAll);
        var started = Assert.Single(_combat.TakeEffectEvents());
        Assert.Equal(MessageTypes.BattleEffectStarted, started.MessageType);
        Assert.Equal(new BattleEffectStartedPayload(Battle, Player, EffectIds.DoubleDamage, 45_000, EffectSources.Supply), started.Payload);
        Assert.True(_combat.HasEffect(Player, EffectIds.DoubleDamage));

        _clock.AdvanceMilliseconds(44_999);
        _combat.TickClocks();
        Assert.Empty(_combat.TakeEffectEvents());
        _clock.AdvanceMilliseconds(1);
        _combat.TickClocks();
        var ended = Assert.Single(_combat.TakeEffectEvents());
        Assert.Equal(new BattleEffectEndedPayload(Battle, Player, EffectIds.DoubleDamage, EffectEndReasons.Expired), ended.Payload);
        Assert.False(_combat.HasEffect(Player, EffectIds.DoubleDamage));
    }

    /// <summary>
    /// Owner request of 2026-11-05: 200 HP a second for 2.5 s, as 20 HP every 100 ms, 25 ticks (500 HP) in all; the 25th tick
    /// also ends the 2.5 s effect.
    /// </summary>
    [Fact]
    public async Task TheRepairKit_Heals20Every100ms_TwentyFiveTimesAtMost_ThenEnds()
    {
        // 4 × 1 800 (mines) = 7 200 missing of a 10 000 tank: the kit's 500 all land.
        var big = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        big.SeedCombatant(Battle, Player, new CombatLoadout("smoky", 0, "titan", 0, 10_000));
        big.SeedCombatant(Battle, Enemy, new CombatLoadout("smoky", 0, "titan", 0, 10_000));
        for (var i = 0; i < 4; i++) Assert.NotNull(big.ApplyMineDamage(Battle, Enemy, Player, Origin));
        Assert.Equal(2_800, big.TryGetCombatant(Player)!.Health);
        Assert.Null(big.ReserveSupply(Battle, Player, "repair_kit", false, out var kit));
        Assert.Equal(2_500, big.CommitSupply(kit!, HoldsAll, false)!.EffectMs);
        big.TakeEffectEvents();

        var heals = 0;
        for (var step = 0; step <= 30; step++)
        {
            heals += big.TickRepairs().Length;
            if (step < 24) Assert.Empty(big.TakeEffectEvents());
            _clock.AdvanceMilliseconds(100);
        }

        Assert.Equal(25, heals);
        Assert.Equal(3_300, big.TryGetCombatant(Player)!.Health);   // 25 × 20 = 500
        Assert.False(big.HasEffect(Player, EffectIds.RepairKit));   // ended with its 25th heal (HealthEffect.java:33-41)
        await Task.CompletedTask;
    }

    [Fact]
    public async Task TheRepairKit_EndsEarly_AtTheFirstHealThatFindsFullHealth()
    {
        await Hit(Player); // 330 missing: smoky m0's top roll (2018 wiki smoky M0 "Max damage" 330)
        Use("repair_kit", HoldsAll);
        _combat.TakeEffectEvents();
        // 330 missing: sixteen heals of 20, then the 10 that are left; the loop only stops at a heal that fails.
        for (var tick = 0; tick < 16; tick++)
        {
            Assert.Equal(20, Assert.Single(_combat.TickRepairs()).Heal.Amount);
            _clock.AdvanceMilliseconds(100);
        }

        Assert.Equal(10, Assert.Single(_combat.TickRepairs()).Heal.Amount);
        Assert.Empty(_combat.TakeEffectEvents());
        _clock.AdvanceMilliseconds(100);
        Assert.Empty(_combat.TickRepairs());
        var ended = Assert.Single(_combat.TakeEffectEvents());
        Assert.Equal(new BattleEffectEndedPayload(Battle, Player, EffectIds.RepairKit, EffectEndReasons.Expired), ended.Payload);
    }

    // ── crates (BonusTakeModel.java:59-86, Effect.java:19-42) ─────────────────────────────────────────────────────

    [Fact]
    public void ACrateEffect_ReplacesARunningOne_RefreshesItsEnd_AndSetsNoLock()
    {
        Use("nitro", HoldsAll);
        _combat.TakeEffectEvents();
        _clock.AdvanceMilliseconds(30_000);
        Assert.True(_combat.ApplyDropEffect(Battle, Player, EffectIds.Nitro));
        var restarted = Assert.Single(_combat.TakeEffectEvents());
        Assert.Equal(new BattleEffectStartedPayload(Battle, Player, EffectIds.Nitro, 45_000, EffectSources.Bonus), restarted.Payload);

        _clock.AdvanceMilliseconds(44_999); // 75 s after the use: the crate's 45 s are not over
        _combat.TickClocks();
        Assert.True(_combat.HasEffect(Player, EffectIds.Nitro));
        _clock.AdvanceMilliseconds(1);
        _combat.TickClocks();
        Assert.False(_combat.HasEffect(Player, EffectIds.Nitro));
        _combat.TakeEffectEvents();

        // A crate's effect on a slot with no lock leaves it free the moment it ends.
        Assert.True(_combat.ApplyDropEffect(Battle, Player, EffectIds.DoubleArmor));
        Assert.Equal(ErrorCodes.TooSoon, _combat.ReserveSupply(Battle, Player, "double_armor", false, out _)); // the effect runs
        _clock.AdvanceMilliseconds(45_000);
        _combat.TickClocks();
        Assert.Null(_combat.ReserveSupply(Battle, Player, "double_armor", false, out _));
    }

    [Fact]
    public void AHealthCrate_AtFullHealth_StartsAndEndsAtItsFirstHeal()
    {
        Assert.True(_combat.ApplyDropEffect(Battle, Player, EffectIds.RepairKit));
        Assert.Equal(new BattleEffectStartedPayload(Battle, Player, EffectIds.RepairKit, 2_500, EffectSources.Bonus),
            Assert.Single(_combat.TakeEffectEvents()).Payload);
        Assert.Empty(_combat.TickRepairs());
        Assert.Equal(MessageTypes.BattleEffectEnded, Assert.Single(_combat.TakeEffectEvents()).MessageType);
    }

    [Fact]
    public void ACrateEffect_NeedsAnActiveTankOfTheBattle()
    {
        Assert.False(_combat.ApplyDropEffect("elsewhere", Player, EffectIds.Nitro));
        Assert.False(_combat.ApplyDropEffect(Battle, Player, "mine"));
        Assert.NotNull(_combat.SelfDestruct(Player));
        _combat.TakeEffectEvents();
        Assert.False(_combat.ApplyDropEffect(Battle, Player, EffectIds.Nitro));
        Assert.Empty(_combat.TakeEffectEvents());
    }

    // ── commit races ──────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void ACommitAfterTheTankDied_StartsNothing()
    {
        Assert.Null(_combat.ReserveSupply(Battle, Player, "double_damage", false, out var reservation));
        Assert.NotNull(_combat.SelfDestruct(Player));
        Assert.Null(_combat.CommitSupply(reservation!, HoldsAll, false));
        Assert.False(_combat.HasEffect(Player, EffectIds.DoubleDamage));
        Assert.Empty(_combat.TakeEffectEvents());
    }

    // ── fix pass (supplies_fix_srv): the commit-versus-crate race, the effect's accept slack, the held answer ────────────

    /// <summary>
    /// Review finding 1: a nitro crate taken while a nitro use waits on its database write starts the effect; the commit then
    /// REPLACES it (Effect.java:19-42, design D40) — one effect, a second started line with the use's source, one ended at
    /// the end of the use's 45 s and nothing after.
    /// </summary>
    [Fact]
    public void ACrateTakenWhileAUseWaitsOnItsWrite_IsReplacedByTheUse_NotStartedTwice()
    {
        Assert.Null(_combat.ReserveSupply(Battle, Player, "nitro", false, out var reservation));
        _clock.AdvanceMilliseconds(5);
        Assert.True(_combat.ApplyDropEffect(Battle, Player, EffectIds.Nitro));
        _clock.AdvanceMilliseconds(5);
        var used = _combat.CommitSupply(reservation!, HoldsAll, false)!;
        Assert.Equal(("nitro", 60_000, false), Cooldowns(used)[0]); // the cooldowns start as usual

        Assert.Equal(
            [new BattleEffectStartedPayload(Battle, Player, EffectIds.Nitro, 45_000, EffectSources.Bonus),
             new BattleEffectStartedPayload(Battle, Player, EffectIds.Nitro, 45_000, EffectSources.Supply)],
            _combat.TakeEffectEvents().Select(e => e.Payload));
        Assert.Equal(new EffectStateEntryDto(Player, EffectIds.Nitro, 45_000, 45_000, EffectSources.Supply),
            Assert.Single(_combat.SnapshotEffects(Battle, [Player], Enemy)!.Effects));
        Assert.Equal(1, _combat.EffectCountForTests(Player)); // one effect, counted once (the probe saw 2)

        _clock.AdvanceMilliseconds(44_999);
        _combat.TickClocks();
        Assert.True(_combat.HasEffect(Player, EffectIds.Nitro)); // the use's 45 s, not the crate's
        _clock.AdvanceMilliseconds(1);
        _combat.TickClocks();
        var ended = Assert.Single(_combat.TakeEffectEvents());
        Assert.Equal(new BattleEffectEndedPayload(Battle, Player, EffectIds.Nitro, EffectEndReasons.Expired), ended.Payload);
        Assert.Equal(0, _combat.EffectCountForTests(Player)); // the clock's fast path is back (the probe saw 1 for good)
        _clock.AdvanceMilliseconds(120_000);
        _combat.TickClocks();
        Assert.Empty(_combat.TakeEffectEvents());
    }

    /// <summary>
    /// Review finding 1 with the repair kit: a health crate during the use's write, then the commit — the heal is NOT armed
    /// again, so the one effect life heals 25 times at most (HealthEffect.java:24-46, design D40), never 30.
    /// </summary>
    [Fact]
    public void AHealthCrateTakenWhileAKitWaitsOnItsWrite_HealsTwentyFiveTimesAtMost()
    {
        var big = WoundedBigTank();
        Assert.Null(big.ReserveSupply(Battle, Player, "repair_kit", false, out var kit));
        Assert.True(big.ApplyDropEffect(Battle, Player, EffectIds.RepairKit));
        var heals = RunClock(big, 10);
        Assert.Equal(5, heals); // 0, 100, 200, 300, 400 ms
        Assert.Equal(2_500, big.CommitSupply(kit!, HoldsAll, false)!.EffectMs);
        heals += RunClock(big, 80);

        Assert.Equal(SupplyRules.RepairMaxTicks, heals);
        Assert.Equal(2_800 + (SupplyRules.RepairMaxTicks * SupplyRules.RepairHpPerTick), big.TryGetCombatant(Player)!.Health);
        Assert.Equal([MessageTypes.BattleEffectStarted, MessageTypes.BattleEffectStarted, MessageTypes.BattleEffectEnded],
            big.TakeEffectEvents().Select(e => e.MessageType));
    }

    /// <summary>
    /// Design §7.1: a same-type crate over a running repair kit replaces it — its end moves, its source becomes "bonus" — and
    /// the heal keeps what is left of its 25 ticks (Effect.java:29-35).
    /// </summary>
    [Fact]
    public void AHealthCrateOverARunningKit_KeepsTheKitsRemainingTicks()
    {
        var big = WoundedBigTank();
        Assert.Null(big.ReserveSupply(Battle, Player, "repair_kit", false, out var kit));
        big.CommitSupply(kit!, HoldsAll, false);
        var heals = RunClock(big, 10);
        Assert.True(big.ApplyDropEffect(Battle, Player, EffectIds.RepairKit));
        Assert.Equal(new BattleEffectStartedPayload(Battle, Player, EffectIds.RepairKit, 2_500, EffectSources.Bonus),
            big.TakeEffectEvents()[^1].Payload);
        heals += RunClock(big, 80);
        Assert.Equal(SupplyRules.RepairMaxTicks, heals);
        Assert.Equal(MessageTypes.BattleEffectEnded, Assert.Single(big.TakeEffectEvents()).MessageType);
    }

    /// <summary>
    /// Review finding 2: the running effect's end gets the lock's accept slack — 150 ms before it, or past it before the 50 ms
    /// clock swept it, a use is accepted: the old effect ends ("expired", what the clock would have said) and the use starts a
    /// fresh one; earlier, too_soon. The effect here comes from a crate, which sets no lock (a use's own lock outlasts its
    /// effect by 15 s since 2026-11-05: <c>ATimedUse_LocksItsSlotFor15sAfterItsEffect</c>).
    /// </summary>
    [Fact]
    public void ARunningEffect_AcceptsAUse150msBeforeItsEnd_EndingItThenStartingAFreshOne()
    {
        Assert.True(_combat.ApplyDropEffect(Battle, Player, EffectIds.DoubleArmor));
        _combat.TakeEffectEvents();
        _clock.AdvanceMilliseconds(45_000 - SupplyRules.AcceptSlackMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, _combat.ReserveSupply(Battle, Player, "double_armor", false, out _));
        Assert.Empty(_combat.TakeEffectEvents());

        _clock.AdvanceMilliseconds(1);
        Assert.Null(_combat.ReserveSupply(Battle, Player, "double_armor", false, out var reservation));
        Assert.Equal(new BattleEffectEndedPayload(Battle, Player, EffectIds.DoubleArmor, EffectEndReasons.Expired),
            Assert.Single(_combat.TakeEffectEvents()).Payload);
        _combat.CommitSupply(reservation!, HoldsAll, false);
        Assert.Equal(new BattleEffectStartedPayload(Battle, Player, EffectIds.DoubleArmor, 45_000, EffectSources.Supply),
            Assert.Single(_combat.TakeEffectEvents()).Payload);

        // Past the end with no clock pass yet (the reviewer's probe): accepted too, once the use's own 60 s lock is over.
        _clock.AdvanceMilliseconds(60_000);
        Assert.Null(_combat.ReserveSupply(Battle, Player, "double_armor", false, out var late));
        _combat.CommitSupply(late!, HoldsAll, false);
        Assert.Equal([MessageTypes.BattleEffectEnded, MessageTypes.BattleEffectStarted], _combat.TakeEffectEvents().Select(e => e.MessageType));
    }

    /// <summary>
    /// Owner request of 2026-11-05: double armour, double damage and nitro last 45 s and the slot stays locked for 15 s after the
    /// effect ran out; the lock opens (with the accept slack) 60 s after the use.
    /// </summary>
    [Theory]
    [InlineData("double_armor")]
    [InlineData("double_damage")]
    [InlineData("nitro")]
    public void ATimedUse_LocksItsSlotFor15sAfterItsEffect(string itemId)
    {
        Use(itemId, HoldsAll);
        _combat.TakeEffectEvents();

        _clock.AdvanceMilliseconds(45_000);
        _combat.TickClocks();
        Assert.False(_combat.HasEffect(Player, itemId));
        Assert.Equal(ErrorCodes.TooSoon, _combat.ReserveSupply(Battle, Player, itemId, false, out _)); // 15 s still to wait

        _clock.AdvanceMilliseconds(15_000 - SupplyRules.AcceptSlackMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, _combat.ReserveSupply(Battle, Player, itemId, false, out _));
        _clock.AdvanceMilliseconds(1);
        Assert.Null(_combat.ReserveSupply(Battle, Player, itemId, false, out _));
    }

    /// <summary>
    /// Review finding 4: a WebSocket use's started line waits for the use's answer (docs/SUPPLIES_SPEC.md §2.4 rule 1) — a
    /// clock's drain leaves it, and every later line of that player, queued; another player's lines pass; the answering
    /// drain takes them in order; after <see cref="CombatService.HeldForAnswerMaxMs"/> any drain does.
    /// </summary>
    [Fact]
    public void AWebSocketUsesStartedLine_IsHeldForItsAnswer()
    {
        Assert.Null(_combat.ReserveSupply(Battle, Player, "nitro", false, out var reservation));
        _combat.CommitSupply(reservation!, HoldsAll, false, holdForAnswer: true);
        Assert.True(_combat.ApplyDropEffect(Battle, Enemy, EffectIds.DoubleArmor));
        Assert.True(_combat.ApplyDropEffect(Battle, Player, EffectIds.DoubleDamage)); // behind the held line

        Assert.Equal(Enemy, Assert.Single(_combat.TakeEffectEvents()).PlayerId);
        Assert.Empty(_combat.TakeEffectEvents(releasePlayerId: Player)); // a kill site's drain is not the answer
        var answer = _combat.TakeEffectEvents(answeredPlayerId: Player);
        Assert.Equal([EffectIds.Nitro, EffectIds.DoubleDamage], answer.Select(e => ((BattleEffectStartedPayload)e.Payload).Effect));
        Assert.True(answer[0].HeldForAnswer);

        _clock.AdvanceMilliseconds(60_000);
        _combat.TickClocks();
        _combat.TakeEffectEvents();
        Assert.Null(_combat.ReserveSupply(Battle, Enemy, "nitro", false, out var other));
        _combat.CommitSupply(other!, HoldsAll, false, holdForAnswer: true);
        _clock.AdvanceMilliseconds(CombatService.HeldForAnswerMaxMs - 1);
        Assert.Empty(_combat.TakeEffectEvents());
        _clock.AdvanceMilliseconds(1);
        Assert.Single(_combat.TakeEffectEvents()); // never stranded
    }

    /// <summary>
    /// Review findings 3 and 5: the placement guard of a committed use — true for the same active life in a running round,
    /// false once the tank died or the round finished.
    /// </summary>
    [Fact]
    public async Task IsOnFieldInLife_FollowsTheReservationsLife_AndTheRound()
    {
        Assert.Null(_combat.ReserveSupply(Battle, Player, "mine", false, out var mine));
        _combat.CommitSupply(mine!, HoldsAll, false);
        Assert.True(_combat.IsOnFieldInLife(mine!));
        _combat.FinishBattle(Battle);
        Assert.False(_combat.IsOnFieldInLife(mine!));

        _combat.RestartBattle(Battle);
        await _combat.SpawnActiveForTestsAsync(Battle, Player, CancellationToken.None);
        Assert.Null(_combat.ReserveSupply(Battle, Player, "mine", false, out var next));
        _combat.CommitSupply(next!, HoldsAll, false);
        Assert.False(_combat.IsOnFieldInLife(mine!)); // an earlier life
        Assert.True(_combat.IsOnFieldInLife(next!));
        Assert.NotNull(_combat.SelfDestruct(Player));
        Assert.False(_combat.IsOnFieldInLife(next!));
    }

    // ── mine damage (BattleMinesModel.java:92-108) ─────────────────────────────────────────────────────────────────

    /// <summary>The default roll is uniform over the CLOSED 800..1800 (mine.cfg; decision D-12: never above max).</summary>
    [Fact]
    public void TheMineRoll_StaysInside800To1800()
    {
        var real = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock); // the default roll
        real.SeedCombatant(Battle, Player, new CombatLoadout("smoky", 0, "titan", 0, 1_000_000_000));
        real.SeedCombatant(Battle, Enemy, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
        var rolls = Enumerable.Range(0, 2_000).Select(_ => real.ApplyMineDamage(Battle, Enemy, Player, Origin)!.Damage.Damage).ToArray();
        Assert.All(rolls, damage => Assert.InRange(damage, MineService.DamageMin, MineService.DamageMax));
        Assert.True(rolls.Min() < 900 && rolls.Max() > 1_700, $"min {rolls.Min()}, max {rolls.Max()}"); // spread over the range
    }

    /// <summary>A mine does nothing to a tank that is not an active one (TankKillModel.java:57-59): a phantom, a joining one.</summary>
    [Fact]
    public void AMine_DoesNothingToAPhantomOrAJoiningTank()
    {
        Assert.NotNull(_combat.SelfDestruct(Player));
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        _combat.TickRespawns();
        Assert.Equal(TankLifeState.Newcome, _combat.LifeStateOf(Battle, Player));
        Assert.Null(_combat.ApplyMineDamage(Battle, Enemy, Player, Origin));
        Assert.Equal(_combat.TryGetCombatant(Player)!.MaxHealth, _combat.TryGetCombatant(Player)!.Health);

        _combat.AwaitFirstSpawn(Battle, Enemy);
        Assert.Null(_combat.ApplyMineDamage(Battle, Player, Enemy, Origin));
    }

    // ── clearEffects (BattlefieldPlayerController.java:351-358) ────────────────────────────────────────────────────

    [Fact]
    public async Task AHitKill_ClearsEffectsAndLocks()
    {
        Use("double_armor", HoldsAll);
        _combat.TakeEffectEvents();
        var enemy = new CombatHitRequest(Battle, Enemy, "smoky", 0, [new CombatHitTarget(Player, Origin, 1, 0, false)], null);
        CombatHitResult result;
        do
        {
            result = await _combat.ResolveHitAsync(enemy, CancellationToken.None); // the clock stands: every lock still runs
        }
        while (result.Killed.IsEmpty);

        AssertClearedAndUnlocked(EffectIds.DoubleArmor);
    }

    [Fact]
    public void ASelfDestruct_ClearsEffectsAndLocks()
    {
        Use("nitro", HoldsAll);
        _combat.TakeEffectEvents();
        Assert.NotNull(_combat.SelfDestruct(Player));
        AssertClearedAndUnlocked(EffectIds.Nitro);
    }

    /// <summary>
    /// A death's <c>ended</c> lines wait for their kill site (docs/SUPPLIES_SPEC.md §2.4 rule 4: the kill line first): a clock's
    /// drain leaves them queued, the victim's own drain takes them, and after 1 000 ms any drain does.
    /// </summary>
    [Fact]
    public void ADeathsEndedLines_AreHeldForTheKillSite()
    {
        Use("nitro", HoldsAll);
        Assert.True(_combat.ApplyDropEffect(Battle, Enemy, EffectIds.DoubleArmor));
        _combat.TakeEffectEvents();
        Assert.NotNull(_combat.SelfDestruct(Player));
        Assert.True(_combat.ApplyDropEffect(Battle, Enemy, EffectIds.Nitro)); // somebody else's event, queued after the death

        var clockDrain = _combat.TakeEffectEvents();
        Assert.Equal(Enemy, Assert.Single(clockDrain).PlayerId);
        Assert.True(_combat.HasEffectEvents);
        Assert.Empty(_combat.TakeEffectEvents(Enemy));
        var killSite = Assert.Single(_combat.TakeEffectEvents(Player));
        Assert.Equal(new BattleEffectEndedPayload(Battle, Player, EffectIds.Nitro, EffectEndReasons.Cleared), killSite.Payload);

        Assert.NotNull(_combat.SelfDestruct(Enemy));
        Assert.Empty(_combat.TakeEffectEvents());
        _clock.AdvanceMilliseconds(CombatService.HeldEffectEventMaxMs);
        Assert.Equal(2, _combat.TakeEffectEvents().Length); // never stranded
    }

    [Fact]
    public void ABurnDeath_ClearsEffects()
    {
        var burner = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock);
        burner.SeedCombatant(Battle, Player, new CombatLoadout("vulcan", 0, "titan", 0, 15));
        Assert.Null(burner.ReserveSupply(Battle, Player, "gold", false, out _)); // (a reservation is dropped by the death too)
        Assert.True(burner.ApplyDropEffect(Battle, Player, EffectIds.DoubleDamage));
        burner.TakeEffectEvents();
        Assert.True(burner.SetBurning(Player, true));
        Assert.NotNull(Assert.Single(burner.TickBurns()).Kill);
        var ended = Assert.Single(burner.TakeEffectEvents(Player));
        Assert.Equal(new BattleEffectEndedPayload(Battle, Player, EffectIds.DoubleDamage, EffectEndReasons.Cleared), ended.Payload);
    }

    [Fact]
    public void AMineKill_ClearsTheVictimsEffects_AndCreditsTheOwner()
    {
        Assert.True(_combat.ApplyDropEffect(Battle, Player, EffectIds.Nitro));
        _combat.TakeEffectEvents();
        for (var i = 0; i < 2; i++) _combat.ApplyMineDamage(Battle, Enemy, Player, Origin);
        var hit = _combat.ApplyMineDamage(Battle, Enemy, Player, Origin)!; // 3 × 1 800 > 5 000
        Assert.Equal(("mine", Enemy), (hit.Kill!.TurretId, hit.Kill.KillerId));
        Assert.Equal(new BattleEffectEndedPayload(Battle, Player, EffectIds.Nitro, EffectEndReasons.Cleared),
            Assert.Single(_combat.TakeEffectEvents(Player)).Payload);
    }

    [Fact]
    public void AnEquipmentChange_OnTheField_ClearsEffects()
    {
        Use("double_damage", HoldsAll);
        _combat.TakeEffectEvents();
        Assert.NotNull(_combat.ChangeLoadout(Battle, Player, new CombatLoadout("railgun", 0, "titan", 0, 5_000)));
        AssertClearedAndUnlocked(EffectIds.DoubleDamage);
    }

    [Fact]
    public void ARoundRestart_ClearsEveryonesEffects_ButAFinishKeepsThem()
    {
        Use("nitro", HoldsAll);
        Assert.True(_combat.ApplyDropEffect(Battle, Enemy, EffectIds.DoubleArmor));
        _combat.TakeEffectEvents();

        _combat.FinishBattle(Battle); // design D23: effects run on through the finish window
        Assert.Empty(_combat.TakeEffectEvents());
        Assert.True(_combat.HasEffect(Player, EffectIds.Nitro));

        _combat.RestartBattle(Battle);
        var ended = _combat.TakeEffectEvents().Select(e => (BattleEffectEndedPayload)e.Payload).ToArray();
        Assert.Equal(2, ended.Length);
        Assert.All(ended, e => Assert.Equal(EffectEndReasons.Cleared, e.Reason));
        Assert.Contains(ended, e => e.PlayerId == Player && e.Effect == EffectIds.Nitro);
        Assert.Contains(ended, e => e.PlayerId == Enemy && e.Effect == EffectIds.DoubleArmor);
    }

    [Fact]
    public void GoingBackToJoining_ClearsEffects()
    {
        Use("double_armor", HoldsAll);
        _combat.TakeEffectEvents();
        _combat.AwaitFirstSpawn(Battle, Player);
        Assert.Equal(MessageTypes.BattleEffectEnded, Assert.Single(_combat.TakeEffectEvents()).MessageType);
    }

    [Fact]
    public void ALeave_DropsEffectsSilently()
    {
        Use("nitro", HoldsAll);
        _combat.TakeEffectEvents();
        Assert.True(_combat.Forget(Player));
        _clock.AdvanceSeconds(61);
        _combat.TickClocks();
        Assert.Empty(_combat.TakeEffectEvents());
        Assert.False(_combat.HasEffectEvents);
    }

    // ── late join (init_effects, EffectsVisualizationModel.java:25-43; its fixed 60 000 not copied) ────────────────────

    [Fact]
    public void TheJoinersSnapshot_CarriesTheTimeLeft_AndTheJoinersOwnLocks()
    {
        Assert.Null(_combat.SnapshotEffects(Battle, [Player, Enemy], Player));
        Use("double_damage", HoldsAll);
        Assert.True(_combat.ApplyDropEffect(Battle, Enemy, EffectIds.Nitro));
        _clock.AdvanceMilliseconds(10_000);

        var snapshot = _combat.SnapshotEffects(Battle, [Player, Enemy], Player)!;
        Assert.Equal(Battle, snapshot.BattleId);
        Assert.Contains(new EffectStateEntryDto(Player, EffectIds.DoubleDamage, 35_000, 45_000, EffectSources.Supply), snapshot.Effects);
        Assert.Contains(new EffectStateEntryDto(Enemy, EffectIds.Nitro, 35_000, 45_000, EffectSources.Bonus), snapshot.Effects);
        Assert.Contains(new SupplyCooldownStateDto("double_damage", 50_000), snapshot.Cooldowns);
        Assert.Contains(new SupplyCooldownStateDto("double_armor", 20_000), snapshot.Cooldowns);
        Assert.Contains(new SupplyCooldownStateDto("nitro", 5_000), snapshot.Cooldowns);

        // Another joiner sees the effects but not the player's locks.
        var enemyView = _combat.SnapshotEffects(Battle, [Player, Enemy], Enemy)!;
        Assert.Equal(2, enemyView.Effects.Count);
        Assert.Empty(enemyView.Cooldowns);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────────────────────────────────────

    private SupplyActivation? Use(string itemId, IReadOnlyDictionary<string, int> counts)
    {
        Assert.Null(_combat.ReserveSupply(Battle, Player, itemId, false, out var reservation));
        return _combat.CommitSupply(reservation!, counts, false);
    }

    private static (string, int, bool)[] Cooldowns(SupplyActivation activation)
        => [.. activation.Cooldowns.Select(c => (c.ItemId, c.DurationMs, c.Depended))];

    /// <summary>A 10 000-HP pair on the test clock, the player at 2 800 (4 max mine rolls): a kit's 25 × 20 all land.</summary>
    private CombatService WoundedBigTank()
    {
        var big = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        big.SeedCombatant(Battle, Player, new CombatLoadout("smoky", 0, "titan", 0, 10_000));
        big.SeedCombatant(Battle, Enemy, new CombatLoadout("smoky", 0, "titan", 0, 10_000));
        for (var i = 0; i < 4; i++) Assert.NotNull(big.ApplyMineDamage(Battle, Enemy, Player, Origin));
        Assert.Equal(2_800, big.TryGetCombatant(Player)!.Health);
        return big;
    }

    /// <summary><paramref name="passes"/> passes of the 50 ms combat clock; returns the heals they made.</summary>
    private int RunClock(CombatService combat, int passes)
    {
        var heals = 0;
        for (var i = 0; i < passes; i++)
        {
            heals += combat.TickClocks().Repairs.Length;
            _clock.AdvanceMilliseconds(50);
        }

        return heals;
    }

    private Task<CombatHitResult> Hit(string victim) => _combat.ResolveHitAsync(
        new CombatHitRequest(Battle, victim == Enemy ? Player : Enemy, "smoky", 0,
            [new CombatHitTarget(victim, Origin, 1, 0, false)], null), CancellationToken.None);

    /// <summary>The death's ended "cleared" for <paramref name="effect"/>, and no lock left for the next life.</summary>
    private void AssertClearedAndUnlocked(string effect)
    {
        var ended = Assert.Single(_combat.TakeEffectEvents(Player));
        Assert.Equal(new BattleEffectEndedPayload(Battle, Player, effect, EffectEndReasons.Cleared), ended.Payload);
        _combat.SpawnActiveForTestsAsync(Battle, Player, CancellationToken.None).GetAwaiter().GetResult();
        foreach (var id in new[] { "double_armor", "double_damage", "nitro", "gold" })
        {
            Assert.Null(_combat.ReserveSupply(Battle, Player, id, false, out var reservation));
            _combat.ReleaseSupply(reservation!);
        }
    }

    private sealed class Loadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(new CombatLoadout("smoky", 0, "titan", 0, 5_000));
    }
}
