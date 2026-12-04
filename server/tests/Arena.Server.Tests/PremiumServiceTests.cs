using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Garage;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Garage;
using Arena.Server.Garage.Containers;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Shop;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The premium account on a private SQLite file and a fake clock (owner request of 2026-10-25, the RSC premium port): the grant and
/// extension maths, the welcome / welcome-back greeting, the premium paint granted with the days and taken back — with the mount reset
/// to the default paint — by the expiry sweep, the three grant paths (container, promo code, the service's own grant used by
/// <c>/addprem</c>) writing all of it in their one transaction, the batch reader, and the profile JSON that leaves the premium keys
/// out for a player without one.
/// </summary>
public sealed class PremiumServiceTests : IAsyncLifetime
{
    private readonly FakeTimeProvider _clock = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(60));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-premium-tests-{Guid.NewGuid():N}.db");
    private readonly GarageCatalog _catalog = new();

    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;
    private GarageRepository _repository = null!;
    private GarageService _garage = null!;
    private PremiumService _premium = null!;

    private CancellationToken Ct => _timeout.Token;

    public async Task InitializeAsync()
    {
        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _clock);
        _repository = new GarageRepository(_database, _clock);
        _garage = new GarageService(_catalog, _repository, new GarageOptions(), _clock);
        _premium = new PremiumService(_database, _repository, _clock);
    }

    public Task DisposeAsync()
    {
        try
        {
            SqliteConnection.ClearAllPools();
        }
        catch (Exception)
        {
            // best effort
        }

        foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
        {
            try { File.Delete(_databasePath + suffix); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }

        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── catalog ──────────────────────────────────────────────────────────────────

    [Fact]
    public void ThePremiumPaint_IsAGaragePaintThatIsNeverSold_AndNotTheRemovedFolderId()
    {
        Assert.True(_catalog.TryGet(PremiumService.PaintId, out var paint));
        Assert.Equal(GarageCategories.Paint, paint.Category);
        Assert.False(paint.Purchasable);
        Assert.Equal(("Premium", "Премиум"), (paint.Name.En, paint.Name.Ru));
        Assert.Contains("Premium Account", paint.Description.En, StringComparison.Ordinal);
        Assert.Contains("Премиум-аккаунт", paint.Description.Ru, StringComparison.Ordinal);
        Assert.NotEqual("premium", PremiumService.PaintId);
        Assert.DoesNotContain(PremiumService.PaintId, GarageCatalog.RemovedFolderPaintIds);
    }

    [Fact]
    public async Task ThePremiumPaint_CannotBeBought()
    {
        var playerId = await CreatePlayerAsync();
        var bought = await _garage.BuyAsync(playerId, PremiumService.PaintId, Ct);
        Assert.Equal(ErrorCodes.NotForSale, bought.ErrorCode);
    }

    // ── grant / extension maths ──────────────────────────────────────────────────

    [Fact]
    public async Task AFirstGrant_RunsFromNow_GivesThePaintUnmounted_AndGreetsWithWelcome()
    {
        var playerId = await CreatePlayerAsync();
        Assert.False(await _premium.IsActiveAsync(playerId, Ct));
        Assert.Null(await _premium.GetUntilAsync(playerId, Ct));

        var granted = AssertOk(await _premium.GrantDaysAsync(playerId, 3, Ct));

        Assert.Equal(_clock.UtcNow.AddDays(3), granted.Player!.PremiumUntilUtc);
        Assert.Equal(PremiumWelcomeKinds.Welcome, granted.Player.PremiumWelcome);
        Assert.Contains(granted.State!.Items, i => i.ItemId == PremiumService.PaintId && i.Modification == 0);
        Assert.Equal(GarageRepository.DefaultPaintId, granted.State.Equipped.PaintId);
        Assert.True(await _premium.IsActiveAsync(playerId, Ct));

        var profile = granted.Player.ToProfile(_clock.UtcNow);
        Assert.Equal(_clock.UtcNow.AddDays(3), profile.PremiumUntilUtc);
        Assert.Equal(PremiumWelcomeKinds.Welcome, profile.PremiumWelcome);
    }

    [Fact]
    public async Task AnExtensionWhileRunning_AddsToTheEnd_AndKeepsThePendingGreeting()
    {
        var playerId = await CreatePlayerAsync();
        AssertOk(await _premium.GrantDaysAsync(playerId, 2, Ct));
        _clock.Advance(TimeSpan.FromHours(30));

        var extended = AssertOk(await _premium.GrantDaysAsync(playerId, 5, Ct));

        Assert.Equal(FakeTimeProvider.DefaultStart.UtcDateTime.AddDays(7), extended.Player!.PremiumUntilUtc);
        Assert.Equal(PremiumWelcomeKinds.Welcome, extended.Player.PremiumWelcome);

        // Seen, then extended again: an extension greets nobody.
        Assert.Null((await _premium.MarkWelcomeSeenAsync(playerId, Ct))!.PremiumWelcome);
        var again = AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct));
        Assert.Equal(FakeTimeProvider.DefaultStart.UtcDateTime.AddDays(8), again.Player!.PremiumUntilUtc);
        Assert.Null(again.Player.PremiumWelcome);
        Assert.Null(again.Player.ToProfile(_clock.UtcNow).PremiumWelcome);
    }

    [Fact]
    public async Task AGrantAfterALapse_RunsFromNowAgain_AndGreetsWithWelcomeBack()
    {
        var playerId = await CreatePlayerAsync();
        AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct));
        await _premium.MarkWelcomeSeenAsync(playerId, Ct);
        _clock.Advance(TimeSpan.FromDays(10));

        var back = AssertOk(await _premium.GrantDaysAsync(playerId, 2, Ct));

        Assert.Equal(_clock.UtcNow.AddDays(2), back.Player!.PremiumUntilUtc);
        Assert.Equal(PremiumWelcomeKinds.Return, back.Player.PremiumWelcome);
    }

    [Fact]
    public async Task AGrantEndingExactlyNow_HasLapsed()
    {
        var playerId = await CreatePlayerAsync();
        AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct));
        _clock.Advance(TimeSpan.FromDays(1));

        Assert.False(await _premium.IsActiveAsync(playerId, Ct));
        var back = AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct));
        Assert.Equal(_clock.UtcNow.AddDays(1), back.Player!.PremiumUntilUtc);
        Assert.Equal(PremiumWelcomeKinds.Return, back.Player.PremiumWelcome);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(-1)]
    [InlineData(PremiumService.MaxGrantDays + 1)]
    public async Task DaysOutsideTheRange_AreRefused_AndWriteNothing(int days)
    {
        var playerId = await CreatePlayerAsync();
        var refused = await _premium.GrantDaysAsync(playerId, days, Ct);
        Assert.Equal(ErrorCodes.InvalidQuantity, refused.ErrorCode);
        Assert.Null(await _premium.GetUntilAsync(playerId, Ct));
    }

    [Fact]
    public async Task TheLongestGrant_IsTenYears()
    {
        var playerId = await CreatePlayerAsync();
        var granted = AssertOk(await _premium.GrantDaysAsync(playerId, PremiumService.MaxGrantDays, Ct));
        Assert.Equal(_clock.UtcNow.AddDays(3650), granted.Player!.PremiumUntilUtc);
    }

    [Fact]
    public async Task AnUnknownPlayer_IsUnauthorized()
        => Assert.Equal(ErrorCodes.Unauthorized, (await _premium.GrantDaysAsync("no-such-player", 1, Ct)).ErrorCode);

    // ── the batch reader ─────────────────────────────────────────────────────────

    [Fact]
    public async Task TheBatchReader_ReturnsOnlyThePlayersWhosePremiumRunsNow()
    {
        var running = await CreatePlayerAsync();
        var lapsed = await CreatePlayerAsync();
        var never = await CreatePlayerAsync();
        AssertOk(await _premium.GrantDaysAsync(lapsed, 1, Ct));
        _clock.Advance(TimeSpan.FromDays(2));
        AssertOk(await _premium.GrantDaysAsync(running, 1, Ct));

        var active = await _premium.GetActiveAsync([running, lapsed, never, running], Ct);

        Assert.Equal([running], active.ToArray());
        Assert.Empty(await _premium.GetActiveAsync([], Ct));
    }

    // ── the expiry sweep ─────────────────────────────────────────────────────────

    [Fact]
    public async Task TheSweep_TakesThePaintBackOnceItRunsOut_AndMountsTheDefaultPaint()
    {
        var playerId = await CreatePlayerAsync();
        AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct));
        var mounted = await _garage.EquipAsync(playerId, PremiumService.PaintId, Ct);
        Assert.True(mounted.IsSuccess, mounted.ErrorCode);
        Assert.Equal(PremiumService.PaintId, mounted.Response!.Garage.Equipped.PaintId);

        // Still running a second before the end: the sweep changes nothing.
        _clock.Advance(TimeSpan.FromDays(1) - TimeSpan.FromSeconds(1));
        Assert.Empty(await _premium.ExpireDueAsync(Ct));
        Assert.Contains((await _repository.GetStateAsync(playerId, Ct)).Items, i => i.ItemId == PremiumService.PaintId);

        _clock.Advance(TimeSpan.FromSeconds(1));
        var expired = Assert.Single(await _premium.ExpireDueAsync(Ct));

        Assert.Equal(playerId, expired.Player.Id);
        Assert.DoesNotContain(expired.Garage.Items, i => i.ItemId == PremiumService.PaintId);
        Assert.Equal(GarageRepository.DefaultPaintId, expired.Garage.Equipped.PaintId);
        Assert.Contains(expired.Garage.Items, i => i.ItemId == GarageRepository.DefaultPaintId);
        Assert.Null(expired.Player.PremiumWelcome);
        var profile = expired.Player.ToProfile(_clock.UtcNow);
        Assert.Null(profile.PremiumUntilUtc);
        Assert.Null(profile.PremiumWelcome);

        // Nothing left to take back: the next sweep finds nobody, and the row stays (the next grant is a "welcome back").
        Assert.Empty(await _premium.ExpireDueAsync(Ct));
        Assert.NotNull(await _premium.GetUntilAsync(playerId, Ct));
    }

    [Fact]
    public async Task TheSweep_KeepsTheMountedPaintOfAPlayerWhoWoreAnother()
    {
        var playerId = await CreatePlayerAsync();
        AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct));
        Assert.True((await _garage.EquipAsync(playerId, "holiday", Ct)).IsSuccess);
        _clock.Advance(TimeSpan.FromDays(2));

        var expired = Assert.Single(await _premium.ExpireDueAsync(Ct));

        Assert.Equal("holiday", expired.Garage.Equipped.PaintId);
        Assert.DoesNotContain(expired.Garage.Items, i => i.ItemId == PremiumService.PaintId);
    }

    [Fact]
    public async Task TheSweep_LeavesARunningPremiumAlone()
    {
        var running = await CreatePlayerAsync();
        var lapsed = await CreatePlayerAsync();
        AssertOk(await _premium.GrantDaysAsync(lapsed, 1, Ct));
        AssertOk(await _premium.GrantDaysAsync(running, 30, Ct));
        _clock.Advance(TimeSpan.FromDays(2));

        var expired = Assert.Single(await _premium.ExpireDueAsync(Ct));

        Assert.Equal(lapsed, expired.Player.Id);
        Assert.Contains((await _repository.GetStateAsync(running, Ct)).Items, i => i.ItemId == PremiumService.PaintId);
    }

    [Fact]
    public async Task ExpirePremium_InATransaction_RefusesWhileTheEndIsLater_SoAGrantThatRacedTheSweepWins()
    {
        var playerId = await CreatePlayerAsync();
        AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct));
        var expiredAt = _clock.UtcNow.AddDays(1);
        AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct)); // extended to 2 days

        var changed = false;
        var outcome = await _repository.ExecuteAsync(playerId, async (tx, ct) =>
        {
            changed = await tx.ExpirePremiumAsync(expiredAt, ct);
            return null;
        }, Ct);

        Assert.True(outcome.IsSuccess);
        Assert.False(changed);
        Assert.Contains(outcome.State!.Items, i => i.ItemId == PremiumService.PaintId);
    }

    // ── the other grant paths: container, promo code ─────────────────────────────

    [Fact]
    public async Task AContainersPremiumDays_BringThePaintAndTheGreeting_InTheOpeningsTransaction()
    {
        var playerId = await CreatePlayerAsync();
        var premiumOnly = new ContainerCatalog(_catalog,
        [
            new ContainerPrize("premium", ContainerPrizeKind.Premium, 1.0, 1, 2, null, [], new LocalizedTextDto("2 days of Premium", "2 дня Премиум-аккаунта")),
        ]);
        var containers = new ContainerService(premiumOnly, _repository, new FixedRandom(), _clock);

        var opened = await containers.OpenAsync(playerId, ContainerCatalog.DefaultContainerId, 1, "premium-open", Ct);

        Assert.True(opened.IsSuccess, opened.ErrorCode);
        var response = opened.Response!;
        Assert.Equal(_clock.UtcNow.AddDays(2), response.Player.PremiumUntilUtc);
        Assert.Equal(PremiumWelcomeKinds.Welcome, response.Player.PremiumWelcome);
        Assert.Contains(response.Garage.Items, i => i.ItemId == PremiumService.PaintId);
    }

    [Fact]
    public async Task APromoCodesPremiumDays_AreGrantedWithThePaint_AndOnTheWire()
    {
        var playerId = await CreatePlayerAsync();
        var code = new PromoCodeDefinition("PREMTEST", null, 100, 0, ContainerCatalog.DefaultContainerId, PremiumDays: 7);

        var redeemed = await _garage.RedeemPromoAsync(playerId, code, Ct);

        Assert.True(redeemed.IsSuccess, redeemed.ErrorCode);
        var response = redeemed.Response!;
        Assert.Equal(7, response.Promo.PremiumDays);
        Assert.Equal(_clock.UtcNow.AddDays(7), response.Player.PremiumUntilUtc);
        Assert.Equal(PremiumWelcomeKinds.Welcome, response.Player.PremiumWelcome);
        Assert.Contains(response.Garage.Items, i => i.ItemId == PremiumService.PaintId);
        using var json = JsonDocument.Parse(JsonSerializer.Serialize(response, ArenaJson.Options));
        Assert.Equal(7, json.RootElement.GetProperty("promo").GetProperty("premiumDays").GetInt32());

        // A second use changes nothing: the premium stays where the first one put it.
        Assert.Equal(ErrorCodes.PromoAlreadyUsed, (await _garage.RedeemPromoAsync(playerId, code, Ct)).ErrorCode);
        Assert.Equal(_clock.UtcNow.AddDays(7), await _premium.GetUntilAsync(playerId, Ct));
    }

    [Fact]
    public async Task APromoCodeWithoutPremium_LeavesPremiumDaysOffTheWire()
    {
        var playerId = await CreatePlayerAsync();
        var code = new PromoCodeDefinition("PLAINTEST", null, 100, 0, ContainerCatalog.DefaultContainerId);

        var redeemed = await _garage.RedeemPromoAsync(playerId, code, Ct);

        Assert.True(redeemed.IsSuccess, redeemed.ErrorCode);
        Assert.Null(redeemed.Response!.Promo.PremiumDays);
        Assert.Null(await _premium.GetUntilAsync(playerId, Ct));
        using var json = JsonDocument.Parse(JsonSerializer.Serialize(redeemed.Response, ArenaJson.Options));
        Assert.False(json.RootElement.GetProperty("promo").TryGetProperty("premiumDays", out _));
        Assert.False(json.RootElement.GetProperty("player").TryGetProperty("premiumUntilUtc", out _));
        Assert.All(PromoCodes.All, p => Assert.Equal(0, p.PremiumDays)); // no shipped code gives premium (owner decision)
    }

    // ── the wire ─────────────────────────────────────────────────────────────────

    [Fact]
    public async Task TheProfileJson_LeavesThePremiumKeysOut_WithoutARunningPremium()
    {
        var playerId = await CreatePlayerAsync();
        var plain = (await _players.GetByIdAsync(playerId, Ct))!;
        using (var json = JsonDocument.Parse(JsonSerializer.Serialize(plain.ToProfile(_clock.UtcNow), ArenaJson.Options)))
        {
            Assert.False(json.RootElement.TryGetProperty("premiumUntilUtc", out _));
            Assert.False(json.RootElement.TryGetProperty("premiumWelcome", out _));
        }

        AssertOk(await _premium.GrantDaysAsync(playerId, 1, Ct));
        var premium = (await _players.GetByIdAsync(playerId, Ct))!;
        using (var json = JsonDocument.Parse(JsonSerializer.Serialize(premium.ToProfile(_clock.UtcNow), ArenaJson.Options)))
        {
            Assert.Equal(_clock.UtcNow.AddDays(1), json.RootElement.GetProperty("premiumUntilUtc").GetDateTime().ToUniversalTime());
            Assert.EndsWith("Z", json.RootElement.GetProperty("premiumUntilUtc").GetString(), StringComparison.Ordinal);
            Assert.Equal("welcome", json.RootElement.GetProperty("premiumWelcome").GetString());
        }

        // Run out (not swept yet): the row is still there, but the profile reads as no premium at all.
        _clock.Advance(TimeSpan.FromDays(1));
        using (var json = JsonDocument.Parse(JsonSerializer.Serialize(premium.ToProfile(_clock.UtcNow), ArenaJson.Options)))
        {
            Assert.False(json.RootElement.TryGetProperty("premiumUntilUtc", out _));
            Assert.False(json.RootElement.TryGetProperty("premiumWelcome", out _));
        }
    }

    [Fact]
    public void ThePlayerRefJson_LeavesPremiumOut_UnlessTrue()
    {
        using var plain = JsonDocument.Parse(JsonSerializer.Serialize(new PlayerRefDto("id", "name", Rank: 3), ArenaJson.Options));
        Assert.False(plain.RootElement.TryGetProperty("premium", out _));
        using var premium = JsonDocument.Parse(JsonSerializer.Serialize(new PlayerRefDto("id", "name", Rank: 3, Premium: true), ArenaJson.Options));
        Assert.True(premium.RootElement.GetProperty("premium").GetBoolean());

        using var row = JsonDocument.Parse(JsonSerializer.Serialize(new BattleResultRowDto("id", "name", "none", 1, 0, 0, 0, 10), ArenaJson.Options));
        Assert.False(row.RootElement.TryGetProperty("premium", out _));
        Assert.False(row.RootElement.TryGetProperty("premiumBonus", out _));
    }

    [Fact]
    public async Task AnOlderPremiumTable_GetsTheWelcomeColumn_WithNoGreetingPending()
    {
        var path = Path.Combine(Path.GetTempPath(), $"arena-premium-legacy-{Guid.NewGuid():N}.db");
        try
        {
            await using (var legacy = new SqliteConnection($"Data Source={path}"))
            {
                await legacy.OpenAsync(Ct);
                await using var create = legacy.CreateCommand();
                create.CommandText = """
                    CREATE TABLE player_premium (player_id TEXT PRIMARY KEY, until_utc TEXT NOT NULL);
                    INSERT INTO player_premium (player_id, until_utc) VALUES ('p1', '2030-01-01T00:00:00.0000000Z');
                    """;
                await create.ExecuteNonQueryAsync(Ct);
            }

            var database = new SqliteDatabase(new DatabaseOptions { Path = path });
            await database.InitializeAsync(Ct);
            await database.InitializeAsync(Ct); // idempotent

            await using var connection = await database.OpenConnectionAsync(Ct);
            await using var read = connection.CreateCommand();
            read.CommandText = "SELECT until_utc, welcome_pending FROM player_premium WHERE player_id = 'p1';";
            await using var reader = await read.ExecuteReaderAsync(Ct);
            Assert.True(await reader.ReadAsync(Ct));
            Assert.Equal("2030-01-01T00:00:00.0000000Z", reader.GetString(0));
            Assert.True(reader.IsDBNull(1));
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            foreach (var suffix in new[] { "", "-wal", "-shm" })
            {
                try { File.Delete(path + suffix); } catch (IOException) { }
            }
        }
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>Always the first prize of the table; never asked for a pool item.</summary>
    private sealed class FixedRandom : IContainerRandom
    {
        public double NextDouble() => 0.0;

        public int Next(int maxExclusive) => 0;
    }

    private async Task<string> CreatePlayerAsync()
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("prem"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        await _repository.EnsureDefaultLoadoutAsync(record!.Id, Ct);
        return record.Id;
    }

    private static GarageMutationOutcome AssertOk(GarageMutationOutcome outcome)
    {
        Assert.True(outcome.IsSuccess, outcome.ErrorCode);
        return outcome;
    }
}
