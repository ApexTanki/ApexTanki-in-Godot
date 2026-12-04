using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The bots' aim (bot plan phase 9): a shell is led from where the muzzle will be when it leaves (the bot's own motion over
/// the turret's slew and the command's delay) to where the target will be when it arrives; a railgun leads over its charge;
/// a stale sighting is carried forward to now; a splash gun may fire at a wall beside a hidden target but never near an ally
/// or itself.
/// </summary>
public sealed class BotAimTests
{
    private static readonly BotVec Origin = new(0, 1, 0);

    [Theory]
    [InlineData(65.0)]
    [InlineData(100.0)]
    [InlineData(305.0)]
    public void AShell_MeetsACrossingTarget(double speed)
    {
        var input = Input(BotDelivery.Projectile, target: new BotVec(0, 1, -40), targetVelocity: new BotVec(8, 0, 0), shellSpeed: speed);

        var aim = BotAim.Solve(input);

        Assert.True(MissDistance(input, aim) < .05, $"miss {MissDistance(input, aim):F3} m");
        Assert.True(aim.Point.X > 1, "no lead at all");
    }

    [Theory]
    [InlineData(65.0)]
    [InlineData(100.0)]
    [InlineData(305.0)]
    public void AShell_IsLedFromWhereTheMovingMuzzleWillBe(double speed)
    {
        var input = Input(BotDelivery.Projectile, target: new BotVec(-10, 1, -35), targetVelocity: new BotVec(0, 0, 6),
            shellSpeed: speed, ownVelocity: new BotVec(7, 0, 0), latency: .1);

        var aim = BotAim.Solve(input);

        Assert.True(MissDistance(input, aim) < .05, $"miss {MissDistance(input, aim):F3} m");
    }

    [Fact]
    public void AShell_IsLedOverTheTurretsSlew_WhenTheGunPointsElsewhere()
    {
        var turned = Input(BotDelivery.Projectile, target: new BotVec(0, 1, -40), targetVelocity: new BotVec(8, 0, 0), shellSpeed: 65,
            gunYaw: Math.PI / 2, turnSpeed: 1.5, turnAcceleration: 1.4);
        var ready = turned with { GunYaw = 0 };

        var aim = BotAim.Solve(turned);

        Assert.True(aim.LeadSeconds > BotAim.Solve(ready).LeadSeconds + .5, "the slew was not led over");
        Assert.True(MissDistance(turned, aim) < .2, $"miss {MissDistance(turned, aim):F3} m");
    }

    [Fact]
    public void TheSlew_TakesAtLeastTheAngleOverTheTopSpeed_AndGrowsWithTheAngle()
    {
        var small = BotAim.SlewSeconds(.2, 1.5, 1.4);
        var large = BotAim.SlewSeconds(1.5, 1.5, 1.4);

        Assert.True(small >= .2 / 1.5 && large >= 1.5 / 1.5);
        Assert.True(large > small);
        Assert.Equal(0, BotAim.SlewSeconds(0, 1.5, 1.4));
    }

    [Fact]
    public void ARailgun_LeadsOverItsRemainingCharge_OrItsWholeChargeBeforeItStarts()
    {
        var charging = Input(BotDelivery.ChargedBeam, target: new BotVec(0, 1, -60), targetVelocity: new BotVec(10, 0, 0),
            charging: true, chargeLeft: .6, chargeTotal: 1.2);
        var idle = charging with { Charging = false, ChargeLeft = 0 };

        Assert.Equal(6.0, BotAim.Solve(charging).Point.X, 2);
        Assert.Equal(12.0, BotAim.Solve(idle).Point.X, 2);
    }

    [Fact]
    public void AStaleSighting_IsCarriedForwardToNow()
    {
        var input = Input(BotDelivery.Hitscan, target: new BotVec(0, 1, -40), targetVelocity: new BotVec(5, 0, 0), sampleAge: .2);

        Assert.Equal(1.0, BotAim.Solve(input).Point.X, 2);
    }

    [Fact]
    public void TheLead_NeverReachesPastThePredictionHorizon()
    {
        var input = Input(BotDelivery.Projectile, target: new BotVec(0, 1, -300), targetVelocity: new BotVec(9, 0, 0), shellSpeed: 65,
            horizon: 1.2);

        Assert.True(BotAim.Solve(input).LeadSeconds <= 1.2 + 1e-9);
    }

    [Fact]
    public void TheYaw_PointsAtTheAimPoint_InTheGamesConvention()
    {
        // The game's yaw: atan2(-x, -z), so straight ahead (-Z) is 0 and +X is -π/2 (bot_world.gd "gunYaw").
        var ahead = BotAim.Solve(Input(BotDelivery.Hitscan, target: new BotVec(0, 1, -40), targetVelocity: default));
        var right = BotAim.Solve(Input(BotDelivery.Hitscan, target: new BotVec(40, 1, 0), targetVelocity: default));

        Assert.Equal(0, ahead.Yaw, 6);
        Assert.Equal(-Math.PI / 2, right.Yaw, 6);
    }

    [Fact]
    public void ASplashGun_MayFireAtAWallBesideAHiddenTarget_ButNotNearAnAllyOrItself()
    {
        var self = new BotVec(0, 0, 0);
        var wall = new BotVec(0, 1, -30);
        BotVec[] noAllies = [];

        Assert.True(BotFireControl.SplashPointAllowed(wall, splashRadius: 5, self, noAllies));
        Assert.False(BotFireControl.SplashPointAllowed(wall, splashRadius: 5, self, [new BotVec(3, 1, -31)]));
        Assert.False(BotFireControl.SplashPointAllowed(new BotVec(0, 1, -5), splashRadius: 5, self, noAllies));
    }

    [Fact]
    public void ATargetOutOfSight_IsNotFiredAt_UnlessASplashGunHasAValidPoint()
    {
        Assert.False(BotFireControl.HasLine(BotDelivery.Hitscan, fireClear: false, splashPoint: null));
        Assert.False(BotFireControl.HasLine(BotDelivery.Splash, fireClear: false, splashPoint: null));
        Assert.True(BotFireControl.HasLine(BotDelivery.Splash, fireClear: false, splashPoint: new BotVec(0, 1, -30)));
        Assert.False(BotFireControl.HasLine(BotDelivery.Hitscan, fireClear: false, splashPoint: new BotVec(0, 1, -30)));
        Assert.True(BotFireControl.HasLine(BotDelivery.Hitscan, fireClear: true, splashPoint: null));
    }

    [Fact]
    public void AStreamOrLockWeapon_FiresWithinItsCone_OthersWithinTheTargetsWidth()
    {
        Assert.True(BotFireControl.Tolerance(BotDelivery.Stream, distance: 10, coneHalfAngle: .35) == .35);
        Assert.True(BotFireControl.Tolerance(BotDelivery.Lock, distance: 10, coneHalfAngle: .8) == .8);
        var near = BotFireControl.Tolerance(BotDelivery.Hitscan, distance: 10, coneHalfAngle: 0);
        var far = BotFireControl.Tolerance(BotDelivery.Hitscan, distance: 70, coneHalfAngle: 0);
        Assert.True(near > far, "a far target must need a finer aim");
    }

    /// <summary>
    /// Owner report of 2026-10-02 (bots stopped firing): up close a hull is wide — 1.1 m to either side of its middle is
    /// 0.11 rad at 10 m — so a bot fires at it as a player would, not only within a cap of 0.06 rad.
    /// </summary>
    [Fact]
    public void UpClose_TheAimMayBeAsFarOffAsTheHullIsWide()
    {
        Assert.True(BotFireControl.Tolerance(BotDelivery.Hitscan, distance: 10, coneHalfAngle: 0) >= Math.Atan(1.1 / 10) - 1e-9);
        Assert.True(BotFireControl.Tolerance(BotDelivery.Projectile, distance: 5, coneHalfAngle: 0) >= Math.Atan(1.1 / 5) - 1e-9);
    }

    [Fact]
    public void TheAimNoise_IsSmoothBoundedAndTheSameForTheSameSeed_ButNotPeriodicLikeOneSine()
    {
        var a = new BotAimNoise(seed: 7);
        var b = new BotAimNoise(seed: 7);
        var other = new BotAimNoise(seed: 8);
        var amplitude = .01;

        var max = 0.0;
        var steps = 0.0;
        for (var t = 0.0; t < 60; t += .05)
        {
            var value = a.At(t, amplitude);
            Assert.Equal(value, b.At(t, amplitude));
            max = Math.Max(max, Math.Abs(value));
            steps = Math.Max(steps, Math.Abs(a.At(t + .05, amplitude) - value));
        }

        Assert.True(max <= amplitude + 1e-12 && max > amplitude * .3, $"max {max}");
        Assert.True(steps < amplitude * .5, $"jumpy: {steps}");
        Assert.NotEqual(a.At(3.3, amplitude), other.At(3.3, amplitude));
        // One sine of 1.3 rad/s repeats every 2π/1.3 s; the sum does not.
        Assert.True(Math.Abs(a.At(10, amplitude) - a.At(10 + (2 * Math.PI / 1.3), amplitude)) > amplitude * .01);
    }

    private static BotAimInput Input(BotDelivery delivery, BotVec target, BotVec targetVelocity, double shellSpeed = 0,
        BotVec ownVelocity = default, double latency = 0, double gunYaw = double.NaN, double turnSpeed = 1e6,
        double turnAcceleration = 1e9, double sampleAge = 0, bool charging = false, double chargeLeft = 0, double chargeTotal = 0,
        double horizon = 3)
    {
        var yaw = double.IsNaN(gunYaw) ? Math.Atan2(-(target.X - Origin.X), -(target.Z - Origin.Z)) : gunYaw;
        return new BotAimInput(delivery, Origin, ownVelocity, yaw, target, targetVelocity, sampleAge, shellSpeed, turnSpeed,
            turnAcceleration, charging, chargeLeft, chargeTotal, latency, horizon);
    }

    /// <summary>
    /// Flies the shell the solution asks for: it leaves after the solution's delay from where the muzzle is then, along the
    /// solution's yaw (the turret's only input; the height is the auto-aim's, so it rises or falls toward the aim point), at
    /// the shell's speed; the miss is how close the target, moving on, ever comes to it.
    /// </summary>
    private static double MissDistance(BotAimInput input, BotAimSolution aim)
    {
        var delay = aim.DelaySeconds;
        var muzzle = input.Muzzle + (input.OwnVelocity * delay);
        var flat = new BotVec(aim.Point.X - muzzle.X, 0, aim.Point.Z - muzzle.Z).Length;
        var heading = new BotVec(-Math.Sin(aim.Yaw) * flat, aim.Point.Y - muzzle.Y, -Math.Cos(aim.Yaw) * flat);
        var shell = heading * (input.ShellSpeed / heading.Length);
        var start = input.Target + (input.TargetVelocity * (input.SampleAge + delay)) - muzzle;
        var closing = input.TargetVelocity - shell;
        var time = Math.Max(0, -start.Dot(closing) / closing.Dot(closing));
        return (start + (closing * time)).Length;
    }
}
