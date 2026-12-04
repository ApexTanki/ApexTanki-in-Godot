using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild (docs/SUPPLIES_SPEC.md §1.4): the supply half of the damage formula, TankKillModel.java:112-120 —
/// the victim's double armour halves the damage, the damager's double damage doubles it (<c>considerDD</c> true for every
/// weapon, thunder's splash included; false for a mine); isida's ally heal and lifesteal use the value before them
/// (IsidaModel.java:105-107); the vulcan's self-burn bypasses them (VulcanModel.java:64-84). The multiplied value is what is
/// subtracted and reported. Rolls are the maximum of each range (a fixed damage roll).
/// </summary>
public sealed class CombatMultiplierTests
{
    private const string Battle = "battle";
    private const string Shooter = "shooter";
    private const string Victim = "victim";
    private static readonly Vector3Dto Origin = new(0, 0, 0);
    private readonly FakeTimeProvider _clock = new();
    private readonly CombatService _combat;

    public CombatMultiplierTests()
    {
        _combat = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        _combat.SeedCombatant(Battle, Victim, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
    }

    [Theory]
    [InlineData(false, false, 330.0)]  // smoky m0 damage.range.to (W/smoky.json:54)
    [InlineData(true, false, 165.0)]   // victim's double armour: ÷ 2
    [InlineData(false, true, 660.0)]   // shooter's double damage: × 2
    [InlineData(true, true, 330.0)]    // both: × 1
    public async Task AWeaponHit_IsHalvedByArmour_AndDoubledByDoubleDamage(bool armour, bool doubleDamage, double expected)
    {
        Seed("smoky");
        if (armour) Assert.True(_combat.ApplyDropEffect(Battle, Victim, EffectIds.DoubleArmor));
        if (doubleDamage) Assert.True(_combat.ApplyDropEffect(Battle, Shooter, EffectIds.DoubleDamage));

        var damage = Assert.Single((await Hit("smoky", [Target(Victim)])).Damaged);

        Assert.Equal(expected, damage.Damage);                    // what is reported…
        Assert.Equal(5_000 - expected, damage.Health);            // …is what is subtracted
    }

    [Fact]
    public async Task ThundersSplash_GoesThroughTheMultipliersToo()
    {
        Seed("thunder");
        const string Splashed = "splashed";
        _combat.SeedCombatant(Battle, Splashed, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
        Assert.True(_combat.ApplyDropEffect(Battle, Shooter, EffectIds.DoubleDamage));
        Assert.True(_combat.ApplyDropEffect(Battle, Splashed, EffectIds.DoubleArmor));

        var result = await Hit("thunder", [Target(Victim), Target(Splashed, distance: 3)]);

        Assert.Equal(1020.0, result.Damaged.Single(d => d.PlayerId == Victim).Damage);   // 510 × 2 (thunder m0 damage.range.to, W/thunder.json:64)
        // Splash 3 m from the explosion: its own 510 roll × S(3), on RSC's single line from 100 % at the centre to 25 % at 12 m
        // (SD:252-254): S(3) = 0.25 + 0.75 · 9 / 12 = 0.8125 (O/buzoduhe/Luvidiki.as:31-50, docs/RSC_PORT_SPEC.md §4.5;
        // W(d_shot) = 1 with no recorded shot), then × 2 ÷ 2.
        Assert.Equal(510.0 * 0.8125, result.Damaged.Single(d => d.PlayerId == Splashed).Damage, 6);
    }

    [Fact]
    public async Task IsidasTick_IsDoubledByDoubleDamage_ItsAllyHealIsNot_AndItSelfHealsTheRscShare()
    {
        // RSC isida M0 (owner decisions of 2026-10-18: RSC numbers, data heal and data self-heal kept): an enemy tick deals
        // damage.fixed 120 (W/isida.json:64), doubled by the shooter's double damage; the wounded healer gets back
        // ISIS_SELF_HEALING_PERCENT 35.97 % (W/isida.json:40) of the PRE-multiplier 120 — RSC passes damage.damage to both calls
        // (K/battles/weapons/IsidaWeaponHandler.kt:60-61) — so 43.164; the ally heal damage.heal.fixed 60 (W/isida.json:68) never
        // doubles.
        Seed("isida");
        const string Ally = "ally";
        _combat.SeedCombatant(Battle, Ally, new CombatLoadout("smoky", 0, "titan", 0, 5_000));
        Assert.True(_combat.ApplyDropEffect(Battle, Shooter, EffectIds.DoubleDamage));
        // The shooter and the ally are hurt first (a mine of the victim's, which never doubles).
        _combat.ApplyMineDamage(Battle, Victim, Shooter, Origin);
        _combat.ApplyMineDamage(Battle, Victim, Ally, Origin);
        var woundedTo = _combat.TryGetCombatant(Shooter)!.Health;
        Assert.True(woundedTo < 5_000);

        var enemyTick = await Hit("isida", [Target(Victim)], tickPeriod: CombatService.StreamTickPeriodMs);
        Assert.Equal(240.0, Assert.Single(enemyTick.Damaged).Damage, 6);  // 120 × 2
        var selfHeal = Assert.Single(enemyTick.Healed);
        Assert.Equal((Shooter, Shooter), (selfHeal.PlayerId, selfHeal.SourcePlayerId));
        Assert.Equal(43.164, selfHeal.Amount, 6);                          // 120 × 35.97 / 100, before the × 2
        Assert.Equal(woundedTo + 43.164, _combat.TryGetCombatant(Shooter)!.Health, 6);

        _clock.AdvanceMilliseconds(CombatService.StreamTickPeriodMs);
        var allyTick = await Hit("isida", [Target(Ally, sameTeam: true)], tickPeriod: CombatService.StreamTickPeriodMs);
        Assert.Equal(60.0, Assert.Single(allyTick.Healed).Amount, 6);     // damage.heal.fixed 60, not doubled
        Assert.Empty(allyTick.Damaged);
    }

    [Fact]
    public async Task ARicochetIntoTheShootersOwnFace_TakesBothOfItsOwnEffects()
    {
        Seed("ricochet");
        Assert.True(_combat.ApplyDropEffect(Battle, Shooter, EffectIds.DoubleDamage));
        Assert.True(_combat.ApplyDropEffect(Battle, Shooter, EffectIds.DoubleArmor));

        var damage = Assert.Single((await Hit("ricochet", [Target(Shooter)])).Damaged);

        Assert.Equal(210.0, damage.Damage, 6); // ricochet m0 damage.range.to 210 (W/ricochet.json:69), ÷ 2 × 2
    }

    [Fact]
    public void TheVulcansSelfBurn_BypassesTheMultipliers()
    {
        Seed("vulcan");
        Assert.True(_combat.ApplyDropEffect(Battle, Shooter, EffectIds.DoubleArmor));
        Assert.True(_combat.SetBurning(Shooter, true));

        var tick = Assert.Single(_combat.TickBurns());

        Assert.Equal(CombatService.BurnDamagePerTick, tick.Damage.Damage);
    }

    [Fact]
    public void AMine_IsHalvedByTheVictimsArmour_ButNeverDoubledByItsOwnersDoubleDamage()
    {
        Seed("smoky");
        Assert.True(_combat.ApplyDropEffect(Battle, Shooter, EffectIds.DoubleDamage));
        Assert.Equal(1_800.0, _combat.ApplyMineDamage(Battle, Shooter, Victim, Origin)!.Damage.Damage); // considerDD = false
        Assert.True(_combat.ApplyDropEffect(Battle, Victim, EffectIds.DoubleArmor));
        var halved = _combat.ApplyMineDamage(Battle, Shooter, Victim, Origin)!.Damage;
        Assert.Equal(900.0, halved.Damage);
        Assert.Equal((0.0, Shooter, Origin), (halved.Impulse, halved.SourcePlayerId, halved.Point));
    }

    private void Seed(string turretId)
        => _combat.SeedCombatant(Battle, Shooter, new CombatLoadout(turretId, 0, "titan", 0, 5_000));

    private static CombatHitTarget Target(string playerId, double distance = 1, bool sameTeam = false)
        => new(playerId, Origin, distance, 0, sameTeam);

    private Task<CombatHitResult> Hit(string turretId, CombatHitTarget[] targets, int? tickPeriod = null)
        => _combat.ResolveHitAsync(new CombatHitRequest(Battle, Shooter, turretId, 0, targets, tickPeriod), CancellationToken.None);

    private sealed class Loadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(new CombatLoadout("smoky", 0, "titan", 0, 5_000));
    }
}
