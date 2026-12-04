using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Garage;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Garage.Containers;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

public sealed class ShotEffectsTests : IAsyncLifetime
{
    private readonly string _dbPath = Path.Combine(Path.GetTempPath(), $"arena-shot-effects-{Guid.NewGuid():N}.db");
    private readonly FakeTimeProvider _clock = new();
    private readonly GarageCatalog _catalog = new();
    private SqliteDatabase _database = null!;
    private GarageRepository _repository = null!;
    private GarageService _garage = null!;
    private PlayerRepository _players = null!;
    private const string Container = ContainerCatalog.DefaultContainerId;
    private static CancellationToken Ct => CancellationToken.None;

    public async Task InitializeAsync()
    {
        _database = new SqliteDatabase(new DatabaseOptions { Path = _dbPath });
        await _database.InitializeAsync(Ct);
        _repository = new GarageRepository(_database, _clock);
        _players = new PlayerRepository(_database, _clock);
        _garage = new GarageService(_catalog, _repository, new GarageOptions(), _clock);
    }

    public Task DisposeAsync()
    {
        using var probe = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = _dbPath, Pooling = true }.ToString());
        SqliteConnection.ClearPool(probe);
        foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
            try { File.Delete(_dbPath + suffix); } catch (IOException) { }
        return Task.CompletedTask;
    }

    [Fact]
    public void Catalog_ColorsBelongToThe2018And2019Turrets_AndHaveUniqueIds()
    {
        Assert.Equal(50, ShotEffectCatalog.All.Count);
        Assert.Equal(50, ShotEffectCatalog.All.Select(e => e.Id).Distinct().Count());
        Assert.Equal(new[] { "firebird", "freeze", "hammer", "isida", "railgun", "ricochet", "shaft", "striker", "twins" },
            ShotEffectCatalog.All.Select(e => e.TurretId).Distinct().Order().ToArray());
        foreach (var effect in ShotEffectCatalog.All)
        {
            Assert.Equal(effect, ShotEffectCatalog.Find(effect.Id));
            Assert.False(string.IsNullOrWhiteSpace(effect.Name.En));
            Assert.False(string.IsNullOrWhiteSpace(effect.Name.Ru));
        }
    }

    [Fact]
    public async Task NewPlayer_HasEveryShotColorForFree_AndCanMountWithoutOwningTheTurret()
    {
        var id = await Player();
        var before = await _garage.GetStateAsync(id, Ct);
        Assert.Equal(ShotEffectCatalog.All.Select(e => e.Id), before.ShotEffects.Owned);
        Assert.Empty(before.ShotEffects.Mounted);
        var effect = ShotEffectCatalog.All.First();
        Assert.DoesNotContain(before.Items, item => item.ItemId == effect.TurretId);
        var result = await _garage.MountShotEffectAsync(id, effect.TurretId, effect.Id, Ct);
        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(effect.Id, result.Response!.Garage.ShotEffects.Mounted[effect.TurretId]);
        Assert.Equal(before.Items, result.Response.Garage.Items);
        Assert.Equal(before.Equipped, result.Response.Garage.Equipped);
        Assert.Empty(result.Response.Garage.Skins.Owned);
    }

    [Fact]
    public async Task InvalidColorAndWrongTurret_AreStillRefused()
    {
        var id = await Player();
        var effect = ShotEffectCatalog.All.First();
        Assert.False((await _garage.MountShotEffectAsync(id, "smoky", effect.Id, Ct)).IsSuccess);
        Assert.False((await _garage.MountShotEffectAsync(id, effect.TurretId, "not-a-color", Ct)).IsSuccess);
        Assert.False((await _garage.MountShotEffectAsync(id, "hunter", null, Ct)).IsSuccess);
        Assert.True((await _garage.MountShotEffectAsync(id, effect.TurretId, null, Ct)).IsSuccess);
        Assert.Empty((await _garage.GetStateAsync(id, Ct)).ShotEffects.Mounted);
    }

    [Fact]
    public async Task MountedColor_IsIndependentOfModelSkin_AndSurvivesReopeningDatabase()
    {
        var id = await Player();
        var effect = ShotEffectCatalog.All.First(e => e.TurretId == "railgun");
        await Give(id, effect, "railgun_xt");
        Assert.True((await _garage.MountSkinAsync(id, "railgun", "railgun_xt", Ct)).IsSuccess);
        var result = await _garage.MountShotEffectAsync(id, " RAILGUN ", effect.Id.ToUpperInvariant(), Ct);
        Assert.True(result.IsSuccess, result.ErrorCode);
        var state = result.Response!.Garage;
        Assert.Equal("railgun_xt", state.Skins.Mounted["railgun"]);
        Assert.Equal(effect.Id, state.ShotEffects.Mounted["railgun"]);
        Assert.Equal(new[] { "railgun_xt" }, state.Skins.Owned);
        Assert.Equal(50, state.ShotEffects.Owned.Count);
        await InitializeAsync();
        state = await _garage.GetStateAsync(id, Ct);
        Assert.Equal(effect.Id, state.ShotEffects.Mounted["railgun"]);
        Assert.Equal("railgun_xt", state.Skins.Mounted["railgun"]);
        Assert.True((await _garage.MountShotEffectAsync(id, "railgun", null, Ct)).IsSuccess);
        state = await _garage.GetStateAsync(id, Ct);
        Assert.Empty(state.ShotEffects.Mounted);
        Assert.Equal(50, state.ShotEffects.Owned.Count);
        Assert.Equal("railgun_xt", state.Skins.Mounted["railgun"]);
    }

    [Fact]
    public async Task EveryColor_CanBeMountedAndReplaced_WithoutCrystalsOrWeaponModificationChanging()
    {
        var id = await Player();
        var before = (await _players.GetByIdAsync(id, Ct))!.Crystals;
        foreach (var effect in ShotEffectCatalog.All)
        {
            var result = await _garage.MountShotEffectAsync(id, effect.TurretId, effect.Id, Ct);
            Assert.True(result.IsSuccess, result.ErrorCode);
            Assert.Equal(effect.Id, result.Response!.Garage.ShotEffects.Mounted[effect.TurretId]);
        }
        Assert.Equal(before, (await _players.GetByIdAsync(id, Ct))!.Crystals);
        Assert.Equal(9, (await _garage.GetStateAsync(id, Ct)).ShotEffects.Mounted.Count);
        Assert.Equal(0, (await _garage.GetStateAsync(id, Ct)).Items.Single(i => i.ItemId == "smoky").Modification);
    }

    [Fact]
    public async Task Loadout_PublishesTheSelectedColorOnlyWithItsTurret_AndDoesNotCauseAnEquipmentPenalty()
    {
        var id = await Player();
        var effect = ShotEffectCatalog.All.First(e => e.TurretId == "railgun");
        Assert.True((await _garage.MountShotEffectAsync(id, "railgun", effect.Id, Ct)).IsSuccess);
        var source = new GarageLoadoutSource(_garage, _catalog);
        Assert.Null((await source.GetLoadoutAsync(id, Ct)).ShotEffectId);
        await _repository.ExecuteAsync(id, async (tx, ct) => { await tx.UpsertItemAsync("railgun", 3, ct); return null; }, Ct);
        Assert.True((await _garage.EquipAsync(id, "railgun", Ct)).IsSuccess);
        var loadout = await source.GetLoadoutAsync(id, Ct);
        Assert.Equal(3, loadout.TurretModification);
        Assert.Equal(effect.Id, loadout.ShotEffectId);
        var standard = loadout with { ShotEffectId = null };
        Assert.True(standard.SameEquipmentAs(loadout));
        Assert.Equal(effect.Id, standard.RefreshedFrom(loadout).ShotEffectId);
        Assert.Equal(effect.Id, loadout.ToWire().ShotEffectId);
        using var wire = JsonDocument.Parse(JsonSerializer.Serialize(loadout.ToWire(), ArenaJson.Options));
        Assert.Equal(effect.Id, wire.RootElement.GetProperty("shotEffectId").GetString());
        Assert.Null(standard.RefreshedFrom(loadout with { TurretId = "smoky" }).ShotEffectId);
    }

    [Fact]
    public void FreeColors_AreNotContainerPrizes_AndDoNotChangeExistingOdds()
    {
        var containers = new ContainerCatalog(_catalog);
        Assert.DoesNotContain(containers.Prizes, p => p.Kind == ContainerPrizeKind.ShotEffectPool);
        Assert.Equal(ContainerPrizes.PaintPoolsWeight, GarageCatalog.ContainerPaintPools.Sum(pool => containers.Prizes.Single(p => p.Id == "paint_" + pool.Name).Weight), 9);
        Assert.Equal(100.0, containers.Prizes.Sum(p => p.Weight), 6);
    }

    private async Task<string> Player()
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("e"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        await _repository.EnsureDefaultLoadoutAsync(record!.Id, Ct);
        return record.Id;
    }
    private async Task Give(string id, GarageShotEffect effect, string? skinId = null)
    {
        var result = await _repository.ExecuteAsync(id, async (tx, ct) =>
        {
            await tx.AddSkinAsync(effect.Id, GarageShotEffectSql.Bucket(effect.TurretId), ct);
            if (skinId is not null) await tx.AddSkinAsync(skinId, effect.TurretId, ct);
            return null;
        }, Ct);
        Assert.True(result.IsSuccess, result.ErrorCode);
    }
}
