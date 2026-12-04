using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// docs/CHAT_COMMANDS_SPEC.md §3.3-§3.4: the two writers of the chat commands —
/// <see cref="PlayerRepository.AdjustCrystalsAsync"/> (<c>/addcry</c>: clamp to 0..int.MaxValue, User.java:181-190) and
/// <see cref="PlayerRepository.AddXpAsync"/> (<c>/addscore</c>: EXACTLY the amount, no ×2, refused below 0, saturating,
/// with the reference's rank-up crystals in the same row, TanksServices.java:73-76).
/// </summary>
public sealed class PlayerProgressWriteTests : IAsyncLifetime
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-progress-tests-{Guid.NewGuid():N}.db");
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private PlayerRepository _players = null!;

    private CancellationToken Ct => _timeout.Token;

    public async Task InitializeAsync()
    {
        var database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await database.InitializeAsync(Ct);
        _players = new PlayerRepository(database);
    }

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── /addcry ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task AdjustCrystals_AddsAndSubtracts_FloorsAtZero_AndSaturatesAtIntMax()
    {
        var id = await NewPlayerAsync("cry_user"); // starts with Progression.StartingCrystals = 5000

        Assert.Equal(5250, (await _players.AdjustCrystalsAsync(id, 250, Ct))!.Crystals);
        Assert.Equal(5000, (await _players.AdjustCrystalsAsync(id, -250, Ct))!.Crystals);
        Assert.Equal(5000, (await _players.AdjustCrystalsAsync(id, 0, Ct))!.Crystals);
        Assert.Equal(0, (await _players.AdjustCrystalsAsync(id, -500_000, Ct))!.Crystals);
        Assert.Equal(0, (await _players.AdjustCrystalsAsync(id, int.MinValue, Ct))!.Crystals);
        Assert.Equal(10, (await _players.AdjustCrystalsAsync(id, 10, Ct))!.Crystals);
        Assert.Equal(int.MaxValue, (await _players.AdjustCrystalsAsync(id, int.MaxValue, Ct))!.Crystals);
        Assert.Equal(int.MaxValue, (await _players.AdjustCrystalsAsync(id, int.MaxValue, Ct))!.Crystals);
        Assert.Equal(int.MaxValue, (await _players.GetByIdAsync(id, Ct))!.Crystals); // persisted
    }

    [Fact]
    public async Task AdjustCrystals_IsNullForAMissingPlayer()
        => Assert.Null(await _players.AdjustCrystalsAsync(Guid.NewGuid().ToString("D"), 5, Ct));

    // ── /addscore ────────────────────────────────────────────────────────────────

    [Fact]
    public async Task AddXp_AddsExactlyTheAmount_AndPaysTheRankUpRewardInTheSameRow()
    {
        var id = await NewPlayerAsync("xp_rankup");

        var change = await _players.AddXpAsync(id, 100, Ct);

        Assert.NotNull(change);
        Assert.False(change!.Refused);
        Assert.Equal((0, 100), (change.Before.TotalXp, change.After.TotalXp)); // not 200: no multiplier
        Assert.Equal(10, change.RewardCrystals);                                // Recruit → Private
        Assert.Equal((5000, 5010), (change.Before.Crystals, change.After.Crystals));
        Assert.Equal((2, "private"), (change.After.ToProfile().Level, change.After.ToProfile().Rank.Id));
        var stored = await _players.GetByIdAsync(id, Ct);
        Assert.Equal((100, 5010), (stored!.TotalXp, stored.Crystals));
    }

    [Fact]
    public async Task AddXp_WithoutARankChange_PaysNothing()
    {
        var id = await NewPlayerAsync("xp_norank");

        var change = await _players.AddXpAsync(id, 50, Ct);

        Assert.Equal((50, 0, 5000), (change!.After.TotalXp, change.RewardCrystals, change.After.Crystals));
        Assert.Equal((1, "recruit"), (change.After.ToProfile().Level, change.After.ToProfile().Rank.Id));
    }

    [Fact]
    public async Task AddXp_ThatWouldGoBelowZero_IsRefused_AndChangesNothing()
    {
        var id = await NewPlayerAsync("xp_negative");
        await _players.AddXpAsync(id, 100, Ct);

        var change = await _players.AddXpAsync(id, -101, Ct);

        Assert.True(change!.Refused);
        Assert.Equal(0, change.RewardCrystals);
        Assert.Equal(change.Before, change.After);
        var stored = await _players.GetByIdAsync(id, Ct);
        Assert.Equal((100, 5010), (stored!.TotalXp, stored.Crystals));

        // Down to exactly 0 is allowed; a fall pays nothing and takes nothing back.
        var fall = await _players.AddXpAsync(id, -100, Ct);
        Assert.False(fall!.Refused);
        Assert.Equal((0, 0, 5010), (fall.After.TotalXp, fall.RewardCrystals, fall.After.Crystals));
    }

    [Fact]
    public async Task AddXp_Saturates_WithoutWrapping_AndPaysOnlyTheFinalRanksReward()
    {
        var id = await NewPlayerAsync("xp_saturate");
        await _players.AddXpAsync(id, 1, Ct);

        var change = await _players.AddXpAsync(id, int.MaxValue, Ct);

        Assert.False(change!.Refused);
        Assert.Equal(int.MaxValue, change.After.TotalXp);
        Assert.Equal(40_000, change.RewardCrystals); // Recruit → Legend: one reward
        Assert.Equal(5000 + 40_000, change.After.Crystals);
        Assert.Equal("Legend", change.After.ToProfile().Rank.Name);

        // At the top already: +N changes nothing and pays nothing.
        var again = await _players.AddXpAsync(id, 5, Ct);
        Assert.Equal((int.MaxValue, 0), (again!.After.TotalXp, again.RewardCrystals));
    }

    [Fact]
    public async Task AddXp_CreditsTheRewardUnderTheCrystalCap()
    {
        var id = await NewPlayerAsync("xp_capped");
        await _players.AdjustCrystalsAsync(id, int.MaxValue, Ct);

        var change = await _players.AddXpAsync(id, 100, Ct);

        Assert.Equal((10, int.MaxValue), (change!.RewardCrystals, change.After.Crystals));
    }

    [Fact]
    public async Task AddXp_IsNullForAMissingPlayer()
        => Assert.Null(await _players.AddXpAsync(Guid.NewGuid().ToString("D"), 5, Ct));

    // ── helpers ──────────────────────────────────────────────────────────────────

    private async Task<string> NewPlayerAsync(string username)
    {
        var created = await _players.CreateAsync(username, "hash", Ct);
        Assert.NotNull(created);
        Assert.Equal((Progression.StartingTotalXp, Progression.StartingCrystals), (created!.TotalXp, created.Crystals));
        return created.Id;
    }

    private void CleanupDatabaseFiles()
    {
        try
        {
            using var probe = new SqliteConnection(new SqliteConnectionStringBuilder
            {
                DataSource = _databasePath,
                Mode = SqliteOpenMode.ReadWriteCreate,
                Pooling = true,
            }.ToString());
            SqliteConnection.ClearPool(probe);
        }
        catch (Exception)
        {
            // best effort
        }

        foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
        {
            try
            {
                File.Delete(_databasePath + suffix);
            }
            catch (IOException)
            {
                // still open by a straggling connection; the temp folder is cleaned by the OS eventually
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }
}
