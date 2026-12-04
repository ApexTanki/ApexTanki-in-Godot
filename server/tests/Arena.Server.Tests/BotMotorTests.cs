using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// How a bot moves while it fights (owner report of 2026-10-02: erratic movement, turning in place;
/// docs/BOT_TACTICS_RESEARCH.md): as a tank, not as a walker — it drives along the tangent to its target and changes
/// direction by reversing, never by turning round, at irregular intervals; it bends the tangent toward or away from its
/// target to keep its weapon's range; a wall, a drop or a stall ahead turns the drive into a reverse; a heavy hull faces
/// its enemy and rocks back and forth. A fighting bot steers by this, not by a route to a lane.
/// </summary>
public sealed class BotMotorTests
{
    private static readonly BotTuning Tuning = new();
    private static readonly Vector3Dto Origin = new(0, 0, 0);

    /// <summary>The target straight ahead of the game's yaw 0 (−Z), <paramref name="distance"/> away.</summary>
    private static BotFight Fight(double hullYaw, double distance = 30, BotHullWeight weight = BotHullWeight.Medium,
        bool blocked = false, bool rearClear = true, bool frontFloor = true, double speed = 5)
        => new(Origin, hullYaw, speed, new Vector3Dto(0, 0, -distance), 30, 5, weight, blocked, rearClear, frontFloor);

    [Fact]
    public void AtItsRange_ABroadsideBot_DrivesAlongTheTangent_WithoutTurning()
    {
        var drive = new BotMotor(1).Fight(Fight(hullYaw: Math.PI / 2), 0, Tuning);

        Assert.True(Math.Abs(drive.Throttle) >= .6, $"throttle {drive.Throttle}");
        Assert.True(Math.Abs(drive.Steer) < .1, $"steer {drive.Steer}");
    }

    [Fact]
    public void ItsReversals_AreDrivenBackwards_NotTurnedRound_AndKeepNoRhythm()
    {
        var motor = new BotMotor(7);
        var flips = new List<double>();
        var last = 0;
        for (var t = 0.0; t < 30; t += .05)
        {
            var drive = motor.Fight(Fight(Math.PI / 2), t, Tuning);
            Assert.True(Math.Abs(drive.Steer) < .1, $"turned at {t:F2} s (steer {drive.Steer})");
            var sign = Math.Sign(drive.Throttle);
            if (sign != 0 && last != 0 && sign != last) flips.Add(t);
            if (sign != 0) last = sign;
        }

        Assert.True(flips.Count >= 8, $"only {flips.Count} reversals in 30 s");
        var legs = flips.Zip(flips.Skip(1), (a, b) => b - a).ToArray();
        Assert.True(legs.Max() - legs.Min() > .5, $"the reversals keep a rhythm ({string.Join(", ", legs.Select(l => l.ToString("F2")))})");
    }

    [Theory]
    [InlineData(60, 1)]  // too far: the tangent bends toward the target
    [InlineData(12, -1)] // too close: away from it
    public void TheTangent_BendsToKeepTheWeaponsRange(double distance, int toward)
    {
        var drive = new BotMotor(1).Fight(Fight(Math.PI / 2, distance), 0, Tuning);

        // Broadside to a target at yaw 0: driving forward (−X) toward it turns the yaw down, reversing (+X) turns it up.
        Assert.Equal(-toward, Math.Sign(drive.Steer * drive.Throttle));
    }

    [Theory]
    [InlineData("wall")]
    [InlineData("drop")]
    public void AWallOrADropAhead_TurnsTheDriveIntoAReverse(string ahead)
    {
        var motor = new BotMotor(3);
        var t = 0.0;
        var drive = motor.Fight(Fight(Math.PI / 2), t, Tuning);
        while (drive.Throttle <= 0 && t < 10) drive = motor.Fight(Fight(Math.PI / 2), t += .05, Tuning);
        Assert.True(drive.Throttle > 0, "never drove forward");

        var next = motor.Fight(Fight(Math.PI / 2, blocked: ahead == "wall", frontFloor: ahead != "drop"), t + .05, Tuning);

        Assert.True(next.Throttle < 0, $"throttle {next.Throttle}");
    }

    /// <summary>
    /// Owner's video of 2026-10-02 (bots of one team pressed together): a friend a few metres down the way the bot is
    /// driving turns the drive round like a wall does (TW/PT: avoid collisions), so teammates on one circle part again.
    /// </summary>
    [Theory]
    [InlineData(-4, -1)] // the friend ahead of the nose (−X): back away from it
    [InlineData(4, 1)]   // the friend behind the tail: drive on ahead
    public void AFriendInTheWay_TurnsTheDriveRound(double friendX, int throttleSign)
    {
        var motor = new BotMotor(3);
        var friendly = Fight(Math.PI / 2) with { Friends = [new Vector3Dto(friendX, 0, 0)] };

        var drive = motor.Fight(friendly, 0, Tuning);
        drive = motor.Fight(friendly, .05, Tuning);

        Assert.Equal(throttleSign, Math.Sign(drive.Throttle));
    }

    /// <summary>
    /// Turn the hull and the turret together (TW Tank_controls; live BOT_STATS: the gun was over 0.5 rad off its target for
    /// much of the ready time): with the gun far off, the hull turns the way the gun must go, adding its turn to the turret's.
    /// </summary>
    [Theory]
    [InlineData(1.2)]
    [InlineData(-1.2)]
    public void AGunFarOffItsTarget_IsHelpedRoundByTheHull(double gunError)
    {
        var drive = new BotMotor(1).Fight(Fight(Math.PI / 2) with { GunError = gunError }, 0, Tuning);

        Assert.True(Math.Sign(drive.Steer) == Math.Sign(gunError) && Math.Abs(drive.Steer) > .5, $"steer {drive.Steer}");
    }

    /// <summary>
    /// Live BOT_SLEW samples: just under the assist, the hull swung back to its tangent against the gun and dragged it off
    /// again. While the gun is still off its target, the hull never turns against it; with the gun on it, the drive steers.
    /// </summary>
    [Theory]
    [InlineData(-.3, true)]  // the gun must go down, the drive wants up: hold the hull
    [InlineData(.3, false)]  // both up: the drive steers as it wants
    [InlineData(-.02, false)] // the gun on its target: the drive steers as it wants
    public void WhileTheGunIsOff_TheHullNeverTurnsAgainstIt(double gunError, bool held)
    {
        // Broadside but 0.4 rad short of the tangent: the drive steers the yaw up.
        var drive = new BotMotor(1).Fight(Fight(Math.PI / 2 - .4) with { GunError = gunError }, 0, Tuning);

        if (held) Assert.Equal(0, drive.Steer);
        else Assert.True(drive.Steer > .3, $"steer {drive.Steer}");
    }

    [Fact]
    public void ADriveThatGoesNowhere_IsReversed()
    {
        var motor = new BotMotor(5);
        var first = motor.Fight(Fight(Math.PI / 2, speed: 0), 0, Tuning);
        var drive = first;
        for (var t = .05; t < 1.15; t += .05) drive = motor.Fight(Fight(Math.PI / 2, speed: 0), t, Tuning);

        Assert.Equal(-Math.Sign(first.Throttle), Math.Sign(drive.Throttle));
    }

    [Fact]
    public void AHeavyHull_FacesItsEnemy_AndRocksBackAndForth()
    {
        var motor = new BotMotor(2);
        var signs = new HashSet<int>();
        for (var t = 0.0; t < 8; t += .05)
        {
            var drive = motor.Fight(Fight(0, weight: BotHullWeight.Heavy), t, Tuning);
            Assert.True(Math.Abs(drive.Steer) < .1, $"turned at {t:F2} s");
            signs.Add(Math.Sign(drive.Throttle));
        }

        Assert.Contains(1, signs);
        Assert.Contains(-1, signs);
        Assert.True(new BotMotor(2).Fight(Fight(Math.PI / 2, weight: BotHullWeight.Heavy), 0, Tuning).Steer < -.3,
            "a heavy hull broadside to its enemy does not turn to face it");
    }

    // ── in the brain ──────────────────────────────────────────────────────────────────────────────────────────────────

    private static readonly BotKnowledge Knowledge = BotKnowledge.Load(new Arena.Server.Garage.GarageCatalog());

    /// <summary>Peek, shoot, hide is a slow gun's way (Railgun, Thunder, Shaft); a quick one fights through its reload.</summary>
    [Theory]
    [InlineData("smoky", "hitscan", false)]
    [InlineData("railgun", "beam", true)]
    public void OnlyASlowReloadingGun_DucksIntoCoverBetweenShots(string turret, string family, bool ducks)
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"), knowledge: Knowledge);
        brain.Equip(Knowledge.Turret(turret, 0));
        var enemy = new BotVisible("enemy", new(0, 1, -35), 35, 0, true);
        var view = new BotObservation("bot:reload", Origin, 0, 10, true, false, true, false, 1, [enemy], [new(30, 0, 0)],
            new Vector3Dto(-10, 0, 5), Weapon: new BotWeapon(turret, family, 80, 35, 10), HullYaw: Math.PI / 2);

        var control = brain.Decide(view, "red", null, 1);

        Assert.Equal(ducks, control.Intent == "Reload in cover");
    }

    /// <summary>
    /// A route that starts behind the bot: a short way (or with an enemy in sight) a tank backs down it, front and gun kept
    /// toward the fight; a long trip with nobody about turns round first, as before.
    /// </summary>
    [Theory]
    [InlineData(12, true)]
    [InlineData(60, false)]
    public void ARouteBehindTheBot_IsBackedDownAShortWay_AndTurnedRoundForALongOne(double behind, bool reverses)
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var view = new BotObservation("bot:back", Origin, Math.PI - .1, 10, true, false, true, true, 1, [],
            [new Vector3Dto(0, 0, behind)], null, Weapon: new BotWeapon("smoky", "hitscan", 80, 35, 10), HullYaw: 0);

        var control = brain.Decide(view, "red", null, 1);

        Assert.Equal(new Vector3Dto(0, 0, behind), control.Goal);
        if (reverses) Assert.True(control.Throttle < -.5 && Math.Abs(control.Steer) < .3, $"throttle {control.Throttle}, steer {control.Steer}");
        else Assert.True(control.Throttle >= 0 && Math.Abs(control.Steer) > .5, $"throttle {control.Throttle}, steer {control.Steer}");
    }

    [Fact]
    public void AnEngagedBot_FightsOnTheMove_ByTheMotor_NotByARouteToALane()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var enemy = new BotVisible("enemy", new(0, 1, -35), 35, 0, true);
        var view = new BotObservation("bot:motor", Origin, 0, 10, true, false, true, true, 1, [enemy], [new(30, 0, 0)], null,
            Weapon: new BotWeapon("smoky", "hitscan", 80, 35, 10), HullYaw: Math.PI / 2);
        BotControl control = null!;
        for (var t = 1.0; t < 4; t += .05) control = brain.Decide(view, "red", null, t);

        Assert.Equal("Engage", control.Intent);
        Assert.Null(control.Goal);
        Assert.True(Math.Abs(control.Throttle) > .5 && Math.Abs(control.Steer) < .1, $"throttle {control.Throttle}, steer {control.Steer}");
    }
}
