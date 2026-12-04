using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Arena.Server.Garage;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The brain's use of the aim (bot plan phase 9): a railgun starts its charge only on a sight line that has held, a Vulcan
/// keeps its barrels turning through a short loss of sight, a Thunder fires at the spot a target was last seen behind cover
/// (and says where, for the worker's own check), and the lead carries the sighting's age, the bot's own motion and its
/// turret's catalog speed.
/// </summary>
public sealed class BotBrainAimTests
{
    private static readonly Vector3Dto Zero = new(0, 0, 0);
    private static readonly BotVisible Target = new("enemy", new(0, 1, -35), 35, 0, true);

    private static BotObservation View(BotWeapon weapon, params BotVisible[] visible) => new("bot:aim", Zero, 0, 10,
        true, false, true, true, 1, visible, [new(20, 0, 0), new(-20, 0, 0)], null, Weapon: weapon);

    [Fact]
    public void ARailgun_StartsItsChargeOnlyOnASightLineThatHasHeld()
    {
        var railgun = new BotWeapon("railgun", "beam", 80, 50, 10, ChargeTotal: 1.2);
        var smoky = new BotWeapon("smoky", "hitscan", 80, 40, 10);
        var rail = new BotBrain(0, BotSkill.Find("expert"));
        var cannon = new BotBrain(0, BotSkill.Find("expert"));
        rail.Decide(View(railgun, Target), "red", null, 1.0);
        cannon.Decide(View(smoky, Target), "red", null, 1.0);

        // Past the reaction (0.18 s), short of a steady sight (Bots:Expert:StableSightSeconds, 0.25 s).
        Assert.True(cannon.Decide(View(smoky, Target), "red", null, 1.22).Fire);
        Assert.False(rail.Decide(View(railgun, Target), "red", null, 1.22).Fire);
        Assert.True(rail.Decide(View(railgun, Target), "red", null, 1.3).Fire);
    }

    [Fact]
    public void ARailgunsSightLine_StartsAgainWhenItBreaks()
    {
        var railgun = new BotWeapon("railgun", "beam", 80, 50, 10, ChargeTotal: 1.2);
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        brain.Decide(View(railgun, Target), "red", null, 1.0);
        brain.Decide(View(railgun, Target with { FireClear = false }), "red", null, 1.2);

        Assert.False(brain.Decide(View(railgun, Target), "red", null, 1.3).Fire);
        Assert.True(brain.Decide(View(railgun, Target), "red", null, 1.6).Fire);
    }

    [Fact]
    public void AVulcan_KeepsItsBarrelsTurning_ThroughAShortLossOfSight_ButNotLongerOrWhenHot()
    {
        var vulcan = new BotWeapon("vulcan", "spinup", 80, 40, 10);
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        brain.Decide(View(vulcan, Target), "red", null, 1.0);
        Assert.True(brain.Decide(View(vulcan, Target), "red", null, 1.3).Fire);

        var lost = brain.Decide(View(vulcan), "red", null, 1.4);
        Assert.False(lost.Fire);
        Assert.True(lost.KeepSpun);
        Assert.False(brain.Decide(View(vulcan), "red", null, 2.2).KeepSpun); // past Bots:Expert:KeepSpunSeconds (0.6 s)

        var hot = new BotBrain(1, BotSkill.Find("expert"));
        hot.Decide(View(vulcan, Target), "red", null, 1.0);
        hot.Decide(View(vulcan, Target), "red", null, 1.3);
        Assert.False(hot.Decide(View(vulcan with { Energy = .1 }), "red", null, 1.4).KeepSpun);
    }

    [Fact]
    public void AThunder_FiresAtTheSpotATargetWasLastSeen_WhenItHidesBehindCover()
    {
        var thunder = new BotWeapon("thunder", "splash", 80, 35, 9, SplashRadius: 5);
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        brain.Decide(View(thunder, Target), "red", null, 1.0);
        Assert.True(brain.Decide(View(thunder, Target), "red", null, 1.3).Fire);

        var hidden = brain.Decide(View(thunder), "red", null, 1.4);

        Assert.True(hidden.Fire);
        Assert.NotNull(hidden.SplashAt);
        Assert.True(BotBrain.Distance(hidden.SplashAt, Target.Position) < .5);
        Assert.False(brain.Decide(View(thunder), "red", null, 3.5).Fire); // past Bots:Expert:SplashMemorySeconds (1.5 s)
    }

    [Fact]
    public void AThunder_NeverBlastsASpotNextToAnAlly_AndOtherGunsNeverFireBlind()
    {
        var thunder = new BotWeapon("thunder", "splash", 80, 35, 9, SplashRadius: 5);
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        brain.Decide(View(thunder, Target), "red", null, 1.0);
        brain.Decide(View(thunder, Target), "red", null, 1.3);
        var ally = View(thunder) with { Allies = [new BotAlly("mate", new(2, 1, -34))] };
        Assert.False(brain.Decide(ally, "red", null, 1.4).Fire);

        var smoky = new BotWeapon("smoky", "hitscan", 80, 40, 10);
        var cannon = new BotBrain(0, BotSkill.Find("expert"));
        cannon.Decide(View(smoky, Target), "red", null, 1.0);
        cannon.Decide(View(smoky, Target), "red", null, 1.3);
        Assert.False(cannon.Decide(View(smoky), "red", null, 1.4).Fire);
    }

    [Fact]
    public void TheLead_CarriesTheSightingsAge()
    {
        var twins = new BotWeapon("twins", "projectile", 80, 30, 8, 65);
        double LeadX(double age)
        {
            var brain = new BotBrain(0, BotSkill.Find("expert"));
            brain.Decide(View(twins, Target) with { SampleTime = 1, ObservedAt = 1 }, "red", null, 1);
            var moved = Target with { Position = new(2, 1, -35) };
            return brain.Decide(View(twins, moved) with { SampleTime = 1.2, ObservedAt = 1.2 + age }, "red", null, 1.2).AimPoint!.X;
        }

        Assert.True(LeadX(.2) > LeadX(0) + 1, $"{LeadX(.2):F2} vs {LeadX(0):F2}");
    }

    /// <summary>
    /// Owner report of 2026-10-02 (bots stopped firing): the worker's bridge fires once the gun points at the command's aim
    /// point, so that point must lie on the yaw the turret is turned to — the bot's own aim error included — or a bot whose
    /// error is wider than a hull at that range never fires at all.
    /// </summary>
    [Fact]
    public void TheAimPoint_LiesOnTheYawTheTurretIsTurnedTo_AimErrorIncluded()
    {
        var shaky = new BotSkill(.1, .05, 7);
        var brain = new BotBrain(0, shaky);
        var view = View(new BotWeapon("smoky", "hitscan", 80, 35, 10), Target) with { GunYaw = 0, Muzzle = new(0, 1, 0) };
        for (var t = 1.0; t < 3; t += .37)
        {
            var control = brain.Decide(view with { SampleTime = t }, "red", null, t);
            var bearing = (BotVec.From(control.AimPoint) - BotVec.From(view.Muzzle)).Yaw;

            Assert.True(Math.Abs(BotVec.WrapAngle(bearing - control.AimYaw!.Value)) < 1e-9, $"aim point at {bearing:F4}, turret to {control.AimYaw:F4}");
        }
    }

    /// <summary>
    /// Owner report of 2026-10-02 (bots stopped firing; the turret lagged a moving target): the command carries how fast
    /// its aim yaw is turning, so the worker carries the turret along between commands as a player's mouse would.
    /// </summary>
    [Fact]
    public void TheCommand_CarriesHowFastTheAimTurns()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var smoky = new BotWeapon("smoky", "hitscan", 80, 35, 10);
        BotControl control = null!;
        // A target crossing 30 m ahead at 6 m/s: its bearing (the game's yaw atan2(−x, 30)) turns at about −0.2 rad/s.
        for (var t = 1.0; t < 2.0; t += .05)
        {
            var crossing = Target with { Position = new(6 * (t - 1), 1, -30) };
            control = brain.Decide(View(smoky, crossing) with { SampleTime = t, GunYaw = 0, Muzzle = new(0, 1, 0) }, "red", null, t);
        }

        Assert.InRange(control.AimYawRate!.Value, -.26, -.14);
    }

    /// <summary>
    /// Owner report of 2026-10-02 (the gun was far off its target most of the time): a target that slips out of sight for a
    /// moment keeps the gun where it went — strong players hold their aim on the corner — so there is no long slew when it
    /// shows again; nothing is fired at it meanwhile.
    /// </summary>
    [Fact]
    public void AHiddenTarget_KeepsTheGunWhereItWent()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var smoky = new BotWeapon("smoky", "hitscan", 80, 35, 10);
        var aside = Target with { Position = new(-30, 1, 0) }; // the game's yaw of −X is +π/2
        brain.Decide(View(smoky, aside) with { SampleTime = 1, GunYaw = 0, Muzzle = new(0, 1, 0) }, "red", null, 1);

        var hidden = brain.Decide(View(smoky) with { SampleTime = 1.5, GunYaw = .4, Muzzle = new(0, 1, 0) }, "red", null, 1.5);

        Assert.NotNull(hidden.AimYaw);
        Assert.InRange(hidden.AimYaw!.Value, Math.PI / 2 - .1, Math.PI / 2 + .1);
        Assert.False(hidden.Fire);
    }

    /// <summary>
    /// Live BOT_SLEW samples (2026-10-02): the aim was up to 1.7 rad off a target's bearing because the part of a hull the
    /// worker sees first (its back, then its front) hops along it from one sighting to the next, which read as speed. A
    /// target is tracked by its body centre: a still tank whose seen part hops is led by nothing.
    /// </summary>
    [Fact]
    public void AStillTankWhoseSeenPartHops_IsNotLed()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var twins = new BotWeapon("twins", "projectile", 80, 30, 8, 65);
        var centre = new Vector3Dto(0, 1, -30);
        BotControl control = null!;
        for (var i = 0; i < 8; i++)
        {
            var seen = Target with { Position = new(i % 2 == 0 ? -2.5 : 2.5, 1, -30), Centre = centre };
            control = brain.Decide(View(twins, seen) with { SampleTime = 1 + (i * .2), GunYaw = 0, Muzzle = new(0, 1, 0) }, "red", null, 1 + (i * .2));
        }

        Assert.True(Math.Abs(control.AimPoint!.X) <= 2.6, $"aimed {control.AimPoint.X:F2} m to the side of a tank that stands still");
    }

    [Fact]
    public void TheLead_CarriesTheTurretsCatalogSlew()
    {
        var twins = new BotWeapon("twins", "projectile", 80, 30, 8, 65);
        var model = BotKnowledge.Load(new GarageCatalog()).Turret("twins", 0);
        double LeadX(bool equipped)
        {
            var brain = new BotBrain(0, BotSkill.Find("expert"));
            if (equipped) brain.Equip(model);
            var view = View(twins, Target) with { SampleTime = 1, GunYaw = Math.PI / 2, Muzzle = new(0, 1, 0) };
            brain.Decide(view, "red", null, 1);
            var moved = Target with { Position = new(2, 1, -35) };
            return brain.Decide(view with { SampleTime = 1.2, Visible = [moved] }, "red", null, 1.2).AimPoint!.X;
        }

        Assert.True(LeadX(true) > LeadX(false) + 2, $"{LeadX(true):F2} vs {LeadX(false):F2}");
    }
}
