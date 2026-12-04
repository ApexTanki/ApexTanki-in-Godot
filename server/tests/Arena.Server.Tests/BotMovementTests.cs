using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// How bots move and survive (bot plan phase 11, plan row 11): a dodge drives the hull away from where a shell or a
/// charge's line will pass, and only when the bot's reaction allows; a fighting bot strafes between firing lanes with
/// reversals that never fall into a rhythm and never stands still; a melee gun circles its target; two guns on the bot
/// send it to cover; it keeps clear of friends and of the enemy mines it sees; a bot turning in place without headway
/// is stuck, and a bot with nowhere to search still moves.
/// </summary>
public sealed class BotMovementTests
{
    private static readonly Vector3Dto Zero = new(0, 0, 0);
    private static readonly BotWeapon Smoky = new("smoky", "hitscan", 80, 35, 10);

    private static BotObservation View(BotWeapon? weapon = null, IReadOnlyList<BotVisible>? visible = null,
        IReadOnlyList<BotPosition>? positions = null, IReadOnlyList<BotThreat>? incoming = null) =>
        new("bot:move", Zero, 0, 10, true, false, true, true, 1, visible ?? [], [new(30, 0, 0), new(-30, 0, 0)], null,
            Weapon: weapon ?? Smoky, Positions: positions, Incoming: incoming);

    private static BotVisible Enemy(double x = 0, double z = -30, double gunYaw = Math.PI) =>
        new("enemy", new(x, 1, z), Math.Sqrt((x * x) + (z * z)), 0, true, GunYaw: gunYaw);

    /// <summary>Firing lanes all round the bot, 10 m out, each with a clear shot.</summary>
    private static BotPosition[] Lanes() => Enumerable.Range(0, 8)
        .Select(i => new BotPosition(new Vector3Dto(10 * Math.Cos(i * Math.PI / 4), 0, 10 * Math.Sin(i * Math.PI / 4)), 10, 0, true)).ToArray();

    // ── dodging ───────────────────────────────────────────────────────────────────────────────────────────────────────

    [Theory]
    [InlineData(1.0, -1.0)]  // it passes ahead of the hull's centre: back away from it
    [InlineData(-1.0, 1.0)]  // it passes behind: drive on
    public void ADodge_DrivesAwayFromWhereTheShellWillPass(double ahead, double throttle)
    {
        var shell = new BotThreat("enemy", "shell", .6, .8, ahead, 0);

        var dodge = BotEvasion.Dodge([shell], reactionSeconds: .18, hullReach: 3);

        Assert.NotNull(dodge);
        Assert.Equal(throttle, dodge.Value.Throttle);
    }

    [Fact]
    public void NoDodge_WhenTheShellArrivesFasterThanTheBotCanReact_OrWillMissAnyway()
    {
        Assert.Null(BotEvasion.Dodge([new BotThreat("enemy", "shell", .1, .5, 1, 0)], reactionSeconds: .18, hullReach: 3));
        Assert.Null(BotEvasion.Dodge([new BotThreat("enemy", "shell", .6, 6, 1, 0)], reactionSeconds: .18, hullReach: 3));
    }

    /// <summary>
    /// A shell coming straight down the axis is dodged by driving on and turning away from the side it will pass on —
    /// Side is along the hull's right (bot_threats.gd basis.x), a positive steer turns left (PlayerTank yaw up). Milestone 3
    /// review, finding 3: it used to turn into the shell.
    /// </summary>
    [Theory]
    [InlineData(.1, 1)]   // passing on the right: turn left
    [InlineData(-.1, -1)] // passing on the left: turn right
    public void AHeadOnShell_IsDodgedByTurningAwayFromItsSide(double side, int steer)
    {
        var dodge = BotEvasion.Dodge([new BotThreat("enemy", "shell", .6, .2, .05, side)], reactionSeconds: .18, hullReach: 3);

        Assert.NotNull(dodge);
        Assert.Equal(steer, Math.Sign(dodge.Value.Steer));
        Assert.True(dodge.Value.Throttle > 0);
    }

    [Fact]
    public void ARailgunChargeOnTheBot_IsDodgedLikeAShell()
    {
        var dodge = BotEvasion.Dodge([new BotThreat("enemy", "charge", .9, .4, -.4, 0)], reactionSeconds: .18, hullReach: 3);

        Assert.Equal(1.0, dodge?.Throttle);
    }

    [Fact]
    public void TheBrain_DodgesAShellThatWouldHitIt()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        brain.Decide(View(), "red", null, 1);

        var control = brain.Decide(View(incoming: [new BotThreat("enemy", "shell", .5, .4, 1.2, 0)]), "red", null, 1.05);

        Assert.True(control.Throttle < 0, $"throttle {control.Throttle}");
        Assert.Equal("Dodge", control.Intent);
    }

    // ── fighting on the move ──────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void AFightingBot_NeverStandsStillForMoreThanASecondAndAHalf()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var position = Zero;
        double stillSince = 1, longest = 0;
        for (var now = 1.0; now < 21; now += .05)
        {
            var view = View(visible: [Enemy()], positions: Lanes()) with { Position = position };
            var control = brain.Decide(view, "red", null, now);
            if (Math.Abs(control.Throttle) < .05) longest = Math.Max(longest, now - stillSince);
            else stillSince = now;
            // The tank drives toward its goal at about 6 m/s.
            if (control.Goal is { } goal && BotBrain.Distance(position, goal) > .3)
            {
                var step = BotMemory.Scale(BotMemory.Subtract(goal, position), Math.Min(1, .3 / BotBrain.Distance(position, goal)));
                position = BotMemory.Add(position, step);
            }
        }

        Assert.True(longest <= 1.5, $"stood still for {longest:F2} s");
    }

    [Fact]
    public void StrafeReversals_NeverFallIntoARhythm()
    {
        var brain = new BotBrain(3, BotSkill.Find("expert"));
        var sides = new List<(double At, int Side)>();
        for (var now = 1.0; now < 40; now += .05)
        {
            var control = brain.Decide(View(visible: [Enemy()], positions: Lanes()), "red", null, now);
            if (control.Goal is not { } goal) continue;
            var side = Math.Sign(goal.X); // the enemy is straight ahead (−Z): lanes are left (−X) or right (+X)
            if (side != 0 && (sides.Count == 0 || sides[^1].Side != side)) sides.Add((now, side));
        }

        var gaps = sides.Zip(sides.Skip(1), (a, b) => b.At - a.At).ToArray();
        Assert.True(gaps.Length >= 6, $"only {gaps.Length} reversals");
        var mean = gaps.Average();
        var spread = Math.Sqrt(gaps.Select(g => (g - mean) * (g - mean)).Average());
        Assert.True(spread > .2, $"reversals every {mean:F2} s ± {spread:F2} s: a rhythm");
    }

    [Fact]
    public void AMeleeGun_CirclesItsTarget()
    {
        var firebird = new BotWeapon("firebird", "stream", 12, 8, 3, ConeHalfAngle: .17);
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var enemy = Enemy(0, -8);
        var bearings = new HashSet<int>();
        for (var now = 1.0; now < 12; now += .05)
        {
            var control = brain.Decide(View(firebird, [enemy]), "red", null, now);
            if (control.Goal is { } goal)
                bearings.Add((int)Math.Round(Math.Atan2(goal.X - enemy.Position.X, goal.Z - enemy.Position.Z) / (Math.PI / 4)));
        }

        Assert.True(bearings.Count >= 3, $"goals around the target in {bearings.Count} directions only");
    }

    [Fact]
    public void TwoEnemyGunsOnTheBot_SendItToCover_ButTwoLookingAwayDoNot()
    {
        var cover = new Vector3Dto(-12, 0, 6);
        // A friend beside it: two enemies are no outnumbering (BotTuning.AcceptableThreatRatio), only their aim decides.
        BotAlly[] friend = [new("mate", new(8, 1, 0))];
        // Guns pointing at the bot: from −Z toward the origin, the game's yaw of +Z is π.
        var aimed = View(visible: [Enemy(-3, -30), Enemy(3, -30) with { Id = "other" }], positions: Lanes()) with { Cover = cover, Allies = friend };
        var away = aimed with { Visible = [Enemy(-3, -30, gunYaw: 0), Enemy(3, -30, gunYaw: 0) with { Id = "other" }] };

        var focused = new BotBrain(0, BotSkill.Find("expert")).Decide(aimed, "red", null, 1);
        var calm = new BotBrain(0, BotSkill.Find("expert")).Decide(away, "red", null, 1);

        Assert.Equal(("Take cover", cover), (focused.Intent, focused.Goal));
        Assert.NotEqual("Take cover", calm.Intent);
    }

    [Fact]
    public void ALane_KeepsClearOfFriends()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var friends = Lanes().Where(l => l.Position.X < 0).Select((l, i) => new BotAlly("mate" + i, l.Position)).ToArray();

        for (var now = 1.0; now < 10; now += .05)
        {
            var control = brain.Decide(View(visible: [Enemy()], positions: Lanes()) with { Allies = friends }, "red", null, now);
            if (control.Goal is { } goal)
                Assert.All(friends, friend => Assert.True(BotBrain.Distance(goal, friend.Position) > 5,
                    $"a lane on top of a friend at {now:F2} s"));
        }
    }

    [Fact]
    public void TheEnemyMinesItSees_AreRoutedAround()
    {
        var mine = new BotMine("mine_1", new Vector3Dto(0, .7, -10), Armed: true);

        var control = new BotBrain(0).Decide(View() with { Mines = [mine] }, "red", null, 1);

        Assert.Contains(mine.Position, control.Avoid ?? []);
    }

    // ── never stuck, never idle ───────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void ABotTurningInPlaceWithoutHeadway_IsStuck()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var turning = View() with { PathAngle = 2.5 };
        var recovered = false;
        for (var now = 1.0; now < 12 && !recovered; now += .05)
            recovered = brain.Decide(turning, "red", null, now).Replan;

        Assert.True(recovered, "a bot spinning toward a goal it never reaches was never treated as stuck");
    }

    [Fact]
    public void ABotWithNowhereToSearch_StillMoves()
    {
        var brain = new BotBrain(0);
        var lost = View() with { SearchPoints = [] };

        var control = brain.Decide(lost, "red", null, 1);

        Assert.NotNull(control.Goal);
        Assert.NotEqual(Zero, control.Goal);
    }
}
