using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

public sealed class HotfixCombatTests
{
    private readonly FakeTimeProvider _clock = new();
    private readonly CombatService _combat;
    public HotfixCombatTests()
    {
        _combat = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        Seed("victim", "smoky");
    }
    private void Seed(string id, string turret, int level = 0, double health = 10000)
        => _combat.SeedCombatant("b", id, new CombatLoadout(turret, level, "titan", 0, health));
    private Task<CombatHitResult> Hit(string shooter, string turret, string victim = "victim", bool ally = false, double distance = 1, int level = 0)
        => _combat.ResolveHitAsync(new("b", shooter, turret, level,
            [new(victim, new(0,0,0), distance, 0, ally)], CombatService.ExpectedTickPeriodMs(turret)), CancellationToken.None);

    [Fact]
    public void Afk_UsesLastInput_NotRespawnOrWallClockChanges()
    {
        var activity = new BattleActivity(_clock);
        activity.Join("p", "b");
        _clock.AdvanceSeconds(110);
        activity.Join("p", "b"); // an idempotent rejoin does not keep an AFK seat alive
        _clock.StepWallClock(TimeSpan.FromDays(10));
        Assert.Empty(activity.TakeExpired());
        _clock.AdvanceSeconds(10);
        Assert.Equal(("p", "b"), Assert.Single(activity.TakeExpired()));
        Assert.Empty(activity.TakeExpired());
    }
    [Fact]
    public void Afk_RealInputResetsTimeout_StaleBattleInputDoesNot()
    {
        var activity = new BattleActivity(_clock);
        activity.Join("p", "b");
        _clock.AdvanceSeconds(119);
        activity.Touch("p", "b");
        _clock.AdvanceSeconds(119);
        Assert.Empty(activity.TakeExpired());
        activity.Touch("p", "old");
        _clock.AdvanceSeconds(1);
        Assert.Single(activity.TakeExpired());
    }
    [Fact]
    public async Task Freeze_HoldsMinusPointEightWhileItsBurstRuns_AndNoLongerSuppressesDoubleDamage()
    {
        // RSC port (docs/RSC_PORT_SPEC.md §4.7): the hotfix's −0.20 steps, −1 saturation and 0.10/s thaw are gone, and so is the
        // engine's build-up level. RSC's first tick freezes the tank at once (−0.8 and × 0.3,
        // K/battles/weapons/FreezeWeaponHandler.kt:74-77), the later ones only damage, and nothing moves it while the freeze
        // holds the tank; the frozen tank's double damage still doubles (K/battles/DamageProcessor.kt:77-81).
        Seed("ice", "freeze");
        await Hit("ice", "freeze");
        Assert.Equal(-0.8, _combat.TryGetCombatant("victim")!.Temperature);
        for (var i = 1; i < 5; i++) { _clock.AdvanceMilliseconds(500); await Hit("ice", "freeze"); }
        _clock.AdvanceMilliseconds(500);
        Assert.Equal(-0.8, _combat.TryGetCombatant("victim")!.Temperature);
        _combat.ApplyDropEffect("b", "victim", EffectIds.DoubleDamage);
        var damage = Assert.Single((await Hit("victim", "smoky", "ice")).Damaged).Damage;
        Assert.Equal(660, damage); // smoky m0 damage.range.to 330 (W/smoky.json:54) × 2
        _combat.TickClocks();
        _clock.AdvanceSeconds(5); // the last tick was 0.5 s ago: well inside the 9 s a freeze can stream (SD:481,483)
        _combat.TickClocks();
        Assert.Equal(-0.8, _combat.TryGetCombatant("victim")!.Temperature);
    }
    [Fact]
    public async Task Freeze_WhoseStopNeverArrives_LetsGoOnceItsLongestBurstIsOver_AndThawsFromItsLastTick()
    {
        // A client that never sends battle.shot.stop kept every tank it had touched once at × 0.3 for good (review of
        // 2026-10-03). A freeze streams 9.01 s from one press at most (CombatService.FreezeMaxBurstMs: RSC 1 000 energy at 111
        // per second, SD:481,483): a second past that the hold is over (CombatService.HoldTimeoutSlackMs), and RSC's schedule
        // (FreezeWeaponHandler.kt:91-126: × 1.0 at +3.5 s, 0 at +6.5 s) runs from the last tick — all of it due at once by then.
        Assert.Equal(9_010, CombatService.FreezeMaxBurstMs);
        Seed("ice", "freeze");
        await Hit("ice", "freeze");
        var frozen = Assert.Single(_combat.TakeTemperatureEvents());
        _combat.TickClocks();
        _clock.AdvanceMilliseconds(CombatService.FreezeMaxBurstMs + CombatService.HoldTimeoutSlackMs);
        _combat.TickClocks();
        Assert.Equal((-0.8, 0.3), (frozen.Temperature, frozen.SlowFactor));
        Assert.Empty(_combat.TakeTemperatureEvents());
        var held = Assert.Single(_combat.SnapshotBattle("b", ["victim"]));
        Assert.Equal((-0.8, 0.3), (held.Temperature, held.SlowFactor ?? 1.0));

        _clock.AdvanceMilliseconds(1);
        _combat.TickClocks();

        var thawed = Assert.Single(_combat.TakeTemperatureEvents());
        Assert.Equal((0.0, 1.0), (thawed.Temperature, thawed.SlowFactor));
    }
    [Fact]
    public async Task AStreamsNewPress_EndsTheHoldsOfItsBurstBefore()
    {
        // A client presses again only after a release, so a press whose stop never arrived still lets go of what the burst
        // before it held: a firebird's victim goes back to 0 (K/battles/weapons/FlamethrowerWeaponHandler.kt:62,81).
        Seed("fire", "firebird");
        Assert.True((await _combat.TryShootAsync("b", "fire", "firebird", 0, new(0, 0, 0), new(0, 0, -1), CancellationToken.None)).IsSuccess);
        await Hit("fire", "firebird");
        Assert.Equal(CombatService.FirebirdHitTemperature, _combat.TryGetCombatant("victim")!.Temperature);

        _clock.AdvanceMilliseconds(600);
        Assert.True((await _combat.TryShootAsync("b", "fire", "firebird", 0, new(0, 0, 0), new(0, 0, -1), CancellationToken.None)).IsSuccess);

        Assert.Equal(0.0, _combat.TryGetCombatant("victim")!.Temperature);
    }
    [Fact]
    public async Task Isida_HealsAFrozenAlly_WithoutThawingIt_AndCannotHealFromSelfTarget()
    {
        // Update 515 (2018-06-23, "Isida - removed ability to unfreeze and deflame tanks") removed the owner's same-team cleanse
        // this test used to pin: an isida tick on a teammate used to put the freeze out at once. The heal now changes health
        // and nothing else: the freeze the ally has stays exactly as it was and no battle.temperature goes out for the heal.
        Seed("ice", "freeze"); Seed("heal", "isida");
        var frozen = Assert.Single((await Hit("ice", "freeze")).Damaged);
        Assert.Equal(9_560, frozen.Health); // freeze m0 damage.fixed 440 per tick (W/freeze.json:60) off the 10 000
        Assert.Equal(-0.8, _combat.TryGetCombatant("victim")!.Temperature, 6); // RSC's first tick (FreezeWeaponHandler.kt:77)
        _combat.TakeTemperatureEvents(); // the freeze's own chill is published; the heal must add nothing to it

        var heal = await Hit("heal", "isida", ally: true);

        var tick = Assert.Single(heal.Healed);
        Assert.Equal(60.0, tick.Amount); // isida m0 damage.heal.fixed 60 per tick (W/isida.json:68)
        Assert.Equal(9_620.0, tick.Health);
        Assert.Empty(heal.Damaged);
        Assert.Equal(-0.8, _combat.TryGetCombatant("victim")!.Temperature, 6);
        Assert.Empty(_combat.TakeTemperatureEvents());

        // Six more ticks heal 60 each, the next one tops the ally up (what lands is capped: 440 − 7 × 60 = 20), and one more finds
        // it at full health: nothing to heal, so no entry — and, as the removed cleanse once did there, nothing thawed either.
        for (var i = 0; i < 6; i++)
        {
            _clock.AdvanceMilliseconds(500);
            Assert.Equal(60.0, Assert.Single((await Hit("heal", "isida", ally: true)).Healed).Amount);
        }

        _clock.AdvanceMilliseconds(500);
        Assert.Equal(20.0, Assert.Single((await Hit("heal", "isida", ally: true)).Healed).Amount);
        _clock.AdvanceMilliseconds(500);
        var full = await Hit("heal", "isida", ally: true);
        Assert.Empty(full.Healed);
        Assert.Equal(-0.8, _combat.TryGetCombatant("victim")!.Temperature, 6);
        Assert.Empty(_combat.TakeTemperatureEvents());

        _clock.AdvanceMilliseconds(500);
        var self = await Hit("heal", "isida", "heal");
        Assert.Empty(self.Damaged); Assert.Empty(self.Healed);
    }
    [Fact]
    public async Task Firebird_RscWeakening_NoImpulse_NoAfterburn()
    {
        // RSC port (docs/RSC_PORT_SPEC.md §4.6): firebird m3's damage.fixed 680 per tick (W/flamethrower.json:651) × W(d),
        // weakening 5 → 30 m with floor 0.5 (W/flamethrower.json:654-656; SD:69-71): full inside 5 m,
        // W(17.5) = 0.5 + (30 − 17.5) × 0.5 / 25 = 0.75, inside the cone's 25 m range (SD:75). No push and no afterburn (RSC's
        // loop is dead, FlamethrowerWeaponHandler.kt:68,85-87; O-W10 "none", O-R3). The temperature is RSC's constant 0.7.
        Seed("fire", "firebird", 3);
        var near = Assert.Single((await Hit("fire", "firebird", level: 3)).Damaged);
        Assert.Equal(680.0, near.Damage, 6); Assert.Equal(0, near.Impulse);
        _clock.AdvanceMilliseconds(500);
        var far = Assert.Single((await Hit("fire", "firebird", distance: 17.5, level: 3)).Damaged);
        Assert.Equal(510.0, far.Damage, 6); // 680 × 0.75
        Assert.Equal(0.7, _combat.TryGetCombatant("victim")!.Temperature);
        _clock.AdvanceMilliseconds(250);
        Assert.Empty(_combat.TickClocks().Burns);
        _clock.AdvanceSeconds(1);
        Assert.Empty(_combat.TickClocks().Burns);
    }
    [Fact]
    public async Task Overdrive_RequiresCharge_AppliesFourEffects_AndCannotDoubleActivate()
    {
        _combat.TickClocks();
        Assert.False(_combat.TryActivateOverdrive("b", "victim"));
        _clock.AdvanceSeconds(99);
        _combat.TickClocks();
        Assert.False(_combat.TryActivateOverdrive("b", "victim"));
        _clock.AdvanceSeconds(1);
        // The victim is frozen just before it uses the overdrive (RSC's first tick: −0.8, × 0.3, FreezeWeaponHandler.kt:74-77).
        Seed("ice", "freeze");
        await Hit("ice", "freeze");
        _combat.TakeTemperatureEvents();
        Assert.True(_combat.TryActivateOverdrive("b", "victim"));
        foreach (var id in new[] { EffectIds.RepairKit, EffectIds.DoubleDamage, EffectIds.DoubleArmor, EffectIds.Nitro })
            Assert.True(_combat.HasEffect("victim", id));
        Assert.False(_combat.TryActivateOverdrive("b", "victim"));
        Assert.Equal(0, Assert.Single(_combat.TakeOverdriveUpdates()).Charge);
        // The overdrive grants a repair kit among its four effects, and a repair kit stops freezing and burning (owner request of
        // 2026-11-05, which replaces O13 / C-09's "the overdrive no longer cleanses").
        Assert.Contains(_combat.TakeTemperatureEvents(), e => e.PlayerId == "victim");
        var thermal = Assert.Single(_combat.SnapshotBattle("b", ["victim"]));
        Assert.Equal((0.0, 1.0), (thermal.Temperature, thermal.SlowFactor ?? 1.0));
    }

    // ── the charge outlives a death (owner request of 2026-10-14: "it must not reset on death") ─────────────────────────────

    private static readonly SpawnPoint RespawnPoint = new(new(0, 0, 0), 0);

    /// <summary>
    /// The victim's death, then its whole respawn sequence up to an active tank again (3 000 + 4 000 ms, then the server's
    /// activation 3 000 ms later).
    /// </summary>
    private void DieAndComeBack()
    {
        Assert.NotNull(_combat.SelfDestruct("victim"));
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        var respawn = Assert.Single(_combat.TickRespawns((_, _) => RespawnPoint).Respawns);
        _clock.AdvanceMilliseconds(CombatService.ActivationDelayMs);
        Assert.Equal(respawn.State.Incarnation, Assert.Single(_combat.TickRespawns((_, _) => RespawnPoint).Activations).Payload.Incarnation);
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf("b", "victim"));
    }

    [Fact]
    public void Overdrive_AFullChargeSurvivesADeath_AndIsUsableAgainAfterTheRespawn()
    {
        _combat.TickClocks();
        _clock.AdvanceSeconds(100);
        _combat.TickClocks();
        Assert.Contains(_combat.TakeOverdriveUpdates(), u => u.PlayerId == "victim" && u.Charge >= 1);

        Assert.NotNull(_combat.SelfDestruct("victim"));
        _combat.TickClocks();
        // The death says nothing about the meter: no zero is sent, so the HUD keeps its charge.
        Assert.DoesNotContain(_combat.TakeOverdriveUpdates(), u => u.PlayerId == "victim");
        Assert.False(_combat.TryActivateOverdrive("b", "victim")); // a dead tank cannot use it

        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        var respawn = Assert.Single(_combat.TickRespawns((_, _) => RespawnPoint).Respawns);
        _clock.AdvanceMilliseconds(CombatService.ActivationDelayMs);
        Assert.Equal(respawn.State.Incarnation, Assert.Single(_combat.TickRespawns((_, _) => RespawnPoint).Activations).Payload.Incarnation);
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf("b", "victim"));
        Assert.DoesNotContain(_combat.TakeOverdriveUpdates(), u => u.PlayerId == "victim" && u.Charge == 0);

        Assert.True(_combat.TryActivateOverdrive("b", "victim")); // still full: nothing was lost
        Assert.Equal(0, Assert.Single(_combat.TakeOverdriveUpdates()).Charge); // and now it is spent
    }

    [Fact]
    public void Overdrive_APartialChargeKeepsGrowingFromWhereItWas_AndDeadTimeDoesNotCount()
    {
        _combat.TickClocks();
        _clock.AdvanceSeconds(60);
        _combat.TickClocks();                // 60 % charged
        _combat.TakeOverdriveUpdates();

        DieAndComeBack();                    // a long time of death, respawn and activation in between: none of it counts
        _combat.TickClocks();
        Assert.DoesNotContain(_combat.TakeOverdriveUpdates(), u => u.Charge == 0);

        _clock.AdvanceSeconds(39);
        _combat.TickClocks();
        Assert.False(_combat.TryActivateOverdrive("b", "victim"));   // 60 + 39 = 99 %
        _clock.AdvanceSeconds(1);
        Assert.True(_combat.TryActivateOverdrive("b", "victim"));    // 60 + 40 = 100 %
    }

    [Fact]
    public void Overdrive_SeveralDeathsInARow_NeverCostTheCharge()
    {
        _combat.TickClocks();
        _clock.AdvanceSeconds(100);
        _combat.TickClocks();
        for (var life = 0; life < 3; life++)
        {
            DieAndComeBack();
            _combat.TickClocks();
        }

        Assert.DoesNotContain(_combat.TakeOverdriveUpdates(), u => u.Charge == 0);
        Assert.True(_combat.TryActivateOverdrive("b", "victim"));
    }

    [Fact]
    public void Overdrive_ARoundRestartStillStartsEveryMeterFromEmpty()
    {
        _combat.TickClocks();
        _clock.AdvanceSeconds(100);
        _combat.TickClocks();
        _combat.TakeOverdriveUpdates();
        _combat.FinishBattle("b");
        _combat.RestartBattle("b");
        Assert.Contains(_combat.TakeOverdriveUpdates(), u => u.PlayerId == "victim" && u.Charge == 0);
    }

    [Fact]
    public void Overdrive_CannotBeUsedDeadOrAfterTheRoundEnded_AndLeavingDropsUpdates()
    {
        _combat.TickClocks();
        _clock.AdvanceSeconds(100);
        _combat.TickClocks();
        Assert.NotNull(_combat.SelfDestruct("victim"));
        Assert.False(_combat.TryActivateOverdrive("b", "victim"));
        Seed("other", "smoky");
        _combat.TickClocks();
        _clock.AdvanceSeconds(100);
        _combat.TickClocks();
        _combat.FinishBattle("b");
        Assert.False(_combat.TryActivateOverdrive("b", "other"));
        _combat.ForgetBattle("b");
        Assert.Empty(_combat.TakeOverdriveUpdates());
    }

    [Fact]
    public async Task IsidaHeal_AndAFreezeOnATeammate_PublishNoExtinguish()
    {
        // Update 515 (2018-06-23): "Isida - removed ability to unfreeze and deflame tanks". The isida used to publish the burn of a
        // teammate's vulcan as put out; now its tick on the burning ally (here at full health: nothing to heal either) changes
        // nothing and publishes nothing, and the vulcan's burn flag stays up. The freeze's same-team cleanse went with r9 (owner
        // decision of 2026-10-18): with friendly fire off RSC's freeze skips a teammate whole (FreezeWeaponHandler.kt:68), so its
        // tick on the burning teammate publishes nothing either.
        Seed("vulcan", "vulcan"); Seed("ice", "freeze"); Seed("heal", "isida");
        Assert.True(_combat.SetBurning("vulcan", true));
        _combat.TakeTemperatureEvents(); // the burn flag going up

        var heal = await Hit("heal", "isida", "vulcan", ally: true);

        Assert.Empty(heal.Healed); // full health
        Assert.Empty(_combat.TakeTemperatureEvents());
        Assert.True(Assert.Single(_combat.SnapshotBattle("b", ["vulcan"])).Burning);

        var freeze = await Hit("ice", "freeze", "vulcan", ally: true);
        Assert.Empty(freeze.Damaged);
        Assert.Empty(_combat.TakeTemperatureEvents());
        Assert.True(Assert.Single(_combat.SnapshotBattle("b", ["vulcan"])).Burning);

        _clock.AdvanceMilliseconds(500);
        await Hit("ice", "freeze");
        var snapshot = Assert.Single(_combat.SnapshotBattle("b", ["victim"]));
        Assert.Equal((-0.8, 0.3), (snapshot.Temperature, snapshot.SlowFactor ?? 1.0)); // RSC's first tick (FreezeWeaponHandler.kt:74-77)
        Assert.False(snapshot.Burning);
    }

    private sealed class Loadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken ct)
            => Task.FromResult(new CombatLoadout("smoky", 0, "titan", 0, 10000));
    }
}
