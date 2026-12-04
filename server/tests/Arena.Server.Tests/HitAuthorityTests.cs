using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Final fix pass (hit authority, <see cref="CombatHitRequest.RequireShot"/>): a <c>battle.hit</c> off the wire is tied to
/// the shots the server accepted. A gun's hit spends one accepted <c>battle.shot</c> — per message for the pierce line and
/// the splash, per victim for the single-victim guns — within <see cref="CombatService.ShotHitWindowMs"/>; a victim listed
/// twice is resolved once; a tick weapon must report its tick period. The reference ties the damage to the fire message
/// and runs the reload anticheat on it (SmokyModel.java:38-57, FireableWeaponAnticheatModel.check).
/// </summary>
public sealed class HitAuthorityTests
{
    private const string BattleId = "b-hit";
    private const string Shooter = "p-shooter";
    private const string Victim = "p-victim";
    private const string Other = "p-other";

    // smoky m0, RSC's damage.range 210–330 (W/smoky.json:53-54; D6), with the roll pinned to its maximum. Distance weakening is 1
    // here: the hit is reported at 5 m, inside the 44.35 m of full damage (W/smoky.json:57).
    private const double SmokyMaxDamage = 330.0;
    private const double Armour = 5_000.0;

    private static readonly Vector3Dto Origin = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto Direction = new(0.0, 0.0, -1.0);
    private static readonly Vector3Dto Point = new(3.0, 1.0, 0.0);

    private readonly FakeTimeProvider _clock = new();
    private readonly Loadouts _loadouts = new();
    private readonly CombatService _combat;

    public HitAuthorityTests()
    {
        _combat = new CombatService(new GarageCatalog(), _loadouts, logger: null, timeProvider: _clock, damageRoll: (_, max) => max);
    }

    [Fact]
    public async Task AWireHit_WithNoAcceptedShot_IsRefusedTooSoonAndDealsNothing()
    {
        var result = await WireHitAsync("smoky", Target(Victim));

        Assert.Equal(ErrorCodes.TooSoon, result.ErrorCode);
        Assert.Equal(Armour, await HealthOfAsync(Victim));
    }

    [Fact]
    public async Task OneShot_PaysForOneHit_AndASecondHitOnTheSameShotIsRefused()
    {
        await ShootAsync("smoky");

        var first = await WireHitAsync("smoky", Target(Victim));
        var second = await WireHitAsync("smoky", Target(Victim));

        Assert.True(first.IsSuccess, first.ErrorCode);
        Assert.Single(first.Damaged);
        Assert.Equal(ErrorCodes.TooSoon, second.ErrorCode);
        Assert.Equal(Armour - SmokyMaxDamage, await HealthOfAsync(Victim));
    }

    [Fact]
    public async Task AVictimListedFourTimes_IsHitOnce()
    {
        await ShootAsync("smoky");

        var result = await WireHitAsync("smoky", Target(Victim), Target(Victim), Target(Victim), Target(Victim));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Single(result.Damaged);
        Assert.Equal(Armour - SmokyMaxDamage, await HealthOfAsync(Victim));
    }

    [Fact]
    public async Task ASingleVictimGun_NamesNoMoreVictimsThanItHasShots()
    {
        await ShootAsync("smoky");

        var result = await WireHitAsync("smoky", Target(Victim), Target(Other, pierceIndex: 1));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(Victim, Assert.Single(result.Damaged).PlayerId);
        Assert.Equal(Armour, await HealthOfAsync(Other));
    }

    [Fact]
    public async Task ARailgunShot_PaysForItsWholePierceLine()
    {
        _loadouts.Set(Shooter, new CombatLoadout("railgun", 0, "titan", 0, Armour));
        await ShootAsync("railgun");

        var result = await WireHitAsync("railgun", Target(Victim), Target(Other, pierceIndex: 1));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal([Victim, Other], result.Damaged.Select(d => d.PlayerId).ToArray());
    }

    [Fact]
    public async Task AShot_OlderThanTheWindow_CanNoLongerBeSpent()
    {
        await ShootAsync("smoky");
        _clock.AdvanceMilliseconds(CombatService.ShotHitWindowMs + 1);

        var result = await WireHitAsync("smoky", Target(Victim));

        Assert.Equal(ErrorCodes.TooSoon, result.ErrorCode);
    }

    // ── which shot a hit spends (CombatService.ShotHitWindowMs; review of 2026-10-03) ────────────────────────────────

    [Fact]
    public async Task ARicochetBounceReport_SpendsNoShot()
    {
        // Ricochet reports every bounce as a map contact with no victim (ricochet_weapon.gd _on_shell_bounced): nothing is
        // spent, so the same shell's later tank contact still has its shot.
        _loadouts.Set(Shooter, new CombatLoadout("ricochet", 0, "titan", 0, Armour));
        await ShootAsync("ricochet");

        var bounce = await WireMissAsync("ricochet");
        var again = await WireMissAsync("ricochet");
        var hit = await WireHitAsync("ricochet", Target(Victim));

        Assert.True(bounce.IsSuccess, bounce.ErrorCode);
        Assert.True(again.IsSuccess, again.ErrorCode);
        Assert.True(hit.IsSuccess, hit.ErrorCode);
        Assert.Single(hit.Damaged);
    }

    [Theory]
    [InlineData("smoky")]
    [InlineData("thunder")]
    [InlineData("railgun")]
    [InlineData("shaft")]
    [InlineData("twins")]
    [InlineData("hammer")]
    public async Task AShotThatEndedOnTheMap_IsSpent_AndCannotPayForALaterHit(string turretId)
    {
        // The hitscan guns and the beams resolve in the frame of their shot, and a twins shell reports once: a map contact
        // is the end of that shot. Left queued (as it was), it was the shot the NEXT hit read.
        _loadouts.Set(Shooter, new CombatLoadout(turretId, 0, "titan", 0, Armour));
        await ShootAsync(turretId);

        var miss = await WireMissAsync(turretId);
        var hit = await WireHitAsync(turretId, Target(Victim));

        Assert.True(miss.IsSuccess, miss.ErrorCode);
        Assert.Equal(ErrorCodes.TooSoon, hit.ErrorCode);
        Assert.Equal(Armour, await HealthOfAsync(Victim));
    }

    [Fact]
    public async Task ASmokyHit_AfterAMissThatReportedNothing_ReadsItsOwnShot_NotTheOneBefore()
    {
        // The miss went into the sky (no battle.hit at all) facing −Z from the origin; the hit is fired a reload later from
        // 10 m to the side, facing +X. The knockback follows the SECOND shot's ray, origin → hit point.
        await ShootAsync("smoky");
        _clock.AdvanceMilliseconds(2000); // past smoky m0's 1 848 ms reload (SD:662)
        var secondOrigin = new Vector3Dto(0.0, 1.0, 10.0);
        Assert.True((await _combat.TryShootAsync(BattleId, Shooter, "smoky", 0, secondOrigin, new Vector3Dto(1.0, 0.0, 0.0),
            CancellationToken.None)).IsSuccess);

        var hit = await WireHitAsync("smoky", new CombatHitTarget(Victim, new Vector3Dto(20.0, 1.0, 10.0), 20.0, 0, SameTeam: false));
        var late = await WireHitAsync("smoky", Target(Victim));

        Assert.Equal(new Vector3Dto(1.0, 0.0, 0.0), Assert.Single(hit.Damaged).Direction);
        Assert.Equal(ErrorCodes.TooSoon, late.ErrorCode); // the older shot went with it: one hit, one shot
    }

    [Fact]
    public async Task AThunderHit_AfterAMiss_MeasuresItsShotDistanceFromItsOwnBarrel()
    {
        // The miss was fired 120 m away (past thunder m0's 113.85 m, SD:247); the direct hit is fired a reload later from 5 m.
        // Read against the first shot's origin the hit sat at the weakening's floor (50 %, SD:248), 255, and not at the full
        // roll of 510 (damage.range.to, W/thunder.json:64) it takes measured from its own barrel.
        _loadouts.Set(Shooter, new CombatLoadout("thunder", 0, "titan", 0, Armour));
        Assert.True(new GarageCatalog().TryGet("thunder", out var thunder));
        var row = thunder.Modifications[0];
        await _combat.TryShootAsync(BattleId, Shooter, "thunder", 0, new Vector3Dto(0.0, 1.0, 120.0), Direction, CancellationToken.None);
        _clock.AdvanceMilliseconds((int)Math.Ceiling(row.Stats["reloadSeconds"] * 1000.0));
        await _combat.TryShootAsync(BattleId, Shooter, "thunder", 0, new Vector3Dto(0.0, 1.0, 5.0), Direction, CancellationToken.None);

        var hit = await WireHitAsync("thunder", new CombatHitTarget(Victim, new Vector3Dto(0.0, 1.0, 0.0), 0.0, 0, SameTeam: false));

        Assert.Equal(1.0, row.Mechanics!.Weakening!.At(5.0));
        Assert.Equal(0.5, row.Mechanics.Weakening.At(120.0));     // what the older shot's barrel would have given
        Assert.Equal(510.0, Assert.Single(hit.Damaged).Damage, 6); // thunder m0 damage.range.to 510, W(5 m) = 1
    }

    [Fact]
    public async Task AShaftQuickHit_AfterAnAimedMiss_IsScoredQuick()
    {
        // A fully aimed shot misses and reports nothing; the quick shot a reload later hits. It read the missed shot's
        // aimed fraction and dealt the full aimed damage (shaft m0 SHAFT_AIMING_MODE_MAX_DAMAGE 1650, W/shaft.json:25, which a
        // fully drained aim reaches) instead of the quick roll 480–540 (W/shaft.json:63-64), pinned at the max. RSC's shaft has
        // no weakening (W/shaft.json:67-69, C3).
        _loadouts.Set(Shooter, new CombatLoadout("shaft", 0, "titan", 0, Armour));
        await _combat.EnsureCombatantAsync(BattleId, Shooter, CancellationToken.None);
        _combat.SetAiming(Shooter, true);
        _clock.AdvanceMilliseconds(4000); // longer than the full drain of 3.93 s (1000 / 254.4, SD:35,37)
        await ShootAsync("shaft");
        _combat.SetAiming(Shooter, false);
        _clock.AdvanceMilliseconds(3600); // past shaft m0's 3 590 ms reload (SD:28)
        var quick = await ShootAsync("shaft");
        Assert.True(quick.IsSuccess, quick.ErrorCode);

        var hit = await WireHitAsync("shaft", Target(Victim));

        Assert.Equal(540.0, Assert.Single(hit.Damaged).Damage, 6);
    }

    [Fact]
    public async Task ATwinsHit_FollowsTheShellsOwnHeading_WhicheverQueuedShotItSpends()
    {
        // Two shells in flight: the first flies −Z into the distance, the second (fired +X) hits first. The hit names its
        // own shell's heading (battle.hit targets[].direction), so the oldest queued shot's direction is not what pushes.
        _loadouts.Set(Shooter, new CombatLoadout("twins", 0, "titan", 0, Armour));
        await ShootAsync("twins");
        _clock.AdvanceMilliseconds(250); // twins m0 reload 250 ms (SD:607)
        var heading = new Vector3Dto(1.0, 0.0, 0.0);
        var second = await _combat.TryShootAsync(BattleId, Shooter, "twins", 0, Origin, heading, CancellationToken.None);
        Assert.True(second.IsSuccess, second.ErrorCode); // both shells are really in flight

        var hit = await WireHitAsync("twins", new CombatHitTarget(Victim, Point, 5.0, 0, SameTeam: false, Direction: heading));

        Assert.Equal(heading, Assert.Single(hit.Damaged).Direction);
    }

    [Fact]
    public async Task AHammerHit_IsPushedAlongTheLatestShot_AsBeforeThePort()
    {
        // Decision D3: hammer's server path is the one it had — `shooter.LastShotDirection`, the latest accepted shot —
        // whatever queued shot the hit spends.
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        Assert.True(new GarageCatalog().TryGet("hammer", out var hammer));
        await ShootAsync("hammer");
        _clock.AdvanceMilliseconds((int)Math.Ceiling(hammer.Modifications[0].Stats["reloadSeconds"] * 1000.0));
        var latest = new Vector3Dto(1.0, 0.0, 0.0);
        await _combat.TryShootAsync(BattleId, Shooter, "hammer", 0, Origin, latest, CancellationToken.None);

        var hit = await WireHitAsync("hammer", Target(Victim));

        Assert.Equal(latest, Assert.Single(hit.Damaged).Direction);
    }

    // ── the hammer's volley: twenty pellets under one shot ───────────────────────────────────────────────────────────

    // hammer M0: 540 for the whole volley and the impact coefficient 3.15 x 1 500 N·s (GarageCatalog.cs, the wiki's Hammer page of
    // 2018-10-15), the roll pinned to its (equal) bounds. Distance weakening is 1 here: the hits are reported at 5 m, inside 40 m.
    private const double HammerVolleyDamage = 540.0;
    private const double HammerVolleyImpulse = 3.15 * 1_500.0;

    [Fact]
    public async Task AHammerVictim_TakesItsPelletsShareOfTheVolley_AndOfItsImpulse()
    {
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        await ShootAsync("hammer");

        var result = await WireHitAsync("hammer", Target(Victim, pellets: 5));

        var hit = Assert.Single(result.Damaged);
        Assert.Equal(HammerVolleyDamage * 5 / CombatService.HammerPelletCount, hit.Damage, 9);
        Assert.Equal(HammerVolleyImpulse * 5 / CombatService.HammerPelletCount, hit.Impulse, 6);
        Assert.Equal(Armour - hit.Damage, await HealthOfAsync(Victim), 9);
    }

    [Fact]
    public async Task AHammerVictim_WithNoPelletCount_TookTheWholeVolley()
    {
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        await ShootAsync("hammer");

        var result = await WireHitAsync("hammer", Target(Victim));

        Assert.Equal(HammerVolleyDamage, Assert.Single(result.Damaged).Damage, 9);
    }

    [Fact]
    public async Task OneHammerShot_PaysForEveryVictimOfItsVolley()
    {
        // Twenty pellets reach several tanks at once; the old shell hit one tank, so a victim cost a shot. A volley costs one.
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        await ShootAsync("hammer");

        var result = await WireHitAsync("hammer", Target(Victim, pellets: 12), Target(Other, pellets: 8));

        Assert.Equal([Victim, Other], result.Damaged.Select(d => d.PlayerId).ToArray());
        Assert.Equal(HammerVolleyDamage * 12 / 20, result.Damaged[0].Damage, 9);
        Assert.Equal(HammerVolleyDamage * 8 / 20, result.Damaged[1].Damage, 9);
        // …and the shot is spent: a second report of the same volley is refused.
        Assert.Equal(ErrorCodes.TooSoon, (await WireHitAsync("hammer", Target(Victim, pellets: 1))).ErrorCode);
    }

    [Fact]
    public async Task AHammerMessage_IsWorthNoMoreThanTwentyPellets()
    {
        // A client that claims the whole volley for each of two victims gets twenty pellets in all, shared out in order.
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        await ShootAsync("hammer");

        var result = await WireHitAsync("hammer", Target(Victim, pellets: 15), Target(Other, pellets: 15));

        Assert.Equal(HammerVolleyDamage * 15 / 20, result.Damaged[0].Damage, 9);
        Assert.Equal(HammerVolleyDamage * 5 / 20, result.Damaged[1].Damage, 9);
    }

    [Fact]
    public async Task AHammerPellet_PushesAlongItsOwnHeading_WhenItReportsOne()
    {
        // A pellet that came back off a wall pushes the way it flew then (targets[].direction), not along the shot.
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        await ShootAsync("hammer");
        var heading = new Vector3Dto(1.0, 0.0, 0.0);

        var result = await WireHitAsync("hammer", new CombatHitTarget(Victim, Point, 5.0, 0, SameTeam: false, Direction: heading, Pellets: 3));

        Assert.Equal(heading, Assert.Single(result.Damaged).Direction);
    }

    [Fact]
    public async Task TheHammersOwnTank_TakesItsRicochetPellets_WhenSelfDamageIsOn()
    {
        // A pellet that bounced off a wall back onto the shooter's own hull is reported against its own id (a ricochet rebound,
        // like RSC's), and the server's self-damage setting decides.
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        await ShootAsync("hammer");

        var result = await WireHitAsync("hammer", Target(Shooter, pellets: 4));

        Assert.Equal(Shooter, Assert.Single(result.Damaged).PlayerId);
        Assert.Equal(Armour - HammerVolleyDamage * 4 / 20, await HealthOfAsync(Shooter), 9);
    }

    // ── the hammer's clip: three rounds 800 ms apart, then the row's reload ──────────────────────────────────────────

    [Fact]
    public async Task TheHammersClip_GatesTheRoundsAt800ms_AndTheThirdRoundsSuccessorAtTheRowsReload()
    {
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        var roundGapMs = (int)CombatService.HammerRoundGapMs;
        const int drumMs = 2_500; // hammer M0's reloadSeconds (GarageCatalog.cs)
        var early = roundGapMs - CombatService.ClockToleranceMs - 1;

        Assert.True((await ShootAsync("hammer")).IsSuccess); // round 1
        _clock.AdvanceMilliseconds(early);
        Assert.Equal(ErrorCodes.TooSoon, (await ShootAsync("hammer")).ErrorCode);
        _clock.AdvanceMilliseconds(roundGapMs - early);
        Assert.True((await ShootAsync("hammer")).IsSuccess); // round 2
        _clock.AdvanceMilliseconds(roundGapMs);
        Assert.True((await ShootAsync("hammer")).IsSuccess); // round 3 — the clip is spent

        // The next round waits for the drum, not for the 800 ms.
        _clock.AdvanceMilliseconds(roundGapMs);
        Assert.Equal(ErrorCodes.TooSoon, (await ShootAsync("hammer")).ErrorCode);
        _clock.AdvanceMilliseconds(drumMs - roundGapMs - CombatService.ClockToleranceMs - 1);
        Assert.Equal(ErrorCodes.TooSoon, (await ShootAsync("hammer")).ErrorCode);
        _clock.AdvanceMilliseconds(CombatService.ClockToleranceMs + 1);
        Assert.True((await ShootAsync("hammer")).IsSuccess); // round 1 of the next clip

        // …and that clip's second round is 800 ms away again.
        _clock.AdvanceMilliseconds(roundGapMs);
        Assert.True((await ShootAsync("hammer")).IsSuccess);
    }

    [Fact]
    public async Task ARespawn_StartsTheHammersClipOver()
    {
        // Two rounds into a clip when the tank dies: the new life's first round is round 1 again, so its successor is 800 ms away
        // — not the drum's, which a clip carried over (the third round of the old one) would ask for.
        _loadouts.Set(Shooter, new CombatLoadout("hammer", 0, "titan", 0, Armour));
        Assert.True((await ShootAsync("hammer")).IsSuccess);
        _clock.AdvanceMilliseconds((int)CombatService.HammerRoundGapMs);
        Assert.True((await ShootAsync("hammer")).IsSuccess);
        Assert.NotNull(_combat.SelfDestruct(Shooter));
        _clock.AdvanceMilliseconds(CombatService.RespawnDelayMs);
        Assert.Single(_combat.TickRespawns((_, _) => new SpawnPoint(new Vector3Dto(0.0, 0.0, 0.0), 0.0)).Respawns);
        _combat.SetLifeStateForTests(BattleId, Shooter, TankLifeState.Active);

        Assert.True((await ShootAsync("hammer")).IsSuccess);
        _clock.AdvanceMilliseconds((int)CombatService.HammerRoundGapMs);
        Assert.True((await ShootAsync("hammer")).IsSuccess);
    }

    [Fact]
    public async Task ARailgunLine_WeakensByThePlaceInTheMessage_NotByTheClientsPierceIndex()
    {
        // Two entries both claiming pierceIndex 0 took the full roll twice. The second body of the line takes
        // weakeningCoeff 0.3536 (railgun m0, SD:372) of its own roll, 420–810 (W/railgun.json:58-59) pinned at 810.
        _loadouts.Set(Shooter, new CombatLoadout("railgun", 0, "titan", 0, Armour));
        await ShootAsync("railgun");

        var result = await WireHitAsync("railgun", Target(Victim, pierceIndex: 0), Target(Other, pierceIndex: 0));

        Assert.Equal([Victim, Other], result.Damaged.Select(d => d.PlayerId).ToArray());
        Assert.Equal(810.0, result.Damaged[0].Damage, 6);
        Assert.Equal(810.0 * 0.3536, result.Damaged[1].Damage, 6);
    }

    [Fact]
    public async Task AStreamWeaponsWireHit_WithoutItsTickPeriod_IsInvalid()
    {
        _loadouts.Set(Shooter, new CombatLoadout("firebird", 0, "titan", 0, Armour));
        await ShootAsync("firebird");

        var result = await WireHitAsync("firebird", Target(Victim));

        Assert.Equal(ErrorCodes.InvalidPayload, result.ErrorCode);
        Assert.Equal(Armour, await HealthOfAsync(Victim));
    }

    [Fact]
    public async Task AnInProcessHit_IsNotBoundToAShot()
    {
        // The unit tests and the mine damage resolve hits without a shot; only the wire's battle.hit is bound.
        var result = await _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, "smoky", 0, [Target(Victim)], null), CancellationToken.None);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Single(result.Damaged);
    }

    private Task<CombatShotResult> ShootAsync(string turretId)
        => _combat.TryShootAsync(BattleId, Shooter, turretId, 0, Origin, Direction, CancellationToken.None);

    private Task<CombatHitResult> WireHitAsync(string turretId, params CombatHitTarget[] targets)
        => _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, turretId, 0, targets, null, RequireShot: true), CancellationToken.None);

    /// <summary>A <c>battle.hit</c> with no victim: the shot (or a ricochet bounce) ended on the map at <see cref="Point"/>.</summary>
    private Task<CombatHitResult> WireMissAsync(string turretId)
        => _combat.ResolveHitAsync(
            new CombatHitRequest(BattleId, Shooter, turretId, 0, [], null, RequireShot: true, EndedOnMap: true, StaticPoint: Point),
            CancellationToken.None);

    private async Task<double> HealthOfAsync(string playerId)
        => (await _combat.EnsureCombatantAsync(BattleId, playerId, CancellationToken.None)).Health;

    private static CombatHitTarget Target(string playerId, int pierceIndex = 0, int? pellets = null)
        => new(playerId, Point, 5.0, pierceIndex, SameTeam: false, Pellets: pellets);

    /// <summary>Every player on a titan with <see cref="Armour"/> HP, the shooter on smoky unless a test says otherwise.</summary>
    private sealed class Loadouts : ICombatLoadoutSource
    {
        private readonly Dictionary<string, CombatLoadout> _byPlayer = new(StringComparer.Ordinal);

        public void Set(string playerId, CombatLoadout loadout) => _byPlayer[playerId] = loadout;

        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(_byPlayer.TryGetValue(playerId, out var loadout) ? loadout : new CombatLoadout("smoky", 0, "titan", 0, Armour));
    }
}
