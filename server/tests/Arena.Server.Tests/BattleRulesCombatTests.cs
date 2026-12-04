using Arena.Contracts;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The garage's loadout read and the tank's equipment in combat (docs/GARAGE_2017_2019_SPEC.md §6.7, §6.8) on a fake clock.
/// <list type="bullet">
/// <item>the loadout read (<see cref="GarageLoadoutSource"/>) carries the equipped parts, the paint and the stock health of the
/// hull;</item>
/// <item><see cref="CombatService"/> runs its reload gate on the row of the owned modification;</item>
/// <item>the skins mounted on the equipped turret and hull ride in the same read, and a skin mounted during the battle is not an
/// equipment change either: it reaches the tank at its next spawn (§4.5, §6.8).</item>
/// </list>
/// </summary>
public sealed class BattleRulesCombatTests : IAsyncLifetime
{
    private const string Battle = "b-1";
    private const string Shooter = "p-shooter";
    private const string Victim = "p-victim";

    private static readonly Vector3Dto Origin = new(0.0, 1.0, 0.0);
    private static readonly Vector3Dto Direction = new(0.0, 0.0, -1.0);
    private static readonly Vector3Dto Point = new(3.0, 1.0, 0.0);
    private static readonly SpawnPoint Spawn = new(new Vector3Dto(1.0, 0.0, 2.0), 0.5);

    /// <summary>A victim no single hit of these tests destroys.</summary>
    private static readonly CombatLoadout Target = new("smoky", 0, "mammoth", 3, 100_000.0, "green");

    private readonly FakeTimeProvider _clock = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(60));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-battle-rules-tests-{Guid.NewGuid():N}.db");
    private readonly GarageCatalog _catalog = new();
    private readonly FakeLoadouts _loadouts = new();

    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;
    private GarageRepository _repository = null!;
    private GarageService _garage = null!;
    private GarageLoadoutSource _source = null!;
    private CombatService _combat = null!;

    private CancellationToken Ct => _timeout.Token;

    public async Task InitializeAsync()
    {
        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _clock);
        _repository = new GarageRepository(_database, _clock);
        _garage = new GarageService(_catalog, _repository, new GarageOptions(), _clock);
        _source = new GarageLoadoutSource(_garage, _catalog);
        // The roll is pinned to its maximum, so a "damage" assertion is an equality.
        _combat = new CombatService(_catalog, _loadouts, timeProvider: _clock, damageRoll: (_, max) => max);
    }

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── the loadout read (§6.7.1, §6.8) ──────────────────────────────────────────

    [Fact]
    public async Task TheLoadoutRead_CarriesTheEquippedParts_AndTheStockHealthOfTheHull()
    {
        // The equipped hammer M0 on the starter hunter M0: the tank has the stock hunter M0's 1 500 HP (maxHealth, H/hunter.json:19).
        var playerId = await CreatePlayerAsync();
        await EquipAsync(playerId, "hammer");

        var loadout = await _source.GetLoadoutAsync(playerId, Ct);

        Assert.Equal(new CombatLoadout("hammer", 0, "hunter", 0, 1_500.0, "green"), loadout);
        var wire = loadout.ToWire();
        Assert.Equal(("hunter", 0, "hammer", 0, "green"), (wire.HullId, wire.HullModification, wire.TurretId, wire.TurretModification, wire.PaintId));
    }

    [Fact]
    public async Task TheReadCombatMakesItself_TakesTheEquippedLoadoutFromTheGarage()
    {
        // CombatService.EnsureCombatantAsync reads the garage when a join could not (§6.8): the equipped hammer M0 on the stock
        // hunter M0, 1 500 HP (H/hunter.json:19), and the stock hammer M0 — 540 per shot (the wiki's Hammer page of 2018-10-15).
        var playerId = await CreatePlayerAsync();
        await EquipAsync(playerId, "hammer");
        var combat = new CombatService(_catalog, _source, timeProvider: _clock, damageRoll: (_, max) => max);
        combat.SeedCombatant(Battle, Victim, Target);

        Assert.True((await combat.TryShootAsync(Battle, playerId, "hammer", 0, Origin, Direction, Ct)).IsSuccess);
        Assert.Equal(new CombatLoadout("hammer", 0, "hunter", 0, 1_500.0, "green"), combat.TryGetLoadout(playerId, Battle));
        Assert.Equal(1_500.0, combat.TryGetCombatant(playerId)!.MaxHealth);
        var hit = Assert.Single((await combat.ResolveHitAsync(
            new CombatHitRequest(Battle, playerId, "hammer", 0, [new CombatHitTarget(Victim, Point, 5.0, 0, false)], null), Ct)).Damaged);
        Assert.Equal(540.0, hit.Damage);
    }

    // ── combat numbers (§6.7.2) ──────────────────────────────────────────────────

    [Fact]
    public async Task TheReloadGate_RunsOnTheOwnedModificationsReload()
    {
        // hammer M0's drum reloads in 2 500 ms, M1's in 2 270 ms (the wiki's Hammer page of 2018-10-15; the 800 ms between a clip's
        // rounds is the clip's, not the row's): a round 2 250 ms after the clip's THIRD is honest for an M1 (inside the gate's 50 ms,
        // ClockToleranceMs — hammer keeps its arrival gate with no burst credit, D3) and 200 ms early for an M0.
        Seed(Shooter, new CombatLoadout("hammer", 1, "hunter", 0, 1_500.0, "green"));
        Seed("p-stock", new CombatLoadout("hammer", 0, "hunter", 0, 1_500.0, "green"));

        for (var round = 0; round < CombatService.HammerClipRounds; round++)
        {
            Assert.True((await ShootAsync(Shooter, "hammer", 1)).IsSuccess);
            Assert.True((await ShootAsync("p-stock", "hammer")).IsSuccess);
            if (round < CombatService.HammerClipRounds - 1)
            {
                _clock.AdvanceMilliseconds((int)CombatService.HammerRoundGapMs);
            }
        }

        _clock.AdvanceMilliseconds(2_250);

        Assert.True((await ShootAsync(Shooter, "hammer", 1)).IsSuccess);
        Assert.Equal(ErrorCodes.TooSoon, (await ShootAsync("p-stock", "hammer")).ErrorCode);
    }

    // ── what counts as an equipment change (§6.7.4, §2.6) ────────────────────────

    [Fact]
    public void TheSkins_AreNotEquipment_TheRestIs()
    {
        var onField = new CombatLoadout("smoky", 1, "hunter", 0, 1_500.0, "green");

        Assert.True(onField.SameEquipmentAs(onField));
        Assert.True(onField.SameEquipmentAs(onField with { MaxHealth = 1_528.7 }));
        Assert.True(onField.SameEquipmentAs(onField with { TurretSkinId = "smoky_xt", HullSkinId = "hunter_xt" }));

        Assert.False(onField.SameEquipmentAs(null));
        Assert.False(onField.SameEquipmentAs(onField with { TurretId = "railgun" }));
        Assert.False(onField.SameEquipmentAs(onField with { TurretModification = 2 }));
        Assert.False(onField.SameEquipmentAs(onField with { HullId = "wasp" }));
        Assert.False(onField.SameEquipmentAs(onField with { HullModification = 1 }));
        Assert.False(onField.SameEquipmentAs(onField with { PaintId = "cobalt" }));
    }

    [Fact]
    public void TheSpawnRefresh_NeverChangesTheEquipment_AndTakesTheSkinsOfTheSameItem()
    {
        var onField = new CombatLoadout("smoky", 0, "hunter", 0, 1_500.0, "green");
        Seed(Shooter, onField);
        Assert.NotNull(_combat.SelfDestruct(Shooter));

        // The garage has moved on: smoky M1 (bought since), a wasp equipped, and another paint.
        var garage = new CombatLoadout("smoky", 1, "wasp", 0, 1_000.0, "cobalt");

        Assert.False(_combat.RefreshLoadoutForSpawn(Battle, Shooter, garage));
        Assert.Equal(onField, _combat.TryGetLoadout(Shooter, Battle));
        // Another battle, an unknown player: nothing.
        var skinned = onField with { TurretSkinId = "smoky_xt" };
        Assert.False(_combat.RefreshLoadoutForSpawn("b-other", Shooter, skinned));
        Assert.False(_combat.RefreshLoadoutForSpawn(Battle, "nobody", skinned));
        // The same turret: the skin is taken.
        Assert.True(_combat.RefreshLoadoutForSpawn(Battle, Shooter, skinned));
        Assert.Equal("smoky_xt", _combat.TryGetLoadout(Shooter, Battle)!.TurretSkinId);
    }

    [Fact]
    public void RefreshedFrom_TakesTheSkins_PartByPart()
    {
        var onField = new CombatLoadout("smoky", 0, "hunter", 1, 2_074.0, "green");

        // The turret is the same item and modification, the hull was upgraded to M2 in the garage (not on the field), and a skin is
        // mounted on each.
        var garage = new CombatLoadout("smoky", 0, "hunter", 2, 2_294.0, "cobalt",
            TurretSkinId: "smoky_xt", HullSkinId: "hunter_xt");

        var refreshed = onField.RefreshedFrom(garage);

        Assert.Equal(onField with { TurretSkinId = "smoky_xt", HullSkinId = "hunter_xt" }, refreshed);
        // Equipment is untouched, so the result is never an equipment change against the tank on the field.
        Assert.True(refreshed.SameEquipmentAs(onField));
    }

    // ── skins (§4.5, §6.7.1, §6.7.4, §6.8) ───────────────────────────────────────

    [Fact]
    public async Task TheLoadoutRead_CarriesTheSkinsMountedOnTheEquippedParts()
    {
        var playerId = await CreatePlayerAsync();
        // No skin: the loadout says nothing and the wire omits both keys (§6.2).
        var stock = await _source.GetLoadoutAsync(playerId, Ct);
        Assert.Null(stock.TurretSkinId);
        Assert.Null(stock.HullSkinId);
        Assert.Null(stock.ToWire().TurretSkinId);

        await GiveSkinsAsync(playerId, "smoky_xt", "hunter_xt", "railgun_lc");
        // Owned is not mounted.
        Assert.Equal(stock, await _source.GetLoadoutAsync(playerId, Ct));

        Assert.True((await _garage.MountSkinAsync(playerId, "smoky", "smoky_xt", Ct)).IsSuccess);
        Assert.True((await _garage.MountSkinAsync(playerId, "hunter", "hunter_xt", Ct)).IsSuccess);
        Assert.True((await _garage.MountSkinAsync(playerId, "railgun", "railgun_lc", Ct)).IsSuccess); // not the equipped turret

        var skinned = await _source.GetLoadoutAsync(playerId, Ct);
        Assert.Equal(stock with { TurretSkinId = "smoky_xt", HullSkinId = "hunter_xt" }, skinned);
        Assert.Equal(("smoky_xt", "hunter_xt"), (skinned.ToWire().TurretSkinId, skinned.ToWire().HullSkinId));
        // A skin changes no number (§4.1 S1): the health is the stock hunter's (maxHealth M0 1500, H/hunter.json:19).
        Assert.Equal(1_500.0, skinned.MaxHealth);

        // "Standard settings" takes it off again.
        Assert.True((await _garage.MountSkinAsync(playerId, "smoky", null, Ct)).IsSuccess);
        Assert.Equal(stock with { HullSkinId = "hunter_xt" }, await _source.GetLoadoutAsync(playerId, Ct));
    }

    [Fact]
    public async Task ASkinMountedDuringTheBattle_IsNotAnEquipmentChange_AndReachesTheTankAtItsNextSpawn()
    {
        // §4.5 (ASSUMPTION A-SK-4): no self-destruct, no pause; the new look is published with the next spawn.
        var playerId = await CreatePlayerAsync();
        await GiveSkinsAsync(playerId, "smoky_xt", "hunter_xt");
        var joined = await _source.GetLoadoutAsync(playerId, Ct);
        _combat.SeedCombatant(Battle, playerId, joined);
        var before = _combat.TryGetCombatant(playerId)!;

        Assert.True((await _garage.MountSkinAsync(playerId, "smoky", "smoky_xt", Ct)).IsSuccess);
        Assert.True((await _garage.MountSkinAsync(playerId, "hunter", "hunter_xt", Ct)).IsSuccess);
        var garage = await _source.GetLoadoutAsync(playerId, Ct);

        // Closing the in-battle garage with the skins on: nothing is due, the tank stays on the field in its old look.
        Assert.True(garage.SameEquipmentAs(joined));
        Assert.Null(_combat.ChangeLoadout(Battle, playerId, garage));
        Assert.Equal(joined, _combat.TryGetLoadout(playerId, Battle));
        Assert.True(_combat.TryGetCombatant(playerId)!.IsAlive);
        Assert.Equal(before.Incarnation, _combat.TryGetCombatant(playerId)!.Incarnation);
        Assert.False(_combat.RefreshLoadoutForSpawn(Battle, playerId, garage)); // not mid-life

        // The next spawn wears them, and says the loadout changed so the hub re-publishes the roster row.
        Assert.NotNull(_combat.SelfDestruct(playerId));
        _clock.AdvanceMilliseconds(CombatService.RespawnPrepareDelayMs);
        Assert.Single(Tick().Prepares);
        Assert.True(_combat.RefreshLoadoutForSpawn(Battle, playerId, garage));
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        var respawn = Assert.Single(Tick().Respawns);
        Assert.True(respawn.LoadoutChanged);
        Assert.Equal("smoky_xt", respawn.State.Loadout!.TurretSkinId);
        Assert.Equal("hunter_xt", respawn.State.Loadout.HullSkinId);
        Assert.Equal(1_500.0, respawn.State.MaxHealth);
        Assert.Equal(garage, _combat.TryGetLoadout(playerId, Battle));

        // Taking the skin off works the same way: at the spawn after.
        _clock.AdvanceMilliseconds(CombatService.ActivationDelayMs);
        Assert.Equal(respawn.State.Incarnation, Assert.Single(Tick().Activations).Payload.Incarnation);
        Assert.Equal(TankLifeState.Active, _combat.LifeStateOf(Battle, playerId));
        Assert.True((await _garage.MountSkinAsync(playerId, "smoky", null, Ct)).IsSuccess);
        var bare = await _source.GetLoadoutAsync(playerId, Ct);
        Assert.Null(_combat.ChangeLoadout(Battle, playerId, bare));
        Assert.NotNull(_combat.SelfDestruct(playerId));
        _clock.AdvanceMilliseconds(CombatService.RespawnPrepareDelayMs);
        Tick();
        Assert.True(_combat.RefreshLoadoutForSpawn(Battle, playerId, bare));
        _clock.AdvanceMilliseconds(CombatService.RespawnSpawnDelayMs);
        var again = Assert.Single(Tick().Respawns);
        Assert.Null(again.State.Loadout!.TurretSkinId);
        Assert.Equal("hunter_xt", again.State.Loadout.HullSkinId);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>Gives skins straight into the garage, as a container does.</summary>
    private async Task GiveSkinsAsync(string playerId, params string[] skinIds)
    {
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                foreach (var skinId in skinIds)
                {
                    Assert.True(GarageCatalog.TryGetSkin(skinId, out var skin), skinId);
                    await tx.AddSkinAsync(skin.Id, skin.ItemId, ct);
                }

                return null;
            },
            Ct);
        Assert.True(outcome.IsSuccess, outcome.ErrorCode);
    }

    private void Seed(string playerId, CombatLoadout loadout) => _combat.SeedCombatant(Battle, playerId, loadout);

    private CombatLifecycleTick Tick() => _combat.TickRespawns((_, _) => Spawn);

    private Task<CombatShotResult> ShootAsync(string playerId, string turretId, int modification = 0)
        => _combat.TryShootAsync(Battle, playerId, turretId, modification, Origin, Direction, Ct);

    /// <summary>One shot of <paramref name="shooterId"/> and its hit on <see cref="Victim"/> from <paramref name="distance"/> metres.</summary>
    private async Task<CombatDamage> HitAsync(string turretId, int modification, string shooterId = Shooter, double distance = 5.0)
    {
        var shot = await ShootAsync(shooterId, turretId, modification);
        Assert.True(shot.IsSuccess, shot.ErrorCode);
        var result = await _combat.ResolveHitAsync(new CombatHitRequest(Battle, shooterId, turretId, modification,
            [new CombatHitTarget(Victim, Point, distance, 0, false)], null), Ct);
        Assert.Null(result.ErrorCode);
        return Assert.Single(result.Damaged);
    }

    private async Task<string> CreatePlayerAsync()
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("r"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        return record!.Id;
    }

    /// <summary>Grants <paramref name="itemId"/> M0 straight into the garage and equips it through the service.</summary>
    private async Task EquipAsync(string playerId, string itemId)
    {
        await SetOwnedAsync(playerId, itemId, 0);
        Assert.True((await _garage.EquipAsync(playerId, itemId, Ct)).IsSuccess);
    }

    private async Task SetOwnedAsync(string playerId, string itemId, int modification)
    {
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await tx.UpsertItemAsync(itemId, modification, ct);
                return null;
            },
            Ct);
        Assert.True(outcome.IsSuccess, outcome.ErrorCode);
    }

    private void CleanupDatabaseFiles()
    {
        try
        {
            var connectionString = new SqliteConnectionStringBuilder
            {
                DataSource = _database.FilePath,
                Mode = SqliteOpenMode.ReadWriteCreate,
                Pooling = true,
            }.ToString();
            using var probe = new SqliteConnection(connectionString);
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
            catch (Exception)
            {
                // best effort: a locked temp file is not a test failure
            }
        }
    }

    /// <summary>In-memory <see cref="ICombatLoadoutSource"/> for the tests that seed every tank themselves.</summary>
    private sealed class FakeLoadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(new CombatLoadout("smoky", 0, "hunter", 0, 1_500.0, "green"));
    }
}
