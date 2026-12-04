using System.Text.Json;
using System.Text.RegularExpressions;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Garage;
using Arena.Server.Garage.Containers;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Data.Sqlite;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// GARAGE_SPEC.md → §1: the static catalog (31 items, categories, modifications, texts), the sale / price rules and the
/// buy / upgrade / equip / supplies rules of <see cref="GarageService"/>, run against a private SQLite file per test with
/// a fake clock (sale end = clock + 7 days, 50 %).
/// </summary>
public sealed class GarageServiceTests : IAsyncLifetime
{
    private const int SaleDiscountPercent = 50;

    /// <summary>
    /// The RSC railgun M0: 500 crystals (W/railgun.json:18, docs/RSC_PORT_SPEC.md D5), gated at sergeant since the owner's turret
    /// table of 2026-11-05 (derive_m4.js OWNER_TURRET_RANKS; RSC gated it at gefreiter).
    /// </summary>
    private const int RailgunListedPrice = 500;

    private const int RailgunSalePrice = 250;

    private const string RailgunRank = "sergeant";

    private static readonly string[] TurretIds =
        ["smoky", "firebird", "twins", "railgun", "isida", "thunder", "hammer", "freeze", "ricochet", "shaft", "vulcan", "striker"];

    /// <summary>The hulls in the RSC list order: <c>index</c> 16…22 (<c>H/*.json:3</c>), so dictator (19) before viking (20).</summary>
    private static readonly string[] HullIds = ["wasp", "hornet", "hunter", "dictator", "viking", "titan", "mammoth"];

    /// <summary>The 2018 protection modules in the wiki's order (GarageCatalog.Resistances.cs).</summary>
    private static readonly string[] ResistanceIds =
    [
        "module_fox", "module_badger", "module_ocelot", "module_wolf", "module_panther", "module_lion", "module_dolphin",
        "module_orka", "module_shark", "module_grizzly", "module_falcon", "module_eagle", "module_spider",
    ];

    /// <summary>The modules the default catalog sells: all of them while switched on, none otherwise.</summary>
    private static string[] ShippedResistanceIds => GarageCatalog.ProtectionModulesEnabled ? ResistanceIds : [];

    /// <summary>
    /// The project's own paints: purple, carbon and cobalt were retired on 2026-10-06, nordic on 2026-10-15; holiday (the classic
    /// garage's other free starting paint) came over from the paints folder on 2026-10-15.
    /// </summary>
    private static readonly string[] OriginalPaintIds =
        ["green", "holiday", "sandstone", "emerald", "inferno", ClaudePaintId, .. ContainerPrizes.LineageLegendaryPaints, PremiumService.PaintId];

    /// <summary>The animated Claude paint (2026-10-25): never sold, a container prize.</summary>
    private const string ClaudePaintId = "claude";

    /// <summary>
    /// The project's own paints that are never sold: Claude and the six LineageTanks legendaries (container prizes) and the premium
    /// paint (owner request of 2026-10-25: given while the Premium Account runs).
    /// </summary>
    private static bool IsContainerOnlyOwnPaint(string id)
        => id == ClaudePaintId || ContainerPrizes.LineageLegendaryPaints.Contains(id) || id == PremiumService.PaintId;

    /// <summary>The paints that cost nothing: green, every tank's factory coat, and holiday, as in the classic garage.</summary>
    private static readonly string[] FreePaintIds = [GarageCatalog.DefaultPaintId, "holiday", PremiumService.PaintId]; // the premium paint (2026-10-25) is never sold

    /// <summary>
    /// The 42 TankiVerse paints the container pool needs (GARAGE_SPEC.md §10, DECISIONS C2), in server-main/colormaps.json
    /// order, appended after the project's own.
    /// </summary>
    private static readonly string[] ReferencePaintIds =
    [
        "red", "blue", "black", "white", "orange", "flora", "metallic", "forester", "lava", "marine", "savanna", "urban",
        "desert", "dirty", "swamp", "winter", "safari", "alien", "tundra", "dragon", "roger", "digital", "jaguar", "electra",
        "swash", "mary", "hohloma", "corrosion", "storm", "rustle", "python", "spark", "taiga", "cedar", "lead", "prodigi",
        "rock", "needle", "clay", "irbis", "zeus", "jade",
    ];

    /// <summary>
    /// Every paint of the garage. The container-only paints of the paints folder are gone since 2026-10-15 (the owner kept only the
    /// official garage paints; GarageCatalog.RemovedFolderPaintIds).
    /// </summary>
    private static readonly string[] PaintIds = [.. OriginalPaintIds, .. ReferencePaintIds];

    // goldbox port (DECISIONS X3): the Gold Box supply is the sixth, as in server-main/inventory.json:67-78.
    private static readonly string[] SupplyIds = ["repair_kit", "double_armor", "double_damage", "nitro", "mine", "gold"];

    /// <summary>
    /// The turret stats every modification publishes: the damage roll, the reload and the two rotation stats — all an RSC
    /// turret publishes (its garage draws the RSC table, <see cref="GarageModification.Properties"/>).
    /// </summary>
    private static readonly string[] TurretStatKeys = ["damageMin", "damageMax", "reloadSeconds", "turnSpeed", "turnAcceleration"];

    /// <summary>
    /// Hammer and vulcan keep their hand-written stat set (docs/RSC_PORT_SPEC.md D3): the five plus <c>range</c> and <c>impact</c>
    /// (the wiki's real metres and impact force since the balance update, no longer 0..100 bars). The striker
    /// (docs/STRIKER_SPEC.md) publishes the same seven: its <c>range</c> is the laser's reach in metres.
    /// </summary>
    private static readonly string[] TankiVerseTurretStatKeys = [.. TurretStatKeys, "range", "impact"];

    /// <summary>The turrets RSC does not have: hammer and vulcan (D3), and the striker (docs/STRIKER_SPEC.md), hand-written like them.</summary>
    private static readonly string[] TankiVerseTurretIds = ["hammer", "vulcan", "striker"];

    /// <summary>The display-only stats a hand-written turret publishes beside <see cref="TankiVerseTurretStatKeys"/>.</summary>
    private static string[] DisplayKeysOfHandWrittenTurret(string id) => id switch
    {
        "vulcan" => ["dps", "reloadDisplay"],
        "striker" => ["shellSpeed"],
        _ => [],
    };

    /// <summary>
    /// The RSC data the nine RSC turrets and the seven hulls are generated from (server/tools/rsc/rsc_items.json) with the
    /// owner's 2026-10-25 M0..M4 progression merged over it (<see cref="RscRows"/>: re-gated ranks, the derived M4 row), copied
    /// beside the test assembly by the csproj so the tests read it whatever the artifacts path.
    /// </summary>
    private static readonly Lazy<JsonDocument> RscItems = RscRows.Merged;

    /// <summary>The hull stats: the armor (the RSC maxHealth) and the physics; the garage draws the RSC table.</summary>
    private static readonly string[] HullStatKeys =
    [
        "armor", "speed", "turnSpeed",
        "acceleration", "reverseAcceleration", "sideAcceleration", "turnAcceleration", "reverseTurnAcceleration",
        "damping", "massKg",
    ];

    /// <summary>The physics keys PHYSICS_SPEC.md §3 makes mandatory per category.</summary>
    private static readonly string[] TurretPhysicsKeys = ["turnSpeed", "turnAcceleration"];

    private static readonly string[] HullPhysicsKeys =
    [
        "speed", "acceleration", "reverseAcceleration", "sideAcceleration",
        "turnSpeed", "turnAcceleration", "reverseTurnAcceleration", "damping", "massKg",
    ];

    /// <summary>
    /// Keys that must strictly improve from one modification to the next. <c>damping</c> is a per-hull constant and
    /// <c>sideAcceleration</c> is flat across viking M0→M1 in the original data, so both are checked separately.
    /// </summary>
    private static readonly string[] MonotonicExemptKeys = ["damping", "sideAcceleration"];

    private readonly FakeTimeProvider _clock = new();
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(30));
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-garage-tests-{Guid.NewGuid():N}.db");
    private readonly GarageCatalog _catalog = new();
    private readonly GarageOptions _options;

    private SqliteDatabase _database = null!;
    private PlayerRepository _players = null!;
    private GarageRepository _repository = null!;
    private GarageService _service = null!;

    public GarageServiceTests()
    {
        _options = new GarageOptions
        {
            SaleDiscountPercent = SaleDiscountPercent,
            SaleEndsAtUtc = _clock.UtcNow.AddDays(GarageOptions.DefaultSaleDays),
        };
    }

    private CancellationToken Ct => _timeout.Token;

    public async Task InitializeAsync()
    {
        _database = new SqliteDatabase(new DatabaseOptions { Path = _databasePath });
        await _database.InitializeAsync(Ct);
        _players = new PlayerRepository(_database, _clock);
        _repository = new GarageRepository(_database);
        _service = new GarageService(_catalog, _repository, _options, _clock);
    }

    public Task DisposeAsync()
    {
        CleanupDatabaseFiles();
        _timeout.Dispose();
        return Task.CompletedTask;
    }

    // ── catalog integrity ────────────────────────────────────────────────────────

    [Fact]
    public void Catalog_HasItsItemsInTheSpecCategoriesAndOrder()
    {
        // 12 turrets (the striker is the twelfth) + 7 hulls + 5 + 42 paints (the project's own and the GARAGE_SPEC.md §10
        // container-pool paints) + Claude and the six LineageTanks legendaries (2026-10-25) + the 285 paints-folder paints of the
        // owner's container list (2026-10-25)
        // + the premium paint (2026-10-25) + 6 supplies (goldbox port: + gold) = 365, + the 13 protection modules (2026-10-25)
        // while they are switched on (GarageCatalog.ProtectionModulesEnabled; off for 1.1.4b).
        var modules = ShippedResistanceIds;
        Assert.Equal(365 + modules.Length, _catalog.All.Length);
        Assert.Equal(365 + modules.Length, GarageCatalog.DefaultItems.Length);
        Assert.Equal(378, GarageCatalog.AllItems.Length);

        Assert.Equal(TurretIds, _catalog.ByCategory(GarageCategories.Turret).Select(i => i.Id).ToArray());
        Assert.Equal(HullIds, _catalog.ByCategory(GarageCategories.Hull).Select(i => i.Id).ToArray());
        Assert.Equal(modules, _catalog.ByCategory(GarageCategories.Resistance).Select(i => i.Id).ToArray());
        Assert.Equal(PaintIds, _catalog.ByCategory(GarageCategories.Paint).Where(i => !GarageCatalog.IsFolderPaint(i.Id)).Select(i => i.Id).ToArray());
        Assert.Equal(SupplyIds, _catalog.ByCategory(GarageCategories.Supply).Select(i => i.Id).ToArray());

        // Display order: turrets, hulls, protection modules, paints (the garage's, then the listed folder paints), supplies.
        string[] expectedOrder = [.. TurretIds, .. HullIds, .. modules, .. PaintIds, .. GarageCatalog.FolderPaintRows.Select(row => row.Id), .. SupplyIds];
        Assert.Equal(expectedOrder, _catalog.All.Select(i => i.Id).ToArray());

        Assert.Empty(_catalog.ByCategory("kit"));
        Assert.Empty(_catalog.ByCategory(null));
    }

    [Theory]
    // G-25: the RSC name and description of each of the 16 items, verbatim (names W/<file>.json:5-6 / H/<hull>.json:5-6,
    // descriptions :9-10; the starts are the first 40 UTF-16 units of the JSON-decoded strings, the lengths their UTF-16 lengths).
    [InlineData("smoky", "Smoky", "Смоки", "Medium-caliber tank gun which is general", "Среднекалиберная танковая пушка. В основ", 381, 422)]
    [InlineData("firebird", "Firebird", "Огнемёт", "When battles take place in close quarter", "В тесных городских кварталах, когда карт", 366, 536)]
    // Correction C7 (lead ruling D7): RSC ships Thunder's English text for twins (W/twins.json:9 = W/thunder.json:9); the
    // Russian text W/twins.json:10 is the twins' own, and the English is its faithful translation.
    [InlineData("twins", "Twins", "Твинс", "This rapid-fire twin-barreled plasma gun", "Скорострельный двуствольный плазмомёт вм", 207, 224)]
    [InlineData("railgun", "Railgun", "Рельса", "If mid-caliber guns are not enough for y", "Если среднекалиберные пушки уже не утоля", 503, 514)]
    [InlineData("isida", "Isida", "Изида", "The idea of this unique weapon arose in ", "Уникальная идея этого оружия зародилась ", 662, 683)]
    [InlineData("thunder", "Thunder", "Гром", "This second generation middle-caliber gu", "Среднекалиберная пушка — это лучший выбо", 346, 366)]
    [InlineData("freeze", "Freeze", "Фриз", "The idea of Freeze weapon system was bor", "Концепция грозной установки «Фриз» родил", 568, 484)]
    [InlineData("ricochet", "Ricochet", "Рикошет", "Ricochet plasma gun is a new secret proj", "Плазмомёт «Рикошет» — это новая секретна", 575, 467)]
    [InlineData("shaft", "Shaft", "Шафт", "The Shaft gun was designed by scientists", "Пушка Шафт была спроектирована учеными, ", 346, 398)]
    [InlineData("wasp", "Wasp", "Васп", "Lightweight, economical, easy to operate", "Легкий, экономичный, простой в эксплуата", 285, 299)]
    [InlineData("hornet", "Hornet", "Хорнет", "This compact hull uses the latest genera", "Корпус для тех, кто хотел бы получить ск", 188, 319)]
    [InlineData("hunter", "Hunter", "Хантер", "Hunter is the most versatile hull in the", "Этот корпус, обшитый бронёй из армирован", 287, 313)]
    [InlineData("viking", "Viking", "Викинг", "This armor incorporates all modern milit", "Этот корпус воплощает в себе все самые с", 255, 268)]
    [InlineData("dictator", "Dictator", "Диктатор", "Because of improved active defense syste", "Благодаря усовершенствованной системе ак", 333, 388)]
    [InlineData("titan", "Titan", "Титан", "Titan alloy armor plates combined with s", "Броня из сверхпрочного титанового сплава", 298, 344)]
    [InlineData("mammoth", "Mammoth", "Мамонт", "This is not a tank – this is a fortress ", "Самоходная крепость на гусеничном ходу. ", 249, 228)]
    public void Catalog_RscItems_CarryTheRscTexts(
        string id, string nameEn, string nameRu, string descriptionEnStart, string descriptionRuStart, int enLength, int ruLength)
    {
        Assert.True(_catalog.TryGet(id, out var item));

        Assert.Equal(new LocalizedTextDto(nameEn, nameRu), item.Name);
        Assert.StartsWith(descriptionEnStart, item.Description.En, StringComparison.Ordinal);
        Assert.StartsWith(descriptionRuStart, item.Description.Ru, StringComparison.Ordinal);
        Assert.Equal(enLength, item.Description.En.Length);
        Assert.Equal(ruLength, item.Description.Ru.Length);
    }

    [Fact]
    public void Catalog_TwinsAndThunder_NoLongerShareTheirEnglishText()
    {
        // C7: the RSC data error (W/twins.json:9 is W/thunder.json:9) is not shown; thunder keeps its own RSC text.
        Assert.True(_catalog.TryGet("twins", out var twins));
        Assert.True(_catalog.TryGet("thunder", out var thunder));
        Assert.NotEqual(thunder.Description.En, twins.Description.En);
        Assert.EndsWith("ideal for dynamic battle at medium range.", twins.Description.En, StringComparison.Ordinal);
        Assert.EndsWith("Thunder is one of the most dangerous weapons on the battlefield.", thunder.Description.En, StringComparison.Ordinal);
    }

    [Fact]
    public void Catalog_MinRankIds_AreRanksMdIds_AndTheOldLieutenantIsGone()
    {
        foreach (var item in _catalog.All)
        {
            foreach (var modification in item.Modifications)
            {
                Assert.Contains(modification.MinRankId, Progression.RankIds);
                Assert.NotEqual("lieutenant", modification.MinRankId);
            }
        }

        // The owner's turret table of 2026-11-05 (derive_m4.js OWNER_TURRET_RANKS, M4 = legend for every turret; all twelve in
        // ModificationProgressionTests.TheTurretGates_AreTheOwnersTable); a hull's level n is gated at rank n of the ladder
        // (GarageCatalog.HullLevels.cs).
        Assert.True(_catalog.TryGet("isida", out var isida));
        Assert.Equal(new[] { "sergeant", "warrant_officer_1", "captain", "marshal", "legend" }, isida.Modifications.Select(m => m.MinRankId).ToArray());
        Assert.True(_catalog.TryGet("shaft", out var shaft));
        Assert.Equal(new[] { "sergeant", "warrant_officer_3", "major", "marshal", "legend" }, shaft.Modifications.Select(m => m.MinRankId).ToArray());
        Assert.True(_catalog.TryGet("mammoth", out var mammoth));
        Assert.Equal(Progression.RankIds, mammoth.Modifications.Select(m => m.MinRankId).ToArray());
        Assert.Contains(_catalog.All, i => i.Modifications.Any(m => m.MinRankId == "second_lieutenant"));
    }

    [Fact]
    public void Catalog_IdsAreUniqueLowercaseSnakeCase()
    {
        var ids = _catalog.All.Select(i => i.Id).ToArray();

        Assert.Equal(ids.Length, ids.Distinct(StringComparer.Ordinal).Count());
        Assert.All(ids, id => Assert.Matches("^[a-z][a-z0-9_]*$", id));
        Assert.All(ids, id => Assert.True(_catalog.TryGet(id, out var found) && found.Id == id, $"{id} must be resolvable"));
    }

    [Fact]
    public void Catalog_TryGet_IsExactMatchOnly()
    {
        Assert.True(_catalog.TryGet("railgun", out var railgun));
        Assert.Equal("railgun", railgun.Id);
        Assert.False(_catalog.TryGet("RAILGUN", out _));
        Assert.False(_catalog.TryGet(" railgun", out _));
        Assert.False(_catalog.TryGet("", out _));
        Assert.False(_catalog.TryGet(null, out _));
    }

    [Fact]
    public void Catalog_TurretsHaveFiveModifications_Hulls31Levels_WithRisingPricesRanksAndImprovingStats()
    {
        var upgradable = _catalog.All.Where(i => GarageCategories.IsTankPart(i.Category)).ToArray();
        Assert.Equal(19, upgradable.Length);

        foreach (var item in upgradable)
        {
            // Turrets M0..M4; hulls the levels 0..30 since 2026-11-05 (GarageCatalog.HullLevels.cs, HullLevelsTests).
            var count = item.Category == GarageCategories.Hull ? GarageCatalog.HullMaxLevel + 1 : 5;
            Assert.False(item.IsSupply);
            Assert.Null(item.Paint);
            Assert.Equal(count, item.Modifications.Length);
            Assert.Equal(count - 1, item.MaxLevel);
            Assert.Equal(Enumerable.Range(0, count).ToArray(), item.Modifications.Select(m => m.Level).ToArray());

            for (var level = 0; level < count; level++)
            {
                var modification = item.Modifications[level];
                var keys = modification.Stats.Keys.Order().ToArray();
                if (item.Category == GarageCategories.Hull)
                {
                    Assert.Equal(HullStatKeys.Order(), keys);
                }
                else if (TankiVerseTurretIds.Contains(item.Id))
                {
                    Assert.Equal(TankiVerseTurretStatKeys.Concat(DisplayKeysOfHandWrittenTurret(item.Id)).Order(), keys);
                }
                else
                {
                    // An RSC turret: the five every turret publishes, nothing else.
                    Assert.Equal(TurretStatKeys.Order(), keys);
                }

                Assert.Contains(modification.MinRankId, Progression.RankIds);
                Assert.True(modification.Price >= 0, $"{item.Id} M{level}: a negative price");
                Assert.Equal(modification.Price, item.ListedPrice(level));
                Assert.Equal(modification.MinRankId, item.MinRankId(level));

                if (level == 0)
                {
                    continue;
                }

                var previous = item.Modifications[level - 1];
                Assert.True(modification.Price > previous.Price, $"{item.Id}: M{level} price must exceed M{level - 1}");
                Assert.True(
                    Progression.RankIndex(modification.MinRankId) > Progression.RankIndex(previous.MinRankId),
                    $"{item.Id}: M{level} rank must be above M{level - 1}");

                foreach (var key in modification.Stats.Keys)
                {
                    var before = previous.Stats[key];
                    var after = modification.Stats[key];
                    if (key == "reloadSeconds")
                    {
                        // Flat in places: the RSC tick weapons' 0 (firebird, freeze, isida), the twins' 250 ms on every
                        // modification (SD:607 / :573 / :590 / :537) and vulcan's garage-only 1 000 ms — so "never longer". The
                        // vulcan's reloadDisplay is its overheat time, which grows (checked below like any other stat).
                        Assert.True(after <= before, $"{item.Id}: {key} must not increase from M{level - 1} ({before}) to M{level} ({after})");
                    }
                    else if (item.Category == GarageCategories.Turret && TurretPhysicsKeys.Contains(key))
                    {
                        // The RSC wire fallback 1.3264502 rad/s² is flat on every modification without a physics block (spec §0.6
                        // P-PHYS: firebird, freeze, shaft) and hammer's and vulcan's rotation was flat too.
                        Assert.True(after >= before, $"{item.Id}: {key} must not decrease from M{level - 1} ({before}) to M{level} ({after})");
                    }
                    else if (MonotonicExemptKeys.Contains(key))
                    {
                        // Damping is constant per hull and viking's sideAcceleration is flat M0 → M1 in the RSC data (16.19,
                        // H/viking.json:52 / :98).
                        Assert.True(after >= before, $"{item.Id}: {key} must not decrease from M{level - 1} ({before}) to M{level} ({after})");
                    }
                    else
                    {
                        Assert.True(after > before, $"{item.Id}: {key} must increase from M{level - 1} ({before}) to M{level} ({after})");
                    }
                }
            }
        }
    }

    /// <summary>
    /// RSC's own free starters (docs/RSC_PORT_SPEC.md D5): smoky and hunter are rank 1 and price 0 at M0 (W/smoky.json:17-18,
    /// H/hunter.json:17-18). Since 2026-11-05 every hull's level 0 is the same purchase, recruit and 1 000 crystals (the cheapest
    /// hull level, GarageCatalog.HullLevelPrices); the hunter is still every player's default hull, never bought.
    /// </summary>
    [Theory]
    [InlineData("smoky", 500)]
    [InlineData("hunter", 1_000)]
    public void Catalog_StarterItems_AreRecruitAndCheapAtM0(string id, int atMost)
    {
        Assert.True(_catalog.TryGet(id, out var item));

        Assert.Equal("recruit", item.MinRankId(0));
        Assert.True(item.ListedPrice(0) <= atMost, $"{id} M0 must cost at most {atMost} (was {item.ListedPrice(0)})");
        Assert.Equal(item.Modifications.Min(m => m.Price), item.ListedPrice(0));
    }

    [Fact]
    public void Catalog_Railgun_MatchesTheSpecExample()
    {
        Assert.True(_catalog.TryGet("railgun", out var railgun));

        Assert.Equal(GarageCategories.Turret, railgun.Category);
        Assert.Equal("Railgun", railgun.Name.En);
        Assert.Equal("Рельса", railgun.Name.Ru);
        // docs/RSC_PORT_SPEC.md §2.4 (RSC's own again since 2026-10-18, D6): W/railgun.json:17-18 / 179-180 / 341-342 / 503-504;
        // M4 is the owner's 2026-10-25 progression (m4_progression.json), the gates the owner's turret table of 2026-11-05.
        Assert.Equal(new[] { 500, 17_600, 79_200, 230_000, 430_400 }, railgun.Modifications.Select(m => m.Price).ToArray());
        Assert.Equal(new[] { "sergeant", "warrant_officer_4", "colonel", "marshal", "legend" }, railgun.Modifications.Select(m => m.MinRankId).ToArray());

        // The RSC railgun M0: W/railgun.json:55-66 and its garage properties, SD:362-372.
        var m0 = railgun.Modifications[0].Stats;
        Assert.Equal(420.0, m0["damageMin"]);                                             // W/railgun.json:58 damage.range.from
        Assert.Equal(810.0, m0["damageMax"]);                                             // W/railgun.json:59 damage.range.to
        Assert.Equal(5.846, m0["reloadSeconds"]);                                         // SD:367 reload 5846
        Assert.Equal(56.24, m0["turnSpeed"], 6);                                          // W/railgun.json:63 0.9815731713216109 rad/s
        Assert.Equal(69.57, m0["turnAcceleration"], 6);                                   // W/railgun.json:64 1.214225560612455 rad/s²
        // Its garage shows the RSC table: IMPACT_FORCE 369 (W/railgun.json:35) and WEAPON_WEAKENING_COEFF 35.36 (:52), and no
        // range column (RSC's railgun shows none).
        var table = railgun.Modifications[0].Properties!;
        Assert.Equal(369.0, Assert.Single(table, p => p.Property == "WEAPON_IMPACT_FORCE").Value);
        Assert.Equal(35.36, Assert.Single(table, p => p.Property == "WEAPON_WEAKENING_COEFF").Value);
        Assert.DoesNotContain(table, p => p.Property == "SHOT_RANGE");

        // M1: RSC's own M1 damage block says 90-137; the catalog carries the corrected 569-1089 of its garage table (C1,
        // W/railgun.json:187 / :191).
        Assert.Equal((569.0, 1089.0), (railgun.Modifications[1].Stats["damageMin"], railgun.Modifications[1].Stats["damageMax"]));
        Assert.Equal(0.3536, railgun.Modifications[0].Mechanics!.PierceCoeff);            // SD:372 weakeningCoeff
        Assert.Equal(1160, railgun.Modifications[0].Mechanics!.ChargeMs);                 // SD:371 chargingTimeMsec
    }

    // ── physics stats (PHYSICS_SPEC.md §3) ───────────────────────────────────────

    [Fact]
    public void Catalog_EveryHullAndTurretModification_PublishesTheFullPhysicsKeySetWithFinitePositiveValues()
    {
        var upgradable = _catalog.All.Where(i => GarageCategories.IsTankPart(i.Category)).ToArray();
        Assert.Equal(19, upgradable.Length);

        foreach (var item in upgradable)
        {
            var required = item.Category == GarageCategories.Turret ? TurretPhysicsKeys : HullPhysicsKeys;
            foreach (var modification in item.Modifications)
            {
                foreach (var key in required)
                {
                    Assert.True(
                        modification.Stats.TryGetValue(key, out var value),
                        $"{item.Id} M{modification.Level}: missing physics stat '{key}'");
                    Assert.True(double.IsFinite(value), $"{item.Id} M{modification.Level}: {key} must be finite (was {value})");
                    Assert.True(value > 0, $"{item.Id} M{modification.Level}: {key} must be positive (was {value})");
                }
            }
        }

        // Paints and supplies carry no stats at all, physics included — except the mine's damage roll (supplies rebuild,
        // design D15: mine.cfg 800..1800 on the reference's property strip).
        foreach (var item in _catalog.All.Where(i => !i.IsUpgradable && i.Id != "mine"))
        {
            Assert.All(item.Modifications, m => Assert.Empty(m.Stats));
        }

        Assert.True(_catalog.TryGet("mine", out var mine));
        Assert.Equal(["damageMax", "damageMin"], Assert.Single(mine.Modifications).Stats.Keys.Order().ToArray());
    }

    [Fact]
    public void Catalog_Hulls_HavePlausiblePhysicsRanges()
    {
        foreach (var hull in _catalog.ByCategory(GarageCategories.Hull))
        {
            // Every level 0..30 (the line from the RSC M0 row to the M4 row).
            foreach (var modification in hull.Modifications)
            {
                var s = modification.Stats;
                var where = $"{hull.Id} M{modification.Level}";

                Assert.InRange(s["speed"], 3.0, 20.0);                      // m/s
                Assert.InRange(s["acceleration"], 1.0, 40.0);               // m/s²
                Assert.InRange(s["reverseAcceleration"], 1.0, 40.0);
                Assert.InRange(s["sideAcceleration"], 1.0, 40.0);
                Assert.InRange(s["turnSpeed"], 20.0, 200.0);                // °/s, never radians
                Assert.InRange(s["turnAcceleration"], 20.0, 400.0);         // °/s²
                Assert.InRange(s["reverseTurnAcceleration"], 20.0, 500.0);
                Assert.InRange(s["damping"], 500.0, 4_000.0);               // N per m/s
                Assert.InRange(s["massKg"], 800.0, 8_000.0);

                Assert.True(
                    s["reverseTurnAcceleration"] > s["turnAcceleration"],
                    $"{where}: counter-steering must ramp faster than steering");
            }
        }

        // Character checks from PHYSICS_SPEC.md §3: mammoth is the unslidable one, wasp the bouncy one, dictator the planted one.
        // RSC's sideAcceleration puts the Mammoth strictly above every other hull on each modification: 18.81 against the Wasp's
        // 17.27 at M0 (H/mammoth.json:52, H/wasp.json:52), 25 against 24 at M3 — and so on every level between M0 and M4.
        Assert.True(_catalog.TryGet("mammoth", out var mammoth));
        Assert.True(_catalog.TryGet("wasp", out var wasp));
        Assert.True(_catalog.TryGet("dictator", out var dictator));
        var others = _catalog.ByCategory(GarageCategories.Hull).Where(h => h.Id != "mammoth").ToArray();
        Assert.Equal((18.81, 17.27), (mammoth.Modifications[0].Stats["sideAcceleration"], wasp.Modifications[0].Stats["sideAcceleration"]));
        for (var level = 0; level <= GarageCatalog.HullMaxLevel; level++)
        {
            var mammothSide = mammoth.Modifications[level].Stats["sideAcceleration"];
            var maxOthers = others.Max(h => h.Modifications[level].Stats["sideAcceleration"]);
            Assert.True(mammothSide > maxOthers, $"level {level}: the mammoth's lateral acceleration ({mammothSide}) must exceed every other hull's ({maxOthers})");
        }

        for (var k = 0; k < 5; k++)
        {
            var mammothRow = RscRows.GeneratedHullRows("mammoth")[k].Stats["sideAcceleration"];
            var maxOtherRows = others.Max(h => RscRows.GeneratedHullRows(h.Id)[k].Stats["sideAcceleration"]);
            Assert.True(mammothRow > maxOtherRows, $"M{k} row: the mammoth's lateral acceleration ({mammothRow}) must exceed every other hull's ({maxOtherRows})");
        }

        Assert.Equal(_catalog.ByCategory(GarageCategories.Hull).Min(h => h.Modifications[0].Stats["damping"]), wasp.Modifications[0].Stats["damping"]);
        Assert.Equal(_catalog.ByCategory(GarageCategories.Hull).Max(h => h.Modifications[0].Stats["damping"]), dictator.Modifications[0].Stats["damping"]);
    }

    /// <summary>
    /// Every hull against the RSC rows it is generated from (server/tools/rsc/rsc_items.json, docs/RSC_PORT_SPEC.md §5.1): each of
    /// the five generated rows (GarageCatalog.Rsc.g.cs, <see cref="RscRows.GeneratedHullRows"/>) is its rsc_items.json row — rank,
    /// price, armor = maxHealth and the physics block, the angular quantities converted from the RSC radians to degrees exactly
    /// once, and the RSC garage table itself (<see cref="GarageModification.Properties"/>, its HULL_POWER the display-only
    /// HULL_ACCELERATION × 100). The catalog publishes levels 0..30 since 2026-11-05: level 0 is the M0 row and level 30 the M4
    /// row (the physics to 4 decimals, GarageCatalog.HullLevels.cs), each level gated at the ladder and priced by the level table.
    /// </summary>
    [Fact]
    public void Catalog_Hulls_MatchTheRscRows()
    {
        foreach (var id in HullIds)
        {
            Assert.True(_catalog.TryGet(id, out var hull));
            Assert.Equal(5, RscItems.Value.RootElement.GetProperty("hulls").GetProperty(id).GetProperty("modifications").GetArrayLength());
            var generated = RscRows.GeneratedHullRows(id);
            Assert.Equal(5, generated.Count);
            for (var k = 0; k < 5; k++)
            {
                var row = RscHull(id, k);
                var p = row.GetProperty("physics");
                var g = generated[k];
                var s = g.Stats;
                var where = $"{id} M{k}";

                Assert.Equal(k, g.Level);
                Assert.True(row.GetProperty("rankId").GetString() == g.RankId, where + " rank");
                Assert.True(row.GetProperty("price").GetInt32() == g.Price, where + " price");
                Assert.True(row.GetProperty("maxHealth").GetDouble() == s["armor"], where + " armor");
                Assert.Equal(GarageTable(row), g.Table);
                Assert.True(p.GetProperty("speedMS").GetDouble() == s["speed"], where + " speed");
                Assert.True(p.GetProperty("accelerationMS2").GetDouble() == s["acceleration"], where + " acceleration");
                Assert.True(p.GetProperty("reverseAccelerationMS2").GetDouble() == s["reverseAcceleration"], where + " reverseAcceleration");
                Assert.True(p.GetProperty("sideAccelerationMS2").GetDouble() == s["sideAcceleration"], where + " sideAcceleration");
                Assert.Equal(p.GetProperty("turnSpeedRadS").GetDouble() * (180.0 / Math.PI), s["turnSpeed"], 10);
                Assert.Equal(p.GetProperty("turnAccelerationRadS2").GetDouble() * (180.0 / Math.PI), s["turnAcceleration"], 10);
                Assert.Equal(p.GetProperty("reverseTurnAccelerationRadS2").GetDouble() * (180.0 / Math.PI), s["reverseTurnAcceleration"], 10);
                Assert.True(p.GetProperty("dampingNsPerM").GetDouble() == s["damping"], where + " damping");
                Assert.True(p.GetProperty("massKg").GetDouble() == s["massKg"], where + " massKg");
            }

            foreach (var (level, k) in new[] { (0, 0), (GarageCatalog.HullMaxLevel, 4) })
            {
                var modification = hull.Modifications[level];
                Assert.Equal(GarageTable(RscHull(id, k)), modification.Properties);
                foreach (var (key, value) in generated[k].Stats)
                {
                    Assert.Equal(value, modification.Stats[key], 4);
                }
            }

            for (var level = 0; level <= GarageCatalog.HullMaxLevel; level++)
            {
                var modification = hull.Modifications[level];
                Assert.Equal((Progression.RankIds[level], GarageCatalog.HullLevelPrices[level]), (modification.MinRankId, modification.Price));
                Assert.Null(modification.Mechanics);
                Assert.Equal(0.0, modification.ImpactCoeff);
            }
        }
    }

    /// <summary>
    /// Every modification of the nine RSC turrets against the RSC rows it is generated from (server/tools/rsc/rsc_items.json,
    /// docs/RSC_PORT_SPEC.md §2, §4.10): rank and price, the damage roll (damage.range, or damage.fixed per tick), the shots-data
    /// reload in seconds, the turret speed and acceleration converted to degrees exactly once, the RSC garage table
    /// (<see cref="GarageModification.Properties"/>) and the combat-only mechanics.
    /// </summary>
    [Fact]
    public void Catalog_RscTurrets_MatchTheRscRows()
    {
        foreach (var id in TurretIds.Except(TankiVerseTurretIds))
        {
            Assert.True(_catalog.TryGet(id, out var turret));
            Assert.Equal(5, RscItems.Value.RootElement.GetProperty("turrets").GetProperty(id).GetProperty("modifications").GetArrayLength());
            for (var level = 0; level < 5; level++)
            {
                var row = RscTurret(id, level);
                var modification = turret.Modifications[level];
                var s = modification.Stats;
                var m = modification.Mechanics;
                var where = $"{id} M{level}";
                var damage = row.GetProperty("damage");
                var physics = row.GetProperty("physics");
                var shots = row.GetProperty("shotsData");
                var special = shots.GetProperty("specialEntity");
                var display = row.GetProperty("displayProperties");

                Assert.True(row.GetProperty("rankId").GetString() == modification.MinRankId, where + " rank");
                Assert.True(row.GetProperty("price").GetInt32() == modification.Price, where + " price");
                var (low, high) = damage.TryGetProperty("rangeFrom", out var from)
                    ? (from.GetDouble(), damage.GetProperty("rangeTo").GetDouble())
                    : (damage.GetProperty("fixed").GetDouble(), damage.GetProperty("fixed").GetDouble());
                Assert.True((low, high) == (s["damageMin"], s["damageMax"]), where + " damage");
                Assert.True(shots.GetProperty("reloadMs").GetInt32() / 1000.0 == s["reloadSeconds"], where + " reload");
                Assert.Equal(physics.GetProperty("turretRotationSpeedRadS").GetDouble() * (180.0 / Math.PI), s["turnSpeed"], 10);
                Assert.Equal(ExpectedTurretAcceleration(id, level), s["turnAcceleration"], 10);

                // The RSC client's modification table, row for row (AS/alternativa/tanks/gui/ModTable.as, in the order of
                // AS/alternativa/tanks/service/itempropertyparams/Nijazote.as; typed in Catalog_RscGarageTable_IsTheRscClientModTable).
                Assert.Equal(GarageTable(row), modification.Properties);

                // Combat only, never on the wire.
                Assert.NotNull(m);
                Assert.Equal(1650.0, m!.ImpulsePerPointNs);
                Assert.True(physics.GetProperty("impactForce").GetDouble() == modification.ImpactCoeff, where + " impact");
                Assert.True(physics.GetProperty("impactForce").GetDouble() == m.ImpactForce, where + " mechanics impact");
                Assert.True(physics.GetProperty("kickback").GetDouble() == m.Kickback, where + " kickback");
                if (damage.TryGetProperty("weakening", out var weakening))
                {
                    Assert.Equal(
                        new TurretWeakening(weakening.GetProperty("fromM").GetDouble(), weakening.GetProperty("toM").GetDouble(),
                            weakening.GetProperty("minFraction").GetDouble()),
                        m.Weakening);
                }
                else
                {
                    Assert.Null(m.Weakening);
                }

                Assert.Equal(damage.TryGetProperty("fixed", out var fixedDamage) ? fixedDamage.GetDouble() : null, m.FixedDamage);
                Assert.Equal(damage.TryGetProperty("healFixed", out var heal) ? heal.GetDouble() : null, m.HealPerTick);
                Assert.Equal(id == "railgun" ? special.GetProperty("weakeningCoeff").GetDouble() : null, m.PierceCoeff);
                Assert.Equal(id == "railgun" ? special.GetProperty("chargingTimeMsec").GetInt32() : null, m.ChargeMs);
                Assert.Equal(id == "isida" ? display.GetProperty("ISIS_SELF_HEALING_PERCENT").GetDouble() : null, m.SelfHealPercent);
                Assert.Equal(id is "firebird" or "freeze" ? special.GetProperty("tickIntervalMsec").GetInt32()
                    : id == "isida" ? special.GetProperty("checkPeriodMsec").GetInt32() : null, m.TickMs);
                double? range = id switch
                {
                    "firebird" => special.GetProperty("range").GetDouble(),
                    "freeze" => special.GetProperty("damageAreaRange").GetDouble(),
                    "isida" => special.GetProperty("radius").GetDouble(),
                    "ricochet" => special.GetProperty("shotDistance").GetDouble(),
                    "twins" => shots.GetProperty("minDamageRadiusM").GetDouble(),
                    _ => null,
                };
                Assert.Equal(range, m.RangeM);
                if (id == "thunder")
                {
                    // RSC's single line from 100 % at radiusOfMaxSplashDamage to minSplashDamagePercent at splashDamageRadius
                    // (SD:251-254): no middle point (the striker's alone).
                    Assert.Equal(new TurretSplash(special.GetProperty("radiusOfMaxSplashDamage").GetDouble(),
                        special.GetProperty("splashDamageRadius").GetDouble(), special.GetProperty("minSplashDamagePercent").GetDouble(),
                        special.GetProperty("impactForce").GetDouble()), m.Splash);
                    Assert.Null(m.Splash!.AvgRadiusM);
                }
                else
                {
                    Assert.Null(m.Splash);
                }

                if (id == "shaft")
                {
                    Assert.Equal(new ShaftMechanics(display.GetProperty("SHAFT_AIMING_MODE_MAX_DAMAGE").GetDouble(),
                        special.GetProperty("aimingImpact").GetDouble(), special.GetProperty("max_energy").GetDouble(),
                        special.GetProperty("charge_rate").GetDouble(), special.GetProperty("discharge_rate").GetDouble(),
                        special.GetProperty("fastShotEnergy").GetDouble(), special.GetProperty("minAimedShotEnergy").GetDouble()), m.Shaft);
                }
                else
                {
                    Assert.Null(m.Shaft);
                }
            }
        }
    }

    /// <summary>
    /// The RSC numbers of the nine RSC turrets and the seven hulls, typed here from the RSC files themselves (owner decision of
    /// 2026-10-18, docs/RSC_PORT_SPEC.md D6: every number of these 16 items is RSC's again) — not read from rsc_items.json, so a
    /// wrong extraction (a surviving balance value, a 2018 number, the old railgun window) cannot confirm itself. W/ =
    /// RSC Server/src/main/resources/data/garage/items/weapons/default/, H/ = …/hulls/default/, SD = …/data/shots-data.json.
    /// Angular stats are published in degrees: the RSC radians × 180/π (a P-PHYS turret speed is TURRET_TURN_SPEED·π/180 rounded
    /// to 9 decimals, docs/RSC_PORT_SPEC.md §0.6, so its degrees are checked to 6 digits).
    /// </summary>
    [Theory]
    [InlineData("smoky", 0, "damageMin", 210.0, 9)]                 // W/smoky.json:53
    [InlineData("smoky", 0, "damageMax", 330.0, 9)]                 // W/smoky.json:54
    [InlineData("smoky", 0, "reloadSeconds", 1.848, 9)]             // SD:662 reload 1848
    [InlineData("smoky", 3, "reloadSeconds", 1.3, 9)]               // SD:505 reload 1300
    [InlineData("smoky", 0, "turnSpeed", 71.5, 6)]                  // W/smoky.json:63 1.2479104151759457 rad/s
    [InlineData("smoky", 0, "turnAcceleration", 133.02, 6)]         // W/smoky.json:64 2.3216369710028575 rad/s²
    [InlineData("firebird", 0, "damageMin", 380.0, 9)]              // W/flamethrower.json:69 damage.fixed
    [InlineData("firebird", 0, "turnSpeed", 95.3, 6)]               // W/flamethrower.json:40 TURRET_TURN_SPEED (P-PHYS)
    [InlineData("firebird", 0, "turnAcceleration", 169.5, 6)]       // Owner-selected ProTLVK weapons.json:464; server/tools/rsc/README.md
    [InlineData("twins", 0, "reloadSeconds", 0.25, 9)]              // SD:607 reload 250
    [InlineData("twins", 0, "turnSpeed", 89.6, 6)]                  // W/twins.json:39 (P-PHYS)
    [InlineData("railgun", 0, "damageMin", 420.0, 9)]               // W/railgun.json:58
    [InlineData("railgun", 1, "damageMin", 569.0, 9)]               // W/railgun.json:187 (correction C1)
    [InlineData("railgun", 1, "damageMax", 1089.0, 9)]              // W/railgun.json:191 (correction C1)
    [InlineData("railgun", 0, "reloadSeconds", 5.846, 9)]           // SD:367 reload 5846
    [InlineData("railgun", 0, "turnSpeed", 56.24, 6)]               // W/railgun.json:63 0.9815731713216109 rad/s
    [InlineData("isida", 0, "damageMin", 120.0, 9)]                 // W/isida.json:64 damage.fixed
    [InlineData("isida", 0, "turnSpeed", 91.7, 6)]                  // W/isida.json:53 (P-PHYS)
    [InlineData("thunder", 0, "reloadSeconds", 3.153, 9)]           // SD:244 reload 3153
    [InlineData("freeze", 0, "damageMin", 440.0, 9)]                // W/freeze.json:60 damage.fixed
    [InlineData("freeze", 0, "turnSpeed", 125.1, 6)]                // W/freeze.json:40 (P-PHYS)
    [InlineData("ricochet", 0, "damageMin", 159.0, 9)]              // W/ricochet.json:68, the roll RSC's server makes (O-W12)
    [InlineData("ricochet", 0, "reloadSeconds", 0.565, 9)]          // SD:774 reload 565
    [InlineData("shaft", 0, "damageMin", 480.0, 9)]                 // W/shaft.json:63
    [InlineData("shaft", 0, "damageMax", 540.0, 9)]                 // W/shaft.json:64
    [InlineData("shaft", 0, "reloadSeconds", 3.59, 9)]              // SD:28 reload 3590
    [InlineData("hunter", 0, "speed", 8.0, 9)]                      // H/hunter.json:48
    [InlineData("hunter", 0, "acceleration", 9.09, 9)]              // H/hunter.json:50
    [InlineData("hunter", 0, "sideAcceleration", 7.74, 9)]          // H/hunter.json:52
    [InlineData("hunter", 0, "massKg", 1761.0, 9)]                  // H/hunter.json:56
    [InlineData("hunter", 0, "turnSpeed", 75.80000727589353, 6)]    // H/hunter.json:49 1.3229597 rad/s
    [InlineData("wasp", 1, "speed", 11.85, 9)]                      // H/wasp.json:94, the server value (C2)
    [InlineData("dictator", 0, "armor", 1599.0, 9)]                 // H/dictator.json:19, the server value (C2)
    [InlineData("dictator", 0, "speed", 7.0, 9)]                    // H/dictator.json:48
    [InlineData("dictator", 1, "massKg", 2265.0, 9)]                // H/dictator.json:102
    [InlineData("hornet", 1, "armor", 1323.0, 9)]                   // H/hornet.json:65
    [InlineData("titan", 1, "armor", 2411.0, 9)]                    // H/titan.json:65
    [InlineData("mammoth", 2, "armor", 3117.0, 9)]                  // H/mammoth.json:111
    [InlineData("mammoth", 0, "massKg", 4262.0, 9)]                 // H/mammoth.json:56
    [InlineData("titan", 0, "massKg", 3571.0, 9)]                   // H/titan.json:56
    [InlineData("viking", 0, "sideAcceleration", 16.19, 9)]         // H/viking.json:52
    public void Catalog_RscRows_AreTheRscFilesTypedHere(string id, int level, string stat, double expected, int digits)
    {
        Assert.True(_catalog.TryGet(id, out var item));
        if (item.Category == GarageCategories.Hull)
        {
            // A hull publishes levels 0..30 since 2026-11-05: its RSC rows are the generated M0..M4 (GarageCatalog.Rsc.g.cs);
            // level 0 is the M0 row and level 30 the M4 row on the catalog, the physics to 4 decimals (GarageCatalog.HullLevels.cs).
            Assert.True(RscRows.GeneratedHullRows(id)[level].Stats.TryGetValue(stat, out var row), $"{id} M{level} row: no '{stat}'");
            Assert.Equal(expected, row, digits);
            if (level is 0 or 4)
            {
                Assert.Equal(expected, item.Modifications[level == 0 ? 0 : GarageCatalog.HullMaxLevel].Stats[stat], Math.Min(digits, 4));
            }

            return;
        }

        Assert.True(item.Modifications[level].Stats.TryGetValue(stat, out var actual), $"{id} M{level}: no '{stat}'");
        Assert.Equal(expected, actual, digits);
    }

    /// <summary>
    /// The RSC garage numbers that are not combat stats, typed here from the RSC files like
    /// <see cref="Catalog_RscRows_AreTheRscFilesTypedHere"/>: the cells of the RSC table
    /// (<see cref="GarageModification.Properties"/>, named by AS/projects/tanks/client/garage/models/item/properties/ItemGarageProperty.as)
    /// that the garage draws — RSC's own impact, crit, penetration, self-heal, aimed damage, the stream turrets' damage per second,
    /// reload, range and fire damage, the twins' weak damage (the hull's power: <see cref="Catalog_HullPower_IsACellOfTheRscTable"/>).
    /// </summary>
    [Theory]
    [InlineData("smoky", 0, "WEAPON_IMPACT_FORCE", 175.0)]           // W/smoky.json:35 IMPACT_FORCE
    [InlineData("smoky", 0, "CRITICAL_HIT_CHANCE", 8.0)]             // W/smoky.json:43
    [InlineData("smoky", 0, "CRITICAL_HIT_DAMAGE", 50.0)]            // W/smoky.json:47
    [InlineData("firebird", 0, "DAMAGE_PER_SECOND", 380.0)]          // W/flamethrower.json:25 DAMAGE_PER_PERIOD
    [InlineData("firebird", 0, "WEAPON_CHARGE_RATE", 13.35)]         // W/flamethrower.json:34 WEAPON_RELOAD_TIME
    [InlineData("firebird", 0, "SHOT_RANGE", 23.7)]                  // W/flamethrower.json:47 WEAPON_MIN_DAMAGE_RADIUS
    [InlineData("firebird", 0, "FIRE_DAMAGE", 5.9)]                  // W/flamethrower.json:56 FLAME_TEMPERATURE_LIMIT
    [InlineData("twins", 0, "WEAPON_IMPACT_FORCE", 97.0)]            // W/twins.json:35
    [InlineData("twins", 0, "WEAPON_MIN_DAMAGE_PERCENT", 5.8)]       // W/twins.json:52
    [InlineData("twins", 0, "SHOT_RANGE", 65.0)]                     // W/twins.json:46 WEAPON_MIN_DAMAGE_RADIUS
    [InlineData("railgun", 0, "WEAPON_IMPACT_FORCE", 369.0)]         // W/railgun.json:35
    [InlineData("railgun", 0, "WEAPON_WEAKENING_COEFF", 35.36)]      // W/railgun.json:52
    [InlineData("isida", 0, "ISIS_HEALING_PER_SECOND", 60.0)]        // W/isida.json:25 ISIS_HEALING_PER_PERIOD
    [InlineData("isida", 0, "ISIS_SELF_HEALING_PERCENT", 35.97)]     // W/isida.json:40
    [InlineData("isida", 0, "ISIS_DAMAGE", 120.0)]                   // W/isida.json:34 DAMAGE_PER_PERIOD
    [InlineData("isida", 0, "WEAPON_CHARGE_RATE", 11.11)]            // W/isida.json:47 WEAPON_RELOAD_TIME
    [InlineData("thunder", 0, "WEAPON_IMPACT_FORCE", 169.0)]         // W/thunder.json:35
    [InlineData("thunder", 0, "SHOT_RANGE", 56.9)]                   // W/thunder.json:55 WEAPON_MIN_DAMAGE_RADIUS
    [InlineData("freeze", 0, "WEAPON_CHARGE_RATE", 12.2)]            // W/freeze.json:34 WEAPON_RELOAD_TIME
    [InlineData("ricochet", 0, "WEAPON_IMPACT_FORCE", 164.0)]        // W/ricochet.json:35
    [InlineData("shaft", 0, "AIMING_MODE_DAMAGE", 1650.0)]           // W/shaft.json:25 SHAFT_AIMING_MODE_MAX_DAMAGE
    [InlineData("shaft", 0, "WEAPON_IMPACT_FORCE", 199.0)]           // W/shaft.json:44
    public void Catalog_RscTableCells_AreTheRscFilesTypedHere(string id, int level, string property, double expected)
    {
        Assert.True(_catalog.TryGet(id, out var item));
        Assert.Equal(expected, Assert.Single(item.Modifications[level].Properties!, p => p.Property == property).Value);
    }

    /// <summary>
    /// The RSC ranks and prices of all 64 modifications of the 16 RSC items (owner decision of 2026-10-18: RSC's own, not the
    /// price update of 2026-10-09): <c>rank</c> (the 1-based index of docs/RANKS.md) and <c>price</c> of each modification of
    /// W/&lt;id&gt;.json and H/&lt;id&gt;.json, typed here.
    /// </summary>
    [Theory]
    // W/smoky.json:17-18, 124-125, 231-232, 338-339
    [InlineData("smoky", 0, 7_100, 61_400, 200_000, "recruit", "master_sergeant", "warrant_officer_5", "brigadier")]
    // W/flamethrower.json:17-18, 276-277, 535-536, 599-600
    [InlineData("firebird", 100, 7_100, 61_400, 210_000, "recruit", "master_sergeant", "warrant_officer_5", "brigadier")]
    // W/twins.json:17-18, 154-155, 297-298, 440-441
    [InlineData("twins", 350, 12_350, 70_300, 220_000, "private", "first_sergeant", "third_lieutenant", "major_general")]
    // W/railgun.json:17-18, 179-180, 341-342, 503-504
    [InlineData("railgun", 500, 17_600, 79_200, 230_000, "gefreiter", "sergeant_major", "second_lieutenant", "lieutenant_general")]
    // W/isida.json:17-18, 305-306, 599-600, 893-894
    [InlineData("isida", 300, 22_850, 88_100, 250_000, "corporal", "warrant_officer_1", "first_lieutenant", "general")]
    // W/thunder.json:17-18, 143-144, 213-214, 283-284
    [InlineData("thunder", 1_450, 28_100, 97_000, 270_000, "master_corporal", "warrant_officer_2", "captain", "marshal")]
    // W/freeze.json:17-18, 200-201, 255-256, 310-311
    [InlineData("freeze", 200, 28_100, 97_000, 280_000, "master_corporal", "warrant_officer_2", "captain", "marshal")]
    // W/ricochet.json:17-18, 192-193, 367-368, 542-543
    [InlineData("ricochet", 400, 33_350, 105_900, 290_000, "sergeant", "warrant_officer_3", "major", "field_marshal")]
    // W/shaft.json:17-18, 136-137, 195-196, 254-255
    [InlineData("shaft", 1_900, 38_600, 114_800, 300_000, "staff_sergeant", "warrant_officer_4", "lieutenant_colonel", "commander")]
    // H/<hull>.json:17-18, 63-64, 109-110, 155-156
    [InlineData("wasp", 200, 7_650, 62_450, 200_000, "private", "first_sergeant", "third_lieutenant", "major_general")]
    [InlineData("hornet", 400, 21_000, 86_600, 230_000, "master_corporal", "warrant_officer_2", "captain", "marshal")]
    [InlineData("hunter", 0, 3_200, 54_400, 190_000, "recruit", "master_sergeant", "warrant_officer_5", "brigadier")]
    [InlineData("viking", 700, 29_900, 102_700, 250_000, "staff_sergeant", "warrant_officer_4", "lieutenant_colonel", "commander")]
    [InlineData("dictator", 300, 16_550, 78_550, 220_000, "corporal", "warrant_officer_1", "first_lieutenant", "general")]
    [InlineData("titan", 300, 12_100, 70_500, 210_000, "master_corporal", "sergeant_major", "second_lieutenant", "lieutenant_general")]
    [InlineData("mammoth", 600, 25_450, 94_650, 240_000, "recruit", "warrant_officer_3", "major", "field_marshal")]
    public void Catalog_RscRanksAndPrices_AreTheRscFiles(
        string id, int p0, int p1, int p2, int p3, string r0, string r1, string r2, string r3)
    {
        Assert.True(_catalog.TryGet(id, out var item));
        // The progression file records these RSC ranks as oldRanks.
        Assert.Equal(new[] { r0, r1, r2, r3 }, RscRows.Of(id).GetProperty("oldRanks").EnumerateArray().Select(r => r.GetString()).ToArray());
        if (item.Category == GarageCategories.Hull)
        {
            // A hull's generated rows keep RSC's M0..M3 prices and, on the 2026-10-25 ladder, its M0 and M1 ranks (only the M4
            // row of them reaches the catalog, as level 30; the levels have their own prices and gates, HullLevelsTests).
            var rows = RscRows.GeneratedHullRows(id);
            Assert.Equal(new[] { p0, p1, p2, p3 }, rows.Take(4).Select(r => r.Price).ToArray());
            Assert.Equal(new[] { r0, r1 }, rows.Take(2).Select(r => r.RankId).ToArray());
            Assert.Equal(RscRows.Ranks(id), rows.Select(r => r.RankId).ToArray());
            return;
        }

        // A turret keeps RSC's M0..M3 prices; its gates are the owner's table of 2026-11-05 (the file's ranks,
        // ModificationProgressionTests.TheTurretGates_AreTheOwnersTable).
        Assert.Equal(new[] { p0, p1, p2, p3 }, item.Modifications.Take(4).Select(m => m.Price).ToArray());
        Assert.Equal(RscRows.Ranks(id), item.Modifications.Select(m => m.MinRankId).ToArray());
    }

    /// <summary>
    /// The published <c>stats</c> of the 16 RSC items are their combat stats and nothing else: the garage draws RSC's table from
    /// <see cref="GarageModification.Properties"/> (package G), so the display-only numbers that once rode beside them (impact,
    /// range, crit, penetration, the stream turrets' dps and reload, the hull's power and weight) are gone. A turret publishes the
    /// damage roll, the reload and the two rotation stats; a hull its armor (the RSC maxHealth) and the nine physics keys.
    /// Hammer, vulcan and the striker keep their own columns (D3).
    /// </summary>
    [Fact]
    public void Catalog_RscRows_PublishOnlyTheCombatStats()
    {
        string[] turretKeys = ["damageMax", "damageMin", "reloadSeconds", "turnAcceleration", "turnSpeed"];
        string[] hullKeys =
        [
            "acceleration", "armor", "damping", "massKg", "reverseAcceleration", "reverseTurnAcceleration", "sideAcceleration",
            "speed", "turnAcceleration", "turnSpeed",
        ];
        foreach (var id in TurretIds.Except(TankiVerseTurretIds))
        {
            Assert.True(_catalog.TryGet(id, out var turret));
            Assert.All(turret.Modifications, m => Assert.Equal(turretKeys, m.Stats.Keys.Order(StringComparer.Ordinal).ToArray()));
        }

        foreach (var id in HullIds)
        {
            Assert.True(_catalog.TryGet(id, out var hull));
            Assert.All(hull.Modifications, m => Assert.Equal(hullKeys, m.Stats.Keys.Order(StringComparer.Ordinal).ToArray()));
        }

        Assert.True(_catalog.TryGet("hammer", out var hammer));
        Assert.Equal((50.0, 315.0), (hammer.Modifications[0].Stats["range"], hammer.Modifications[0].Stats["impact"]));
    }

    /// <summary>
    /// The 16 RSC items have RSC's four modifications, and each modification carries the RSC client's table. Hammer, vulcan and
    /// the striker are not RSC's and have no table (docs/RSC_PORT_SPEC.md D3).
    /// </summary>
    [Fact]
    public void Catalog_RscItems_CarryTheRscTable_AndHammerVulcanAndStrikerDoNot()
    {
        foreach (var id in TurretIds.Except(TankiVerseTurretIds).Concat(HullIds))
        {
            Assert.True(_catalog.TryGet(id, out var item));
            // M0..M4 for a turret; a hull's 31 levels carry the table too (GarageCatalog.HullLevels.cs).
            Assert.Equal(HullIds.Contains(id) ? GarageCatalog.HullMaxLevel + 1 : 5, item.Modifications.Length);
            Assert.All(item.Modifications, m => Assert.NotNull(m.Properties));
        }

        foreach (var id in TankiVerseTurretIds)
        {
            Assert.True(_catalog.TryGet(id, out var item));
            Assert.All(item.Modifications, m => Assert.Null(m.Properties));
        }
    }

    /// <summary>
    /// <c>modifications[].properties</c> is the RSC client's modification table, cell for cell: one column per top-level garage
    /// property of the modification, named by the first <c>ItemGarageProperty</c> whose name contains the JSON name
    /// (AS/Lobby.as:2050-2061; AS/projects/tanks/client/garage/models/item/properties/ItemGarageProperty.as:38,40,84 — so
    /// IMPACT_FORCE is WEAPON_IMPACT_FORCE), ordered by the index AS/alternativa/tanks/service/itempropertyparams/Nijazote.as:49-83
    /// registers (stable on ties: JSON order, railgun's impact before its reload), its value the sum of its sub-properties times
    /// the factor (HULL_POWER = HULL_ACCELERATION × 100, Nijazote.as:53), DAMAGE a from–to range (Nijazote.as:54), as
    /// AS/alternativa/tanks/gui/ModTable.as:30-122 lays it out. The 16 reference screenshots show these numbers (analysis
    /// garage.md §2.3). Each row: the property names in order, then M0..M3 as space-separated values ("from-to" for DAMAGE),
    /// from W/&lt;rscId&gt;.json and H/&lt;id&gt;.json <c>modifications.&lt;n&gt;.properties</c>.
    /// </summary>
    [Theory]
    [InlineData("smoky", "DAMAGE WEAPON_IMPACT_FORCE TURRET_TURN_SPEED CRITICAL_HIT_CHANCE CRITICAL_HIT_DAMAGE",
        "210-330 175 71.5 8 50", "259-405 222 87.1 12 65", "339-527 269 102.6 15 80", "370-574 330 122.6 20 100")]
    [InlineData("firebird", "DAMAGE_PER_SECOND WEAPON_CHARGE_RATE TURRET_TURN_SPEED SHOT_RANGE FIRE_DAMAGE",
        "380 13.35 95.3 23.7 5.9", "460 12.63 116.9 25.6 10.2", "608 11.92 138.4 27.5 14.5", "680 11 166.2 30 20")]
    [InlineData("twins", "DAMAGE WEAPON_IMPACT_FORCE TURRET_TURN_SPEED SHOT_RANGE WEAPON_MIN_DAMAGE_PERCENT",
        "90-120 97 89.6 65 5.8", "128-158 117 103.9 69.8 10.3", "148-178 137 118.3 74.6 14.8", "166-196 160 134.7 80 20")]
    [InlineData("railgun", "DAMAGE WEAPON_IMPACT_FORCE WEAPON_CHARGE_RATE TURRET_TURN_SPEED WEAPON_WEAKENING_COEFF",
        "420-810 369 5.85 56.2 35.36", "569-1089 479 5.38 70 56.9", "642-1205 589 4.91 78.5 78.45", "752-1414 700 4.44 97.4 100")]
    [InlineData("isida", "ISIS_HEALING_PER_SECOND ISIS_DAMAGE ISIS_SELF_HEALING_PERCENT WEAPON_CHARGE_RATE TURRET_TURN_SPEED",
        "60 120 35.97 11.11 91.7", "120 240 40.88 10.37 106.7", "240 380 45.79 9.63 121.8", "380 480 50 9 134.7")]
    [InlineData("thunder", "DAMAGE WEAPON_IMPACT_FORCE WEAPON_CHARGE_RATE TURRET_TURN_SPEED SHOT_RANGE",
        "360-510 169 3.15 77 56.9", "505-705 217 2.91 94.6 61.8", "561-780 265 2.67 112.3 66.6", "650-900 300 2.5 124.9 70")]
    [InlineData("freeze", "DAMAGE_PER_SECOND WEAPON_CHARGE_RATE TURRET_TURN_SPEED SHOT_RANGE",
        "440 12.2 125.1 24.8", "576 11.43 151.2 26.7", "632 10.6 177.3 28.6", "780 10 196 30")]
    [InlineData("ricochet", "DAMAGE WEAPON_IMPACT_FORCE WEAPON_CHARGE_RATE TURRET_TURN_SPEED SHOT_RANGE",
        "150-210 164 0.56 91.3 67.4", "194-265 193 0.53 110.2 72.3", "225-305 223 0.49 129 77.2", "264-355 240 0.47 139.8 80")]
    [InlineData("shaft", "AIMING_MODE_DAMAGE DAMAGE WEAPON_IMPACT_FORCE WEAPON_CHARGE_RATE TURRET_TURN_SPEED",
        "1650 480-540 199 3.59 71.5", "2038 612-682 253 3.35 86.8", "2620 796-886 307 3.1 102.1", "2911 879-989 330 3 108.7")]
    [InlineData("wasp", "HULL_ARMOR HULL_SPEED HULL_TURN_SPEED HULL_MASS HULL_POWER",
        "1000 10.8 93.9 1376 900", "1265 11.5 111.7 1638 1000", "1618 12.2 129.6 1901 1100", "1765 13 150 2200 1300")]
    [InlineData("hornet", "HULL_ARMOR HULL_SPEED HULL_TURN_SPEED HULL_MASS HULL_POWER",
        "1000 10 90.8 1616 1000", "1323 10.7 105.2 1905 1100", "1470 11.5 119.7 2194 1300", "1764 12 130 2400 1400")]
    [InlineData("hunter", "HULL_ARMOR HULL_SPEED HULL_TURN_SPEED HULL_MASS HULL_POWER",
        "1500 8 75.8 1761 900", "2074 8.6 95.3 2047 1000", "2294 9.2 114.9 2333 1100", "2647 10 140 2700 1300")]
    [InlineData("viking", "HULL_ARMOR HULL_SPEED HULL_TURN_SPEED HULL_MASS HULL_POWER",
        "1500 7.8 80.6 2235 1200", "1941 8.3 92.7 2550 1400", "2382 8.8 104.8 2865 1600", "2647 9 110 3000 1700")]
    [InlineData("dictator", "HULL_ARMOR HULL_SPEED HULL_TURN_SPEED HULL_MASS HULL_POWER",
        "1500 7.3 89 1700 1000", "2029 7.72 103.3 2722 1200", "2250 7.9 117.7 2520 1300", "2647 8.22 130 2984 1500")]
    [InlineData("titan", "HULL_ARMOR HULL_SPEED HULL_TURN_SPEED HULL_MASS HULL_POWER",
        "2000 5.3 55.7 3571 1100", "2411 5.5 67.1 4047 1300", "3235 5.8 78.6 4524 1400", "3529 6 90 5000 1600")]
    [InlineData("mammoth", "HULL_ARMOR HULL_SPEED HULL_TURN_SPEED HULL_MASS HULL_POWER",
        "2000 4.4 54 4262 800", "2353 4.6 64.1 4743 1000", "3117 4.9 74.2 5225 1100", "3529 5 80 5500 1200")]
    public void Catalog_RscGarageTable_IsTheRscClientModTable(string id, string properties, string m0, string m1, string m2, string m3)
    {
        Assert.True(_catalog.TryGet(id, out var item));
        var names = properties.Split(' ');
        string[] levels = [m0, m1, m2, m3];
        var isHull = item.Category == GarageCategories.Hull;
        for (var level = 0; level < 4; level++)
        {
            var expected = names.Zip(levels[level].Split(' '), (property, cell) =>
            {
                var range = cell.Split('-');
                return new GaragePropertyDto(property, Number(range[0]), range.Length == 2 ? Number(range[1]) : null);
            }).ToArray();
            // A hull's M1..M3 rows are no longer published (levels since 2026-11-05): its generated rows hold them, and its
            // level 0 shows the M0 table.
            Assert.Equal(expected, isHull ? RscRows.GeneratedHullRows(id)[level].Table : item.Modifications[level].Properties!);
            if (isHull && level == 0)
            {
                Assert.Equal(expected, item.Modifications[0].Properties!);
            }
        }

        static double Number(string text) => double.Parse(text, System.Globalization.CultureInfo.InvariantCulture);
    }

    /// <summary>
    /// Correction C2 (docs/RSC_PORT_SPEC.md §0.5): where RSC's own garage display and its server row disagree, combat uses the
    /// server row (the RSC server fights on it) and the garage table shows the display row (the RSC client draws it,
    /// AS/alternativa/tanks/gui/ItemInfoPanel.as:775-837).
    /// </summary>
    [Fact]
    public void Catalog_Dictator_FightsOnTheServerRow_AndItsTableShowsTheDisplayRow()
    {
        // The generated rows (a hull publishes levels since 2026-11-05; level 0 is the M0 row, below).
        var dictator = RscRows.GeneratedHullRows("dictator");
        var wasp = RscRows.GeneratedHullRows("wasp");
        static double Cell(GeneratedHullRow row, string property)
            => Assert.Single(row.Table, p => p.Property == property).Value;

        Assert.Equal(1599.0, dictator[0].Stats["armor"]);                         // H/dictator.json:19 maxHealth
        Assert.Equal(1500.0, Cell(dictator[0], "HULL_ARMOR"));                    // H/dictator.json:23
        Assert.Equal(7.0, dictator[0].Stats["speed"]);                            // H/dictator.json:48 physics.speed
        Assert.Equal(7.3, Cell(dictator[0], "HULL_SPEED"));                       // H/dictator.json:27
        Assert.Equal(2265.0, dictator[1].Stats["massKg"]);                        // H/dictator.json:102 physics.mass
        Assert.Equal(2722.0, Cell(dictator[1], "HULL_MASS"));                     // H/dictator.json:81
        Assert.Equal(8.0, dictator[3].Stats["speed"]);                            // H/dictator.json:186
        Assert.Equal(8.22, Cell(dictator[3], "HULL_SPEED"));                      // H/dictator.json:165
        Assert.Equal(11.85, wasp[1].Stats["speed"]);                              // H/wasp.json:94
        Assert.Equal(11.5, Cell(wasp[1], "HULL_SPEED"));                          // H/wasp.json:73

        // The catalog's level 0 fights on the M0 server row and shows the M0 display row.
        Assert.True(_catalog.TryGet("dictator", out var hull));
        Assert.Equal(1599.0, hull.Modifications[0].Stats["armor"]);
        Assert.Equal(1500.0, Assert.Single(hull.Modifications[0].Properties!, p => p.Property == "HULL_ARMOR").Value);
        Assert.Equal(7.0, hull.Modifications[0].Stats["speed"]);
    }

    /// <summary>
    /// Hammer and vulcan are not in RSC and their rows are written by hand (docs/RSC_PORT_SPEC.md D3). Their numbers are the wiki's
    /// turret pages as they stood on 2018-10-15 (server/tools/balance/balance_2018/balance_2018_pre_oct16.json, "hammer" and
    /// "vulcan"; the 2017 table's 441 / 2.43 s / 249.71 per second and the TankiVerse weapon configs are replaced): the damage
    /// roll, the reload, the rotation speed and acceleration, the two display stats (<c>range</c> and <c>impact</c>, the
    /// page's numbers and not 0..100 bars), their unchanged prices, the combat-only falloff, and no RSC mechanics. Their gates are
    /// the owner's turret table of 2026-11-05 (ricochet, hammer and vulcan share master_corporal / sergeant_major /
    /// first_lieutenant / marshal / legend).
    /// </summary>
    [Theory]
    // turret id, level, reloadMsec, damage (min = max), rotation speed °/s, rotation acceleration °/s², range, impact, price, rank.
    // Hammer: damage "Damage per shot (HP)" (nine pellets); reload "Reload between shots (sec)" (the client's own clip keeps the
    // rounds at least 2.538 s apart, so the per-shot gate never refuses one; "Clip reload time" has no counterpart on the server);
    // rotation "Rotation speed" / "Rotation acceleration"; range "Range of min damage (m)"; impact "Impact force".
    [InlineData("hammer", 0, 2_500, 540.0, 80.0, 80.0, 50.0, 315.0, 1_250, "master_corporal")]
    [InlineData("hammer", 1, 2_270, 714.71, 102.65, 102.65, 56.47, 417.0, 19_700, "sergeant_major")]
    [InlineData("hammer", 2, 2_130, 825.88, 117.06, 117.06, 60.59, 482.0, 78_100, "first_lieutenant")]
    [InlineData("hammer", 3, 1_960, 952.94, 133.53, 133.53, 65.29, 556.0, 223_900, "marshal")]
    // M4 (owner 2026-10-25): the page's fully upgraded M3 column ("M3+"), m4_progression.json's price and gate.
    [InlineData("hammer", 4, 1_800, 1080.0, 150.0, 150.0, 70.0, 630.0, 419_000, "legend")]
    // Vulcan: damage "Damage (HP/sec)" × 0.25 s per report (345 × 0.25 = 86.25); the garage's reload stays 1 000 ms.
    [InlineData("vulcan", 0, 1000, 86.25, 70.0, 70.0, 100.0, 50.0, 2_000, "master_corporal")]                 // 345 × 0.25
    [InlineData("vulcan", 1, 1000, 114.155, 86.18, 86.18, 116.18, 130.88, 24_900, "sergeant_major")]         // 456.62 × 0.25
    [InlineData("vulcan", 2, 1000, 126.8375, 93.53, 93.53, 123.53, 167.65, 89_500, "first_lieutenant")] // 507.35 × 0.25
    [InlineData("vulcan", 3, 1000, 152.205, 108.24, 108.24, 138.24, 241.18, 232_350, "marshal")] // 608.82 × 0.25
    [InlineData("vulcan", 4, 1000, 172.5, 120.0, 120.0, 150.0, 300.0, 434_800, "legend")]           // M3+ 690 × 0.25
    public void Catalog_HammerAndVulcan_HaveTheWikiRows(
        string id, int level,
        int reloadMsec, double damage, double turnSpeed, double turnAcceleration, double range, double impact, int price, string rank)
    {
        Assert.True(_catalog.TryGet(id, out var turret));
        var modification = turret.Modifications[level];
        var s = modification.Stats;

        Assert.Equal(level, modification.Level);
        Assert.Equal(damage, s["damageMin"], 6);
        Assert.Equal(damage, s["damageMax"], 6);
        Assert.Equal(reloadMsec / 1000.0, s["reloadSeconds"]);
        // The wiki's degrees, held in rad/s (the stat is back in degrees on the wire).
        Assert.Equal(turnSpeed, s["turnSpeed"], 6);
        Assert.Equal(turnAcceleration, s["turnAcceleration"], 6);
        Assert.Equal(range, s["range"]);
        Assert.Equal(impact, s["impact"]);
        Assert.Equal(price, modification.Price);
        Assert.Equal(rank, modification.MinRankId);
        Assert.Null(modification.Mechanics);
        // The garage's "range" is where the combat-only falloff ends.
        Assert.Equal(range, modification.Weakening!.ToM);
    }

    /// <summary>
    /// The striker's row as the wiki's Striker page stood on 2018-10-15 (docs/BALANCE_2018.md; the page of 2019-07-23, no
    /// change of it listed after the cutoff, the columns M0 ... M3). The expected values
    /// are typed here from that page, not read from <see cref="StrikerProfileData"/>, so a drifting profile fails this test.
    /// </summary>
    [Fact]
    public void Catalog_Striker_IsTheWikiPageOf2018WithItsSalvoMechanics()
    {
        Assert.True(_catalog.TryGet("striker", out var striker));
        Assert.Equal(GarageCategories.Turret, striker.Category);
        Assert.Equal(5, striker.Modifications.Length);
        Assert.Equal("Striker", striker.Name.En);

        // M0, M1, M2, M3 : the page's "Min damage", "Max damage", "Reload time", "Aiming time", "Rotation speed", "Range",
        // "Max projectile speed", "Min projectile speed", "Shell angular velocity", "Impact force", "Recoil".
        // M4 (owner 2026-10-25) is the page's fully upgraded M3 column ("M3+").
        double[] damageMin = [390.0, 531.18, 613.53, 695.88, 790.0];
        double[] damageMax = [480.0, 652.94, 753.82, 854.71, 970.0];
        double[] reload = [2.5, 2.253, 2.109, 1.965, 1.8];
        double[] aiming = [3.5, 3.253, 3.109, 2.965, 2.8];
        double[] rotation = [70.0, 89.12, 96.47, 108.24, 120.0];
        double[] range = [400.0, 456.47, 489.41, 522.35, 560.0];
        double[] topSpeed = [500.0, 570.59, 611.76, 652.94, 700.0];
        double[] launchSpeed = [20.0, 21.76, 22.79, 23.82, 25.0];
        double[] turn = [45.0, 46.76, 47.79, 48.82, 50.0];
        double[] impact = [100.0, 176.47, 205.88, 252.94, 300.0];
        double[] recoil = [50.0, 69.12, 76.47, 88.24, 100.0];
        // "Price of modification" (both snapshots, 2017-07 and 2019-07, agree) for M0..M3; M4's price is the owner's 2026-10-25
        // progression (m4_progression.json), the gates the owner's turret table of 2026-11-05 (the page gated master_corporal /
        // warrant_officer_3 / major / marshal).
        string[] ranks = ["sergeant", "warrant_officer_3", "major", "marshal", "legend"];
        int[] prices = [600, 24_300, 117_100, 217_150, 406_400];

        for (var level = 0; level < 5; level++)
        {
            var modification = striker.Modifications[level];
            var s = modification.Stats;
            var where = $"striker M{level}";

            Assert.Equal(level, modification.Level);
            Assert.Equal(prices[level], modification.Price);
            Assert.Equal(ranks[level], modification.MinRankId);
            Assert.Equal(damageMin[level], s["damageMin"], 6);
            Assert.Equal(damageMax[level], s["damageMax"], 6);
            Assert.Equal(reload[level], s["reloadSeconds"], 6);
            Assert.Equal(rotation[level], s["turnSpeed"], 4);
            Assert.Equal(rotation[level], s["turnAcceleration"], 4);
            Assert.Equal(range[level], s["range"], 6);
            Assert.Equal(impact[level], s["impact"], 6);
            Assert.Equal(impact[level] / 100.0, modification.ImpactCoeff, 6);

            // The combat-only block: the three-point splash (1 m full, 5 m at 90 %, 8 m at 25 %), the laser's reach, and the salvo
            // (four rockets 250 ms apart behind a lock of this modification's aiming time, 1 s of grace).
            var m = modification.Mechanics;
            Assert.NotNull(m);
            Assert.Equal(1650.0, m!.ImpulsePerPointNs);
            Assert.Equal(recoil[level] / 100.0, m.Kickback, 6);
            Assert.Null(m.Weakening);
            var splash = Assert.IsType<TurretSplash>(m.Splash);
            Assert.Equal((1.0, 8.0, 25.0, 5.0, 90.0),
                (splash.MaxDamageRadiusM, splash.RadiusM, splash.MinPercent, splash.AvgRadiusM, splash.AvgPercent));
            Assert.Equal(impact[level] / 100.0, splash.ImpactForce, 6);
            Assert.Equal(range[level], m.RangeM!.Value, 6);
            Assert.NotNull(m.Striker);
            Assert.Equal((int)Math.Round(aiming[level] * 1000.0), m.Striker!.AcquisitionMs);
            Assert.Equal(1000, m.Striker.LockGraceMs);
            Assert.Equal(4, m.Striker.SalvoRockets);
            Assert.Equal(250, m.Striker.SalvoIntervalMs);
            Assert.Equal(4000, m.Striker.MaxFlightMs);

            // The rocket's own numbers ride in the profile (the wire carries none of them).
            var data = StrikerProfileData.Modifications[level];
            Assert.Equal(launchSpeed[level], data.RocketInitialSpeedMps, 6);
            Assert.Equal(topSpeed[level], data.RocketMaxSpeedMps, 6);
            Assert.Equal(turn[level], data.HomingTurnLimitDegPerSecond, 6);
            Assert.Equal(range[level], data.LockRangeM, 6);
            Assert.True(s["damageMin"] < s["damageMax"], where + ": a damage roll, not a fixed number");

            if (level == 0)
            {
                continue;
            }

            // The rows rise the way an upgrade does: shorter acquisition and reload, faster rocket.
            Assert.True(aiming[level] < aiming[level - 1], where);
            Assert.True(topSpeed[level] > topSpeed[level - 1], where);
        }

        // The common block of the page (the same on every modification).
        var common = StrikerProfileData.Common;
        Assert.Equal((4, 250, 1000, 3.0, 9.0, 12.0, 1.0, 5.0, 90.0, 8.0, 25.0, 1.0),
            (common.SalvoRockets, common.SalvoIntervalMs, common.LockRecoveryGraceMs, common.AccelerationPhaseSeconds,
                common.VerticalAssistUpDeg, common.VerticalAssistDownDeg, common.SplashFullDamageRadiusM,
                common.SplashAverageRadiusM, common.SplashAveragePercent, common.SplashMinimumDamageRadiusM,
                common.SplashMinimumDamagePercent, common.RocketRadiusM));
    }

    /// <summary>
    /// The impact a hit pushes with, in coefficient points, rides beside the stats for combat alone: the RSC
    /// <c>physics.impactForce</c> (or spec §0.6 P-PHYS) for the nine RSC turrets on their four modifications, and for hammer,
    /// vulcan and striker the page's "Impact force" / 100 (balance_2018_pre_oct16.json) on the four modifications. Neither it nor
    /// the RSC mechanics reach the garage wire.
    /// </summary>
    [Fact]
    public void Catalog_TurretImpact_IsTheSourceCoefficientAndNeverReachesTheWire()
    {
        foreach (var turret in _catalog.ByCategory(GarageCategories.Turret))
        {
            var expected = turret.Id switch
            {
                // Hammer page "Impact force" 315 / 417 / 482 / 556, divided by 100.
                "hammer" => new[] { 3.15, 4.17, 4.82, 5.56, 6.3 },
                // Vulcan page "Impact force" 50 / 130.88 / 167.65 / 241.18, divided by 100.
                "vulcan" => new[] { 0.5, 1.3088, 1.6765, 2.4118, 3.0 },
                // Striker page "Impact force" 100 / 176.47 / 205.88 / 252.94, divided by 100.
                "striker" => new[] { 1.0, 1.7647, 2.0588, 2.5294, 3.0 },
                _ => Enumerable.Range(0, 5).Select(level => RscTurret(turret.Id, level).GetProperty("physics").GetProperty("impactForce").GetDouble()).ToArray(),
            };
            var actual = turret.Modifications.Select(m => m.ImpactCoeff).ToArray();
            Assert.Equal(expected.Length, actual.Length);
            for (var level = 0; level < expected.Length; level++)
            {
                Assert.Equal(expected[level], actual[level], 9);
            }

            foreach (var modification in turret.Modifications)
            {
                Assert.DoesNotContain("impactCoeff", modification.Stats.Keys);
                Assert.DoesNotContain("impactCoeff", modification.ToDto().Stats.Keys);
                Assert.DoesNotContain("kickback", modification.ToDto().Stats.Keys);
            }
        }
    }

    /// <summary>
    /// docs/RSC_PORT_SPEC.md §0.6 P-PHYS: an RSC modification with no garage <c>physics</c> block (twins M0, thunder M0, isida M0,
    /// all firebird, freeze and shaft) takes its turret speed from <c>TURRET_TURN_SPEED</c> °/s and its impact from
    /// <c>IMPACT_FORCE</c> / 100 (1.75 without the property), and the RSC wire fallback for the rest
    /// (K/garage/ServerEntities.kt:338-343): turret acceleration 1.3264502315156905 rad/s² (:340) and kickback 1.4043 (:342,
    /// ASSUMPTION A-9). The 2018 profile's rotation and recoil rows no longer govern these turrets (D6, 2026-10-18).
    /// </summary>
    [Fact]
    public void Catalog_RscTurretsWithoutAPhysicsBlock_FollowPolicyPPhys()
    {
        const double FallbackKickback = 1.4043;                             // K/garage/ServerEntities.kt:342
        var derived = new List<string>();
        foreach (var id in TurretIds.Except(TankiVerseTurretIds))
        {
            Assert.True(_catalog.TryGet(id, out var turret));
            for (var level = 0; level < 4; level++)
            {
                var row = RscTurret(id, level);
                if (!row.GetProperty("physicsSource").GetString()!.StartsWith("NO", StringComparison.Ordinal))
                {
                    continue;
                }

                derived.Add($"{id} M{level}");
                var modification = turret.Modifications[level];
                var display = row.GetProperty("displayProperties");
                Assert.Equal(display.GetProperty("TURRET_TURN_SPEED").GetDouble(), modification.Stats["turnSpeed"], 6);
                Assert.Equal(ExpectedTurretAcceleration(id, level), modification.Stats["turnAcceleration"], 6);
                var impact = display.TryGetProperty("IMPACT_FORCE", out var property) ? property.GetDouble() / 100.0 : 1.75;
                Assert.Equal(impact, modification.ImpactCoeff, 12);
                Assert.Equal(FallbackKickback, modification.Mechanics!.Kickback, 12);
            }
        }

        Assert.Equal(
            new[]
            {
                "firebird M0", "firebird M1", "firebird M2", "firebird M3",
                "twins M0", "isida M0", "thunder M0",
                "freeze M0", "freeze M1", "freeze M2", "freeze M3",
                "shaft M0", "shaft M1", "shaft M2", "shaft M3",
            },
            derived);
    }

    [Fact]
    public void Catalog_TurretRotation_IsInPlausibleRanges()
    {
        foreach (var turret in _catalog.ByCategory(GarageCategories.Turret))
        {
            foreach (var modification in turret.Modifications)
            {
                var s = modification.Stats;
                // RSC's turret speeds run from railgun M0's 56.24 °/s (W/railgun.json:63) to freeze M3's 196 °/s (its
                // TURRET_TURN_SPEED, P-PHYS), the accelerations from railgun M0's 69.57 °/s² (W/railgun.json:64) to the 220.59 of
                // twins and isida M3; hammer, vulcan and the striker keep the page's numbers (balance_2018_pre_oct16.json).
                Assert.InRange(s["turnSpeed"], 20.0, 250.0);
                Assert.InRange(s["turnAcceleration"], 20.0, 400.0);
            }
        }
    }

    [Fact]
    public void Catalog_Paints_HaveASingleLevelNoStatsAndColours_GreenAndHolidayAreFree_AllAreForSale()
    {
        var paints = _catalog.ByCategory(GarageCategories.Paint);
        Assert.Equal(PaintIds.Length + GarageCatalog.FolderPaintRows.Length, paints.Length); // 5 of the project's own + Claude + 42 reference (48) + the listed folder paints (2026-10-25)

        foreach (var paint in paints)
        {
            Assert.False(paint.IsUpgradable);
            Assert.False(paint.IsSupply);
            Assert.Equal(!IsContainerOnlyOwnPaint(paint.Id) && !GarageCatalog.IsFolderPaint(paint.Id), paint.Purchasable);
            Assert.Equal(0, paint.MaxLevel);
            var modification = Assert.Single(paint.Modifications);
            Assert.Equal(0, modification.Level);
            // The project's own paints are free of rank; the ported ones carry the reference's rang_m0 (GARAGE_SPEC.md §10).
            if (OriginalPaintIds.Contains(paint.Id))
            {
                Assert.Equal("recruit", modification.MinRankId);
            }
            else
            {
                Assert.Contains(modification.MinRankId, Progression.RankIds);
            }

            Assert.Empty(modification.Stats);

            Assert.NotNull(paint.Paint);
            Assert.Matches("^#[0-9a-f]{6}$", paint.Paint!.Color);
            Assert.Matches("^#[0-9a-f]{6}$", paint.Paint.Accent);

            if (FreePaintIds.Contains(paint.Id))
            {
                Assert.Equal(0, modification.Price);
            }
            else
            {
                Assert.True(modification.Price > 0, $"{paint.Id} must have a positive price");
            }
        }
    }

    /// <summary>
    /// Supplies rebuild (docs/SUPPLIES_SPEC.md §1.1; owner request of 2026-09-24: TankiVerse parity, design D9): every supply is
    /// server-main/inventory.json verbatim — names and descriptions EN/RU, price_m0 and rang_m0 (1-based: 3 gefreiter, 4 corporal,
    /// 8 master_sergeant, 1 recruit) — with a single level 0, in inventory.json order.
    /// </summary>
    [Theory]
    [InlineData(0, "repair_kit", "Repair Kit", "Аптечка", "Gradually restores health.", "Постепенно восстанавливает здоровье.", 150, "gefreiter")]
    [InlineData(1, "double_armor", "Double Armor", "Двойная защита", "Doubles protection.", "Удваивает защиту.", 50, "corporal")]
    [InlineData(2, "double_damage", "Double Damage", "Двойная энергия", "Doubles damage.", "Удваивает урон.", 50, "corporal")]
    [InlineData(3, "nitro", "Nitro", "Ускорение", "Increases speed.", "Увеличивает скорость.", 50, "corporal")]
    [InlineData(4, "mine", "Mine", "Мина", "Undermines enemies.", "Подрывает противников.", 50, "master_sergeant")]
    [InlineData(5, "gold", "Gold Box", "Золотой ящик", "Drops a gold box into battle.", "Сбрасывает золотой ящик в битву.", 250, "warrant_officer_1")]
    public void Catalog_Supplies_AreTheReferenceInventoryItems(int slot, string id, string nameEn, string nameRu,
        string descriptionEn, string descriptionRu, int price, string rankId)
    {
        var supplies = _catalog.ByCategory(GarageCategories.Supply);
        Assert.Equal(6, supplies.Length);
        var supply = supplies[slot];
        Assert.Equal(id, supply.Id);
        Assert.True(supply.IsSupply);
        Assert.False(supply.IsUpgradable);
        Assert.Null(supply.Paint);
        Assert.Equal(0, supply.MaxLevel);
        Assert.Equal((nameEn, nameRu), (supply.Name.En, supply.Name.Ru));
        Assert.Equal((descriptionEn, descriptionRu), (supply.Description.En, supply.Description.Ru));
        var modification = Assert.Single(supply.Modifications);
        Assert.Equal(0, modification.Level);
        Assert.Equal((price, rankId), (modification.Price, modification.MinRankId));
        if (id == "mine")
        {
            // mine.cfg minDamage / maxDamage, not inventory.json's "1200-2400" (design D15).
            Assert.Equal((800.0, 1800.0), (modification.Stats["damageMin"], modification.Stats["damageMax"]));
        }
        else
        {
            Assert.Empty(modification.Stats);
        }
    }

    /// <summary>
    /// goldbox port (DECISIONS X3): the Gold Box supply is server-main/inventory.json:67-78 — id, names, descriptions and
    /// price_m0 250; its rank is Warrant Officer 1, not the reference's rang_m0 1 (owner request of 2026-11-05).
    /// </summary>
    [Fact]
    public void Catalog_GoldBoxSupply_IsTheReferenceItem()
    {
        Assert.True(_catalog.TryGet("gold", out var gold));
        Assert.Equal(GarageCategories.Supply, gold.Category);
        Assert.Equal(("Gold Box", "Золотой ящик"), (gold.Name.En, gold.Name.Ru));
        Assert.Equal(("Drops a gold box into battle.", "Сбрасывает золотой ящик в битву."), (gold.Description.En, gold.Description.Ru));
        var modification = Assert.Single(gold.Modifications);
        Assert.Equal((250, "warrant_officer_1"), (modification.Price, modification.MinRankId));
        Assert.Equal("gold", _catalog.ByCategory(GarageCategories.Supply)[5].Id);
    }

    [Fact]
    public void Catalog_EveryItem_HasNonEmptyEnglishAndRussianNameAndDescription()
    {
        foreach (var item in _catalog.All)
        {
            Assert.False(string.IsNullOrWhiteSpace(item.Name.En), $"{item.Id}: name.en");
            Assert.False(string.IsNullOrWhiteSpace(item.Name.Ru), $"{item.Id}: name.ru");
            Assert.False(string.IsNullOrWhiteSpace(item.Description.En), $"{item.Id}: description.en");
            Assert.False(string.IsNullOrWhiteSpace(item.Description.Ru), $"{item.Id}: description.ru");
            Assert.True(Regex.IsMatch(item.Name.Ru, @"\p{IsCyrillic}"), $"{item.Id}: name.ru must be Russian");
            Assert.True(Regex.IsMatch(item.Description.Ru, @"\p{IsCyrillic}"), $"{item.Id}: description.ru must be Russian");
        }
    }

    [Fact]
    public void Catalog_DefaultLoadoutIds_Exist()
    {
        Assert.True(_catalog.TryGet(GarageCatalog.DefaultTurretId, out var turret));
        Assert.True(_catalog.TryGet(GarageCatalog.DefaultHullId, out var hull));
        Assert.True(_catalog.TryGet(GarageCatalog.DefaultPaintId, out var paint));

        Assert.Equal(GarageCategories.Turret, turret.Category);
        Assert.Equal(GarageCategories.Hull, hull.Category);
        Assert.Equal(GarageCategories.Paint, paint.Category);
        Assert.Equal(GarageRepository.DefaultTurretId, GarageCatalog.DefaultTurretId);
        Assert.Equal(GarageRepository.DefaultHullId, GarageCatalog.DefaultHullId);
        Assert.Equal(GarageRepository.DefaultPaintId, GarageCatalog.DefaultPaintId);
    }

    // ── sale / prices ────────────────────────────────────────────────────────────

    [Theory]
    [InlineData(800, 50, 400)]
    [InlineData(199_300, 50, 99_650)]
    [InlineData(999, 50, 500)]      // ceil(499.5)
    [InlineData(1, 50, 1)]          // ceil(0.5)
    [InlineData(800, 25, 600)]
    [InlineData(800, 0, 800)]
    [InlineData(800, -10, 800)]     // clamped to 0
    [InlineData(800, 100, 0)]
    [InlineData(800, 150, 0)]       // clamped to 100
    [InlineData(0, 50, 0)]
    [InlineData(-5, 50, 0)]
    public void EffectivePrice_IsTheCeilingOfTheDiscountedPrice(int listed, int percent, int expected)
    {
        Assert.Equal(expected, GarageCatalog.EffectivePrice(listed, percent));
    }

    [Fact]
    public void BuildItems_StampsTheSaleOnTurretsHullsAndSupplies_NeverOnPaints()
    {
        var end = _clock.UtcNow.AddDays(3);

        var items = _catalog.BuildItems(SaleDiscountPercent, end);

        Assert.Equal(_catalog.All.Length, items.Length);
        foreach (var dto in items)
        {
            Assert.True(_catalog.TryGet(dto.Id, out var source));
            Assert.Equal(source.Category, dto.Category);
            Assert.Equal(source.Name, dto.Name);
            Assert.Equal(source.Description, dto.Description);
            Assert.Equal(source.Modifications.Length, dto.Modifications.Count);
            Assert.Equal(source.Paint, dto.Paint);
            Assert.All(dto.Modifications, m => Assert.NotNull(m.Stats));

            if (GarageCatalog.IsDiscountable(source))
            {
                Assert.Equal(SaleDiscountPercent, dto.DiscountPercent);
                Assert.Equal(end, dto.DiscountEndsAtUtc);
            }
            else
            {
                Assert.Null(dto.DiscountPercent);
                Assert.Null(dto.DiscountEndsAtUtc);
            }
        }
    }

    [Fact]
    public void BuildItems_WithoutASale_LeavesEveryDiscountNull()
    {
        var zeroPercent = _catalog.BuildItems(0, _clock.UtcNow.AddDays(3));
        var noEnd = _catalog.BuildItems(SaleDiscountPercent, null);

        Assert.All(zeroPercent, dto => Assert.Null(dto.DiscountPercent));
        Assert.All(zeroPercent, dto => Assert.Null(dto.DiscountEndsAtUtc));
        Assert.All(noEnd, dto => Assert.Null(dto.DiscountPercent));
        Assert.All(noEnd, dto => Assert.Null(dto.DiscountEndsAtUtc));
    }

    [Fact]
    public void Sale_IsActiveUntilTheConfiguredEnd_ThenPricesReturnToListed()
    {
        Assert.True(_catalog.TryGet("railgun", out var railgun));
        var now = _clock.UtcNow;

        Assert.True(_service.IsSaleActive(now));
        Assert.Equal(SaleDiscountPercent, _service.ActiveDiscountPercent(now));
        Assert.Equal(RailgunSalePrice, _service.EffectivePrice(railgun, 0, now));
        Assert.Equal(115_000, _service.EffectivePrice(railgun, 3, now));      // W/railgun.json:504 230 000 at −50 %

        var catalog = _service.BuildCatalog();
        Assert.Equal(now, catalog.ServerTimeUtc);
        Assert.Equal(_catalog.All.Length, catalog.Items.Count);
        var railgunDto = catalog.Items.Single(i => i.Id == "railgun");
        Assert.Equal(SaleDiscountPercent, railgunDto.DiscountPercent);
        Assert.Equal(_options.SaleEndsAtUtc, railgunDto.DiscountEndsAtUtc);
        Assert.Equal(RailgunListedPrice, railgunDto.Modifications[0].Price); // listed prices on the wire; the client applies the discount

        _clock.Advance(TimeSpan.FromDays(GarageOptions.DefaultSaleDays)); // exactly the end: "ends > now" is false
        var after = _clock.UtcNow;

        Assert.False(_service.IsSaleActive(after));
        Assert.Equal(0, _service.ActiveDiscountPercent(after));
        Assert.Equal(RailgunListedPrice, _service.EffectivePrice(railgun, 0, after));
        Assert.Equal(230_000, _service.EffectivePrice(railgun, 3, after));    // W/railgun.json:504

        var expired = _service.BuildCatalog();
        Assert.Equal(after, expired.ServerTimeUtc);
        Assert.All(expired.Items, dto => Assert.Null(dto.DiscountPercent));
        Assert.All(expired.Items, dto => Assert.Null(dto.DiscountEndsAtUtc));
    }

    [Fact]
    public void Sale_WithZeroPercent_IsNeverActive()
    {
        var disabled = new GarageService(
            _catalog,
            _repository,
            new GarageOptions { SaleDiscountPercent = 0, SaleEndsAtUtc = _clock.UtcNow.AddDays(30) },
            _clock);
        Assert.True(_catalog.TryGet("railgun", out var railgun));

        Assert.False(disabled.IsSaleActive(_clock.UtcNow));
        Assert.Equal(RailgunListedPrice, disabled.EffectivePrice(railgun, 0, _clock.UtcNow));
        Assert.All(disabled.BuildCatalog().Items, dto => Assert.Null(dto.DiscountPercent));
    }

    [Fact]
    public void EffectivePrice_NeverDiscountsPaints_ButDiscountsSupplies()
    {
        Assert.True(_catalog.TryGet("sandstone", out var sandstone));
        Assert.True(_catalog.TryGet("nitro", out var nitro));
        Assert.True(_catalog.TryGet("repair_kit", out var repair));
        Assert.True(_service.IsSaleActive(_clock.UtcNow));

        Assert.Equal(900, _service.EffectivePrice(sandstone, 0, _clock.UtcNow));
        // Supplies rebuild, design D10: the global sale applies to the reference's INVENTORY items (ItemInfoPanel.as:1607-1613).
        Assert.Equal(25, _service.EffectivePrice(nitro, 0, _clock.UtcNow));   // ceil(50 × 50 %)
        Assert.Equal(75, _service.EffectivePrice(repair, 0, _clock.UtcNow));  // ceil(150 × 50 %)
        Assert.True(GarageCatalog.IsDiscountable(nitro));
        Assert.False(GarageCatalog.IsDiscountable(sandstone));
    }

    /// <summary>
    /// docs/RSC_PORT_SPEC.md D5: a hull's armour — its max health — is the RSC <c>maxHealth</c> of each modification
    /// (H/&lt;hull&gt;.json:19, :65, :111, :157), RSC's own again since 2026-10-18 (D6): the server values, dictator M0 1 599
    /// (correction C2; its garage table shows 1 500).
    /// </summary>
    [Theory]
    [InlineData("wasp", 1000, 1265, 1618, 1765)]
    [InlineData("hornet", 1000, 1323, 1470, 1764)]
    [InlineData("hunter", 1500, 2074, 2294, 2647)]
    [InlineData("viking", 1500, 1941, 2382, 2647)]
    [InlineData("dictator", 1599, 2029, 2250, 2647)]
    [InlineData("titan", 2000, 2411, 3235, 3529)]
    [InlineData("mammoth", 2000, 2353, 3117, 3529)]
    public void Catalog_HullArmor_IsTheRscMaxHealth(string id, int m0, int m1, int m2, int m3)
    {
        Assert.True(_catalog.TryGet(id, out var hull));
        // M0..M3 of the generated rows; M4 is derived (m4_progression.json, ModificationProgressionTests). Since 2026-11-05 the
        // catalog's level 0 has the M0 armor (and level 30 the M4 row's, HullLevelsTests).
        var rows = RscRows.GeneratedHullRows(id);
        Assert.Equal(new double[] { m0, m1, m2, m3 }, rows.Take(4).Select(r => r.Stats["armor"]).ToArray());
        Assert.Equal(m0, hull.Modifications[0].Stats["armor"]);
        Assert.Equal(rows[4].Stats["armor"], hull.Modifications[GarageCatalog.HullMaxLevel].Stats["armor"]);
    }

    /// <summary>
    /// The garage's fifth hull column: RSC's garage "Power", <c>HULL_ACCELERATION</c> × 100
    /// (H/&lt;hull&gt;.json:42, :88, :134, :180; AS/alternativa/tanks/service/itempropertyparams/Nijazote.as:53), a cell of the RSC
    /// table only (<see cref="GarageModification.Properties"/>): the RSC client never reads a power value in the tank
    /// (TankModel.as:546-559), and nothing in Arena's combat or physics does either, so it is no published stat.
    /// </summary>
    [Theory]
    [InlineData("wasp", 900.0, 1000.0, 1100.0, 1300.0)]
    [InlineData("hornet", 1000.0, 1100.0, 1300.0, 1400.0)]
    [InlineData("hunter", 900.0, 1000.0, 1100.0, 1300.0)]
    [InlineData("viking", 1200.0, 1400.0, 1600.0, 1700.0)]
    [InlineData("dictator", 1000.0, 1200.0, 1300.0, 1500.0)]
    [InlineData("titan", 1100.0, 1300.0, 1400.0, 1600.0)]
    [InlineData("mammoth", 800.0, 1000.0, 1100.0, 1200.0)]
    public void Catalog_HullPower_IsACellOfTheRscTable(string id, double m0, double m1, double m2, double m3)
    {
        Assert.True(_catalog.TryGet(id, out var hull));
        // The generated M0..M3 rows (hull levels since 2026-11-05: level 0 shows the M0 cell).
        Assert.Equal(
            new[] { m0, m1, m2, m3 },
            RscRows.GeneratedHullRows(id).Take(4).Select(r => Assert.Single(r.Table, p => p.Property == "HULL_POWER").Value).ToArray());
        Assert.Equal(m0, Assert.Single(hull.Modifications[0].Properties!, p => p.Property == "HULL_POWER").Value);
        Assert.All(hull.Modifications, m => Assert.False(m.Stats.ContainsKey("power")));
    }

    /// <summary>D5: the combat layer starts a tank at that same max health — the default hunter M0 (the RSC starter, K/client/User.kt:149-157), RSC's hunter M0 maxHealth 1 500 (H/hunter.json:19).</summary>
    [Fact]
    public async Task TheCombatLoadout_TakesItsMaxHealthFromTheHullHp()
    {
        var playerId = await CreatePlayerAsync();
        var loadout = await new Arena.Server.Battles.GarageLoadoutSource(_service, _catalog).GetLoadoutAsync(playerId, Ct);
        Assert.Equal(("hunter", 0, 1500.0), (loadout.HullId, loadout.HullModification, loadout.MaxHealth));   // H/hunter.json:19 maxHealth 1500
    }

    // ── default loadout ──────────────────────────────────────────────────────────

    [Fact]
    public async Task GetStateAsync_ForANewPlayer_CreatesTheDefaultLoadout()
    {
        var playerId = await CreatePlayerAsync();

        var state = await _service.GetStateAsync(playerId, Ct);

        AssertDefaultLoadout(state);
    }

    [Fact]
    public async Task EnsureDefaultLoadoutAsync_IsIdempotent()
    {
        var playerId = await CreatePlayerAsync();

        await _service.EnsureDefaultLoadoutAsync(playerId, Ct);
        await _service.EnsureDefaultLoadoutAsync(playerId, Ct);
        await _repository.EnsureDefaultLoadoutAsync(playerId, Ct);

        AssertDefaultLoadout(await _service.GetStateAsync(playerId, Ct));
    }

    [Fact]
    public async Task EnsureDefaultLoadoutAsync_DoesNotResetAnExistingLoadout()
    {
        var playerId = await CreatePlayerAsync(rankId: RailgunRank);
        AssertSuccess(await _service.BuyAsync(playerId, "railgun", Ct));
        AssertSuccess(await _service.EquipAsync(playerId, "railgun", Ct));

        await _service.EnsureDefaultLoadoutAsync(playerId, Ct);

        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Equal("railgun", state.Equipped.TurretId);
        Assert.Equal(5, state.Items.Count);
    }

    // ── buy ──────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task BuyAsync_Railgun_ChargesTheDiscountedM0Price_AndEquipsIt()
    {
        var playerId = await CreatePlayerAsync(rankId: RailgunRank);

        var response = AssertSuccess(await _service.BuyAsync(playerId, "railgun", Ct));

        Assert.Equal(playerId, response.Player.Id);
        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, response.Player.Crystals);
        Assert.Equal(5, response.Garage.Items.Count);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "railgun" && i.Modification == 0);
        // RSC mounts what it sells (K/commands/handlers/GarageHandler.kt:395 → tryMountItem): the turret, nothing else.
        Assert.Equal(new EquippedDto("railgun", GarageCatalog.DefaultHullId, GarageCatalog.DefaultPaintId), response.Garage.Equipped);
        Assert.Empty(response.Garage.Supplies);

        var stored = await _players.GetByIdAsync(playerId, Ct);
        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, stored!.Crystals);
        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Contains(state.Items, i => i.ItemId == "railgun" && i.Modification == 0);
        Assert.Equal(response.Garage.Equipped, state.Equipped);
    }

    [Fact]
    public async Task BuyAsync_Hull_EquipsIt()
    {
        // The titan's level 0 (hull levels, 2026-11-05): recruit, 1 000 crystals like every hull's, 500 at −50 %.
        Assert.True(_catalog.TryGet("titan", out var titan));
        Assert.Equal(("recruit", 1_000), (titan.MinRankId(0), titan.ListedPrice(0)));
        var playerId = await CreatePlayerAsync();

        var response = AssertSuccess(await _service.BuyAsync(playerId, "titan", Ct));

        Assert.Equal(Progression.StartingCrystals - 500, response.Player.Crystals);
        Assert.Equal(new EquippedDto(GarageCatalog.DefaultTurretId, "titan", GarageCatalog.DefaultPaintId), response.Garage.Equipped);
        Assert.Equal(response.Garage.Equipped, (await _service.GetStateAsync(playerId, Ct)).Equipped);
    }

    [Fact]
    public async Task BuyAsync_Paint_EquipsIt()
    {
        // A paint is mounted too (AS/alternativa/tanks/model/garage/GarageModel.as:635-639; tazy :652-655, COLOR always mounts).
        var playerId = await CreatePlayerAsync();

        var response = AssertSuccess(await _service.BuyAsync(playerId, "sandstone", Ct));

        Assert.Equal(new EquippedDto(GarageCatalog.DefaultTurretId, GarageCatalog.DefaultHullId, "sandstone"), response.Garage.Equipped);
        Assert.Equal(response.Garage.Equipped, (await _service.GetStateAsync(playerId, Ct)).Equipped);
    }

    [Fact]
    public async Task BuyAsync_WithoutMount_LeavesTheEquipmentAsItWas()
    {
        // mount: false is the purchase in a battle whose equipmentChange is off (GarageEndpoints): bought and paid, not mounted.
        var playerId = await CreatePlayerAsync(rankId: RailgunRank);

        var response = AssertSuccess(await _service.BuyAsync(playerId, "railgun", mount: false, Ct));

        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, response.Player.Crystals);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "railgun" && i.Modification == 0);
        AssertDefaultEquipped(response.Garage);
        AssertDefaultEquipped(await _service.GetStateAsync(playerId, Ct));
    }

    [Fact]
    public async Task BuyAsync_SameItemTwice_ReturnsAlreadyOwned_AndChargesNothing()
    {
        var playerId = await CreatePlayerAsync(rankId: RailgunRank);
        AssertSuccess(await _service.BuyAsync(playerId, "railgun", Ct));

        AssertFailure(await _service.BuyAsync(playerId, "railgun", Ct), ErrorCodes.AlreadyOwned);

        var stored = await _players.GetByIdAsync(playerId, Ct);
        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, stored!.Crystals);
        Assert.Equal(5, (await _service.GetStateAsync(playerId, Ct)).Items.Count);
    }

    [Fact]
    public async Task BuyAsync_DefaultItem_ReturnsAlreadyOwned()
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.BuyAsync(playerId, GarageCatalog.DefaultTurretId, Ct), ErrorCodes.AlreadyOwned);
        AssertFailure(await _service.BuyAsync(playerId, GarageCatalog.DefaultPaintId, Ct), ErrorCodes.AlreadyOwned);
    }

    [Fact]
    public async Task BuyAsync_WithTooFewCrystals_ReturnsNotEnoughCrystals_AndWritesNothing()
    {
        var playerId = await CreatePlayerAsync(rankId: RailgunRank, crystals: RailgunSalePrice - 1);

        AssertFailure(await _service.BuyAsync(playerId, "railgun", Ct), ErrorCodes.NotEnoughCrystals);

        var stored = await _players.GetByIdAsync(playerId, Ct);
        Assert.Equal(RailgunSalePrice - 1, stored!.Crystals);
        Assert.DoesNotContain((await _service.GetStateAsync(playerId, Ct)).Items, i => i.ItemId == "railgun");
    }

    [Fact]
    public async Task BuyAsync_WithExactlyEnoughCrystals_Succeeds()
    {
        var playerId = await CreatePlayerAsync(rankId: RailgunRank, crystals: RailgunSalePrice);

        var response = AssertSuccess(await _service.BuyAsync(playerId, "railgun", Ct));

        Assert.Equal(0, response.Player.Crystals);
    }

    [Fact]
    public async Task BuyAsync_OfAnItemMarkedNotPurchasable_ReturnsNotForSale_AndWritesNothing()
    {
        // Every default item but the Claude paint, the six LineageTanks legendaries and the container-only paints of the paints folder is sold; the mechanism is checked
        // on a catalog that marks sandstone.
        Assert.All(_catalog.All, item => Assert.Equal(!IsContainerOnlyOwnPaint(item.Id) && !GarageCatalog.IsFolderPaint(item.Id), item.Purchasable));
        var catalog = new GarageCatalog(_catalog.All.Select(i => i.Id == "sandstone" ? i with { Purchasable = false } : i));
        var service = new GarageService(catalog, _repository, _options, _clock);
        var playerId = await CreatePlayerAsync();

        AssertFailure(await service.BuyAsync(playerId, "sandstone", Ct), ErrorCodes.NotForSale);

        Assert.Equal(Progression.StartingCrystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.DoesNotContain((await service.GetStateAsync(playerId, Ct)).Items, i => i.ItemId == "sandstone");
        Assert.False(catalog.BuildItems(0, null).Single(i => i.Id == "sandstone").Purchasable);
        Assert.Null(_catalog.BuildItems(0, null).Single(i => i.Id == "sandstone").Purchasable); // omitted on the wire
    }

    [Fact]
    public async Task BuyAsync_ItemAboveThePlayersRank_ReturnsRankTooLow_UntilTheRankIsReached()
    {
        var playerId = await CreatePlayerAsync(); // 0 xp = recruit; vulcan M0 needs master_corporal (3 700 xp, owner table 2026-11-05)
        Assert.True(_catalog.TryGet("vulcan", out var vulcan));
        Assert.Equal("master_corporal", vulcan.MinRankId(0));

        AssertFailure(await _service.BuyAsync(playerId, "vulcan", Ct), ErrorCodes.RankTooLow);
        Assert.Equal(Progression.StartingCrystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);

        // One xp short of the threshold is still corporal.
        Assert.True(await _players.UpdateProgressAsync(playerId, Progression.ThresholdForRank("master_corporal") - 1, Progression.StartingCrystals, 0, Ct));
        AssertFailure(await _service.BuyAsync(playerId, "vulcan", Ct), ErrorCodes.RankTooLow);

        Assert.True(await _players.UpdateProgressAsync(playerId, Progression.ThresholdForRank("master_corporal"), Progression.StartingCrystals, 0, Ct));
        var response = AssertSuccess(await _service.BuyAsync(playerId, "vulcan", Ct));

        Assert.Equal(Progression.StartingCrystals - 1_000, response.Player.Crystals); // 2 000 at −50 %
        Assert.Equal("master_corporal", response.Player.Rank.Id);
        Assert.Equal(5, response.Player.Level);
        Assert.Equal(3_700, response.Player.TotalXp);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "vulcan" && i.Modification == 0);
    }

    // ── GrantPaintAsync (the admin command /addpaint) ────────────────────────────

    [Fact]
    public async Task GrantPaintAsync_GivesAGaragePaintThePlayerCouldNotBuy_WithoutRankPriceOrSale_AndOnlyOnce()
    {
        // Since 2026-10-15 every paint is a garage paint: zeus needs a generalissimo and costs 250 000, far beyond a new player.
        var playerId = await CreatePlayerAsync();
        const string PaintId = "zeus";
        Assert.True(_catalog.TryGet(PaintId, out var paint) && paint.Purchasable);
        AssertFailure(await _service.BuyAsync(playerId, PaintId, Ct), ErrorCodes.RankTooLow);
        var before = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;

        var response = AssertSuccess(await _service.GrantPaintAsync(playerId, PaintId, Ct));

        Assert.Contains(response.Garage.Items, i => i.ItemId == PaintId && i.Modification == 0);
        Assert.Equal(GarageCatalog.DefaultPaintId, response.Garage.Equipped.PaintId); // granted, not equipped
        Assert.Equal(before, response.Player.Crystals);                                // nothing charged
        AssertFailure(await _service.GrantPaintAsync(playerId, PaintId, Ct), ErrorCodes.AlreadyOwned);
        Assert.Single((await _service.GetStateAsync(playerId, Ct)).Items, i => i.ItemId == PaintId);
    }

    [Fact]
    public async Task GrantPaintAsync_RefusesAPaintOfTheRemovedPaintsFolder_AsUnknown()
    {
        // The folder's paints left the game on 2026-10-15; their ids are no catalog item any more.
        var playerId = await CreatePlayerAsync();
        Assert.Contains("aero", GarageCatalog.RemovedFolderPaintIds);

        AssertFailure(await _service.GrantPaintAsync(playerId, "aero", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.GrantPaintAsync(playerId, GarageCatalog.RemovedFolderPaintIds[0], Ct), ErrorCodes.ItemNotFound);

        Assert.DoesNotContain((await _service.GetStateAsync(playerId, Ct)).Items, i => GarageCatalog.RemovedFolderPaintIds.Contains(i.ItemId));
    }

    [Fact]
    public async Task GrantPaintAsync_AlsoGivesAPaintTheGarageSells_AndRefusesAnythingThatIsNotAPaint()
    {
        var playerId = await CreatePlayerAsync();

        // A paint of a rank the player lacks, bought from nobody: still granted.
        AssertSuccess(await _service.GrantPaintAsync(playerId, "jade", Ct));

        AssertFailure(await _service.GrantPaintAsync(playerId, "railgun", Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.GrantPaintAsync(playerId, "nitro", Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.GrantPaintAsync(playerId, "no_such_paint", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.GrantPaintAsync(playerId, null, Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.GrantPaintAsync(playerId, "  ", Ct), ErrorCodes.InvalidPayload);
    }

    // ── UnlockAllPaintsAsync (the command /unlockgarage, for every player) ───────

    [Fact]
    public async Task UnlockAllPaintsAsync_GivesEveryGaragePaint_ChargesNothing_AndEquipsNothing()
    {
        var playerId = await CreatePlayerAsync();
        var paints = _catalog.ByCategory(GarageCategories.Paint);
        var before = await _service.GetStateAsync(playerId, Ct);
        var owned = before.Items.Count(i => paints.Any(p => p.Id == i.ItemId));
        var crystals = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;
        // The garage paints, then the container-only paints of the owner's list (2026-10-25).
        Assert.Equal(PaintIds, paints.Where(p => !GarageCatalog.IsFolderPaint(p.Id)).Select(p => p.Id).ToArray());
        Assert.Equal(GarageCatalog.FolderPaintRows.Length, paints.Count(p => GarageCatalog.IsFolderPaint(p.Id)));
        Assert.All(paints, p => Assert.Equal(!IsContainerOnlyOwnPaint(p.Id) && !GarageCatalog.IsFolderPaint(p.Id), p.Purchasable));

        var unlocked = await _service.UnlockAllPaintsAsync(playerId, Ct);

        Assert.True(unlocked.IsSuccess);
        Assert.Equal(paints.Length, unlocked.Total);
        Assert.Equal(paints.Length - owned, unlocked.Granted);
        var after = await _service.GetStateAsync(playerId, Ct);
        foreach (var paint in paints)
        {
            Assert.Single(after.Items, i => i.ItemId == paint.Id);
        }

        Assert.Equal(before.Equipped.PaintId, after.Equipped.PaintId);
        Assert.Equal(crystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task UnlockAllPaintsAsync_TheSecondTimeGrantsNothing_AndKeepsWhatThePlayerOwns()
    {
        var playerId = await CreatePlayerAsync();
        AssertSuccess(await _service.GrantPaintAsync(playerId, "jade", Ct));
        await _service.UnlockAllPaintsAsync(playerId, Ct);
        var itemsAfterFirst = (await _service.GetStateAsync(playerId, Ct)).Items.Count;

        var again = await _service.UnlockAllPaintsAsync(playerId, Ct);

        Assert.True(again.IsSuccess);
        Assert.Equal(0, again.Granted);
        Assert.Equal(itemsAfterFirst, (await _service.GetStateAsync(playerId, Ct)).Items.Count);
    }

    [Fact]
    public async Task UnlockAllPaintsAsync_ForAnUnknownPlayer_Fails_AndDoesNotThrow()
    {
        var unlocked = await _service.UnlockAllPaintsAsync("no-such-player", Ct);

        Assert.False(unlocked.IsSuccess);
        Assert.Equal(0, unlocked.Granted);
    }

    // ── RedeemPromoCodeAsync (the shop's promo code section, owner request of 2026-10-15) ─────────────────────

    [Fact]
    public async Task RedeemPromoCodeAsync_ABalanceNearTheLimit_IsCappedAtTheMaximum_NotWrapped()
    {
        var playerId = await CreatePlayerAsync(crystals: int.MaxValue - 10);

        var result = await _service.RedeemPromoCodeAsync(playerId, "UNLOCK", Ct);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(int.MaxValue, result.Response!.Player.Crystals);
        Assert.Equal(10, result.Response.Promo.Crystals);
        Assert.Equal(int.MaxValue, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task RedeemPromoCodeAsync_APlayerAlreadyAboveLegend1_KeepsTheirExperienceAndGetsNoRankReward()
    {
        var playerId = await CreatePlayerAsync();
        var experience = Progression.LegendThreshold + 600_000 + 500;
        Assert.True(await _players.UpdateProgressAsync(playerId, experience, Progression.StartingCrystals, Progression.StartingStars, Ct));

        var result = await _service.RedeemPromoCodeAsync(playerId, " unlock ", Ct);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(experience, (await _players.GetByIdAsync(playerId, Ct))!.TotalXp);
        Assert.False(result.Response!.Promo.RankRaised);
        Assert.Equal(result.RankBefore, result.RankAfter);
        Assert.Equal(Progression.StartingCrystals + 999_999_999, result.Response.Player.Crystals);
        Assert.Equal(9_999, result.Response.Promo.Containers);
    }

    [Fact]
    public async Task RedeemPromoCodeAsync_ARecruit_ClimbsToLegend_WithTheRankUpReward_AndTheRankIndexesToPublish()
    {
        var playerId = await CreatePlayerAsync();

        var result = await _service.RedeemPromoCodeAsync(playerId, "UNLOCK", Ct);

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(1, result.RankBefore);
        Assert.Equal(Progression.RankCount, result.RankAfter);
        var stored = (await _players.GetByIdAsync(playerId, Ct))!;
        Assert.Equal(Progression.LegendThreshold, stored.TotalXp);
        Assert.Equal(
            Progression.StartingCrystals + ScoreRules.RankUpReward(0, Progression.LegendThreshold) + 999_999_999,
            stored.Crystals);
    }

    [Fact]
    public async Task RedeemPromoCodeAsync_UnknownCode_UnknownPlayer_AndTheSecondUse_AreRefused()
    {
        var playerId = await CreatePlayerAsync();

        Assert.Equal(ErrorCodes.PromoInvalid, (await _service.RedeemPromoCodeAsync(playerId, "NOPE", Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.PromoInvalid, (await _service.RedeemPromoCodeAsync(playerId, null, Ct)).ErrorCode);
        Assert.Equal(ErrorCodes.Unauthorized, (await _service.RedeemPromoCodeAsync("no-such-player", "UNLOCK", Ct)).ErrorCode);

        Assert.True((await _service.RedeemPromoCodeAsync(playerId, "UNLOCK", Ct)).IsSuccess);
        var crystals = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;
        Assert.Equal(ErrorCodes.PromoAlreadyUsed, (await _service.RedeemPromoCodeAsync(playerId, "UNLOCK", Ct)).ErrorCode);
        Assert.Equal(crystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task BuyAsync_Paint_ChargesTheListedPriceWithoutDiscount()
    {
        var playerId = await CreatePlayerAsync();

        var response = AssertSuccess(await _service.BuyAsync(playerId, "sandstone", Ct));

        Assert.Equal(Progression.StartingCrystals - 900, response.Player.Crystals);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "sandstone" && i.Modification == 0);
    }

    [Fact]
    public async Task BuyAsync_AfterTheSaleEnds_ChargesTheListedPrice()
    {
        var playerId = await CreatePlayerAsync(rankId: RailgunRank);
        _clock.Advance(TimeSpan.FromDays(GarageOptions.DefaultSaleDays + 1));

        var response = AssertSuccess(await _service.BuyAsync(playerId, "railgun", Ct));

        Assert.Equal(Progression.StartingCrystals - RailgunListedPrice, response.Player.Crystals);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    public async Task BuyAsync_WithMissingOrBlankItemId_ReturnsInvalidPayload(string? itemId)
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.BuyAsync(playerId, itemId, Ct), ErrorCodes.InvalidPayload);
    }

    [Fact]
    public async Task BuyAsync_UnknownItem_ReturnsItemNotFound()
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.BuyAsync(playerId, "plasma_cannon", Ct), ErrorCodes.ItemNotFound);
    }

    [Fact]
    public async Task BuyAsync_Supply_ReturnsInvalidPayload()
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.BuyAsync(playerId, "repair_kit", Ct), ErrorCodes.InvalidPayload);

        Assert.Equal(Progression.StartingCrystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task BuyAsync_TrimsAndLowerCasesTheItemId()
    {
        var playerId = await CreatePlayerAsync(rankId: RailgunRank);

        var response = AssertSuccess(await _service.BuyAsync(playerId, "  RailGun \t", Ct));

        Assert.Contains(response.Garage.Items, i => i.ItemId == "railgun");
    }

    [Fact]
    public async Task BuyAsync_ForAnUnknownPlayer_ReturnsUnauthorized()
    {
        AssertFailure(await _service.BuyAsync(Guid.NewGuid().ToString("D"), "railgun", Ct), ErrorCodes.Unauthorized);
    }

    // ── upgrade ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task UpgradeAsync_UnownedItem_ReturnsNotOwned()
    {
        var playerId = await CreatePlayerAsync(rankId: "corporal", crystals: 1_000_000);

        AssertFailure(await _service.UpgradeAsync(playerId, "railgun", Ct), ErrorCodes.NotOwned);

        Assert.Equal(1_000_000, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task UpgradeAsync_OwnedTurret_ChargesTheNextLevelsDiscountedPrice()
    {
        // The RSC smoky M1: master_sergeant, 7 100 crystals (W/smoky.json:124-125).
        var playerId = await CreatePlayerAsync(rankId: "master_sergeant", crystals: 100_000);
        Assert.True(_catalog.TryGet("smoky", out var smoky));
        Assert.Equal(7_100, smoky.ListedPrice(1));

        var response = AssertSuccess(await _service.UpgradeAsync(playerId, "smoky", Ct));

        Assert.Equal(100_000 - 3_550, response.Player.Crystals);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "smoky" && i.Modification == 1);
        Assert.Equal(4, response.Garage.Items.Count);
        Assert.Equal("smoky", response.Garage.Equipped.TurretId);
    }

    [Fact]
    public async Task UpgradeAsync_FromAnotherModificationThanTheClientShows_IsRefused_AndChargesNothing()
    {
        // Review of 2026-10-04: the same request arriving twice (a retry after a lost answer, a second device) bought
        // M1 and then M2. With the modification the client shows, the second is refused — and a body without it is
        // served as before (GarageUpgradeRequest).
        var playerId = await CreatePlayerAsync(rankId: "generalissimo", crystals: 1_000_000);

        var first = AssertSuccess(await _service.UpgradeAsync(playerId, "smoky", 0, Ct));
        Assert.Contains(first.Garage.Items, i => i.ItemId == "smoky" && i.Modification == 1);

        AssertFailure(await _service.UpgradeAsync(playerId, "smoky", 0, Ct), ErrorCodes.UpgradeStateChanged);
        Assert.Equal(first.Player.Crystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Contains((await _service.GetStateAsync(playerId, Ct)).Items, i => i.ItemId == "smoky" && i.Modification == 1);

        var second = AssertSuccess(await _service.UpgradeAsync(playerId, "smoky", 1, Ct));
        Assert.Contains(second.Garage.Items, i => i.ItemId == "smoky" && i.Modification == 2);
        var third = AssertSuccess(await _service.UpgradeAsync(playerId, "smoky", Ct));
        Assert.Contains(third.Garage.Items, i => i.ItemId == "smoky" && i.Modification == 3);
    }

    [Fact]
    public async Task UpgradeAsync_BelowTheNextLevelsRank_ReturnsRankTooLow()
    {
        var playerId = await CreatePlayerAsync(crystals: 100_000); // 0 xp = recruit; smoky M1 needs master_sergeant

        AssertFailure(await _service.UpgradeAsync(playerId, "smoky", Ct), ErrorCodes.RankTooLow);

        Assert.Equal(100_000, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Contains((await _service.GetStateAsync(playerId, Ct)).Items, i => i.ItemId == "smoky" && i.Modification == 0);
    }

    [Fact]
    public async Task UpgradeAsync_M3AndM4Gates_UnlockExactlyAtTheirThresholds()
    {
        // hammer: master_corporal / sergeant_major / first_lieutenant / marshal / legend (the owner's turret table of 2026-11-05);
        // 1 250 / 19 700 / 78 100 / 223 900 / 419 000 listed (M4: the owner's 2026-10-25 progression, m4_progression.json).
        var playerId = await CreatePlayerAsync(rankId: "first_lieutenant", crystals: 1_000_000);
        Assert.True(_catalog.TryGet("hammer", out var hammer));
        Assert.Equal(new[] { "master_corporal", "sergeant_major", "first_lieutenant", "marshal", "legend" }, hammer.Modifications.Select(m => m.MinRankId).ToArray());

        AssertSuccess(await _service.BuyAsync(playerId, "hammer", Ct));
        AssertSuccess(await _service.UpgradeAsync(playerId, "hammer", Ct));
        AssertSuccess(await _service.UpgradeAsync(playerId, "hammer", Ct));
        AssertFailure(await _service.UpgradeAsync(playerId, "hammer", Ct), ErrorCodes.RankTooLow);

        var spent = 625 + 9_850 + 39_050;
        Assert.Equal(1_000_000 - spent, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);

        // general (one XP short of marshal) is still too low; marshal unlocks M3.
        Assert.True(await _players.UpdateProgressAsync(playerId, Progression.ThresholdForRank("marshal") - 1, 1_000_000 - spent, 0, Ct));
        AssertFailure(await _service.UpgradeAsync(playerId, "hammer", Ct), ErrorCodes.RankTooLow);

        Assert.True(await _players.UpdateProgressAsync(playerId, Progression.ThresholdForRank("marshal"), 1_000_000 - spent, 0, Ct));
        var response = AssertSuccess(await _service.UpgradeAsync(playerId, "hammer", Ct));

        Assert.Equal(1_000_000 - spent - 111_950, response.Player.Crystals);
        Assert.Equal("marshal", response.Player.Rank.Id);
        Assert.Equal(27, response.Player.Level);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "hammer" && i.Modification == 3);

        // M4: refused at marshal and one XP short of legend; legend buys it at 419 000 / 2.
        spent += 111_950;
        AssertFailure(await _service.UpgradeAsync(playerId, "hammer", Ct), ErrorCodes.RankTooLow);
        Assert.True(await _players.UpdateProgressAsync(playerId, Progression.ThresholdForRank("legend") - 1, 1_000_000 - spent, 0, Ct));
        AssertFailure(await _service.UpgradeAsync(playerId, "hammer", Ct), ErrorCodes.RankTooLow);
        Assert.True(await _players.UpdateProgressAsync(playerId, Progression.ThresholdForRank("legend"), 1_000_000 - spent, 0, Ct));
        response = AssertSuccess(await _service.UpgradeAsync(playerId, "hammer", Ct));
        Assert.Equal(1_000_000 - spent - 209_500, response.Player.Crystals);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "hammer" && i.Modification == 4);
        AssertFailure(await _service.UpgradeAsync(playerId, "hammer", Ct), ErrorCodes.MaxModification);
    }

    [Fact]
    public async Task UpgradeAsync_ThroughM4_ThenReturnsMaxModification()
    {
        var playerId = await CreatePlayerAsync(rankId: "legend", crystals: 1_000_000); // smoky M4's gate (owner turret table, 2026-11-05)
        Assert.True(_catalog.TryGet("smoky", out var smoky));
        var expectedTotal = 0;
        for (var level = 1; level <= 4; level++)
        {
            expectedTotal += GarageCatalog.EffectivePrice(smoky.ListedPrice(level), SaleDiscountPercent);
        }

        // 3 550 + 30 700 + 100 000 (W/smoky.json:125 / :232 / :339 at −50 %) + 187 150 (M4's 374 300 at −50 %)
        Assert.Equal(321_400, expectedTotal);

        for (var level = 1; level <= 4; level++)
        {
            var step = AssertSuccess(await _service.UpgradeAsync(playerId, "smoky", Ct));
            Assert.Contains(step.Garage.Items, i => i.ItemId == "smoky" && i.Modification == level);
        }

        AssertFailure(await _service.UpgradeAsync(playerId, "smoky", Ct), ErrorCodes.MaxModification);

        var stored = await _players.GetByIdAsync(playerId, Ct);
        Assert.Equal(1_000_000 - expectedTotal, stored!.Crystals);
        Assert.Contains((await _service.GetStateAsync(playerId, Ct)).Items, i => i.ItemId == "smoky" && i.Modification == 4);
    }

    [Fact]
    public async Task UpgradeAsync_WithTooFewCrystals_ReturnsNotEnoughCrystals()
    {
        var playerId = await CreatePlayerAsync(rankId: "master_sergeant", crystals: 3_549); // smoky M1 at −50 %: 3 550

        AssertFailure(await _service.UpgradeAsync(playerId, "smoky", Ct), ErrorCodes.NotEnoughCrystals);

        Assert.Equal(3_549, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task UpgradeAsync_ChargesTheNextModificationsPrice()
    {
        // The next modification is never free: smoky M1 costs its price, 7 100 (W/smoky.json:125) at −50 % = 3 550.
        var playerId = await CreatePlayerAsync(rankId: "master_sergeant", crystals: 3_550);

        var response = AssertSuccess(await _service.UpgradeAsync(playerId, "smoky", Ct));

        Assert.Equal(0, response.Player.Crystals);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "smoky" && i.Modification == 1);
    }

    [Fact]
    public async Task UpgradeAsync_OfAnUnequippedTurret_EquipsIt()
    {
        // RSC mounts a bought next modification (AS/alternativa/tanks/model/garage/GarageModel.as:668-679, upgradeItem →
        // mountItem; the server's tryMountItem after the purchase, K/commands/handlers/GarageHandler.kt:395).
        var playerId = await CreatePlayerAsync(rankId: "generalissimo", crystals: 1_000_000);
        AssertSuccess(await _service.BuyAsync(playerId, "railgun", mount: false, Ct));
        AssertDefaultEquipped(await _service.GetStateAsync(playerId, Ct));

        var response = AssertSuccess(await _service.UpgradeAsync(playerId, "railgun", 0, mount: true, Ct));

        Assert.Contains(response.Garage.Items, i => i.ItemId == "railgun" && i.Modification == 1);
        Assert.Equal(new EquippedDto("railgun", GarageCatalog.DefaultHullId, GarageCatalog.DefaultPaintId), response.Garage.Equipped);
        Assert.Equal(response.Garage.Equipped, (await _service.GetStateAsync(playerId, Ct)).Equipped);
    }

    [Fact]
    public async Task UpgradeAsync_WithoutMount_LeavesTheEquipmentAsItWas()
    {
        // railgun M0 500 and M1 17 600 (W/railgun.json:18, :180), 250 + 8 800 at −50 %.
        var playerId = await CreatePlayerAsync(rankId: "generalissimo", crystals: 1_000_000);
        AssertSuccess(await _service.BuyAsync(playerId, "railgun", mount: false, Ct));

        var response = AssertSuccess(await _service.UpgradeAsync(playerId, "railgun", 0, mount: false, Ct));

        Assert.Equal(1_000_000 - 250 - 8_800, response.Player.Crystals);
        Assert.Contains(response.Garage.Items, i => i.ItemId == "railgun" && i.Modification == 1);
        AssertDefaultEquipped(response.Garage);
        AssertDefaultEquipped(await _service.GetStateAsync(playerId, Ct));
    }

    [Theory]
    [InlineData("green")]       // owned paint
    [InlineData("sandstone")]   // unowned paint: not_upgradable wins over not_owned
    [InlineData("nitro")]       // supply
    public async Task UpgradeAsync_PaintOrSupply_ReturnsNotUpgradable(string itemId)
    {
        var playerId = await CreatePlayerAsync(rankId: "colonel", crystals: 1_000_000);

        AssertFailure(await _service.UpgradeAsync(playerId, itemId, Ct), ErrorCodes.NotUpgradable);
    }

    [Fact]
    public async Task UpgradeAsync_UnknownOrBlankItem_ReturnsItemNotFoundOrInvalidPayload()
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.UpgradeAsync(playerId, "laser", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.UpgradeAsync(playerId, null, Ct), ErrorCodes.InvalidPayload);
        AssertFailure(await _service.UpgradeAsync(playerId, " ", Ct), ErrorCodes.InvalidPayload);
    }

    // ── equip ────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task EquipAsync_OwnedTurret_ReplacesOnlyTheEquippedTurret()
    {
        var playerId = await CreatePlayerAsync(rankId: RailgunRank);
        AssertSuccess(await _service.BuyAsync(playerId, "railgun", Ct));

        var response = AssertSuccess(await _service.EquipAsync(playerId, "railgun", Ct));

        Assert.Equal(new EquippedDto("railgun", GarageCatalog.DefaultHullId, GarageCatalog.DefaultPaintId), response.Garage.Equipped);
        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, response.Player.Crystals); // equipping is free
        Assert.Equal(response.Garage.Equipped, (await _service.GetStateAsync(playerId, Ct)).Equipped);
    }

    [Fact]
    public async Task EquipAsync_OwnedHullAndPaint_UpdateTheirOwnSlots()
    {
        var playerId = await CreatePlayerAsync(rankId: "master_corporal"); // the rank of the RSC hornet M0 (H/hornet.json:17)
        AssertSuccess(await _service.BuyAsync(playerId, "hornet", Ct));
        AssertSuccess(await _service.BuyAsync(playerId, "sandstone", Ct));

        AssertSuccess(await _service.EquipAsync(playerId, "hornet", Ct));
        var response = AssertSuccess(await _service.EquipAsync(playerId, "sandstone", Ct));

        Assert.Equal(new EquippedDto(GarageCatalog.DefaultTurretId, "hornet", "sandstone"), response.Garage.Equipped);
    }

    [Fact]
    public async Task HolidayPaint_IsPermanentlyInEveryGarage_NeverBought_AndEquipsAtOnce()
    {
        // Owner request of 2026-10-15: the Holiday paint does not need buying, it is in the garage for good.
        var playerId = await CreatePlayerAsync();

        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Contains(state.Items, i => i.ItemId == "holiday" && i.Modification == 0);

        // It cannot be bought (it is owned), and it equips without a purchase.
        AssertFailure(await _service.BuyAsync(playerId, "holiday", Ct), ErrorCodes.AlreadyOwned);
        var equipped = AssertSuccess(await _service.EquipAsync(playerId, "holiday", Ct));
        Assert.Equal("holiday", equipped.Garage.Equipped.PaintId);
        Assert.Equal(Progression.StartingCrystals, equipped.Player.Crystals);
    }

    [Fact]
    public async Task HolidayPaint_IsGrantedToAnAccountThatLacksIt_OnItsNextGarageCall()
    {
        // An account made before the rule has its equipped row and no holiday row: the next read puts it in.
        var playerId = await CreatePlayerAsync();
        await _service.EnsureDefaultLoadoutAsync(playerId, Ct);
        await using (var connection = await _database.OpenConnectionAsync(Ct))
        {
            await using var delete = connection.CreateCommand();
            delete.CommandText = "DELETE FROM garage_items WHERE player_id = @player AND item_id = 'holiday';";
            delete.Parameters.AddWithValue("@player", playerId);
            Assert.Equal(1, await delete.ExecuteNonQueryAsync(Ct));
        }

        var state = await _service.GetStateAsync(playerId, Ct);

        Assert.Contains(state.Items, i => i.ItemId == "holiday" && i.Modification == 0);
        Assert.Equal(1, state.Items.Count(i => i.ItemId == "holiday"));
        Assert.Equal(new EquippedDto(GarageCatalog.DefaultTurretId, GarageCatalog.DefaultHullId, GarageCatalog.DefaultPaintId), state.Equipped);
    }

    [Fact]
    public async Task EquipAsync_UnownedItem_ReturnsNotOwned()
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.EquipAsync(playerId, "hornet", Ct), ErrorCodes.NotOwned);

        AssertDefaultLoadout(await _service.GetStateAsync(playerId, Ct));
    }

    [Fact]
    public async Task EquipAsync_Supply_ReturnsNotEquippable()
    {
        var playerId = await CreatePlayerAsync("master_sergeant"); // the mine's rang_m0 8 (inventory.json:60)
        AssertSuccess(await _service.BuySupplyAsync(playerId, "mine", 1, Ct));

        AssertFailure(await _service.EquipAsync(playerId, "mine", Ct), ErrorCodes.NotEquippable);
    }

    [Fact]
    public async Task EquipAsync_AlreadyEquippedItem_SucceedsWithoutChanges()
    {
        var playerId = await CreatePlayerAsync();

        var response = AssertSuccess(await _service.EquipAsync(playerId, GarageCatalog.DefaultTurretId, Ct));

        AssertDefaultLoadout(response.Garage);
        Assert.Equal(Progression.StartingCrystals, response.Player.Crystals);
    }

    [Fact]
    public async Task EquipAsync_UnknownOrBlankItem_ReturnsItemNotFoundOrInvalidPayload()
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.EquipAsync(playerId, "laser", Ct), ErrorCodes.ItemNotFound);
        AssertFailure(await _service.EquipAsync(playerId, "", Ct), ErrorCodes.InvalidPayload);
    }

    // ── supplies ─────────────────────────────────────────────────────────────────
    // Supplies rebuild (docs/SUPPLIES_SPEC.md §1.1, GARAGE_SPEC.md §1-§2): the reference's prices (repair kit 150, the others
    // 50, gold 250), its ranks and the global sale (50 % in this fixture: 75 / 25 / 125 per unit).

    [Fact]
    public async Task BuySupplyAsync_ChargesUnitPriceTimesQuantity_AndAccumulatesTheStack()
    {
        var playerId = await CreatePlayerAsync("corporal");

        var first = AssertSuccess(await _service.BuySupplyAsync(playerId, "repair_kit", 10, Ct));
        Assert.Equal(Progression.StartingCrystals - 750, first.Player.Crystals);
        Assert.Equal(10, first.Garage.Supplies["repair_kit"]);
        Assert.Single(first.Garage.Supplies);

        var second = AssertSuccess(await _service.BuySupplyAsync(playerId, "repair_kit", 5, Ct));
        Assert.Equal(Progression.StartingCrystals - 1_125, second.Player.Crystals);
        Assert.Equal(15, second.Garage.Supplies["repair_kit"]);

        var third = AssertSuccess(await _service.BuySupplyAsync(playerId, "nitro", 3, Ct));
        Assert.Equal(Progression.StartingCrystals - 1_200, third.Player.Crystals);
        Assert.Equal(15, third.Garage.Supplies["repair_kit"]);
        Assert.Equal(3, third.Garage.Supplies["nitro"]);
        Assert.Equal(2, third.Garage.Supplies.Count);

        Assert.Equal(4, third.Garage.Items.Count); // supplies never become owned items
        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Equal(third.Garage.Supplies, state.Supplies);
    }

    /// <summary>The reference's 1..9999 (ItemInfoPanel.as:154-155, LobbyManager.java:1146).</summary>
    [Theory]
    [InlineData(1, 5_000, 4_925)]
    [InlineData(9_999, 749_925, 0)]
    public async Task BuySupplyAsync_AcceptsTheQuantityBounds(int quantity, int crystals, int expectedCrystals)
    {
        var playerId = await CreatePlayerAsync("gefreiter", crystals);

        var response = AssertSuccess(await _service.BuySupplyAsync(playerId, "repair_kit", quantity, Ct));

        Assert.Equal(expectedCrystals, response.Player.Crystals);
        Assert.Equal(quantity, response.Garage.Supplies["repair_kit"]);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(10_000)]
    [InlineData(-1)]
    [InlineData(int.MaxValue)]
    public async Task BuySupplyAsync_QuantityOutsideOneTo9999_ReturnsInvalidQuantity(int quantity)
    {
        // P3: the reference zeroes the crystals of a bad count (LobbyManager.java:1145-1150); here it is refused, nothing written.
        var playerId = await CreatePlayerAsync("gefreiter");

        AssertFailure(await _service.BuySupplyAsync(playerId, "repair_kit", quantity, Ct), ErrorCodes.InvalidQuantity);

        Assert.Equal(Progression.StartingCrystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Empty((await _service.GetStateAsync(playerId, Ct)).Supplies);
    }

    [Fact]
    public async Task BuySupplyAsync_WithoutAQuantity_ReturnsInvalidQuantity()
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.BuySupplyAsync(playerId, "repair_kit", null, Ct), ErrorCodes.InvalidQuantity);
    }

    [Theory]
    [InlineData("railgun")]
    [InlineData("wasp")]
    [InlineData("green")]
    public async Task BuySupplyAsync_NonSupplyItem_ReturnsInvalidQuantity(string itemId)
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.BuySupplyAsync(playerId, itemId, 1, Ct), ErrorCodes.InvalidQuantity);
    }

    [Theory]
    [InlineData("potion")]
    [InlineData("")]
    [InlineData(null)]
    public async Task BuySupplyAsync_UnknownOrBlankItem_ReturnsItemNotFound(string? itemId)
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.BuySupplyAsync(playerId, itemId, 1, Ct), ErrorCodes.ItemNotFound);
    }

    [Fact]
    public async Task BuySupplyAsync_WithTooFewCrystals_ReturnsNotEnoughCrystals_AndWritesNothing()
    {
        var playerId = await CreatePlayerAsync("master_sergeant"); // 201 mines at 25 = 5 025 > 5 000

        AssertFailure(await _service.BuySupplyAsync(playerId, "mine", 201, Ct), ErrorCodes.NotEnoughCrystals);

        Assert.Equal(Progression.StartingCrystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Empty((await _service.GetStateAsync(playerId, Ct)).Supplies);
    }

    /// <summary>Design D10: the global sale applies to supplies (the reference's INVENTORY items, ItemInfoPanel.as:1607-1613).</summary>
    [Fact]
    public async Task BuySupplyAsync_AppliesTheSale()
    {
        var playerId = await CreatePlayerAsync("corporal");
        Assert.True(_service.IsSaleActive(_clock.UtcNow));

        var response = AssertSuccess(await _service.BuySupplyAsync(playerId, "nitro", 3, Ct));

        Assert.Equal(Progression.StartingCrystals - 75, response.Player.Crystals); // 3 × ceil(50 × 50 %)
    }

    /// <summary>
    /// The supply's rank (rang_m0), checked before the crystals (ASSUMPTION order) — the reference refuses when
    /// <c>getRang() + 1 &lt; rank</c> (LobbyManager.java:1157-1163) — and nothing is written on a refusal.
    /// </summary>
    [Fact]
    public async Task BuySupplyAsync_BelowTheSupplysRank_ReturnsRankTooLow_AndWritesNothing()
    {
        var recruit = await CreatePlayerAsync();
        AssertFailure(await _service.BuySupplyAsync(recruit, "repair_kit", 1, Ct), ErrorCodes.RankTooLow);   // gefreiter
        AssertFailure(await _service.BuySupplyAsync(recruit, "nitro", 1, Ct), ErrorCodes.RankTooLow);        // corporal
        AssertFailure(await _service.BuySupplyAsync(recruit, "repair_kit", 9_999, Ct), ErrorCodes.RankTooLow); // rank before crystals
        Assert.Equal(Progression.StartingCrystals, (await _players.GetByIdAsync(recruit, Ct))!.Crystals);
        Assert.Empty((await _service.GetStateAsync(recruit, Ct)).Supplies);
        AssertFailure(await _service.BuySupplyAsync(recruit, "gold", 1, Ct), ErrorCodes.RankTooLow);        // warrant_officer_1
        var officer = await CreatePlayerAsync("warrant_officer_1");
        AssertSuccess(await _service.BuySupplyAsync(officer, "gold", 1, Ct));

        var gefreiter = await CreatePlayerAsync("gefreiter");
        AssertSuccess(await _service.BuySupplyAsync(gefreiter, "repair_kit", 1, Ct));
        AssertFailure(await _service.BuySupplyAsync(gefreiter, "double_armor", 1, Ct), ErrorCodes.RankTooLow);
        AssertFailure(await _service.BuySupplyAsync(gefreiter, "mine", 1, Ct), ErrorCodes.RankTooLow);        // master_sergeant

        var sergeant = await CreatePlayerAsync("master_sergeant");
        AssertSuccess(await _service.BuySupplyAsync(sergeant, "mine", 1, Ct));
    }

    [Fact]
    public async Task BuySupplyAsync_NearTheStackCap_AcceptsAPurchaseThatFits_AndRejectsOneThatOverflows()
    {
        const int seeded = GarageTransaction.MaxSupplyStack - 10; // 99 989: ten more units land exactly on the cap
        var playerId = await CreatePlayerAsync("gefreiter", crystals: 10_000);
        var seed = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await tx.AddSupplyAsync("repair_kit", seeded, ct);
                return null;
            },
            Ct);
        Assert.True(seed.IsSuccess);
        Assert.Equal(seeded, seed.State!.Supplies["repair_kit"]);

        // 11 units would overflow the cap: rejected before any crystals are touched.
        AssertFailure(await _service.BuySupplyAsync(playerId, "repair_kit", 11, Ct), ErrorCodes.InvalidQuantity);
        Assert.Equal(10_000, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Equal(seeded, (await _service.GetStateAsync(playerId, Ct)).Supplies["repair_kit"]);

        // 10 units fit exactly: charged in full (75 each after the sale), stack at the cap.
        var response = AssertSuccess(await _service.BuySupplyAsync(playerId, "repair_kit", 10, Ct));
        Assert.Equal(10_000 - 750, response.Player.Crystals);
        Assert.Equal(GarageTransaction.MaxSupplyStack, response.Garage.Supplies["repair_kit"]);

        // At the cap even a single unit is rejected and nothing is charged.
        AssertFailure(await _service.BuySupplyAsync(playerId, "repair_kit", 1, Ct), ErrorCodes.InvalidQuantity);
        Assert.Equal(10_000 - 750, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
        Assert.Equal(GarageTransaction.MaxSupplyStack, (await _service.GetStateAsync(playerId, Ct)).Supplies["repair_kit"]);
    }

    // ── using a supply (BATTLE_HUD_SPEC.md §3) ───────────────────────────────────

    [Fact]
    public async Task UseSupplyAsync_DecrementsExactlyOneUnit_AndReturnsTheUpdatedState()
    {
        var playerId = await CreatePlayerAsync("master_sergeant"); // every supply's rank (supplies rebuild)
        AssertSuccess(await _service.BuySupplyAsync(playerId, "repair_kit", 3, Ct));
        var crystalsAfterPurchase = (await _players.GetByIdAsync(playerId, Ct))!.Crystals;

        var response = AssertSuccess(await _service.UseSupplyAsync(playerId, "repair_kit", Ct));

        Assert.Equal(2, response.Garage.Supplies["repair_kit"]);
        Assert.Equal(crystalsAfterPurchase, response.Player.Crystals); // using is not buying: crystals untouched
        Assert.Equal(2, (await _service.GetStateAsync(playerId, Ct)).Supplies["repair_kit"]); // and it is persisted
    }

    [Fact]
    public async Task UseSupplyAsync_TheLastUnit_LeavesTheStackAtZeroAndOffTheState()
    {
        var playerId = await CreatePlayerAsync("master_sergeant"); // every supply's rank (supplies rebuild)
        AssertSuccess(await _service.BuySupplyAsync(playerId, "nitro", 1, Ct));

        var response = AssertSuccess(await _service.UseSupplyAsync(playerId, "nitro", Ct));

        // GARAGE_SPEC §1: only ids with quantity > 0 are listed, so an emptied stack disappears rather than showing 0.
        Assert.False(response.Garage.Supplies.ContainsKey("nitro"));
        Assert.Empty((await _service.GetStateAsync(playerId, Ct)).Supplies);
    }

    [Fact]
    public async Task UseSupplyAsync_WithNoneOwned_ReturnsNoSupplies_AndWritesNothing()
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.UseSupplyAsync(playerId, "repair_kit", Ct), ErrorCodes.NoSupplies);

        Assert.Empty((await _service.GetStateAsync(playerId, Ct)).Supplies);
        Assert.Equal(Progression.StartingCrystals, (await _players.GetByIdAsync(playerId, Ct))!.Crystals);
    }

    [Fact]
    public async Task UseSupplyAsync_OneMoreThanOwned_IsRefused_AndTheCountNeverGoesNegative()
    {
        var playerId = await CreatePlayerAsync("master_sergeant"); // every supply's rank (supplies rebuild)
        AssertSuccess(await _service.BuySupplyAsync(playerId, "double_armor", 2, Ct));

        AssertSuccess(await _service.UseSupplyAsync(playerId, "double_armor", Ct));
        AssertSuccess(await _service.UseSupplyAsync(playerId, "double_armor", Ct));
        AssertFailure(await _service.UseSupplyAsync(playerId, "double_armor", Ct), ErrorCodes.NoSupplies);

        Assert.Empty((await _service.GetStateAsync(playerId, Ct)).Supplies);
    }

    [Theory]
    [InlineData("smoky")]
    [InlineData("wasp")]
    [InlineData("green")]
    public async Task UseSupplyAsync_NonSupplyItem_ReturnsInvalidPayload(string itemId)
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.UseSupplyAsync(playerId, itemId, Ct), ErrorCodes.InvalidPayload);

        AssertDefaultLoadout(await _service.GetStateAsync(playerId, Ct));
    }

    [Theory]
    [InlineData("no_such_item")]
    [InlineData("REPAIR_KIT_2")]
    public async Task UseSupplyAsync_UnknownItem_ReturnsItemNotFound(string itemId)
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.UseSupplyAsync(playerId, itemId, Ct), ErrorCodes.ItemNotFound);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    public async Task UseSupplyAsync_WithoutAnItemId_ReturnsInvalidPayload(string? itemId)
    {
        var playerId = await CreatePlayerAsync();

        AssertFailure(await _service.UseSupplyAsync(playerId, itemId, Ct), ErrorCodes.InvalidPayload);
    }

    [Fact]
    public async Task UseSupplyAsync_AcceptsTheSameIdShapesAsTheOtherRoutes()
    {
        var playerId = await CreatePlayerAsync("master_sergeant"); // every supply's rank (supplies rebuild)
        AssertSuccess(await _service.BuySupplyAsync(playerId, "mine", 2, Ct));

        var response = AssertSuccess(await _service.UseSupplyAsync(playerId, "  MINE  ", Ct));

        Assert.Equal(1, response.Garage.Supplies["mine"]);
    }

    [Fact]
    public async Task UseSupplyAsync_TenParallelUsesOfFiveUnits_SpendExactlyFive()
    {
        var playerId = await CreatePlayerAsync("master_sergeant"); // every supply's rank (supplies rebuild)
        AssertSuccess(await _service.BuySupplyAsync(playerId, "double_damage", 5, Ct));

        var results = await Task.WhenAll(Enumerable.Range(0, 10).Select(_ => _service.UseSupplyAsync(playerId, "double_damage", Ct)));

        Assert.Equal(5, results.Count(r => r.IsSuccess));
        Assert.Equal(5, results.Count(r => r.ErrorCode == ErrorCodes.NoSupplies));
        Assert.Empty((await _service.GetStateAsync(playerId, Ct)).Supplies);
    }

    // ── concurrency ──────────────────────────────────────────────────────────────

    [Fact]
    public async Task BuyAsync_TwoParallelPurchasesWithCrystalsForOnlyOne_CommitExactlyOne()
    {
        // railgun 250 + hornet 500 (level 0, 1 000 at −50 %) = 750 > 600, each alone fits; sergeant reaches both (the owner's
        // turret table of 2026-11-05; every hull's level 0 is recruit).
        var playerId = await CreatePlayerAsync(rankId: RailgunRank, crystals: 600);

        var results = await Task.WhenAll(
            _service.BuyAsync(playerId, "railgun", Ct),
            _service.BuyAsync(playerId, "hornet", Ct));

        var winner = Assert.Single(results, r => r.IsSuccess);
        var loser = Assert.Single(results, r => !r.IsSuccess);
        Assert.Equal(ErrorCodes.NotEnoughCrystals, loser.ErrorCode);

        var boughtRailgun = winner.Response!.Garage.Items.Any(i => i.ItemId == "railgun");
        var expectedCrystals = 600 - (boughtRailgun ? RailgunSalePrice : 500);
        Assert.Equal(expectedCrystals, winner.Response.Player.Crystals);

        var stored = await _players.GetByIdAsync(playerId, Ct);
        Assert.Equal(expectedCrystals, stored!.Crystals);
        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Equal(5, state.Items.Count);
        Assert.Equal(1, state.Items.Count(i => i.ItemId is "railgun" or "hornet"));
    }

    [Fact]
    public async Task BuySupplyAsync_TwentyParallelPurchases_NeverOverspend()
    {
        // double_damage is 25 after the sale (50, inventory.json:35): only 4 of 20 can succeed.
        var playerId = await CreatePlayerAsync("corporal", crystals: 110);

        var results = await Task.WhenAll(Enumerable.Range(0, 20).Select(_ => _service.BuySupplyAsync(playerId, "double_damage", 1, Ct)));

        Assert.Equal(4, results.Count(r => r.IsSuccess));
        Assert.Equal(16, results.Count(r => r.ErrorCode == ErrorCodes.NotEnoughCrystals));

        var stored = await _players.GetByIdAsync(playerId, Ct);
        Assert.Equal(10, stored!.Crystals);
        var state = await _service.GetStateAsync(playerId, Ct);
        Assert.Equal(4, state.Supplies["double_damage"]);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    /// <summary>Creates a player and, when needed, sets <c>total_xp</c> to the threshold of <paramref name="rankId"/>.</summary>
    /// <summary>One RSC turret modification of <see cref="RscItems"/> (<c>turrets.&lt;id&gt;.modifications[level]</c>).</summary>
    private static JsonElement RscTurret(string id, int level)
        => RscItems.Value.RootElement.GetProperty("turrets").GetProperty(id).GetProperty("modifications")[level];

    // Owner-selected ProTLVK weapons.json acceleration, 2026-10-22; other turret physics remain RSC's.
    // M4's is derived the same way as its other stats (m4_progression.json protlvkTurnAccelerationDeg).
    private static double ExpectedTurretAcceleration(string id, int level) => id switch
    {
        "firebird" or "freeze" when level == 4 => RscTurret(id, 4).GetProperty("protlvkTurnAccelerationDeg").GetDouble(),
        "firebird" => new double[] { 169.5, 190.1, 210.7, 237.2 }[level],
        "freeze" => new double[] { 197.9, 218.7, 239.5, 254.3 }[level],
        _ => RscTurret(id, level).GetProperty("physics").GetProperty("turretTurnAccelerationRadS2").GetDouble() * (180.0 / Math.PI),
    };

    /// <summary>One RSC hull modification of <see cref="RscItems"/> (<c>hulls.&lt;id&gt;.modifications[level]</c>).</summary>
    private static JsonElement RscHull(string id, int level)
        => RscItems.Value.RootElement.GetProperty("hulls").GetProperty(id).GetProperty("modifications")[level];

    /// <summary>The RSC garage table of an RSC row (<c>garageTable</c>: property, value and, for DAMAGE, to), in its order.</summary>
    private static GaragePropertyDto[] GarageTable(JsonElement row)
        => [.. row.GetProperty("garageTable").EnumerateArray().Select(cell => new GaragePropertyDto(
            cell.GetProperty("property").GetString()!,
            cell.GetProperty("value").GetDouble(),
            cell.TryGetProperty("to", out var to) ? to.GetDouble() : null))];

    private async Task<string> CreatePlayerAsync(string rankId = "recruit", int crystals = Progression.StartingCrystals)
    {
        var record = await _players.CreateAsync(TestApi.NewUsername("s"), "pbkdf2$1$c2FsdA==$aGFzaA==", Ct);
        Assert.NotNull(record);
        Assert.Contains(rankId, Progression.RankIds);
        var totalXp = Progression.ThresholdForRank(rankId);
        if (totalXp != Progression.StartingTotalXp || crystals != Progression.StartingCrystals)
        {
            Assert.True(await _players.UpdateProgressAsync(record!.Id, totalXp, crystals, Progression.StartingStars, Ct));
        }

        return record!.Id;
    }

    private static GarageActionResponse AssertSuccess(GarageActionResult result)
    {
        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Null(result.ErrorCode);
        Assert.NotNull(result.Response);
        return result.Response!;
    }

    private static void AssertFailure(GarageActionResult result, string expectedCode)
    {
        Assert.False(result.IsSuccess, "expected a failure but the mutation succeeded");
        Assert.Equal(expectedCode, result.ErrorCode);
        Assert.Null(result.Response);
    }

    private static void AssertDefaultLoadout(GarageStateDto state)
    {
        Assert.Equal(
            new[]
            {
                new OwnedItemDto(GarageCatalog.DefaultTurretId, 0),
                new OwnedItemDto(GarageCatalog.DefaultHullId, 0),
                new OwnedItemDto(GarageCatalog.DefaultPaintId, 0),
                // the permanent items follow the defaults (owner request of 2026-10-15)
                new OwnedItemDto("holiday", 0),
            },
            state.Items.ToArray());
        AssertDefaultEquipped(state);
        Assert.Empty(state.Supplies);
    }

    private static void AssertDefaultEquipped(GarageStateDto state)
        => Assert.Equal(new EquippedDto(GarageCatalog.DefaultTurretId, GarageCatalog.DefaultHullId, GarageCatalog.DefaultPaintId), state.Equipped);

    private void CleanupDatabaseFiles()
    {
        try
        {
            // Only this file's pool (the shared integration-test server keeps its own pool untouched).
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
