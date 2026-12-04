using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

public sealed class BotBrainTests
{
    private static readonly Vector3Dto Zero = new(0, 0, 0);
    private static BotObservation View(params BotVisible[] visible) => new("bot:test", Zero, 0, 8,
        true, false, true, true, 1, visible, [new(20, 0, 0), new(-20, 0, 0)], null);

    [Fact] public void CannotShootWithoutSightOrBeforeReactionDelay()
    {
        var brain = new BotBrain(0);
        var enemy = new BotVisible("enemy", new(0, 1, -25), 25, 0, true);
        Assert.False(brain.Decide(View(enemy), "red", null, 10).Fire);
        Assert.True(brain.Decide(View(enemy), "red", null, 10.4).Fire);
        Assert.False(brain.Decide(View(), "red", null, 10.7).Fire);
        Assert.Equal("Investigate", brain.Decide(View(), "red", null, 11).Intent);
    }

    [Fact] public void CoverAndReloadDoNotGrantDamageOrHealth()
    {
        var cover = new Vector3Dto(8, 0, 0);
        var view = View(new BotVisible("enemy", new(0, 0, -25), 25, 0.1, false)) with { Cover = cover, HealthRatio = 0.2 };
        var control = new BotBrain(0).Decide(view, "red", null, 1);
        Assert.Equal("Take cover", control.Intent);
        Assert.Equal(cover, control.Goal);
        Assert.False(control.Fire);
    }

    [Fact] public void CapturePointAssignmentsAreStableAndSpreadAcrossTheSquad()
    {
        var a = new ControlPointStateDto("A", new(20, 0, 0), 10, "blue", -100, false, 0, 0);
        var b = new ControlPointStateDto("B", new(-20, 0, 0), 10, null, 0, false, 0, 0);
        var objectives = new BattleObjectivesPayload("battle", 1, "CP", 1, "running", null, 0, 0, 0, 0, [], [a,b], []);
        Assert.Equal(a.Position, new BotBrain(0).Decide(View(), "red", objectives, 1).Goal);
        Assert.Equal(b.Position, new BotBrain(1).Decide(View(), "red", objectives, 1).Goal);
    }

    [Fact] public void FlagCarrierReturnsHomeAndDroppedOwnFlagTakesPriority()
    {
        var own = new FlagStateDto("red", "base", new(20, 0, 0), new(20, 0, 0), null, 0);
        var enemy = new FlagStateDto("blue", "carried", new(-20, 0, 0), Zero, "bot:test", 0);
        var objectives = new BattleObjectivesPayload("battle", 1, "CTF", 1, "running", null, 0, 0, 0, 0, [own,enemy], [], []);
        Assert.Equal(own.BasePosition, new BotBrain(0).Decide(View(), "red", objectives, 1).Goal);
        objectives = objectives with { Flags = [own with { State = "dropped", Position = new(9,0,9) }, enemy with { CarrierId = null }] };
        Assert.Equal(new Vector3Dto(9,0,9), new BotBrain(0).Decide(View(), "red", objectives, 1).Goal);
    }

    [Fact] public void SearchDestinationPersistsAndInactiveTanksHaveNoInput()
    {
        var brain = new BotBrain(0);
        var first = brain.Decide(View(), "red", null, 1);
        Assert.Equal(first.Goal, brain.Decide(View(), "red", null, 2).Goal);
        var stopped = brain.Decide(View() with { Active = false }, "red", null, 3);
        Assert.Equal((0d,0d,0d,false), (stopped.Throttle, stopped.Steer, stopped.Turret, stopped.Fire));
    }

    // A turn of normal length is no reason to back up; one that never ends is (BotMovementTests, bot plan phase 11 / S7).
    [Fact] public void TurningInPlaceDoesNotTriggerEndlessReverseRecovery()
    {
        var brain = new BotBrain(0);
        for (var now = 1d; now < 1 + new BotTuning().TurnStuckSeconds - .25; now += 0.25)
        {
            var control = brain.Decide(View() with { PathAngle = 2 }, "red", null, now);
            // A route 115° off the nose a short way off is backed down (owner report 2026-10-02), never driven into forward.
            Assert.True(control.Throttle <= 0);
            Assert.NotEqual("Unstick", control.Intent);
        }
    }

    [Fact] public void ImmobileForwardMovementTriggersBoundedRecovery()
    {
        var brain = new BotBrain(0);
        var first = brain.Decide(View(), "red", null, 1);
        Assert.True(first.Throttle > 0);
        // Decided at the worker's 20 Hz all along: a gap of seconds would be a sleep, not being stuck.
        for (var now = 1.05; now < 3.45; now += .05) brain.Decide(View(), "red", null, now);
        var blocked = brain.Decide(View(), "red", null, 3.5);
        Assert.Equal("Unstick", blocked.Intent);
        Assert.True(blocked.Throttle < 0);
        var moved = brain.Decide(View() with { Position = new(4, 0, 0) }, "red", null, 4.5);
        Assert.True(moved.Throttle > 0);
    }

    [Fact] public void PublicBaseGuidesSearchAndVisibleTargetUsesBoundedMouseAim()
    {
        var brain = new BotBrain(0);
        var rally = new Vector3Dto(40, 0, 0);
        Assert.Equal(new Vector3Dto(20, 0, 0), brain.Decide(View(), "red", null, 1, rally).Goal);
        var enemy = new BotVisible("enemy", new(0, 0, -30), 30, 0.5, false, 1.2);
        var control = brain.Decide(View(enemy), "red", null, 2, rally);
        // No clear shot and no firing lane from the worker: it moves for one (bot plan phase 11), it does not park.
        Assert.Equal("Reposition", control.Intent);
        Assert.True(control.Throttle > 0);
        Assert.InRange(control.AimYaw!.Value, 1.188, 1.212);
        Assert.False(control.Fire);
        // The gun stays where the target went for a while (owner report 2026-10-02: pre-aim), then lets go.
        Assert.NotNull(brain.Decide(View(), "red", null, 2.4).AimYaw);
        Assert.Null(brain.Decide(View(), "red", null, 5.2).AimYaw);
    }

    [Fact] public void SkillChangesReactionButCannotBypassBlockedShotsOrReload()
    {
        var target = new BotVisible("enemy", new(0, 0, -30), 30, 0, true);
        var hard = new BotBrain(0, BotSkill.Find("hard"));
        var easy = new BotBrain(0, BotSkill.Find("easy"));
        hard.Decide(View(target), "red", null, 10);
        easy.Decide(View(target), "red", null, 10);
        Assert.True(hard.Decide(View(target), "red", null, 10.4).Fire);
        Assert.False(easy.Decide(View(target), "red", null, 10.4).Fire);
        Assert.False(hard.Decide(View(target with { FireClear = false }), "red", null, 10.7).Fire);
        Assert.False(hard.Decide(View(target) with { CanFire = false }, "red", null, 11).Fire);
        Assert.Null(BotSkill.Find("unlimited"));
    }

    // M2 review, Important 1: a battle that slept (no decisions for minutes) is no headway lost.
    [Fact] public void ALongGapBetweenDecisions_IsNotBeingStuck()
    {
        var brain = new BotBrain(0);
        for (var now = 1.0; now < 1.5; now += .05) brain.Decide(View(), "red", null, now);

        var woken = brain.Decide(View(), "red", null, 600);

        Assert.NotEqual("Unstick", woken.Intent);
        Assert.False(woken.Replan);
        Assert.Equal(0, woken.Recovery);
    }
}
