using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Skins in the garage (docs/GARAGE_2017_2019_SPEC.md §4, §6.1–§6.4, §6.6), against a private SQLite file: the 18 XT skins of
/// §4.2 and the 12 Legacy skins of the TL folder (owner request of 2026-10-15: only Legacy, XT and Tanki X XT remained; Prime,
/// Demonic, Ultra and Dark left — and since 2026-10-25 the 9 Tanki X XT skins left too, owner: "remove tanki x skins for hulls /
/// weapons", 30 in all; their refund is <see cref="RetiredSkinRefundTests"/>) and their prices (ASSUMPTION A-SK-2, owner decision
/// OD-9), the own-model route that no row uses any more, the catalog and state
/// shapes, buying one for crystals, mounting and unmounting, one mounted per item, a skin of another item refused, a skin held
/// without its item (§4.1 S5), and the rows surviving a server restart.
/// </summary>
public sealed class GarageSkinTests : IAsyncLifetime
{
    /// <summary>The RSC railgun, whose one skin record carries the Tanki Online texts of Railgun XT (spec §4.2).</summary>
    private const string RscRailgunPath =
        @"<local>/RSC\Server\src\main\resources\data\garage\items\weapons\default\railgun.json";

    /// <summary>The skin table the generated rows come from (server/tools/garage/skins.json), copied beside the tests by the csproj.</summary>
    private static readonly Lazy<JsonDocument> SkinsJson = new(() =>
        JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Garage", "skins.json"))));

    private readonly FakeTimeProvider _clock = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(60));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-skin-tests-{Guid.NewGuid():N}.db");
    private readonly GarageCatalog _catalog = new();

    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;
    private GarageRepository _repository = null!;
    private GarageService _service = null!;

    private CancellationToken Ct => _timeout.Token;

    // The sale is ON (the server's default 50 %): a skin is never discounted.
    public async Task InitializeAsync()
        => await StartServerAsync(new GarageOptions { SaleDiscountPercent = 50, SaleEndsAtUtc = _clock.UtcNow.AddDays(7) });

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── the skins: XT (§4.2) and Legacy ──────────────────────────────────────────

    [Fact]
    public void TheCatalog_HoldsTheXtAndLegacySkins_InTheirOrder()
    {
        // §4.2: XT for the 18 items (rows 1–18), then Legacy — hornet, viking, railgun and thunder of the Aug 2019 page and, from
        // the TL folder (owner request of 2026-10-06), dictator, titan, mammoth, smoky, twins, hammer, ricochet and shaft (wasp and
        // hunter: tracks do not fit; firebird, freeze, isida: another mesh; vulcan: no art). Prime, Demonic, Ultra and Dark are gone
        // (2026-10-15), and since 2026-10-25 the 9 Tanki X XT skins of 2026-10-15 too (owner: "remove tanki x skins for hulls /
        // weapons").
        Assert.Equal(
            new[]
            {
                "wasp_xt", "hornet_xt", "hunter_xt", "viking_xt", "dictator_xt", "titan_xt", "mammoth_xt",
                "smoky_xt", "firebird_xt", "twins_xt", "railgun_xt", "isida_xt", "thunder_xt", "hammer_xt", "freeze_xt",
                "ricochet_xt", "shaft_xt", "vulcan_xt",
                "hornet_lc", "viking_lc", "railgun_lc", "thunder_lc",
                "dictator_lc", "titan_lc", "mammoth_lc", "smoky_lc", "twins_lc", "hammer_lc", "ricochet_lc", "shaft_lc",
            },
            GarageCatalog.Skins.Select(s => s.Id));

        Assert.Equal(18, GarageCatalog.Skins.Count(s => s.Type == GarageSkinTypes.Xt));
        Assert.Equal(12, GarageCatalog.Skins.Count(s => s.Type == GarageSkinTypes.Legacy));
        Assert.Equal(0, GarageCatalog.Skins.Count(s => s.Type == GarageSkinTypes.TankiXXt));
        // Two types and no other: a type letter of a removed type (Tanki X XT's "tx" since 2026-10-25) never comes back by accident.
        Assert.Equal(new[] { "xt", "lc" }, GarageCatalog.Skins.Select(s => s.Type).Distinct());
        Assert.Equal("tx", GarageSkinTypes.TankiXXt);

        foreach (var skin in GarageCatalog.Skins)
        {
            // A skin belongs to a turret or hull of the game and is named <item>_<type>.
            Assert.True(_catalog.TryGet(skin.ItemId, out var item), skin.Id);
            Assert.True(item.IsUpgradable, skin.Id);
            Assert.Equal($"{skin.ItemId}_{skin.Type}", skin.Id);
            Assert.False(string.IsNullOrWhiteSpace(skin.Name.En), skin.Id);
            Assert.False(string.IsNullOrWhiteSpace(skin.Name.Ru), skin.Id);
            Assert.False(string.IsNullOrWhiteSpace(skin.Description.En), skin.Id);
            Assert.False(string.IsNullOrWhiteSpace(skin.Description.Ru), skin.Id);
            Assert.True(GarageCatalog.TryGetSkin(skin.Id, out var found));
            Assert.Same(skin, found);
        }

        // XT for every one of the 18 items; the 12 Legacy for twelve of them. The striker (docs/STRIKER_SPEC.md) is the nineteenth
        // upgradable item and has no skin at all: the brief asks for the plain Reload-pack turret, no coloured skins.
        foreach (var item in _catalog.All.Where(i => GarageCategories.IsTankPart(i.Category) && i.Id != "striker"))
        {
            Assert.Equal($"{item.Id}_xt", GarageCatalog.SkinsOf(item.Id)[0].Id);
        }

        Assert.Empty(GarageCatalog.SkinsOf("striker"));

        Assert.Equal(new[] { "railgun_xt", "railgun_lc" }, GarageCatalog.SkinsOf("railgun").Select(s => s.Id));
        Assert.Equal(new[] { "thunder_xt", "thunder_lc" }, GarageCatalog.SkinsOf("thunder").Select(s => s.Id));
        Assert.Equal(new[] { "hunter_xt" }, GarageCatalog.SkinsOf("hunter").Select(s => s.Id));
        Assert.Equal(new[] { "titan_xt", "titan_lc" }, GarageCatalog.SkinsOf("titan").Select(s => s.Id));
        Assert.Equal(new[] { "vulcan_xt" }, GarageCatalog.SkinsOf("vulcan").Select(s => s.Id));
        Assert.Equal(new[] { "hornet_xt", "hornet_lc" }, GarageCatalog.SkinsOf("hornet").Select(s => s.Id));
        Assert.Equal(new[] { "viking_xt", "viking_lc" }, GarageCatalog.SkinsOf("viking").Select(s => s.Id));
        Assert.Equal(new[] { "firebird_xt" }, GarageCatalog.SkinsOf("firebird").Select(s => s.Id));
        Assert.Equal(new[] { "dictator_xt", "dictator_lc" }, GarageCatalog.SkinsOf("dictator").Select(s => s.Id));
        Assert.Equal(new[] { "shaft_xt", "shaft_lc" }, GarageCatalog.SkinsOf("shaft").Select(s => s.Id));
        Assert.Equal(new[] { "wasp_xt" }, GarageCatalog.SkinsOf("wasp").Select(s => s.Id));
        Assert.Equal(new[] { "mammoth_xt", "mammoth_lc" }, GarageCatalog.SkinsOf("mammoth").Select(s => s.Id));
        Assert.Equal(new[] { "isida_xt" }, GarageCatalog.SkinsOf("isida").Select(s => s.Id));
        Assert.Equal(new[] { "hammer_xt", "hammer_lc" }, GarageCatalog.SkinsOf("hammer").Select(s => s.Id));
        Assert.Equal(new[] { "freeze_xt" }, GarageCatalog.SkinsOf("freeze").Select(s => s.Id));
        Assert.Equal(new[] { "smoky_xt", "smoky_lc" }, GarageCatalog.SkinsOf("smoky").Select(s => s.Id));
        Assert.Equal(new[] { "twins_xt", "twins_lc" }, GarageCatalog.SkinsOf("twins").Select(s => s.Id));
        Assert.Equal(new[] { "ricochet_xt", "ricochet_lc" }, GarageCatalog.SkinsOf("ricochet").Select(s => s.Id));
        // The TL Legacy skins that did not fit, the Tanki X XT skins of items the TL folder has no `_tx_xt` model for (never in
        // the catalog; the 9 that were, 2026-10-15 to 2026-10-25, are in the refund table below), and the unofficial "pr_fake"
        // ones are not in the catalog.
        Assert.All(
            new[]
            {
                "wasp_lc", "hunter_lc", "firebird_lc", "freeze_lc", "isida_lc", "vulcan_lc",
                "dictator_tx", "mammoth_tx", "firebird_tx", "freeze_tx", "isida_tx", "hammer_tx", "ricochet_tx", "shaft_tx", "vulcan_tx",
                "gauss_pr",
            },
            id => Assert.False(GarageCatalog.TryGetSkin(id, out _), id));
        // Every removed skin (owner request of 2026-10-15: Prime, Demonic, Ultra, Dark, 26 ids; since 2026-10-25 the 9 Tanki X XT
        // ones too, owner: "remove tanki x skins for hulls / weapons"): 35 ids, not one of them in the catalog, so none is buyable or
        // mountable or published by a loadout; the refund table is the only place that still names them.
        Assert.Equal(35, SqliteDatabase.RetiredSkinRefunds.Count);
        Assert.Equal(9, SqliteDatabase.RetiredSkinRefunds.Keys.Count(id => id.EndsWith("_tx", StringComparison.Ordinal)));
        Assert.All(SqliteDatabase.RetiredSkinRefunds.Keys, id => Assert.False(GarageCatalog.TryGetSkin(id, out _), id));
        Assert.Equal(30, _catalog.All.Sum(i => GarageCatalog.SkinsOf(i.Id).Length));

        // No skin for a paint, a supply or an unknown id; no skin under an item id.
        Assert.Empty(GarageCatalog.SkinsOf("green"));
        Assert.Empty(GarageCatalog.SkinsOf("mine"));
        Assert.Empty(GarageCatalog.SkinsOf(null));
        Assert.False(GarageCatalog.TryGetSkin("railgun", out _));
        Assert.False(GarageCatalog.TryGetSkin(null, out _));
        Assert.Equal("railgun_lc", GarageCatalog.SkinOfItemOrNull("railgun_lc", "railgun"));
        Assert.Null(GarageCatalog.SkinOfItemOrNull("railgun_tx", "railgun")); // removed on 2026-10-25
        Assert.Null(GarageCatalog.SkinOfItemOrNull("railgun_lc", "thunder"));
        Assert.Null(GarageCatalog.SkinOfItemOrNull("railgun_pr", "railgun")); // a removed skin is no skin of its item any more
        Assert.Null(GarageCatalog.SkinOfItemOrNull("no_such", "railgun"));
        Assert.Null(GarageCatalog.SkinOfItemOrNull(null, "railgun"));
    }

    [Fact]
    public void ThePrices_AreTankiVersesOrThePriceOfTheSkinsType()
    {
        // §4.2 "Price": TankiVerse's skins_assortment (TV server-main/gtanks.sql:476-508) where it sells the skin — XT 5 000,
        // hornet_lc and railgun_lc 2 000 — and the price of the type for the XT skins it does not sell and the Legacy skins of
        // 2026-10-06 (ASSUMPTION A-SK-2; owner decision OD-9). The prices of the removed types — Tanki X XT's 5 000 (ASSUMPTION
        // A-SK-8) since 2026-10-25 among them — are the refund table's (SqliteDatabase.RetiredSkinRefunds).
        var byType = new Dictionary<string, int>
        {
            [GarageSkinTypes.Xt] = 5_000,
            [GarageSkinTypes.Legacy] = 2_000,
        };
        Assert.All(GarageCatalog.Skins, skin => Assert.Equal(byType[skin.Type], skin.Price));
        Assert.Equal((18 * 5_000) + (12 * 2_000), GarageCatalog.Skins.Sum(s => s.Price ?? 0));
        // The wire ids of the two types are ones the client's icon table keys on (garage_format.gd SKIN_TYPE_ICONS).
        Assert.Equal(new[] { "xt", "lc" }, byType.Keys);
        // A Tanki X XT skin is refunded at the price it sold for.
        Assert.All(
            SqliteDatabase.RetiredSkinRefunds.Where(p => p.Key.EndsWith("_tx", StringComparison.Ordinal)),
            p => Assert.Equal(5_000, p.Value));
    }

    [Fact]
    public void TheTexts_AreTheSourcesOwn()
    {
        // Names as the two wiki pages head the rows ([SKINS-EN], [SKINS-RU]); descriptions from the TLVK configs.
        Assert.True(GarageCatalog.TryGetSkin("wasp_xt", out var wasp));
        Assert.Equal(new LocalizedTextDto("Wasp XT", "Васп XT"), wasp.Name);
        Assert.Equal(
            "The elite Wasp XT is special due to its unique side ornament, resembling the wings of an ancient dragon.",
            wasp.Description.En);
        Assert.True(GarageCatalog.TryGetSkin("thunder_lc", out var legacy));
        Assert.Equal(new LocalizedTextDto("Thunder Legacy", "Гром LC"), legacy.Name);
        // No "XT (Tanki X)" name is left: the Tanki X XT skins went on 2026-10-25 (owner: "remove tanki x skins for hulls /
        // weapons").
        Assert.All(GarageCatalog.Skins, skin => Assert.DoesNotContain("Tanki X", skin.Name.En, StringComparison.Ordinal));

        // Railgun XT matches the RSC texts word for word (RSCRES garage/items/weapons/default/railgun.json:663-678).
        if (!File.Exists(RscRailgunPath))
        {
            return; // the reference tree is not on this machine
        }

        using var rsc = JsonDocument.Parse(File.ReadAllText(RscRailgunPath));
        var record = rsc.RootElement.GetProperty("skins")[0];
        Assert.True(GarageCatalog.TryGetSkin(record.GetProperty("id").GetString(), out var railgun));
        Assert.Equal("railgun_xt", railgun.Id);
        Assert.Equal(record.GetProperty("name").GetProperty("en").GetString(), railgun.Name.En);
        Assert.Equal(record.GetProperty("name").GetProperty("ru").GetString(), railgun.Name.Ru);
        Assert.Equal(record.GetProperty("description").GetProperty("en").GetString(), railgun.Description.En);
        Assert.Equal(record.GetProperty("description").GetProperty("ru").GetString(), railgun.Description.Ru);
    }

    /// <summary>
    /// <c>GarageCatalog.Skins.g.cs</c> against the table it is generated from: a row edited in <c>skins.json</c> without
    /// running <c>generate_garage.js</c> (or the other way round) fails here.
    /// </summary>
    [Fact]
    public void TheGeneratedRows_AreTheSkinsJsonRows()
    {
        var rows = SkinsJson.Value.RootElement.GetProperty("skins").EnumerateArray().ToArray();
        Assert.Equal(30, rows.Length);
        Assert.Equal(rows.Length, GarageCatalog.Skins.Length);
        for (var i = 0; i < rows.Length; i++)
        {
            var row = rows[i];
            var skin = GarageCatalog.Skins[i];
            Assert.Equal(row.GetProperty("id").GetString(), skin.Id);
            Assert.Equal(row.GetProperty("itemId").GetString(), skin.ItemId);
            Assert.Equal(row.GetProperty("type").GetString(), skin.Type);
            Assert.Equal(row.GetProperty("name").GetProperty("en").GetString(), skin.Name.En);
            Assert.Equal(row.GetProperty("name").GetProperty("ru").GetString(), skin.Name.Ru);
            Assert.Equal(row.GetProperty("description").GetProperty("en").GetString(), skin.Description.En);
            Assert.Equal(row.GetProperty("description").GetProperty("ru").GetString(), skin.Description.Ru);
            Assert.Equal(row.GetProperty("price").GetInt32(), skin.Price);

            // What the client pipeline reads from the same row (§4.4 item 1).
            _catalog.TryGet(skin.ItemId, out var item);
            Assert.Equal(item.Category, row.GetProperty("kind").GetString());
            Assert.Equal(skin.ItemId == "firebird" ? "flamethrower" : skin.ItemId, row.GetProperty("folder").GetString());
            Assert.Equal(3, row.GetProperty("geometryModification").GetInt32()); // the m0-mesh firebird_dc left on 2026-10-15
            Assert.Contains(row.GetProperty("type").GetString(), new[] { "xt", "lc" });
            Assert.Equal(64, row.GetProperty("detailsSha256").GetString()!.Length);
            Assert.Equal(64, row.GetProperty("lightmapSha256").GetString()!.Length);

            // The own-model route (§4.4): a row with a model of its own says so, names the model and, on a hull, its tread image.
            var own = row.GetProperty("mesh").GetString() == "own";
            Assert.Equal(own, row.TryGetProperty("modelSource", out var modelSource));
            Assert.Equal(own, skin.Type == GarageSkinTypes.TankiXXt); // only the Tanki X XT skins were models of their own (gone 2026-10-25)
            if (own)
            {
                Assert.Matches(@"\.(3ds|a3d)$", modelSource.GetString()!);
                Assert.Equal(64, row.GetProperty("modelSha256").GetString()!.Length);
                Assert.Equal(item.Category == GarageCategories.Hull, row.TryGetProperty("tracksSource", out _));
                Assert.Equal(item.Category == GarageCategories.Hull, row.TryGetProperty("tracksSha256", out _));
                // The TL folder's `<hull|turret>_<item>_tx_xt` model, its textures beside it.
                var prefix = item.Category == GarageCategories.Hull ? "hull" : "turret";
                Assert.Equal($"TL/models/{prefix}_{skin.ItemId}_tx_xt/object.3ds", modelSource.GetString());
                Assert.Equal($"TL/models/{prefix}_{skin.ItemId}_tx_xt/{prefix}.png", row.GetProperty("detailsSource").GetString());
                Assert.Equal($"TL/models/{prefix}_{skin.ItemId}_tx_xt/{prefix}.jpg", row.GetProperty("lightmapSource").GetString());
            }
        }

        // §4.4 item 6: the skins, of five items, whose mesh is one modification's while the item has several (the XT and Legacy
        // ones of dictator, smoky, twins, railgun and firebird; firebird_dc and railgun_pr left on 2026-10-15).
        Assert.Equal(
            new[]
            {
                "dictator_lc", "dictator_xt", "firebird_xt", "railgun_lc", "railgun_xt", "smoky_lc", "smoky_xt",
                "twins_lc", "twins_xt",
            },
            rows.Where(r => r.GetProperty("mesh").GetString() is not ("any" or "own")).Select(r => r.GetProperty("id").GetString()).Order(StringComparer.Ordinal));

        // The own-model skins (§4.4 "The own-model route"): none any more. The 18 Ultra, Dark and Demonic ones left on 2026-10-15,
        // the 9 Tanki X XT ones on 2026-10-25 (owner: "remove tanki x skins for hulls / weapons"); the route stays for a later one.
        Assert.DoesNotContain(rows, r => r.GetProperty("mesh").GetString() == "own");
    }

    /// <summary>
    /// The own-model rows against the files of the repository (client/gamedata): the staged model, tread image and textures with
    /// the SHA-256 the row lists, and the package built from them. Reads nothing outside the repository.
    /// </summary>
    [Fact]
    public void TheOwnModelRows_NameStagedFilesAndAPackageThatExist()
    {
        // Phase 1 of the 2026-10-15 change (data and server) staged the nine Tanki X XT sources; the client's converter run
        // (tank_gltf_convert --skins=... --stage --only=...) wrote the nine packages (phase 2), so they are mandatory for an
        // own-model row: a missing one fails. Since 2026-10-25 (owner: "remove tanki x skins for hulls / weapons") no row is an
        // own-model one, so there is nothing to check until a new one comes.
        const bool PackagesRequired = true;

        var gamedata = FindRepoFolder(Path.Combine("client", "gamedata"));
        if (gamedata is null)
        {
            return; // the tests run away from the repository (a published copy): nothing to compare with
        }

        var staged = Path.Combine(gamedata, "tanks_skins_src");
        var packages = Path.Combine(gamedata, "tanks_gltf", "skins");
        var checkedRows = 0;
        var builtPackages = 0;
        foreach (var row in SkinsJson.Value.RootElement.GetProperty("skins").EnumerateArray().Where(r => r.GetProperty("mesh").GetString() == "own"))
        {
            var id = row.GetProperty("id").GetString()!;
            var isHull = row.GetProperty("kind").GetString() == "hull";
            var layers = new List<(string File, string Hash)>
            {
                ("details.png", row.GetProperty("detailsSha256").GetString()!),
                ("lightmap.jpg", row.GetProperty("lightmapSha256").GetString()!),
                ("model" + Path.GetExtension(row.GetProperty("modelSource").GetString()!).ToLowerInvariant(), row.GetProperty("modelSha256").GetString()!),
            };
            if (isHull)
            {
                layers.Add(("tracks.jpg", row.GetProperty("tracksSha256").GetString()!));
            }

            foreach (var (file, hash) in layers)
            {
                var path = Path.Combine(staged, id, file);
                Assert.True(File.Exists(path), path);
                Assert.Equal(hash, Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(File.ReadAllBytes(path))).ToLowerInvariant());
            }

            var package = Path.Combine(packages, isHull ? "hulls" : "turrets", row.GetProperty("folder").GetString()!, id, "object.glb");
            if (File.Exists(package))
            {
                var bytes = File.ReadAllBytes(package);
                Assert.Equal(0x46546C67u, BitConverter.ToUInt32(bytes, 0)); // "glTF"
                Assert.Equal((uint)bytes.Length, BitConverter.ToUInt32(bytes, 8));
                builtPackages++;
            }
            else
            {
                Assert.False(PackagesRequired, package);
            }

            checkedRows++;
        }

        Assert.Equal(0, checkedRows);
        Assert.Equal(checkedRows, builtPackages);
    }

    /// <summary>
    /// The skins removed on 2026-10-15 leave nothing behind in the repository's game data: no staged source folder, no package.
    /// </summary>
    [Fact]
    public void TheRemovedSkins_LeaveNoStagedSourceAndNoPackage()
    {
        var gamedata = FindRepoFolder(Path.Combine("client", "gamedata"));
        if (gamedata is null)
        {
            return; // the tests run away from the repository (a published copy)
        }

        var staged = Path.Combine(gamedata, "tanks_skins_src");
        var packages = Path.Combine(gamedata, "tanks_gltf", "skins");
        foreach (var id in SqliteDatabase.RetiredSkinRefunds.Keys)
        {
            Assert.False(Directory.Exists(Path.Combine(staged, id)), $"staged sources of removed skin {id}");
            foreach (var kind in new[] { "hulls", "turrets" })
            {
                var root = Path.Combine(packages, kind);
                if (!Directory.Exists(root))
                {
                    continue;
                }

                foreach (var folder in Directory.EnumerateDirectories(root))
                {
                    Assert.False(Directory.Exists(Path.Combine(folder, id)), $"package of removed skin {id} in {folder}");
                }
            }
        }
    }

    /// <summary>The first folder <paramref name="relative"/> found walking up from the test binaries, or null.</summary>
    private static string? FindRepoFolder(string relative)
    {
        for (var directory = new DirectoryInfo(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
        {
            var candidate = Path.Combine(directory.FullName, relative);
            if (Directory.Exists(candidate))
            {
                return candidate;
            }
        }

        return null;
    }

    // ── the catalog and the state on the wire (§6.1, §6.2) ───────────────────────

    [Fact]
    public void TheCatalog_PublishesTheSkinsOnTheirTurretOrHull_AndOmitsTheKeyElsewhere()
    {
        var items = _service.BuildCatalog().Items;

        var railgun = items.Single(i => i.Id == "railgun");
        Assert.Equal(new[] { "railgun_xt", "railgun_lc" }, railgun.Skins!.Select(s => s.Id));
        Assert.Equal(new[] { "xt", "lc" }, railgun.Skins!.Select(s => s.Type));
        Assert.Equal(new int?[] { 5_000, 2_000 }, railgun.Skins!.Select(s => s.Price));
        Assert.Equal(new[] { "xt", "lc" }, items.Single(i => i.Id == "thunder").Skins!.Select(s => s.Type));
        Assert.Equal(new int?[] { 5_000, 2_000 }, items.Single(i => i.Id == "thunder").Skins!.Select(s => s.Price));
        Assert.Equal(new LocalizedTextDto("Railgun Legacy", "Рельса LC"), railgun.Skins![1].Name);
        Assert.Equal(new[] { "hunter_xt" }, items.Single(i => i.Id == "hunter").Skins!.Select(s => s.Id));
        Assert.Equal(new[] { "titan_xt", "titan_lc" }, items.Single(i => i.Id == "titan").Skins!.Select(s => s.Id));
        // A client can no longer see a removed type: no type letter but xt and lc (Tanki X XT's tx left on 2026-10-25, owner:
        // "remove tanki x skins for hulls / weapons"), no id of the refund table.
        Assert.All(items.SelectMany(i => i.Skins ?? []), s =>
        {
            Assert.Contains(s.Type, new[] { "xt", "lc" });
            Assert.DoesNotContain(s.Id, SqliteDatabase.RetiredSkinRefunds.Keys);
        });
        Assert.All(items.Where(i => i.Category is GarageCategories.Turret or GarageCategories.Hull && i.Id != "striker"), i => Assert.NotEmpty(i.Skins!));
        Assert.Null(items.Single(i => i.Id == "striker").Skins); // a turret with no skin omits the key, as a paint does
        Assert.All(items.Where(i => i.Category is GarageCategories.Paint or GarageCategories.Supply or GarageCategories.Resistance), i => Assert.Null(i.Skins));
        Assert.Equal(30, items.Sum(i => i.Skins?.Count ?? 0));

        // The literal shape: { id, type, name {en, ru}, description {en, ru}, price } — and no "skins" key on a paint.
        using var document = JsonDocument.Parse(JsonSerializer.Serialize(items, ArenaJson.Options));
        var hunter = document.RootElement.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "hunter");
        var hunterXt = hunter.GetProperty("skins")[0];
        Assert.Equal(1, hunter.GetProperty("skins").GetArrayLength());
        Assert.Equal(new[] { "description", "id", "name", "price", "type" }, hunterXt.EnumerateObject().Select(p => p.Name).Order());
        Assert.Equal("hunter_xt", hunterXt.GetProperty("id").GetString());
        Assert.Equal("xt", hunterXt.GetProperty("type").GetString());
        Assert.Equal("Hunter XT", hunterXt.GetProperty("name").GetProperty("en").GetString());
        Assert.Equal(5_000, hunterXt.GetProperty("price").GetInt32());
        var green = document.RootElement.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "green");
        Assert.False(green.TryGetProperty("skins", out _));
        // A skin that is only granted would still write its price, as null (SkinDto).
        using var granted = JsonDocument.Parse(JsonSerializer.Serialize(
            new SkinDto("x_xt", "xt", LocalizedTextDto.Empty, LocalizedTextDto.Empty, null), ArenaJson.Options));
        Assert.Equal(JsonValueKind.Null, granted.RootElement.GetProperty("price").ValueKind);
    }

    [Fact]
    public async Task AFreshPlayer_OwnsNoSkin_AndTheStateSaysSo()
    {
        var playerId = await CreatePlayerAsync();

        var state = await _service.GetStateAsync(playerId, Ct);

        Assert.Empty(state.Skins.Owned);
        Assert.Empty(state.Skins.Mounted);
        using var document = JsonDocument.Parse(JsonSerializer.Serialize(state, ArenaJson.Options));
        var skins = document.RootElement.GetProperty("skins");
        Assert.Equal(0, skins.GetProperty("owned").GetArrayLength());
        Assert.Empty(skins.GetProperty("mounted").EnumerateObject());
    }

    // ── buy (§6.3; ASSUMPTION A-SK-1, owner decision OD-9) ───────────────────────

    [Fact]
    public async Task Buy_ChargesTheListedPrice_AndTheSkinIsOwned_NotMounted()
    {
        // A recruit: no rank is needed (§4.1 S2). The 50 % sale does not touch a skin: 5 000, not 2 500.
        var playerId = await CreatePlayerAsync(crystals: 5_000);

        var response = AssertSuccess(await _service.BuySkinAsync(playerId, "smoky_xt", Ct));

        Assert.Equal(0, response.Player.Crystals);
        Assert.Equal(new[] { "smoky_xt" }, response.Garage.Skins.Owned);
        Assert.Empty(response.Garage.Skins.Mounted); // bought, not mounted (TankiVerse giveSkin: mounted false)
        // Nothing else moved: the items and the equipped ids are the same.
        Assert.Equal(new[] { "smoky", "hunter", "green", "holiday" }, response.Garage.Items.Select(i => i.ItemId));
        Assert.Equal(new EquippedDto("smoky", "hunter", "green"), response.Garage.Equipped);

        // The literal state shape of §6.2.
        using var document = JsonDocument.Parse(JsonSerializer.Serialize(response.Garage, ArenaJson.Options));
        var skins = document.RootElement.GetProperty("skins");
        Assert.Equal(new[] { "mounted", "owned" }, skins.EnumerateObject().Select(p => p.Name).Order());
        Assert.Equal("smoky_xt", skins.GetProperty("owned")[0].GetString());
    }

    [Fact]
    public async Task Buy_NormalisesTheId_AndListsTheSkinsInTheOrderTheyWereReceived()
    {
        var playerId = await CreatePlayerAsync(crystals: 20_000);

        AssertSuccess(await _service.BuySkinAsync(playerId, "  Thunder_XT ", Ct));
        AssertSuccess(await _service.BuySkinAsync(playerId, "hornet_lc", Ct));
        var response = AssertSuccess(await _service.BuySkinAsync(playerId, "wasp_xt", Ct));

        Assert.Equal(new[] { "thunder_xt", "hornet_lc", "wasp_xt" }, response.Garage.Skins.Owned);
        Assert.Equal(20_000 - 5_000 - 2_000 - 5_000, response.Player.Crystals);
    }

    [Fact]
    public async Task Buy_Refusals_ChargeNothing()
    {
        var playerId = await CreatePlayerAsync(crystals: 6_999);

        AssertFailure(await _service.BuySkinAsync(playerId, null, Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.BuySkinAsync(playerId, "   ", Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.BuySkinAsync(playerId, "no_such_skin", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.BuySkinAsync(playerId, "smoky", Ct), ErrorCodes.ItemNotFound); // an item is not a skin
        AssertFailure(await _service.BuySkinAsync(playerId, "gauss_pr", Ct), ErrorCodes.ItemNotFound); // not in the game
        // A skin of a type removed on 2026-10-15 (Prime, Demonic, Ultra, Dark) is no skin: not for sale, whatever the price was.
        AssertFailure(await _service.BuySkinAsync(playerId, "thunder_pr", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.BuySkinAsync(playerId, "firebird_dc", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.BuySkinAsync(playerId, "hornet_ut", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.BuySkinAsync(playerId, "freeze_dk", Ct), ErrorCodes.ItemNotFound);
        // Nor one of the Tanki X XT skins removed on 2026-10-25 (owner: "remove tanki x skins for hulls / weapons").
        AssertFailure(await _service.BuySkinAsync(playerId, "hunter_tx", Ct), ErrorCodes.ItemNotFound);

        AssertSuccess(await _service.BuySkinAsync(playerId, "smoky_xt", Ct));
        AssertFailure(await _service.BuySkinAsync(playerId, "smoky_xt", Ct), ErrorCodes.SkinOwned);
        // 1 999 left: one crystal short of a Legacy skin.
        AssertFailure(await _service.BuySkinAsync(playerId, "railgun_lc", Ct), ErrorCodes.NotEnoughCrystals);

        Assert.Equal(1_999, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Equal(new[] { "smoky_xt" }, (await _service.GetStateAsync(playerId, Ct)).Skins.Owned);
        // The mount refuses a removed skin too (nobody owns an id the catalog does not have).
        AssertFailure(await _service.MountSkinAsync(playerId, "railgun", "railgun_pr", Ct), ErrorCodes.SkinNotOwned);
        AssertFailure(await _service.BuySkinAsync("no-such-player", "smoky_xt", Ct), ErrorCodes.Unauthorized);
    }

    [Fact]
    public async Task Buy_SixParallelRequestsForOneSkin_ChargeOnce()
    {
        var playerId = await CreatePlayerAsync(crystals: 30_000);

        var results = await Task.WhenAll(Enumerable.Range(0, 6).Select(_ => _service.BuySkinAsync(playerId, "hornet_xt", Ct)));

        Assert.Single(results, r => r.IsSuccess);
        Assert.Equal(5, results.Count(r => r.ErrorCode == ErrorCodes.SkinOwned));
        Assert.Equal(25_000, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Equal(new[] { "hornet_xt" }, (await _service.GetStateAsync(playerId, Ct)).Skins.Owned);
    }

    // ── mount (§6.3, §6.6) ───────────────────────────────────────────────────────

    [Fact]
    public async Task Mount_PutsTheSkinOnItsItem_OneAtATime_AndStandardTakesItOff()
    {
        var playerId = await CreatePlayerAsync();
        await GiveSkinsAsync(playerId, "railgun_xt", "railgun_lc", "hunter_xt");
        var crystals = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;

        var first = AssertSuccess(await _service.MountSkinAsync(playerId, "railgun", "railgun_xt", Ct));
        Assert.Equal(new Dictionary<string, string> { ["railgun"] = "railgun_xt" }, first.Garage.Skins.Mounted);

        // Another skin of the same item replaces it (equipSkin unmounts the item's others first); another item's is its own.
        var second = AssertSuccess(await _service.MountSkinAsync(playerId, " Railgun ", "RAILGUN_LC", Ct));
        Assert.Equal(new Dictionary<string, string> { ["railgun"] = "railgun_lc" }, second.Garage.Skins.Mounted);
        var third = AssertSuccess(await _service.MountSkinAsync(playerId, "hunter", "hunter_xt", Ct));
        Assert.Equal(
            new Dictionary<string, string> { ["railgun"] = "railgun_lc", ["hunter"] = "hunter_xt" },
            third.Garage.Skins.Mounted);
        // Mounting the mounted one again changes nothing.
        Assert.Equal(third.Garage.Skins.Mounted, AssertSuccess(await _service.MountSkinAsync(playerId, "hunter", "hunter_xt", Ct)).Garage.Skins.Mounted);

        // "Standard settings": null (or blank) takes every skin off that item, and only that item.
        var standard = AssertSuccess(await _service.MountSkinAsync(playerId, "railgun", null, Ct));
        Assert.Equal(new Dictionary<string, string> { ["hunter"] = "hunter_xt" }, standard.Garage.Skins.Mounted);
        Assert.Empty(AssertSuccess(await _service.MountSkinAsync(playerId, "hunter", "  ", Ct)).Garage.Skins.Mounted);
        Assert.Empty(AssertSuccess(await _service.MountSkinAsync(playerId, "hunter", null, Ct)).Garage.Skins.Mounted); // already standard

        // Mounting is free and every skin is still owned.
        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Equal(new[] { "railgun_xt", "railgun_lc", "hunter_xt" }, state.Skins.Owned);
        Assert.Equal(crystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task Mount_Refusals_ChangeNothing()
    {
        var playerId = await CreatePlayerAsync();
        await GiveSkinsAsync(playerId, "hunter_xt", "railgun_xt");
        AssertSuccess(await _service.MountSkinAsync(playerId, "hunter", "hunter_xt", Ct));

        // Not owned.
        AssertFailure(await _service.MountSkinAsync(playerId, "smoky", "smoky_xt", Ct), ErrorCodes.SkinNotOwned);
        // Owned, but a skin of another item.
        AssertFailure(await _service.MountSkinAsync(playerId, "smoky", "hunter_xt", Ct), ErrorCodes.SkinNotOwned);
        AssertFailure(await _service.MountSkinAsync(playerId, "hunter", "railgun_xt", Ct), ErrorCodes.SkinNotOwned);
        // Not a skin at all.
        AssertFailure(await _service.MountSkinAsync(playerId, "hunter", "no_such_skin", Ct), ErrorCodes.SkinNotOwned);
        AssertFailure(await _service.MountSkinAsync(playerId, "hunter", "hunter", Ct), ErrorCodes.SkinNotOwned);
        // The item: unknown, missing, or one that takes no skin.
        AssertFailure(await _service.MountSkinAsync(playerId, "no_such_item", "hunter_xt", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.MountSkinAsync(playerId, null, "hunter_xt", Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.MountSkinAsync(playerId, "green", null, Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.MountSkinAsync(playerId, "mine", null, Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.MountSkinAsync("no-such-player", "hunter", null, Ct), ErrorCodes.Unauthorized);

        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Equal(new Dictionary<string, string> { ["hunter"] = "hunter_xt" }, state.Skins.Mounted);
        Assert.Equal(new[] { "hunter_xt", "railgun_xt" }, state.Skins.Owned);
    }

    [Fact]
    public async Task ASkinHeldWithoutItsItem_IsKept_AndShowsOnceTheItemIsOwnedAndEquipped()
    {
        // §4.1 S5: a skin received before its item is kept and becomes usable once the item is owned. Buying asks for the
        // crystals only (TankiVerse buySkin), mounting for the skin only (equipSkin).
        var playerId = await CreatePlayerAsync(crystals: 5_000);
        var source = new GarageLoadoutSource(_service, _catalog);

        var bought = AssertSuccess(await _service.BuySkinAsync(playerId, "railgun_xt", Ct));
        Assert.DoesNotContain(bought.Garage.Items, i => i.ItemId == "railgun");
        Assert.Equal(new[] { "railgun_xt" }, bought.Garage.Skins.Owned);
        var mounted = AssertSuccess(await _service.MountSkinAsync(playerId, "railgun", "railgun_xt", Ct));
        Assert.Equal("railgun_xt", mounted.Garage.Skins.Mounted["railgun"]);

        // The tank the player drives is still the smoky: no skin in its loadout.
        var before = await source.GetLoadoutAsync(playerId, Ct);
        Assert.Equal(("smoky", (string?)null, (string?)null), (before.TurretId, before.TurretSkinId, before.HullSkinId));

        // The railgun arrives (granted here: a recruit cannot buy it) and is equipped: it wears the skin at once.
        await WriteAsync(playerId, (tx, ct) => tx.UpsertItemAsync("railgun", 0, ct));
        AssertSuccess(await _service.EquipAsync(playerId, "railgun", Ct));
        var after = await source.GetLoadoutAsync(playerId, Ct);
        Assert.Equal(("railgun", "railgun_xt", (string?)null), (after.TurretId, after.TurretSkinId, after.HullSkinId));
        Assert.Equal("railgun_xt", after.ToWire().TurretSkinId);
    }

    [Fact]
    public async Task AnXtSkinPair_IsBoughtMountedAndPublishedInTheLoadout()
    {
        // A skin is 5 000 crystals, no rank, no item needed, mounted from the garage — and the tank in a battle wears it, on the
        // hull and on the turret at once. The default tank is the smoky on the hunter. (Until 2026-10-25 this proved it with the
        // Tanki X XT pair hunter_tx / smoky_tx; those left, owner: "remove tanki x skins for hulls / weapons".)
        var playerId = await CreatePlayerAsync(crystals: 10_000);
        var source = new GarageLoadoutSource(_service, _catalog);

        var bought = AssertSuccess(await _service.BuySkinAsync(playerId, "hunter_xt", Ct));
        Assert.Equal(5_000, bought.Player.Crystals);
        AssertSuccess(await _service.BuySkinAsync(playerId, "smoky_xt", Ct));
        Assert.Equal(0, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        AssertSuccess(await _service.MountSkinAsync(playerId, "hunter", "hunter_xt", Ct));
        var mounted = AssertSuccess(await _service.MountSkinAsync(playerId, "smoky", "smoky_xt", Ct));
        Assert.Equal(
            new Dictionary<string, string> { ["hunter"] = "hunter_xt", ["smoky"] = "smoky_xt" },
            mounted.Garage.Skins.Mounted);

        var loadout = await source.GetLoadoutAsync(playerId, Ct);
        Assert.Equal(("smoky", "smoky_xt", "hunter_xt"), (loadout.TurretId, loadout.TurretSkinId, loadout.HullSkinId));
        Assert.Equal("hunter_xt", loadout.ToWire().HullSkinId);
        Assert.Equal("smoky_xt", loadout.ToWire().TurretSkinId);
    }

    // ── persistence (§6.4) ───────────────────────────────────────────────────────

    [Fact]
    public async Task OwnedAndMountedSkins_SurviveARestart()
    {
        var playerId = await CreatePlayerAsync(crystals: 12_000);
        AssertSuccess(await _service.BuySkinAsync(playerId, "smoky_xt", Ct));
        AssertSuccess(await _service.BuySkinAsync(playerId, "hunter_xt", Ct));
        AssertSuccess(await _service.BuySkinAsync(playerId, "twins_lc", Ct));
        AssertSuccess(await _service.MountSkinAsync(playerId, "hunter", "hunter_xt", Ct));

        await StartServerAsync(new GarageOptions());

        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Equal(new[] { "smoky_xt", "hunter_xt", "twins_lc" }, state.Skins.Owned);
        Assert.Equal(new Dictionary<string, string> { ["hunter"] = "hunter_xt" }, state.Skins.Mounted);
        Assert.Equal(0, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        AssertFailure(await _service.BuySkinAsync(playerId, "smoky_xt", Ct), ErrorCodes.SkinOwned);
    }

    [Fact]
    public async Task ARowTheCatalogDoesNotKnow_IsNotReported()
    {
        // A skin dropped from the catalog, or a row that names the wrong item: the state never names a skin the catalog
        // answer does not carry, and a battle never publishes one.
        var playerId = await CreatePlayerAsync();
        await GiveSkinsAsync(playerId, "smoky_xt");
        await using (var connection = await _database.OpenConnectionAsync(Ct))
        await using (var command = connection.CreateCommand())
        {
            // smoky_ut never existed; railgun_xt names the wrong item; hunter_pr and hornet_ut are skins of the types removed on
            // 2026-10-15, stored and mounted as an old database would hold them (the startup refund of RetiredSkinRefundTests has
            // not run for rows written after the start): the hunter is the default hull, so the loadout must not name hunter_pr.
            command.CommandText = """
                INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES (@player, 'smoky_ut', 'smoky', 1);
                INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES (@player, 'railgun_xt', 'hunter', 1);
                INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES (@player, 'hunter_pr', 'hunter', 1);
                INSERT INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES (@player, 'hornet_ut', 'hornet', 1);
                """;
            command.Parameters.AddWithValue("@player", playerId);
            await command.ExecuteNonQueryAsync(Ct);
        }

        var state = await _service.GetStateAsync(playerId, Ct);

        Assert.Equal(new[] { "smoky_xt" }, state.Skins.Owned);
        Assert.Empty(state.Skins.Mounted);
        var loadout = await new GarageLoadoutSource(_service, _catalog).GetLoadoutAsync(playerId, Ct);
        Assert.Null(loadout.TurretSkinId);
        Assert.Null(loadout.HullSkinId);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private async Task StartServerAsync(GarageOptions options)
    {
        if (_database is not null)
        {
            ClearPool();
        }

        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _clock);
        _repository = new GarageRepository(_database, _clock);
        _service = new GarageService(_catalog, _repository, options, _clock);
    }

    private async Task<string> CreatePlayerAsync(int crystals = Progression.StartingCrystals)
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("s"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        if (crystals != Progression.StartingCrystals)
        {
            Assert.True(await _players.UpdateProgressAsync(record!.Id, Progression.StartingTotalXp, crystals, Progression.StartingStars, Ct));
        }

        return record!.Id;
    }

    /// <summary>Gives skins straight into the garage, as a container does (no crystals move).</summary>
    private Task GiveSkinsAsync(string playerId, params string[] skinIds)
        => WriteAsync(playerId, async (tx, ct) =>
        {
            foreach (var skinId in skinIds)
            {
                Assert.True(GarageCatalog.TryGetSkin(skinId, out var skin), skinId);
                await tx.AddSkinAsync(skin.Id, skin.ItemId, ct);
            }
        });

    private async Task WriteAsync(string playerId, Func<GarageTransaction, CancellationToken, Task> write)
    {
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await write(tx, ct);
                return null;
            },
            Ct);
        Assert.True(outcome.IsSuccess, outcome.ErrorCode);
    }

    private static GarageActionResponse AssertSuccess(GarageActionResult result)
    {
        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.NotNull(result.Response);
        return result.Response!;
    }

    private static void AssertFailure(GarageActionResult result, string expectedCode)
    {
        Assert.False(result.IsSuccess, "expected a failure but the mutation succeeded");
        Assert.Equal(expectedCode, result.ErrorCode);
        Assert.Null(result.Response);
    }

    private void ClearPool()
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
    }

    private void CleanupDatabaseFiles()
    {
        ClearPool();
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
}
