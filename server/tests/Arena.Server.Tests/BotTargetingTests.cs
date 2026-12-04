using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Whom a bot fights (owner report of 2026-10-02: a bot kept its target until it died; docs/BOT_TACTICS_RESEARCH.md):
/// as strong players do, the enemy hurting it or pointing its gun at it comes before one that leaves it alone, and the bot
/// turns to such a threat once its commitment to the current target has run out.
/// </summary>
public sealed class BotTargetingTests
{
    private static readonly Vector3Dto Zero = new(0, 0, 0);

    private static BotObservation View(params BotVisible[] visible) =>
        new("bot:target", Zero, 0, 10, true, false, true, true, 1, visible, [new(30, 0, 0)], null,
            Weapon: new BotWeapon("smoky", "hitscan", 80, 35, 10));

    [Fact]
    public void AnEnemyThatHurtsTheBot_TakesOverFromTheOneItWasFighting()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var fighting = new BotVisible("a", new(0, 1, -30), 30, 0, true);
        var shooter = new BotVisible("b", new(20, 1, -25), 32, .6, true);
        brain.Decide(View(fighting, shooter), "red", null, 1);
        Assert.Equal("a", brain.Target);

        brain.RecordHurtBy("b", 2);
        brain.Decide(View(fighting, shooter), "red", null, 3); // past its commitment to "a"

        Assert.Equal("b", brain.Target);
    }

    /// <summary>
    /// Reaction is the time to notice a new enemy: one seen a moment ago that shows again from behind cover — the gun already
    /// held where it went — is fired at without reacting anew (live BOT_STATS: re-sightings cost up to 45 % of ready time).
    /// </summary>
    [Fact]
    public void AnEnemySeenAMomentAgo_IsFiredAtWithoutReactingAnew()
    {
        var slow = BotSkill.Find("easy")!; // 0.65 s to react
        var brain = new BotBrain(0, slow);
        var enemy = new BotVisible("a", new(0, 1, -30), 30, 0, true);
        brain.Decide(View(enemy), "red", null, 1);
        Assert.True(brain.Decide(View(enemy), "red", null, 1.8).Fire, "never fired after reacting");
        brain.Decide(View(), "red", null, 2.0); // behind cover for a moment

        var again = brain.Decide(View(enemy), "red", null, 2.3);

        Assert.True(again.Fire, $"held: {again.FireHold}");
    }

    /// <summary>
    /// Milestone 3 review, finding 1: a running bot (deciding every 0.22 s on 20 Hz frames) that first sees an enemy between
    /// two decisions still takes its full reaction time from that sighting — a sighting a frame or two old is no re-sighting.
    /// </summary>
    [Fact]
    public void ARunningBot_ReactsToANewEnemy_FromItsFirstSighting()
    {
        var slow = BotSkill.Find("easy")!; // 0.65 s to react
        var brain = new BotBrain(0, slow);
        var enemy = new BotVisible("a", new(0, 1, -30), 30, 0, true);
        double? firedAt = null;
        for (var frame = 0; frame < 40; frame++)
        {
            var t = 9.0 + (frame * .05);
            var appeared = t >= 10.05;
            var control = brain.Decide(appeared ? View(enemy) : View(), "red", null, t);
            if (control.Fire && firedAt is null) firedAt = t;
        }

        Assert.NotNull(firedAt);
        Assert.True(firedAt >= 10.05 + slow.ReactionSeconds - 1e-9, $"fired {firedAt - 10.05:F2} s after first seeing the enemy");
    }

    [Fact]
    public void AnEnemyAimingAtTheBot_ComesBeforeAnIdleOneAtTheSameRange()
    {
        var brain = new BotBrain(0, BotSkill.Find("expert"));
        var idle = new BotVisible("a", new(-15, 1, -26), 30, .5, true, GunYaw: 0);
        // From (15, −26) toward the bot at the origin: the game's yaw atan2(−x, −z) of (−15, 26).
        var aiming = new BotVisible("b", new(15, 1, -26), 30, -.5, true, GunYaw: Math.Atan2(15, -26));

        brain.Decide(View(idle, aiming), "red", null, 1);

        Assert.Equal("b", brain.Target);
    }
}
