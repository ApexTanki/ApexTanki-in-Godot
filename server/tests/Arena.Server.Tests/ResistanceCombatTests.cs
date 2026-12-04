using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Protection modules in combat (protection modules design notes): a hit from a covered source is
/// multiplied by <c>max(1 − r/100, 0.2)</c> (RSC K/battles/DamageProcessor.kt:48-66) before the supplies, a self-hit included;
/// a hit from another source is not; the vulcan's self-burn is not a hit; a battle with Protection off ignores the modules.
/// Rolls are the maximum of each range, as in <see cref="CombatMultiplierTests"/>.
/// </summary>
public sealed class ResistanceCombatTests
{
    private const string Battle = "battle";
    private const string Shooter = "shooter";
    private const string Victim = "victim";
    private static readonly Vector3Dto Origin = new(0, 0, 0);
    private readonly FakeTimeProvider _clock = new();
    private readonly CombatService _combat;

    public ResistanceCombatTests()
        => _combat = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);

    [Theory]
    [InlineData("module_dolphin:4", 165.0)]                   // smoky m0 330 × (1 − 0.50)
    [InlineData("module_dolphin:0", 297.0)]                   // × (1 − 0.10)
    [InlineData("module_dolphin:3", 214.5)]                   // × (1 − 0.35)
    [InlineData("module_fox:4,module_falcon:4", 330.0)]       // nothing against smoky
    [InlineData(null, 330.0)]
    public async Task ASmokyHit_IsReducedOnlyByAModuleAgainstSmoky(string? modules, double expected)
    {
        SeedVictim(modules);
        Seed(Shooter, "smoky");

        var damage = Assert.Single((await Hit("smoky", [Target(Victim)])).Damaged);

        Assert.Equal(expected, damage.Damage, 6);
        Assert.Equal(5_000 - expected, damage.Health, 6);
    }

    [Fact]
    public async Task TheModule_ComesBeforeDoubleArmourAndDoubleDamage()
    {
        SeedVictim("module_dolphin:4");
        Seed(Shooter, "smoky");
        Assert.True(_combat.ApplyDropEffect(Battle, Victim, EffectIds.DoubleArmor));
        Assert.True(_combat.ApplyDropEffect(Battle, Shooter, EffectIds.DoubleDamage));

        var damage = Assert.Single((await Hit("smoky", [Target(Victim)])).Damaged);

        Assert.Equal(330.0 * 0.5 / 2 * 2, damage.Damage, 6);
    }

    [Fact]
    public void AMine_IsReducedBySpider()
    {
        SeedVictim("module_spider:4");
        Seed(Shooter, "smoky");

        Assert.Equal(900.0, _combat.ApplyMineDamage(Battle, Shooter, Victim, Origin)!.Damage.Damage); // 1 800 × 0.5
    }

    [Fact]
    public async Task ThundersSplash_OnTheShooterItself_IsReducedByItsOwnGrizzly()
    {
        Seed(Shooter, "thunder", "module_grizzly:4");

        var self = Assert.Single((await Hit("thunder", [Target(Shooter)])).Damaged);

        Assert.Equal(510.0 * 0.5, self.Damage, 6);   // thunder m0 510 (W/thunder.json:64) × 0.5
    }

    [Fact]
    public async Task AnIsidaTick_IsReducedByOcelot()
    {
        SeedVictim("module_ocelot:2");
        Seed(Shooter, "isida");

        var tick = await Hit("isida", [Target(Victim)], tickPeriod: CombatService.StreamTickPeriodMs);

        Assert.Equal(120.0 * 0.75, Assert.Single(tick.Damaged).Damage, 6); // damage.fixed 120 × (1 − 0.25)
    }

    [Fact]
    public void TheVulcansSelfBurn_IsNotAHit_AndShark_DoesNotReduceIt()
    {
        Seed(Shooter, "vulcan", "module_shark:4");
        Assert.True(_combat.SetBurning(Shooter, true));

        Assert.Equal(CombatService.BurnDamagePerTick, Assert.Single(_combat.TickBurns()).Damage.Damage);
    }

    [Fact]
    public void TheFactor_LetsAtLeastTwentyPerCentThrough()
    {
        Assert.Equal(0.5, CombatResistance.Factor(50), 9);
        Assert.Equal(0.2, CombatResistance.Factor(95), 9);
        Assert.Equal(1.0, CombatResistance.Factor(0), 9);
    }

    [Fact]
    public void TheLoadoutString_KeepsSlotOrder_SkipsUnownedAndUnknown_AndMapsSources()
    {
        var levels = new Dictionary<string, int> { ["module_fox"] = 2, ["module_spider"] = 4 };
        var encoded = CombatResistance.Encode(["module_fox", null, "module_spider", "smoky", "module_lion"],
            id => levels.TryGetValue(id, out var level) ? level : null);

        Assert.Equal("module_fox:2,module_spider:4", encoded);
        Assert.Equal(new Dictionary<string, double> { ["firebird"] = 25, ["mine"] = 50 }, CombatResistance.PercentsBySource(encoded));
        Assert.Null(CombatResistance.Encode([null, null, null], _ => 0));
        Assert.Empty(CombatResistance.PercentsBySource("garbage,module_fox:x"));
    }

    [Fact]
    public async Task ABattleWithProtectionOff_ReadsTheLoadoutWithoutModules()
    {
        _combat.ProtectionEnabledFor = _ => false;
        Seed(Shooter, "smoky");

        var snapshot = await _combat.EnsureCombatantAsync(Battle, Victim, CancellationToken.None); // Loadouts gives Dolphin M4
        Assert.NotNull(snapshot);
        Assert.Null(_combat.TryGetLoadout(Victim, Battle)!.Resistances);

        var damage = Assert.Single((await Hit("smoky", [Target(Victim)])).Damaged);
        Assert.Equal(330.0, damage.Damage, 6);
    }

    [Fact]
    public async Task ABattleWithProtectionOn_ReadsTheModules()
    {
        _combat.ProtectionEnabledFor = _ => true;
        Seed(Shooter, "smoky");

        await _combat.EnsureCombatantAsync(Battle, Victim, CancellationToken.None);

        Assert.Equal(165.0, Assert.Single((await Hit("smoky", [Target(Victim)])).Damaged).Damage, 6);
        Assert.Equal("module_dolphin:4", _combat.TryGetLoadout(Victim, Battle)!.ToWire().Resistances);
    }

    [Fact]
    public void ForProtection_DropsTheModulesOnlyWhenOff()
    {
        var loadout = new CombatLoadout("smoky", 0, "titan", 0, 5_000, Resistances: "module_fox:1");
        Assert.Same(loadout, loadout.ForProtection(true));
        Assert.Null(loadout.ForProtection(false).Resistances);
        Assert.False(loadout.SameEquipmentAs(loadout with { Resistances = "module_fox:2" }));
    }

    private void SeedVictim(string? modules) => Seed(Victim, "smoky", modules);

    private void Seed(string playerId, string turretId, string? modules = null)
        => _combat.SeedCombatant(Battle, playerId, new CombatLoadout(turretId, 0, "titan", 0, 5_000, Resistances: modules));

    private static CombatHitTarget Target(string playerId, double distance = 1, bool sameTeam = false)
        => new(playerId, Origin, distance, 0, sameTeam);

    private Task<CombatHitResult> Hit(string turretId, CombatHitTarget[] targets, int? tickPeriod = null)
        => _combat.ResolveHitAsync(new CombatHitRequest(Battle, Shooter, turretId, 0, targets, tickPeriod), CancellationToken.None);

    private sealed class Loadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(new CombatLoadout("smoky", 0, "titan", 0, 5_000, Resistances: "module_dolphin:4"));
    }
}
