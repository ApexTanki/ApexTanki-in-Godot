using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// docs/EXPERIENCE_2015.md §6: battle experience reaches the account exactly once. The <see cref="ExperienceLedger"/> keeps
/// what is waiting per player and battle, <see cref="PlayerRepository.ApplyBattleXpAsync"/> applies only what lies above the
/// stored watermark (so a retried or replayed flush adds nothing), the Premium bonus carries its fraction, the rank-up reward
/// is paid in the same row, and <see cref="ExperienceService"/> forgets exactly what was committed.
/// </summary>
public sealed class BattleXpPersistenceTests : IAsyncLifetime
{
    private const string BattleA = "battle-a";
    private const string BattleB = "battle-b";

    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-battle-xp-tests-{Guid.NewGuid():N}.db");
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    // The start-up prune (SqliteDatabase.BattleXpRetentionDays) reads the real clock, so the rows are written at real time.
    private readonly FakeTimeProvider _time = new(DateTimeOffset.UtcNow);
    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;

    private CancellationToken Ct => _timeout.Token;

    public async Task InitializeAsync()
    {
        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _time);
    }

    public Task DisposeAsync()
    {
        SqliteConnection.ClearAllPools();
        foreach (var suffix in new[] { "", "-wal", "-shm" })
        {
            try { File.Delete(_databasePath + suffix); } catch (IOException) { }
        }

        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── ledger ───────────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public void Ledger_KeepsAwardsPerPlayerAndBattle_InOrder_AndForgetsOnlyWhatWasApplied()
    {
        var ledger = new ExperienceLedger(_time);
        var first = ledger.Record("p", BattleA, 10, ExperienceReason.Kill, _time.UtcNow);
        var second = ledger.Record("p", BattleA, 15, ExperienceReason.SharedKill, _time.UtcNow);
        ledger.Record("p", BattleB, 3, ExperienceReason.PointCapture, _time.UtcNow);
        Assert.True(second > first);
        Assert.Equal(0, ledger.Record("p", BattleA, 0, ExperienceReason.Kill, _time.UtcNow)); // nothing to record
        Assert.Equal(0, ledger.Record("", BattleA, 5, ExperienceReason.Kill, _time.UtcNow));

        var pending = Assert.Single(ledger.Snapshot());
        Assert.Equal(2, pending.Battles.Count);
        Assert.Equal(second, pending.Battles.Single(b => b.BattleKey == BattleA).MaxSeq);

        // An award recorded while a write runs survives the acknowledgement of the write.
        var late = ledger.Record("p", BattleA, 7, ExperienceReason.Heal, _time.UtcNow);
        ledger.MarkApplied("p", BattleA, second);
        var left = Assert.Single(ledger.Snapshot()).Battles.Single(b => b.BattleKey == BattleA);
        Assert.Equal(late, Assert.Single(left.Events).Seq);
        ledger.MarkApplied("p", BattleA, late);
        ledger.MarkApplied("p", BattleB, long.MaxValue);
        Assert.Equal(0, ledger.PendingPlayers);
    }

    [Fact]
    public void Ledger_SequencesStartAboveTheClock_SoARestartedServerStillRises()
    {
        var ledger = new ExperienceLedger(_time);
        Assert.True(ledger.Record("p", BattleA, 1, ExperienceReason.Kill, _time.UtcNow) > _time.GetUtcNow().UtcTicks);
    }

    // ── the repository write ──────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Apply_AddsThePoints_AndARetriedFlushAddsNothing()
    {
        var id = await NewPlayerAsync("retry");
        var batch = Batch(BattleA, (1, 10), (2, 15));

        var first = await _players.ApplyBattleXpAsync(id, [batch], 0, 0, Ct);
        Assert.Equal(25, first!.After.TotalXp);
        Assert.Equal(25, first.BaseXp);
        Assert.Equal(2, first.AppliedSeq[BattleA]);

        // The same events again — a retry after a lost acknowledgement — change nothing.
        var again = await _players.ApplyBattleXpAsync(id, [batch], 0, 0, Ct);
        Assert.Equal(25, again!.After.TotalXp);
        Assert.False(again.Changed);
        Assert.Equal(2, again.AppliedSeq[BattleA]);

        // A retry that carries one more event applies only that one.
        var more = await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (1, 10), (2, 15), (3, 5))], 0, 0, Ct);
        Assert.Equal(30, more!.After.TotalXp);
        Assert.Equal(5, more.BaseXp);
        Assert.Equal(30, (await _players.GetByIdAsync(id, Ct))!.TotalXp);
    }

    [Fact]
    public async Task Apply_KeepsOneWatermarkPerBattle()
    {
        var id = await NewPlayerAsync("two_battles");
        await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (5, 10))], 0, 0, Ct);
        // A lower sequence in ANOTHER battle is new there.
        var other = await _players.ApplyBattleXpAsync(id, [Batch(BattleB, (3, 4))], 0, 0, Ct);
        Assert.Equal(14, other!.After.TotalXp);
    }

    [Fact]
    public async Task Apply_PaysTheRankUpRewardOnce_ForTheFinalRank()
    {
        var id = await NewPlayerAsync("rank_up");
        var crystals = (await _players.GetByIdAsync(id, Ct))!.Crystals;

        var change = await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (1, 1_600))], 0, 0, Ct);
        Assert.Equal(1_600, change!.After.TotalXp);
        Assert.Equal(120, change.RewardCrystals); // three ranks crossed, Corporal's reward (ScoreRules)
        Assert.Equal(crystals + 120, change.After.Crystals);

        var replay = await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (1, 1_600))], 0, 0, Ct);
        Assert.Equal(0, replay!.RewardCrystals);
        Assert.Equal(crystals + 120, (await _players.GetByIdAsync(id, Ct))!.Crystals);
    }

    [Fact]
    public async Task Apply_AddsFiftyPercentWhilePremiumRuns_CarryingTheFraction()
    {
        var id = await NewPlayerAsync("premium");
        await SetPremiumUntilAsync(id, _time.UtcNow.AddDays(1));

        var first = await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (1, 15))], 50, 0, Ct);
        Assert.Equal(7, first!.PremiumXp); // 7.5 → 7, 0.5 kept
        Assert.Equal(22, first.After.TotalXp);
        var second = await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (2, 5))], 50, 0, Ct);
        Assert.Equal(3, second!.PremiumXp); // 2.5 + 0.5
        Assert.Equal(30, second.After.TotalXp); // 20 points + 10 bonus: exactly 50 %
    }

    [Fact]
    public async Task Apply_GivesNoBonusForAwardsEarnedAfterPremiumEnded()
    {
        var id = await NewPlayerAsync("expired");
        var end = _time.UtcNow.AddMinutes(1);
        await SetPremiumUntilAsync(id, end);
        var batch = new PendingBattleExperience(BattleA,
        [
            new ExperienceEvent(1, BattleA, 10, ExperienceReason.Kill, end.AddSeconds(-1)),
            new ExperienceEvent(2, BattleA, 10, ExperienceReason.Kill, end.AddSeconds(1)),
        ]);

        var change = await _players.ApplyBattleXpAsync(id, [batch], 50, 0, Ct);
        Assert.Equal(5, change!.PremiumXp);
        Assert.Equal(25, change.After.TotalXp);
    }

    [Fact]
    public async Task Apply_WithoutPremium_GivesThePointsExactly_AndAnExtraPercentAppliesToAll()
    {
        var id = await NewPlayerAsync("plain");
        Assert.Equal(10, (await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (1, 10))], 50, 0, Ct))!.After.TotalXp);
        Assert.Equal(26, (await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (2, 8))], 50, 100, Ct))!.After.TotalXp);
    }

    [Fact]
    public async Task Apply_SaturatesAtIntMax_AndIsNullForAMissingPlayer()
    {
        var id = await NewPlayerAsync("saturate");
        await _players.AddXpAsync(id, int.MaxValue - 5, Ct);
        var change = await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (1, 10))], 0, 0, Ct);
        Assert.Equal(int.MaxValue, change!.After.TotalXp);
        Assert.Null(await _players.ApplyBattleXpAsync(Guid.NewGuid().ToString("D"), [Batch(BattleA, (1, 10))], 0, 0, Ct));
    }

    // ── the service ───────────────────────────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Flush_WritesEveryPlayer_ForgetsWhatWasWritten_AndDropsAMissingAccount()
    {
        var a = await NewPlayerAsync("flush_a");
        var b = await NewPlayerAsync("flush_b");
        var ledger = new ExperienceLedger(_time);
        var service = new ExperienceService(ledger, _players, new ExperienceOptions());
        ledger.Record(a, BattleA, 10, ExperienceReason.Kill, _time.UtcNow);
        ledger.Record(b, BattleA, 15, ExperienceReason.SharedKill, _time.UtcNow);
        ledger.Record("ghost", BattleA, 99, ExperienceReason.Kill, _time.UtcNow);

        var results = await service.FlushAsync(cancellationToken: Ct);

        Assert.Equal(2, results.Count);
        Assert.Equal(0, ledger.PendingPlayers);
        Assert.Equal(10, (await _players.GetByIdAsync(a, Ct))!.TotalXp);
        Assert.Equal(15, (await _players.GetByIdAsync(b, Ct))!.TotalXp);
        Assert.Empty(await service.FlushAsync(cancellationToken: Ct));
    }

    [Fact]
    public async Task Flush_KeepsTheAwardsOfAFailedWrite_AndTheRetryCountsThemOnce()
    {
        var id = await NewPlayerAsync("flaky");
        var ledger = new ExperienceLedger(_time);
        var service = new ExperienceService(ledger, _players, new ExperienceOptions());
        ledger.Record(id, BattleA, 10, ExperienceReason.Kill, _time.UtcNow);

        // The write fails half-way (its watermark table is gone): the transaction rolls back and the award stays queued.
        await ExecuteAsync("DROP TABLE player_xp_battles;");
        Assert.Empty(await service.FlushAsync(cancellationToken: Ct));
        Assert.Equal(1, ledger.PendingPlayers);
        Assert.Equal(0, (await _players.GetByIdAsync(id, Ct))!.TotalXp);

        await _database.InitializeAsync(Ct); // the table is back
        Assert.Single(await service.FlushAsync(cancellationToken: Ct));
        Assert.Equal(0, ledger.PendingPlayers);
        Assert.Equal(10, (await _players.GetByIdAsync(id, Ct))!.TotalXp);
    }

    [Fact]
    public async Task TheWatermarkSurvivesARestart_SoAReplayAfterReopeningAddsNothing()
    {
        var id = await NewPlayerAsync("restart");
        var batch = Batch(BattleA, (7, 40));
        await _players.ApplyBattleXpAsync(id, [batch], 0, 0, Ct);

        // A fresh database object over the same file, as after a server restart.
        var reopened = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await reopened.InitializeAsync(Ct);
        var players = new PlayerRepository(reopened, _time);
        var replay = await players.ApplyBattleXpAsync(id, [batch], 0, 0, Ct);
        Assert.Equal(40, replay!.After.TotalXp);
        Assert.False(replay.Changed);
    }

    [Fact]
    public async Task StartUpPrunesWatermarksOlderThanAWeek_AndKeepsNewerOnes()
    {
        var id = await NewPlayerAsync("prune");
        await _players.ApplyBattleXpAsync(id, [Batch(BattleA, (1, 10))], 0, 0, Ct);
        var old = new PlayerRepository(_database, new FakeTimeProvider(DateTimeOffset.UtcNow.AddDays(-8)));
        await old.ApplyBattleXpAsync(id, [Batch(BattleB, (1, 10))], 0, 0, Ct);

        await _database.InitializeAsync(Ct);

        await using var connection = await _database.OpenConnectionAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = "SELECT battle_key FROM player_xp_battles WHERE player_id = @id;";
        command.Parameters.AddWithValue("@id", id);
        Assert.Equal(BattleA, await command.ExecuteScalarAsync(Ct));
        Assert.Equal(20, (await _players.GetByIdAsync(id, Ct))!.TotalXp); // the experience itself is never pruned
    }

    private PendingBattleExperience Batch(string battle, params (long Seq, int Points)[] events)
        => new(battle, [.. events.Select(e => new ExperienceEvent(e.Seq, battle, e.Points, ExperienceReason.Kill, _time.UtcNow))]);

    private async Task<string> NewPlayerAsync(string name)
        => (await _players.CreateAsync(name, "hash", Ct))!.Id;

    private async Task ExecuteAsync(string sql)
    {
        await using var connection = await _database.OpenConnectionAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = sql;
        await command.ExecuteNonQueryAsync(Ct);
    }

    private async Task SetPremiumUntilAsync(string id, DateTime untilUtc)
    {
        await using var connection = await _database.OpenConnectionAsync(Ct);
        await using var command = connection.CreateCommand();
        command.CommandText = "INSERT OR REPLACE INTO player_premium (player_id, until_utc) VALUES (@id, @until);";
        command.Parameters.AddWithValue("@id", id);
        command.Parameters.AddWithValue("@until", untilUtc.ToString("O", System.Globalization.CultureInfo.InvariantCulture));
        await command.ExecuteNonQueryAsync(Ct);
    }
}
