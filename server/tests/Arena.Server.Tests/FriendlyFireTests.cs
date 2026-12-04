using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// BATTLE_SPEC.md §8.5 — the battle's friendly-fire setting in <see cref="CombatService"/>: with it off (the reference
/// default) a teammate takes no damage from a battle.hit, splash included, while the shooter's own tank still does
/// (server-main/.../battles/TankKillModel.java:60-63; RSC K/battles/DamageProcessor.kt:70-75); with it on a teammate is
/// damaged, and killing them gives the victim a death but the killer no kill and no score (TankKillModel.java:252-257).
/// Isida's heal on an ally is not damage. RSC port (WC-3): RSC's gate drops the damage only, so a teammate struck by smoky,
/// twins, ricochet, railgun, shaft or a thunder splash is still pushed — a <c>battle.damaged</c> with damage 0 and its health as
/// it was; the streams, isida, hammer, vulcan and the striker still leave it alone.
/// </summary>
public sealed class FriendlyFireTests : IDisposable
{
    private const string BattleId = "b-ff";
    private const string Shooter = "p-shooter";
    private const string Mate = "p-mate";
    private const string Enemy = "p-enemy";

    private static readonly Vector3Dto Origin = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto Direction = new(0.0, 0.0, -1.0);
    private static readonly Vector3Dto Point = new(3.0, 1.0, 0.0);

    private readonly FakeTimeProvider _clock = new();
    private readonly Loadouts _loadouts = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly CombatService _combat;

    public FriendlyFireTests()
    {
        // Rolls pinned to the maximum: smoky m0 deals 330 (damage.range.to, W/smoky.json:54, via GarageCatalog); the crit roll
        // pinned with it never crits (CombatService's critRoll default).
        _combat = new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock, damageRoll: (_, max) => max);
    }

    private CancellationToken Ct => _timeout.Token;

    public void Dispose() => _timeout.Dispose();

    [Fact]
    public async Task FriendlyFireOff_ATeammateIsPushedButTakesNoDamage_AndAnEnemyInTheSameHitIsDamaged()
    {
        // RSC's gate drops the DAMAGE only (K/battles/DamageProcessor.kt:70-75) and every client pushes the struck teammate
        // (AS/alternativa/tanks/models/weapon/smoky/Tujepeku.as:80-81): damage 0, the health as it was, and an enemy's push —
        // physics.impactForce 1.75 × 1 650 N·s × W(5 m) = 1 (W/smoky.json:57,65).
        await _combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct);

        var result = await HitAsync(friendlyFire: false, Target(Mate, sameTeam: true), Target(Enemy, sameTeam: false));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal([Mate, Enemy], result.Damaged.Select(d => d.PlayerId));
        var mate = result.Damaged[0];
        Assert.Equal(0.0, mate.Damage);
        Assert.Equal(420.0, mate.Health);
        Assert.Equal(2887.5, mate.Impulse, 6);
        Assert.Equal(330.0, result.Damaged[1].Damage, 6);
        Assert.Equal(420.0, _combat.TryGetCombatant(Mate)!.Health);
        Assert.Empty(result.Killed);
    }

    [Fact]
    public async Task FriendlyFireOff_ASmokyTeammateHit_ConsumesTheCritMemory()
    {
        // RSC rolls the crit before the damage processor drops a teammate's damage (K/battles/weapons/SmokyWeaponHandler.kt:44-56,
        // K/battles/DamageProcessor.kt:70-75): the push on a teammate can be the critical one, and the next hit then cannot be.
        var combat = new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock,
            damageRoll: (_, max) => max, critRoll: () => 0.0);
        await combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct);
        var mate = Assert.Single((await combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "smoky", 0, [Target(Mate, sameTeam: true)], null), Ct)).Damaged);
        _clock.AdvanceMilliseconds(1848); // smoky m0 reload (SD:662)
        await combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct);
        var enemy = Assert.Single((await combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "smoky", 0, [Target(Enemy, sameTeam: false)], null), Ct)).Damaged);

        Assert.Equal(0.0, mate.Damage);
        Assert.True(mate.Critical);
        Assert.False(enemy.Critical);
        Assert.Equal(330.0, enemy.Damage, 6);
    }

    [Fact]
    public async Task FriendlyFireOff_AFriendlyThunderSplash_PushesTheTeammateAtItsCentre()
    {
        // A shell that ended on the map at the barrel origin (d_shot 0, W = 1); the teammate 6 m from it is pushed at its centre
        // (O/buzoduhe/Lyfiqok.as:64-85) by 3.3858 (SD:251) × S(6) = 0.625 (SD:251-254) × 1 650, and takes nothing.
        _loadouts.Set(Shooter, new CombatLoadout("thunder", 0, "titan", 0, 420.0));
        await _combat.TryShootAsync(BattleId, Shooter, "thunder", 0, Origin, Direction, Ct);

        var result = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "thunder", 0,
            [new CombatHitTarget(Mate, Point, 6.0, 0, true, Centre: new Vector3Dto(6.0, 1.0, 0.0))], null,
            FriendlyFire: false, EndedOnMap: true, StaticPoint: Origin), Ct);

        var mate = Assert.Single(result.Damaged);
        Assert.Equal(0.0, mate.Damage);
        Assert.Equal(420.0, mate.Health);
        Assert.Equal(3491.60625, mate.Impulse, 6);
        Assert.True(mate.AtCentre);
    }

    [Fact]
    public async Task FriendlyFireOff_ARailgunLine_PushesTheTeammateAndCountsItForThePierce()
    {
        // railgun m0 (W/railgun.json:58-59,65; SD:372): the teammate in front is pushed 3.6958 × 1 650 and takes nothing; the
        // enemy behind it was pierced through one body (O/zoniseg/Gyly.as:182-196) — 810 × 0.3536 and 6 098.07 × 0.3536.
        _loadouts.Set(Shooter, new CombatLoadout("railgun", 0, "titan", 0, 420.0));
        _loadouts.Set(Enemy, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await _combat.TryShootAsync(BattleId, Shooter, "railgun", 0, Origin, Direction, Ct);

        var result = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "railgun", 0,
            [new CombatHitTarget(Mate, Point, 5.0, 0, true), new CombatHitTarget(Enemy, Point, 9.0, 1, false)], null,
            FriendlyFire: false), Ct);

        Assert.Equal([Mate, Enemy], result.Damaged.Select(d => d.PlayerId));
        Assert.Equal(0.0, result.Damaged[0].Damage);
        Assert.Equal(6098.07, result.Damaged[0].Impulse, 6);
        Assert.Equal(286.416, result.Damaged[1].Damage, 6);
        Assert.Equal(2156.277552, result.Damaged[1].Impulse, 6);
    }

    [Fact]
    public async Task FriendlyFireOff_StreamsIsidaHammerAndVulcan_StillLeaveATeammateAlone()
    {
        // RSC's stream handlers skip a teammate whole (K/battles/weapons/FlamethrowerWeaponHandler.kt:40-41) and isida heals it;
        // hammer and vulcan keep their rules (decision 1, D3): no battle.damaged at all for a teammate.
        const string firebird = "p-firebird";
        const string hammer = "p-hammer";
        const string vulcan = "p-vulcan";
        const string isida = "p-isida";
        _loadouts.Set(firebird, new CombatLoadout("firebird", 0, "titan", 0, 420.0));
        _loadouts.Set(hammer, new CombatLoadout("hammer", 0, "titan", 0, 420.0));
        _loadouts.Set(vulcan, new CombatLoadout("vulcan", 0, "titan", 0, 420.0));
        _loadouts.Set(isida, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        await _combat.EnsureCombatantAsync(BattleId, Mate, Ct);
        _combat.SetHealthForTests(BattleId, Mate, 300.0);

        var fire = await ShootAndHitAsync(firebird, "firebird", CombatService.StreamTickPeriodMs);
        var temperatures = _combat.TakeTemperatureEvents();
        var blow = await ShootAndHitAsync(hammer, "hammer", null);
        var spin = await ShootAndHitAsync(vulcan, "vulcan", CombatService.VulcanTickPeriodMs);
        var heal = await ShootAndHitAsync(isida, "isida", CombatService.StreamTickPeriodMs);

        Assert.All(new[] { fire, blow, spin, heal }, result => Assert.True(result.IsSuccess, result.ErrorCode));
        Assert.All(new[] { fire, blow, spin, heal }, result => Assert.Empty(result.Damaged));
        Assert.DoesNotContain(temperatures, e => e.PlayerId == Mate);
        Assert.Equal(60.0, Assert.Single(heal.Healed).Amount, 6); // isida m0 damage.heal.fixed (W/isida.json:68)
        Assert.Equal(360.0, _combat.TryGetCombatant(Mate)!.Health, 6);
    }

    [Fact]
    public async Task FriendlyFireOff_AStrikerRocket_StillLeavesATeammateAlone_DirectOrSplash()
    {
        // The striker keeps its rules (decision 1, D3): no battle.damaged for a teammate, neither the rocket's direct target nor
        // a splash victim 3 m from the burst; the enemy the same rocket struck is still damaged. One shooter per rocket, each
        // with its reload clock fresh.
        const string direct = "p-striker-direct";
        const string splash = "p-striker-splash";
        _loadouts.Set(direct, new CombatLoadout("striker", 0, "titan", 0, 420.0));
        _loadouts.Set(splash, new CombatLoadout("striker", 0, "titan", 0, 420.0));
        _loadouts.Set(Enemy, new CombatLoadout("smoky", 0, "titan", 0, 4200.0));
        await _combat.EnsureCombatantAsync(BattleId, Mate, Ct);
        await _combat.EnsureCombatantAsync(BattleId, Enemy, Ct);

        Assert.True((await _combat.TryShootAsync(BattleId, direct, "striker", 0, Origin, Direction, Ct, rocketId: 1)).IsSuccess);
        var onMate = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, direct, "striker", 0,
            [Target(Mate, sameTeam: true)], null, FriendlyFire: false, RequireShot: true, RocketId: 1), Ct);
        Assert.True((await _combat.TryShootAsync(BattleId, splash, "striker", 0, Origin, Direction, Ct, rocketId: 1)).IsSuccess);
        var nearMate = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, splash, "striker", 0,
            [Target(Enemy, sameTeam: false), new CombatHitTarget(Mate, Point, 3.0, 0, true)], null, FriendlyFire: false,
            RequireShot: true, RocketId: 1), Ct);

        Assert.True(onMate.IsSuccess, onMate.ErrorCode);
        Assert.Empty(onMate.Damaged);
        Assert.True(nearMate.IsSuccess, nearMate.ErrorCode);
        Assert.Equal(Enemy, Assert.Single(nearMate.Damaged).PlayerId);
        Assert.Equal(420.0, _combat.TryGetCombatant(Mate)!.Health);
    }

    [Fact]
    public async Task FriendlyFireOff_TheShootersOwnTankStillTakesDamage()
    {
        // `controller != damager` (TankKillModel.java:60): a ricochet into one's own tank is not friendly fire.
        await _combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct);

        var result = await HitAsync(friendlyFire: false, Target(Shooter, sameTeam: true));

        Assert.Equal(Shooter, Assert.Single(result.Damaged).PlayerId);
    }

    [Fact]
    public async Task FriendlyFireOn_ATeammateIsDamaged_AndKillingThemScoresNothing()
    {
        _loadouts.Set(Mate, new CombatLoadout("smoky", 0, "wasp", 0, 200.0)); // one 330 hit empties it
        await _combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct);

        var result = await HitAsync(friendlyFire: true, Target(Mate, sameTeam: true));

        var kill = Assert.Single(result.Killed);
        Assert.Equal(Mate, kill.VictimId);
        Assert.Equal(Shooter, kill.KillerId); // still named, as the reference's kill_tank names the killer
        var shooter = _combat.GetCounters(Shooter, BattleId);
        Assert.Equal(0, shooter.Kills);
        Assert.Equal(0, shooter.Score);
        Assert.Equal(1, _combat.GetCounters(Mate, BattleId).Deaths);
    }

    [Fact]
    public async Task FriendlyFireOn_AnEnemyKillStillScores()
    {
        _loadouts.Set(Enemy, new CombatLoadout("smoky", 0, "wasp", 0, 200.0));
        await _combat.TryShootAsync(BattleId, Shooter, "smoky", 0, Origin, Direction, Ct);

        var result = await HitAsync(friendlyFire: true, Target(Enemy, sameTeam: false));

        var shooter = _combat.GetCounters(Shooter, BattleId);
        Assert.Equal(1, shooter.Kills);
        // The kill's points are the hub's 2015 split (docs/EXPERIENCE_2015.md §3): this layer marks the kill credited.
        Assert.True(Assert.Single(result.Killed).Credited);
    }

    [Fact]
    public async Task IsidaHealsAnAlly_WhateverTheFriendlyFireSetting()
    {
        _loadouts.Set(Shooter, new CombatLoadout("isida", 0, "titan", 0, 420.0));
        await _combat.TryShootAsync(BattleId, Enemy, "smoky", 0, Origin, Direction, Ct);
        await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Enemy, "smoky", 0, [Target(Mate, sameTeam: false)], null), Ct);
        await _combat.TryShootAsync(BattleId, Shooter, "isida", 0, Origin, Direction, Ct);

        var result = await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "isida", 0,
            [Target(Mate, sameTeam: true)], CombatService.StreamTickPeriodMs, FriendlyFire: false), Ct);

        Assert.Empty(result.Damaged);
        Assert.Equal(Mate, Assert.Single(result.Healed).PlayerId);
    }

    private Task<CombatHitResult> HitAsync(bool friendlyFire, params CombatHitTarget[] targets)
        => _combat.ResolveHitAsync(new CombatHitRequest(BattleId, Shooter, "smoky", 0, targets, null, friendlyFire), Ct);

    /// <summary>One press or shot of <paramref name="shooterId"/>'s <paramref name="turretId"/> and its hit on the teammate, friendly fire off.</summary>
    private async Task<CombatHitResult> ShootAndHitAsync(string shooterId, string turretId, int? tickPeriodMs)
    {
        await _combat.TryShootAsync(BattleId, shooterId, turretId, 0, Origin, Direction, Ct);
        return await _combat.ResolveHitAsync(new CombatHitRequest(BattleId, shooterId, turretId, 0,
            [Target(Mate, sameTeam: true)], tickPeriodMs, FriendlyFire: false), Ct);
    }

    private static CombatHitTarget Target(string playerId, bool sameTeam) => new(playerId, Point, 5.0, 0, sameTeam);

    /// <summary>In-memory loadouts: smoky on a 420 HP titan unless a test sets otherwise.</summary>
    private sealed class Loadouts : ICombatLoadoutSource
    {
        private static readonly CombatLoadout Default = new("smoky", 0, "titan", 0, 420.0);
        private readonly Dictionary<string, CombatLoadout> _byPlayer = new(StringComparer.Ordinal);

        public void Set(string playerId, CombatLoadout loadout) => _byPlayer[playerId] = loadout;

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(_byPlayer.TryGetValue(playerId, out var loadout) ? loadout : Default);
    }
}
