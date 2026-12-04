using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The server-timed garage countdown (docs/BATTLE_LIFECYCLE.md "Garage in battle"; DECISIONS P5 hardening, an ASSUMPTION
/// on top of the reference, whose server trusts the client's <c>GARAGE_SUICIDE_DELAY</c> = 3 000 ms, client-main
/// TankModel.as:135): a tank on the field leaves it for an equipment change no sooner than
/// <see cref="CombatService.GarageSuicideDelayMs"/> after the server answered "changed" — or, with no such answer, after
/// the apply itself — whatever its client sends; a tank off the field applies at once; a death, a self-destruct or a
/// round restart during the countdown makes it due at once (DECISIONS G4); "unchanged" and a leave end it. On a fake clock.
/// </summary>
public sealed class EquipmentChangeCountdownTests
{
    private const string Battle = "battle";
    private const string Player = "player";
    private const string Other = "other";
    private static readonly CombatLoadout Smoky = new("smoky", 0, "titan", 0, 1_000, "green");
    private static readonly CombatLoadout Railgun = new("railgun", 0, "wasp", 1, 1_400, "purple");
    private readonly FakeTimeProvider _clock = new();
    private readonly CombatService _combat;

    public EquipmentChangeCountdownTests()
    {
        _combat = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: _clock, damageRoll: (_, max) => max);
        _combat.SeedCombatant(Battle, Player, Smoky);
        _combat.SeedCombatant(Battle, Other, Smoky);
    }

    [Fact]
    public void TheDelay_IsTheReferenceGarageSuicideDelay()
    {
        Assert.Equal(3_000, CombatService.GarageSuicideDelayMs);
    }

    [Fact]
    public void AnApplyBeforeTheCountdownRanOut_IsDeferred_AndTheClockMakesItDueAfterThreeSeconds()
    {
        _combat.OfferEquipmentChange(Battle, Player, 1);

        Assert.Equal(EquipmentApplyVerdict.Deferred, _combat.RequestEquipmentApply(Battle, Player, 1));
        _clock.AdvanceMilliseconds(CombatService.GarageSuicideDelayMs - CombatService.ClockToleranceMs - 1);
        Assert.Equal(EquipmentApplyVerdict.Deferred, _combat.RequestEquipmentApply(Battle, Player, 1));
        Assert.Empty(_combat.TakeDueEquipmentChanges());

        _clock.AdvanceMilliseconds(CombatService.ClockToleranceMs);
        Assert.Empty(_combat.TakeDueEquipmentChanges());
        _clock.AdvanceMilliseconds(1);
        var due = Assert.Single(_combat.TakeDueEquipmentChanges());
        Assert.Equal(new CombatEquipmentDue(Battle, Player, 1), due);
        // Taken once: the clock does not hand it out twice, and the tank is still on the field until the hub applies it.
        Assert.Empty(_combat.TakeDueEquipmentChanges());
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(Battle, Player));
    }

    [Fact]
    public void AnApplyAtTheEndOfTheCountdown_WithinTheTolerance_IsAppliedNow()
    {
        _combat.OfferEquipmentChange(Battle, Player, 2);
        _clock.AdvanceMilliseconds(CombatService.GarageSuicideDelayMs - CombatService.ClockToleranceMs);

        Assert.Equal(EquipmentApplyVerdict.Now, _combat.RequestEquipmentApply(Battle, Player, 2));
        // Claimed by that apply: the clock has nothing left to apply.
        _clock.AdvanceMilliseconds(CombatService.ClockToleranceMs);
        Assert.Empty(_combat.TakeDueEquipmentChanges());
    }

    [Fact]
    public void AnApplyWithNoCloseBeforeIt_StartsTheCountdownItself()
    {
        // A modified client that equips over REST and sends battle.equipment.apply straight away.
        Assert.Equal(EquipmentApplyVerdict.Deferred, _combat.RequestEquipmentApply(Battle, Player, 7));
        Assert.Equal(EquipmentApplyVerdict.Deferred, _combat.RequestEquipmentApply(Battle, Player, 7));
        _clock.AdvanceMilliseconds(CombatService.GarageSuicideDelayMs - 1);
        Assert.Empty(_combat.TakeDueEquipmentChanges());
        _clock.AdvanceMilliseconds(1);
        Assert.Equal(7, Assert.Single(_combat.TakeDueEquipmentChanges()).Seq);
    }

    [Fact]
    public void ASecondClose_KeepsTheFirstDueTime_AndTakesTheNewerSeq()
    {
        _combat.OfferEquipmentChange(Battle, Player, 1);
        _clock.AdvanceMilliseconds(2_000);
        _combat.OfferEquipmentChange(Battle, Player, 2);
        // The reference's client applies at once when a countdown is already running (TankModel.as:1620-1628): here that
        // apply waits for the first countdown instead of cutting it short.
        Assert.Equal(EquipmentApplyVerdict.Deferred, _combat.RequestEquipmentApply(Battle, Player, 2));
        _clock.AdvanceMilliseconds(999);
        Assert.Empty(_combat.TakeDueEquipmentChanges());
        _clock.AdvanceMilliseconds(1);
        Assert.Equal(new CombatEquipmentDue(Battle, Player, 2), Assert.Single(_combat.TakeDueEquipmentChanges()));
    }

    [Fact]
    public void ATankOffTheField_AppliesAtOnce_AndACloseStartsNoCountdownForIt()
    {
        Assert.NotNull(_combat.SelfDestruct(Player));
        _combat.OfferEquipmentChange(Battle, Player, 3);
        Assert.Empty(_combat.TakeDueEquipmentChanges());
        Assert.Equal(EquipmentApplyVerdict.Now, _combat.RequestEquipmentApply(Battle, Player, 3));

        _combat.AwaitFirstSpawn(Battle, Other);
        Assert.Equal(EquipmentApplyVerdict.Now, _combat.RequestEquipmentApply(Battle, Other, 1));
        Assert.Empty(_combat.TakeDueEquipmentChanges());
    }

    [Fact]
    public void ADeathDuringTheCountdown_MakesTheChangeDueAtOnce()
    {
        _combat.OfferEquipmentChange(Battle, Player, 4);
        _clock.AdvanceMilliseconds(500);
        Assert.NotNull(_combat.SelfDestruct(Player));

        Assert.Equal(new CombatEquipmentDue(Battle, Player, 4), Assert.Single(_combat.TakeDueEquipmentChanges()));
    }

    [Fact]
    public void ARoundRestartDuringTheCountdown_MakesTheChangeDueAtOnce()
    {
        _combat.OfferEquipmentChange(Battle, Player, 5);
        _combat.RestartBattle(Battle);

        Assert.Equal(5, Assert.Single(_combat.TakeDueEquipmentChanges()).Seq);
    }

    [Fact]
    public void Unchanged_TheAppliedChange_ALeave_OrASweep_EndTheCountdown()
    {
        _combat.OfferEquipmentChange(Battle, Player, 1);
        _combat.CancelEquipmentChange(Battle, Player);
        _clock.AdvanceMilliseconds(CombatService.GarageSuicideDelayMs);
        Assert.Empty(_combat.TakeDueEquipmentChanges());

        _combat.OfferEquipmentChange(Battle, Player, 2);
        Assert.NotNull(_combat.ChangeLoadout(Battle, Player, Railgun));
        _clock.AdvanceMilliseconds(CombatService.GarageSuicideDelayMs);
        Assert.Empty(_combat.TakeDueEquipmentChanges());

        _combat.OfferEquipmentChange(Battle, Other, 3);
        Assert.True(_combat.Forget(Other));
        _clock.AdvanceMilliseconds(CombatService.GarageSuicideDelayMs);
        Assert.Empty(_combat.TakeDueEquipmentChanges());

        _combat.SeedCombatant(Battle, Other, Smoky);
        _combat.OfferEquipmentChange(Battle, Other, 4);
        Assert.Equal(2, _combat.ForgetBattle(Battle));
        _clock.AdvanceMilliseconds(CombatService.GarageSuicideDelayMs);
        Assert.Empty(_combat.TakeDueEquipmentChanges());
    }

    [Fact]
    public void AnotherBattle_OrAnUnknownPlayer_StartsNothing()
    {
        _combat.OfferEquipmentChange("another-battle", Player, 1);
        _combat.OfferEquipmentChange(Battle, "nobody", 1);
        _clock.AdvanceMilliseconds(CombatService.GarageSuicideDelayMs);
        Assert.Empty(_combat.TakeDueEquipmentChanges());
        // No combat state: "now", and ChangeLoadout then answers that nothing changed.
        Assert.Equal(EquipmentApplyVerdict.Now, _combat.RequestEquipmentApply(Battle, "nobody", 1));
    }

    private sealed class Loadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(Smoky);
    }
}
