using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The round of every battle — time and kill limits, the battle fund, the finish → 10 s → restart cycle — and the prize
/// split (objectives port, owner request of 2026-09-24: TankiVerse parity, DECISIONS O5-O7; server-main TankKillModel.java,
/// BattlefieldModel.java, BattlePrizeCalculate.java).
/// </summary>
public sealed class BattleRoundServiceTests
{
    private readonly FakeTimeProvider _time = new();
    private readonly BattleRoundService _rounds;

    public BattleRoundServiceTests() => _rounds = new BattleRoundService(_time);

    [Fact]
    public void TheClockStartsAtCreation_TheTimeLimitFinishesOnce_AndTheRestartComesTenSecondsLater()
    {
        var battle = Battle(BattleMode.TDM, time: 60);
        _time.AdvanceSeconds(30);
        _rounds.Tick([battle]);
        var running = _rounds.Snapshot(battle.Id)!;
        Assert.Equal(BattleRoundPhases.Running, running.Phase);
        Assert.Equal(30_000, running.RemainingMs);
        Assert.Equal(60, running.TimeLimitSec);

        _time.AdvanceSeconds(30);
        _rounds.Tick([battle]);
        Assert.True(_rounds.IsFinished(battle.Id));
        var finish = Assert.Single(_rounds.TakeFinishes());
        Assert.Equal(1, finish.Round);
        Assert.Empty(_rounds.TakeFinishes());
        Assert.False(_rounds.RequestFinish(battle.Id)); // one finish per round: no second prize

        _time.AdvanceMilliseconds(BattleRoundService.FinishWindowMs - 1);
        _rounds.Tick([battle]);
        Assert.Empty(_rounds.TakeRestarts());
        _time.AdvanceMilliseconds(1);
        _rounds.Tick([battle]);
        Assert.Equal(new[] { battle.Id }, _rounds.TakeRestarts());
        _rounds.Tick([battle]);
        Assert.Empty(_rounds.TakeRestarts());

        Assert.True(_rounds.Restart(battle.Id));
        Assert.False(_rounds.Restart(battle.Id));
        var next = _rounds.Snapshot(battle.Id)!;
        Assert.Equal(2, next.Round);
        Assert.Equal(BattleRoundPhases.Running, next.Phase);
        Assert.Equal(60_000, next.RemainingMs); // the restart runs the battle's own limit again (BattlefieldModel.java:196-199)
    }

    [Fact]
    public void TheLobbyClock_ReadsTheRoundsTimeLeft_ZeroInTheFinishWindow_AndNothingWithoutATimeLimit()
    {
        // Fix pass (BATTLE_SPEC.md §8.6): the battle record's timeLeftMs, the reference's battle info timeCurrent
        // (JSONUtils.java:674 → BattlefieldModel.getTimeLeft, :236-238).
        var battle = Battle(BattleMode.CTF, time: 60);
        _time.AdvanceSeconds(10);
        // No round yet — battle.created is built before the first clock pass: the clock the round will be created with.
        Assert.Equal(50_000, _rounds.TimeLeftMs(battle.Id, battle.CreatedAtUtc, battle.TimeLimitSeconds));
        _rounds.Ensure(battle);
        _time.AdvanceSeconds(20);
        Assert.Equal(30_000, _rounds.TimeLeftMs(battle.Id, battle.CreatedAtUtc, battle.TimeLimitSeconds));

        Assert.True(_rounds.RequestFinish(battle.Id));
        Assert.Equal(0, _rounds.TimeLeftMs(battle.Id, battle.CreatedAtUtc, battle.TimeLimitSeconds));
        _time.AdvanceMilliseconds(BattleRoundService.FinishWindowMs);
        _rounds.Tick([battle]);
        Assert.Equal(new[] { battle.Id }, _rounds.TakeRestarts());
        Assert.True(_rounds.Restart(battle.Id));
        Assert.Equal(60_000, _rounds.TimeLeftMs(battle.Id, battle.CreatedAtUtc, battle.TimeLimitSeconds));

        var untimed = Battle(BattleMode.DM, time: 0, score: 5);
        Assert.Null(_rounds.TimeLeftMs(untimed.Id, untimed.CreatedAtUtc, untimed.TimeLimitSeconds));
        _rounds.Ensure(untimed);
        Assert.Null(_rounds.TimeLeftMs(untimed.Id, untimed.CreatedAtUtc, untimed.TimeLimitSeconds));
        Assert.True(_rounds.RequestFinish(untimed.Id));
        Assert.Null(_rounds.TimeLeftMs(untimed.Id, untimed.CreatedAtUtc, untimed.TimeLimitSeconds));
    }

    [Fact]
    public void ABattleWithoutATimeLimitNeverEndsByTime()
    {
        var battle = Battle(BattleMode.DM, time: 0, score: 5);
        _time.AdvanceSeconds(100_000);
        _rounds.Tick([battle]);
        Assert.False(_rounds.IsFinished(battle.Id));
        Assert.Equal(0, _rounds.Snapshot(battle.Id)!.RemainingMs);
    }

    [Fact]
    public void AKillAddsTheReferenceFund_AndASelfKillAddsNothing()
    {
        var battle = Battle(BattleMode.DM, killerRank: 5);
        _rounds.Ensure(battle);
        _rounds.RecordKill(battle, "a", "b", killerRank: 5, killerKills: 1);
        // (0.037 × (4 + 1) + 0.01) × 10 × 1.4 × 3.0 = 8.19 → 8 on the wire (TankKillModel.java:354, :443-449).
        Assert.Equal(8, _rounds.Snapshot(battle.Id)!.Fund);
        _rounds.RecordKill(battle, "a", "a", killerRank: 5, killerKills: 1);
        _rounds.RecordKill(battle, null, "b", killerRank: null, killerKills: 0);
        Assert.Equal(8, _rounds.Snapshot(battle.Id)!.Fund);
        _rounds.RecordKill(battle, "a", "b", killerRank: 5, killerKills: 2);
        Assert.Equal(16, _rounds.Snapshot(battle.Id)!.Fund); // 16.38
        _rounds.AddFund(battle.Id, 1.0);
        Assert.Equal(58, _rounds.Snapshot(battle.Id)!.Fund); // + 42
    }

    [Fact]
    public void AKillABotTookPartIn_PaysNothingIntoTheFund_ButStillScores()
    {
        var battle = Battle(BattleMode.TDM, score: 2);
        _rounds.Ensure(battle);
        Assert.False(_rounds.RecordKill(battle, "a", "b", killerRank: 5, killerKills: 1, paysFund: false));
        var state = _rounds.Snapshot(battle.Id)!;
        Assert.Equal(0, state.Fund);
        Assert.Equal(1, state.RedScore);
        Assert.Empty(_rounds.TakeFundUpdates());
        // The kill limit still counts it: a bot's kill can end the round like anyone's.
        Assert.True(_rounds.RecordKill(battle, "a", "b", killerRank: 5, killerKills: 2, paysFund: false));
        Assert.Equal(0, _rounds.TakeFinishes().Single().Fund);
    }

    [Fact]
    public void TdmCountsEnemyKillsAsTeamPoints_AndTheKillLimitEndsTheRound()
    {
        var battle = Battle(BattleMode.TDM, score: 2);
        _rounds.Ensure(battle);
        Assert.False(_rounds.RecordKill(battle, "a", "b", 1, killerKills: 1));
        Assert.False(_rounds.RecordKill(battle, "a", "a2", 1, killerKills: 1)); // a teamkill scores no team point
        var state = _rounds.Snapshot(battle.Id)!;
        Assert.Equal(1, state.RedScore);
        Assert.Equal(0, state.BlueScore);
        // `numKills > 0 && killer.statistic.getKills() >= numKills` (TankKillModel.java:356-358).
        Assert.True(_rounds.RecordKill(battle, "a", "b", 1, killerKills: 2));
        Assert.True(_rounds.IsFinished(battle.Id));
        var finish = Assert.Single(_rounds.TakeFinishes());
        Assert.Equal(2, finish.RedScore);
        Assert.Equal(BattleMode.TDM, finish.Mode);
        // Nothing moves while finished.
        Assert.False(_rounds.RecordKill(battle, "b", "a", 1, killerKills: 9));
        _rounds.AddFund(battle.Id, 5);
        Assert.Equal(0, _rounds.Snapshot(battle.Id)!.Fund);
    }

    [Fact]
    public void CtfAndCpIgnoreTheKillLimit_AndTakeTheirScoresFromTheObjectives()
    {
        var battle = Battle(BattleMode.CTF, score: 1);
        _rounds.Ensure(battle);
        Assert.False(_rounds.RecordKill(battle, "a", "b", 1, killerKills: 5));
        _rounds.SetTeamScores(battle.Id, 0, 1);
        Assert.Equal(1, _rounds.Snapshot(battle.Id)!.BlueScore);
        Assert.Contains(battle.Id, _rounds.TakeChanged());
        _rounds.SetTeamScores(battle.Id, 0, 1);
        Assert.Empty(_rounds.TakeChanged());
    }

    [Fact]
    public void TheFinishZeroesTheFundOnTheWire_KeepsTheScores_AndTheRestartClearsThem()
    {
        var battle = Battle(BattleMode.TDM);
        _rounds.Ensure(battle);
        _rounds.RecordKill(battle, "a", "b", 10, killerKills: 1);
        var fund = _rounds.Snapshot(battle.Id)!.Fund;
        Assert.True(_rounds.RequestFinish(battle.Id));
        var finish = _rounds.TakeFinishes().Single();
        Assert.Equal(fund, finish.Fund);
        var finished = _rounds.Snapshot(battle.Id)!;
        Assert.Equal(0, finished.Fund);
        Assert.Equal(1, finished.RedScore);
        Assert.Equal(BattleRoundPhases.Finished, finished.Phase);
        _time.AdvanceSeconds(10);
        _rounds.Tick([battle]);
        _rounds.TakeRestarts();
        _rounds.Restart(battle.Id);
        Assert.Equal(0, _rounds.Snapshot(battle.Id)!.RedScore);
    }

    [Fact]
    public void ResultsAreKeptForLateJoinersWithTheCountdownAsItStands()
    {
        var battle = Battle(BattleMode.DM);
        _rounds.Ensure(battle);
        Assert.Null(_rounds.Results(battle.Id));
        _rounds.RequestFinish(battle.Id);
        var results = new BattleFinishedPayload(battle.Id, 1, null, BattleRoundService.FinishWindowMs, 0, 0, []);
        _rounds.RememberResults(battle.Id, 2, results); // another round's results are refused
        Assert.Null(_rounds.Results(battle.Id));
        _rounds.RememberResults(battle.Id, 1, results);
        _time.AdvanceMilliseconds(3_500);
        Assert.Equal(6_500, _rounds.Results(battle.Id)!.RestartInMs);
    }

    [Fact]
    public void ARemovedBattlesRoundIsForgottenOnTheNextTick()
    {
        var battle = Battle(BattleMode.CP);
        _rounds.Tick([battle]);
        Assert.NotNull(_rounds.Snapshot(battle.Id));
        _rounds.Tick([]);
        Assert.Null(_rounds.Snapshot(battle.Id));
    }

    // ── prizes (BattlePrizeCalculate.java) ─────────────────────────────────────────────────────────────────────

    [Fact]
    public void DeathmatchSharesByTheSquareOfTheScore_TheTopPlayerTakingTheRest()
    {
        // Σ = 10² + 0² + 30² × 1² = 1000; the 10 gets (int)(100 × 100 / 1000) = 10, the top player 100 − 10.
        var prizes = BattlePrizes.Calculate([new("b", null, 10), new("a", null, 30), new("c", null, 0)], false, 0, 0, 100);
        Assert.Equal(90, prizes["a"]);
        Assert.Equal(10, prizes["b"]);
        Assert.Equal(0, prizes["c"]);
    }

    [Fact]
    public void EqualScoresShareEvenly_TheFirstOfThemTakingTheRemainder()
    {
        var prizes = BattlePrizes.Calculate([new("a", null, 0), new("b", null, 0), new("c", null, 0)], false, 0, 0, 10);
        Assert.Equal(new[] { 4, 3, 3 }, new[] { prizes["a"], prizes["b"], prizes["c"] });

        // Two tied at the top: Σ = 10² + 20² × 2² = 1700, the 10 gets (int)(90 × 100 / 1700) = 5, the other top 42.
        var tied = BattlePrizes.Calculate([new("a", null, 20), new("b", null, 20), new("c", null, 10)], false, 0, 0, 90);
        Assert.Equal(5, tied["c"]);
        Assert.Equal(42, tied["b"]);
        Assert.Equal(43, tied["a"]);
    }

    [Fact]
    public void TeamsSplitTheFundByTheReferenceFloatDivisors_AndADrawHalvesIt()
    {
        var players = new PrizeEntrant[] { new("r1", Team.Red, 10), new("r2", Team.Red, 10), new("b1", Team.Blue, 7) };
        // ceil(100 / 1.6f) = 63 to the winners, ceil(100 / 2.4f) = 42 to the losers (BattlePrizeCalculate.java:75-81).
        var won = BattlePrizes.Calculate(players, true, 2, 1, 100);
        Assert.Equal(63, won["r1"] + won["r2"]);
        Assert.Equal(32, won["r1"]);
        Assert.Equal(31, won["r2"]);
        Assert.Equal(42, won["b1"]);
        var draw = BattlePrizes.Calculate(players, true, 1, 1, 100);
        Assert.Equal(50, draw["r1"] + draw["r2"]);
        Assert.Equal(50, draw["b1"]);
        Assert.All(BattlePrizes.Calculate(players, true, 1, 0, 0).Values, v => Assert.Equal(0, v));
    }

    private BattleDto Battle(BattleMode mode, int time = 900, int score = 0, int killerRank = 1) => new(
        "round-" + mode, "test", "Test", mode, 8, "a", _time.UtcNow,
        [new PlayerRefDto("a", "A", Rank: killerRank), new PlayerRefDto("a2", "A2")],
        [new PlayerRefDto("b", "B")], TimeLimitSeconds: time, ScoreLimit: score);
}
