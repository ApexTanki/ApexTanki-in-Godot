using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Battles;
using Arena.Contracts.Garage;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Garage.Containers;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// GARAGE_SPEC.md → §2 REST, exercised end-to-end through <c>WebApplicationFactory&lt;Program&gt;</c>: anonymous catalog,
/// default loadout after registration, buy / upgrade / equip / supplies rules with their status codes, and the
/// single-transaction guarantee under parallel requests. The shared factory leaves the "Garage" section at its
/// defaults, so the sale is on (50 %, server start + 7 days) for every test here.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class GarageEndpointsTests : IDisposable
{
    private const string CatalogPath = "/api/garage/catalog";
    private const string MePath = "/api/garage/me";
    private const string BuyPath = "/api/garage/buy";
    private const string UpgradePath = "/api/garage/upgrade";
    private const string EquipPath = "/api/garage/equip";
    private const string BuySupplyPath = "/api/garage/supplies/buy";
    private const string UseSupplyPath = "/api/garage/supplies/use";

    // Skins (docs/GARAGE_2017_2019_SPEC.md §6.3).
    private const string SkinBuyPath = "/api/garage/skins/buy";
    private const string SkinMountPath = "/api/garage/skins/mount";

    // Product kits (docs/KITS_SPEC.md §5).
    private const string KitBuyPath = "/api/garage/kits/buy";

    /// <summary>GarageOptions default (50 %) applied by the factory-hosted server.</summary>
    private static readonly int SalePercent = new GarageOptions().SaleDiscountPercent;

    // The RSC rows (docs/RSC_PORT_SPEC.md D5): railgun M0 500 crystals (W/railgun.json:18) at sergeant (the owner's turret table
    // of 2026-11-05), the hornet's level 0 1 000 at recruit like every hull's (hull levels, 2026-11-05), smoky M1..M3 7 100 /
    // 61 400 / 200 000 at master_sergeant / warrant_officer_5 / brigadier (W/smoky.json:124-125, :231-232, :338-339). Vulcan is
    // not an RSC turret and keeps its own row (D3).
    private static readonly int RailgunSalePrice = GarageCatalog.EffectivePrice(500, SalePercent); // 250
    private static readonly int HornetSalePrice = GarageCatalog.EffectivePrice(1_000, SalePercent);  // 500 (GarageCatalog.HullLevelPrices[0])

    /// <summary>The rank the railgun M0 needs (the owner's turret table of 2026-11-05); a new account is a recruit.</summary>
    private const string RailgunRank = "sergeant";
    private static readonly int VulcanSalePrice = GarageCatalog.EffectivePrice(2_000, SalePercent); // 1 000
    private static readonly int SmokyM1SalePrice = GarageCatalog.EffectivePrice(7_100, SalePercent); // 3 550
    private static readonly int SmokyM2SalePrice = GarageCatalog.EffectivePrice(61_400, SalePercent); // 30 700
    private static readonly int SmokyM3SalePrice = GarageCatalog.EffectivePrice(200_000, SalePercent); // 100 000
    private static readonly int SmokyM4SalePrice = GarageCatalog.EffectivePrice(374_300, SalePercent); // 187 150 (m4_progression.json)

    /// <summary>
    /// Supplies rebuild (GARAGE_SPEC.md §1, design D10): supplies are discounted by the running sale like turrets and hulls,
    /// so a repair kit (inventory.json:11, 150) costs 75 per unit while the default 50 % sale runs.
    /// </summary>
    private static readonly int RepairKitUnitPrice =
        GarageCatalog.EffectivePrice(GarageCatalog.DefaultItems.Single(i => i.Id == "repair_kit").ListedPrice(0), SalePercent);

    /// <summary>A 50-crystal supply (double armour, double damage, nitro, mine; inventory.json) after the sale: 25.</summary>
    private static readonly int FiftySupplyUnitPrice = GarageCatalog.EffectivePrice(50, SalePercent);

    private readonly ArenaWebApplicationFactory _factory;
    private readonly HttpClient _client;

    public GarageEndpointsTests(ArenaWebApplicationFactory factory)
    {
        _factory = factory;
        _client = factory.CreateClient();
    }

    public void Dispose() => _client.Dispose();

    public static TheoryData<string> MutationPaths => new()
    {
        BuyPath, UpgradePath, EquipPath, BuySupplyPath, UseSupplyPath,
        SkinBuyPath, SkinMountPath, KitBuyPath,
    };

    // ── catalog ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task GetCatalog_WithoutToken_ReturnsTheItemsAndTheServerTime()
    {
        using var response = await _client.SendAsync(TestApi.Get(CatalogPath));

        var catalog = await ReadOkAsync<GarageCatalogDto>(response);
        Assert.Equal(GarageCatalog.DefaultItems.Length, catalog.Items.Count); // 365, + the 13 protection modules while switched on
        Assert.Equal(GarageCatalog.DefaultItems.Select(i => i.Id).ToArray(), catalog.Items.Select(i => i.Id).ToArray());
        Assert.Equal(12, catalog.Items.Count(i => i.Category == GarageCategories.Turret));
        Assert.Equal(7, catalog.Items.Count(i => i.Category == GarageCategories.Hull));
        // 5 of the project's own paints (holiday among them) + the 42 the container pool needs (GARAGE_SPEC.md §10) + Claude + the six
        // LineageTanks legendaries + the
        // 285 container-only paints of the paints folder the owner's list of 2026-10-25 brought back + the premium paint (2026-10-25).
        Assert.Equal(55 + 285, catalog.Items.Count(i => i.Category == GarageCategories.Paint));
        // The animated Claude paint, the six LineageTanks legendaries and the folder paints are container prizes, never sold; the
        // premium paint is never sold either (given while the Premium Account runs).
        Assert.Equal(["claude", .. ContainerPrizes.LineageLegendaryPaints, PremiumService.PaintId, .. GarageCatalog.FolderPaintRows.Select(row => row.Id)], catalog.Items.Where(i => i.Purchasable == false).Select(i => i.Id).ToArray());
        Assert.Equal(6, catalog.Items.Count(i => i.Category == GarageCategories.Supply)); // goldbox port: + gold
        Assert.InRange(catalog.ServerTimeUtc, DateTime.UtcNow.AddMinutes(-5), DateTime.UtcNow.AddMinutes(1));
        Assert.Equal(DateTimeKind.Utc, catalog.ServerTimeUtc.Kind);

        foreach (var item in catalog.Items)
        {
            var source = GarageCatalog.DefaultItems.Single(i => i.Id == item.Id);
            Assert.Equal(source.Name, item.Name); // en + ru survive the wire (Cyrillic included)
            Assert.Equal(source.Description, item.Description);
            Assert.Equal(source.Modifications.Length, item.Modifications.Count);
            Assert.Equal(source.Modifications.Select(m => m.Price).ToArray(), item.Modifications.Select(m => m.Price).ToArray());
            Assert.Equal(source.Paint, item.Paint);

            if (GarageCatalog.IsDiscountable(source))
            {
                Assert.Equal(SalePercent, item.DiscountPercent);
                Assert.NotNull(item.DiscountEndsAtUtc);
                Assert.True(item.DiscountEndsAtUtc > DateTime.UtcNow.AddDays(6), $"{item.Id}: sale should end ~7 days after server start");
            }
            else
            {
                Assert.Null(item.DiscountPercent);
                Assert.Null(item.DiscountEndsAtUtc);
            }
        }
    }

    [Fact]
    public async Task GetCatalog_WireShape_MatchesTheSpec()
    {
        using var response = await _client.GetAsync(CatalogPath);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("application/json", response.Content.Headers.ContentType?.MediaType);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        var root = document.RootElement;

        Assert.False(root.TryGetProperty("Items", out _), "properties must be camelCase");
        Assert.EndsWith("Z", root.GetProperty("serverTimeUtc").GetString());
        var items = root.GetProperty("items");
        Assert.Equal(JsonValueKind.Array, items.ValueKind);
        Assert.Equal(GarageCatalog.DefaultItems.Length, items.GetArrayLength()); // 365, + the 13 protection modules while switched on

        var railgun = items.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "railgun");
        Assert.Equal("turret", railgun.GetProperty("category").GetString());
        Assert.Equal("Railgun", railgun.GetProperty("name").GetProperty("en").GetString());
        Assert.Equal("Рельса", railgun.GetProperty("name").GetProperty("ru").GetString());
        Assert.False(string.IsNullOrWhiteSpace(railgun.GetProperty("description").GetProperty("en").GetString()));
        Assert.False(string.IsNullOrWhiteSpace(railgun.GetProperty("description").GetProperty("ru").GetString()));
        Assert.Equal(SalePercent, railgun.GetProperty("discountPercent").GetInt32());
        Assert.EndsWith("Z", railgun.GetProperty("discountEndsAtUtc").GetString());
        Assert.Equal(JsonValueKind.Null, railgun.GetProperty("paint").ValueKind);

        var modifications = railgun.GetProperty("modifications");
        Assert.Equal(5, modifications.GetArrayLength());
        var m0 = modifications[0];
        Assert.Equal(0, m0.GetProperty("level").GetInt32());
        // The railgun M0 (docs/RSC_PORT_SPEC.md §2.4, D6): RSC's numbers — W/railgun.json:18 price 500 (gated at sergeant since
        // the owner's turret table of 2026-11-05; RSC's rank 3 was gefreiter),
        // damage.range 420–810 (:58-59), reload 5 846 ms (D/shots-data.json:367), physics turretRotationSpeed 0.9815731713216109 rad/s
        // and turretTurnAcceleration 1.214225560612455 rad/s² (:63-64; published in °/s and °/s², PHYSICS_SPEC.md §3). Its stats are
        // the combat stats alone; IMPACT_FORCE 369 (:35) and WEAPON_WEAKENING_COEFF 35.36 (:52) are cells of its table, below.
        Assert.Equal(500, m0.GetProperty("price").GetInt32());
        Assert.Equal("sergeant", m0.GetProperty("minRankId").GetString());
        var stats = m0.GetProperty("stats");
        Assert.Equal(420.0, stats.GetProperty("damageMin").GetDouble());
        Assert.Equal(810.0, stats.GetProperty("damageMax").GetDouble());
        Assert.Equal(5.846, stats.GetProperty("reloadSeconds").GetDouble());
        Assert.Equal(56.24, stats.GetProperty("turnSpeed").GetDouble(), 6);
        Assert.Equal(69.57, stats.GetProperty("turnAcceleration").GetDouble(), 6);
        Assert.Equal(
            new[] { "damageMin", "damageMax", "reloadSeconds", "turnSpeed", "turnAcceleration" }.Order(),
            stats.EnumerateObject().Select(p => p.Name).Order());
        // The RSC client's modification table of railgun M0 (AS/alternativa/tanks/gui/ModTable.as:30-122, the columns of
        // AS/alternativa/tanks/service/itempropertyparams/Nijazote.as:49-83 named by AS/Lobby.as:2050-2061): W/railgun.json:19-52 in
        // Nijazote order, DAMAGE a from–to range, IMPACT_FORCE published as WEAPON_IMPACT_FORCE; "to" only on DAMAGE.
        var table = m0.GetProperty("properties");
        Assert.Equal(
            new[] { ("DAMAGE", 420.0), ("WEAPON_IMPACT_FORCE", 369.0), ("WEAPON_CHARGE_RATE", 5.85), ("TURRET_TURN_SPEED", 56.2),
                ("WEAPON_WEAKENING_COEFF", 35.36) },
            table.EnumerateArray().Select(c => (c.GetProperty("property").GetString()!, c.GetProperty("value").GetDouble())).ToArray());
        Assert.Equal(810.0, table[0].GetProperty("to").GetDouble());
        Assert.All(table.EnumerateArray().Skip(1), c => Assert.False(c.TryGetProperty("to", out _)));
        Assert.All(table.EnumerateArray(), c => Assert.Equal(
            c.GetProperty("property").GetString() == "DAMAGE" ? new[] { "property", "to", "value" } : new[] { "property", "value" },
            c.EnumerateObject().Select(p => p.Name).Order(StringComparer.Ordinal).ToArray()));
        // A hand-written turret has no RSC table: "properties" is omitted (vulcan, docs/RSC_PORT_SPEC.md D3).
        var vulcan = items.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "vulcan");
        Assert.All(vulcan.GetProperty("modifications").EnumerateArray(), m => Assert.False(m.TryGetProperty("properties", out _)));
        Assert.Equal(3, modifications[3].GetProperty("level").GetInt32());
        Assert.Equal(230_000, modifications[3].GetProperty("price").GetInt32());   // W/railgun.json:504

        // The removed micro-upgrade ladders are gone from every modification, and the wire never carries the key again.
        Assert.DoesNotContain(
            items.EnumerateArray().SelectMany(e => e.GetProperty("modifications").EnumerateArray()),
            m => m.TryGetProperty("upgrade", out _));

        // The skins of a turret or hull ride on its record (docs/GARAGE_2017_2019_SPEC.md §6.1, §4.2): railgun has XT and
        // Legacy (its Tanki X XT left on 2026-10-25, owner: "remove tanki x skins for hulls / weapons"), each { id, type, name,
        // description, price } — the price is never discounted by the sale.
        var skins = railgun.GetProperty("skins");
        Assert.Equal(new[] { "railgun_xt", "railgun_lc" }, skins.EnumerateArray().Select(s => s.GetProperty("id").GetString()));
        Assert.Equal(new[] { "xt", "lc" }, skins.EnumerateArray().Select(s => s.GetProperty("type").GetString()));
        Assert.Equal(new[] { 5_000, 2_000 }, skins.EnumerateArray().Select(s => s.GetProperty("price").GetInt32()));
        Assert.Equal(new[] { "description", "id", "name", "price", "type" }, skins[0].EnumerateObject().Select(p => p.Name).Order());
        Assert.Equal("Railgun XT", skins[0].GetProperty("name").GetProperty("en").GetString());
        Assert.Equal("Рельса XT", skins[0].GetProperty("name").GetProperty("ru").GetString());
        Assert.StartsWith("The unique Railgun XT is notable", skins[0].GetProperty("description").GetProperty("en").GetString());
        Assert.StartsWith("Уникальная Рельса XT примечательна", skins[0].GetProperty("description").GetProperty("ru").GetString());
        // 30 in all (18 XT and 12 Legacy; Prime, Demonic, Ultra and Dark left on 2026-10-15, the 9 Tanki X XT on 2026-10-25), one
        // XT on each of the 18 turrets and hulls; a paint or a supply has no "skins" key.
        Assert.Equal(30, items.EnumerateArray().Sum(e => e.TryGetProperty("skins", out var list) ? list.GetArrayLength() : 0));
        Assert.All(
            items.EnumerateArray().SelectMany(e => e.TryGetProperty("skins", out var list) ? list.EnumerateArray() : Enumerable.Empty<JsonElement>()),
            skin => Assert.Contains(skin.GetProperty("type").GetString(), new[] { "xt", "lc" }));
        Assert.Equal(18, items.EnumerateArray().Count(e => e.TryGetProperty("skins", out _)));
        // The removed turret alterations are gone from every record, and the wire never carries the key again.
        Assert.DoesNotContain(items.EnumerateArray(), e => e.TryGetProperty("alterations", out _));

        var wasp = items.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "wasp");
        Assert.Equal("hull", wasp.GetProperty("category").GetString());
        // A hull has the levels 0..30 since 2026-11-05 (GarageCatalog.HullLevels.cs): 31 modifications, level n gated at rank n
        // and priced by the level table; level 0 is RSC's M0 row and level 30 the derived M4 row.
        var waspModifications = wasp.GetProperty("modifications");
        Assert.Equal(31, waspModifications.GetArrayLength());
        Assert.Equal((30, "legend", 155_900), (waspModifications[30].GetProperty("level").GetInt32(),
            waspModifications[30].GetProperty("minRankId").GetString(), waspModifications[30].GetProperty("price").GetInt32()));
        Assert.Equal(("recruit", 1_000), (waspModifications[0].GetProperty("minRankId").GetString(), waspModifications[0].GetProperty("price").GetInt32()));
        var waspM0 = waspModifications[0].GetProperty("stats");
        Assert.Equal(
            new[]
            {
                "armor", "speed", "turnSpeed",
                "acceleration", "reverseAcceleration", "sideAcceleration", "turnAcceleration", "reverseTurnAcceleration",
                "damping", "massKg",
            }.Order(),
            waspM0.EnumerateObject().Select(p => p.Name).Order());
        // RSC's Wasp M0 (H/wasp.json, D6): maxHealth 1 000 (:19) and the RSC physics block, the physics to 4 decimals. The
        // garage's "Power" is a cell of its table only: HULL_ACCELERATION 9 × 100 (AS/alternativa/tanks/service/itempropertyparams/
        // Nijazote.as:53), a display value, never an acceleration.
        Assert.Equal(900.0, waspModifications[0].GetProperty("properties").EnumerateArray()
            .Single(c => c.GetProperty("property").GetString() == "HULL_POWER").GetProperty("value").GetDouble());
        Assert.Equal(1_000.0, waspM0.GetProperty("armor").GetDouble());
        Assert.Equal(17.27, waspM0.GetProperty("sideAcceleration").GetDouble());                // H/wasp.json:52
        foreach (var (key, value) in Support.RscRows.GeneratedHullRows("wasp")[0].Stats)
        {
            Assert.Equal(value, waspM0.GetProperty(key).GetDouble(), 4);
        }

        // Level 30 is the derived M4 row: armor 2 000 (m4_progression.json).
        Assert.Equal(2_000.0, waspModifications[30].GetProperty("stats").GetProperty("armor").GetDouble());

        var purple = items.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "sandstone");
        Assert.Equal("paint", purple.GetProperty("category").GetString());
        Assert.Equal(JsonValueKind.Null, purple.GetProperty("discountPercent").ValueKind);    // present, null
        Assert.Equal(JsonValueKind.Null, purple.GetProperty("discountEndsAtUtc").ValueKind);
        Assert.Equal("#c2a26b", purple.GetProperty("paint").GetProperty("color").GetString());
        Assert.Equal("#e8d6ad", purple.GetProperty("paint").GetProperty("accent").GetString());
        var purpleModifications = purple.GetProperty("modifications");
        Assert.Equal(1, purpleModifications.GetArrayLength());
        Assert.Equal(900, purpleModifications[0].GetProperty("price").GetInt32());
        var purpleStats = purpleModifications[0].GetProperty("stats");
        Assert.Equal(JsonValueKind.Object, purpleStats.ValueKind);
        Assert.Empty(purpleStats.EnumerateObject());
        Assert.False(purple.TryGetProperty("skins", out _));
        Assert.Equal("wasp_xt", wasp.GetProperty("skins")[0].GetProperty("id").GetString());

        var green = items.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "green");
        Assert.Equal(0, green.GetProperty("modifications")[0].GetProperty("price").GetInt32());

        // Supplies rebuild (docs/SUPPLIES_SPEC.md §1.1): the reference's mine — price_m0 50, rang_m0 8 (master_sergeant),
        // the sale stamped like on a turret (design D10), and the real damage roll 800..1800 (mine.cfg, design D15).
        var mine = items.EnumerateArray().Single(e => e.GetProperty("id").GetString() == "mine");
        Assert.Equal("supply", mine.GetProperty("category").GetString());
        Assert.Equal(JsonValueKind.Null, mine.GetProperty("paint").ValueKind);
        Assert.Equal(JsonValueKind.Number, mine.GetProperty("discountPercent").ValueKind);
        Assert.Equal(1, mine.GetProperty("modifications").GetArrayLength());
        var mineM0 = mine.GetProperty("modifications")[0];
        Assert.Equal(50, mineM0.GetProperty("price").GetInt32());
        Assert.Equal("master_sergeant", mineM0.GetProperty("minRankId").GetString());
        Assert.Equal(800.0, mineM0.GetProperty("stats").GetProperty("damageMin").GetDouble());
        Assert.Equal(1800.0, mineM0.GetProperty("stats").GetProperty("damageMax").GetDouble());
        Assert.Equal(1000.0, wasp.GetProperty("modifications")[0].GetProperty("stats").GetProperty("armor").GetDouble()); // maxHealth = RSC's Wasp M0 1000 (H/wasp.json:19)
    }

    /// <summary>
    /// What the garage's modification table reads from the wire (package G, <c>GarageModTable</c>): every modification of the
    /// 16 RSC items carries <c>properties</c>, the RSC client's table — smoky M0's DAMAGE column is 210-330
    /// (W/smoky.json:20-32, DAMAGE_FROM / DAMAGE_TO; the cell <c>{"property":"DAMAGE","value":210,"to":330}</c>) and only DAMAGE has a <c>to</c> — while
    /// hammer, vulcan and the striker, drawn from their own columns, omit the key on every modification.
    /// </summary>
    [Fact]
    public async Task GetCatalog_RscRowsCarryProperties_OthersOmitIt()
    {
        using var response = await _client.GetAsync(CatalogPath);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        var items = document.RootElement.GetProperty("items").EnumerateArray()
            .ToDictionary(e => e.GetProperty("id").GetString()!, e => e, StringComparer.Ordinal);

        string[] rscIds =
        [
            "smoky", "firebird", "twins", "railgun", "isida", "thunder", "freeze", "ricochet", "shaft",
            "wasp", "hornet", "hunter", "viking", "dictator", "titan", "mammoth",
        ];
        foreach (var id in rscIds)
        {
            Assert.All(items[id].GetProperty("modifications").EnumerateArray(), m =>
            {
                Assert.True(m.TryGetProperty("properties", out var table), $"{id} M{m.GetProperty("level").GetInt32()}: no properties");
                Assert.NotEqual(0, table.GetArrayLength());
            });
        }

        foreach (var id in new[] { "hammer", "vulcan", "striker" })
        {
            Assert.All(items[id].GetProperty("modifications").EnumerateArray(), m => Assert.False(m.TryGetProperty("properties", out _), id));
        }

        var smoky = items["smoky"].GetProperty("modifications")[0].GetProperty("properties");
        Assert.Equal("""{"property":"DAMAGE","value":210,"to":330}""", smoky[0].GetRawText());
        Assert.Equal("WEAPON_IMPACT_FORCE", smoky[1].GetProperty("property").GetString());
        Assert.False(smoky[1].TryGetProperty("to", out _));
    }

    // ── me ───────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task GetMe_AfterRegistration_ReturnsTheDefaultLoadout_AndTheProfileStartsWith5000Crystals()
    {
        var auth = await RegisterAsync();
        Assert.Equal(Progression.StartingCrystals, auth.Player.Crystals);
        Assert.Equal(5_000, auth.Player.Crystals);

        using var response = await _client.SendAsync(TestApi.Get(MePath, auth.AccessToken));

        var json = await response.Content.ReadAsStringAsync();
        Assert.True(response.StatusCode == HttpStatusCode.OK, $"expected 200 but got {(int)response.StatusCode}: {json}");
        var state = JsonSerializer.Deserialize<GarageStateDto>(json, ArenaJson.Options);
        Assert.NotNull(state);
        AssertDefaultLoadout(state!);

        // Literal wire shape: camelCase keys, supplies as an (empty) object.
        using var document = JsonDocument.Parse(json);
        var root = document.RootElement;
        var items = root.GetProperty("items");
        Assert.Equal(4, items.GetArrayLength()); // smoky, hunter, green and the permanent holiday
        Assert.Equal("smoky", items[0].GetProperty("itemId").GetString());
        Assert.Equal(0, items[0].GetProperty("modification").GetInt32());
        var equipped = root.GetProperty("equipped");
        Assert.Equal("smoky", equipped.GetProperty("turretId").GetString());
        Assert.Equal("hunter", equipped.GetProperty("hullId").GetString());
        Assert.Equal("green", equipped.GetProperty("paintId").GetString());
        var supplies = root.GetProperty("supplies");
        Assert.Equal(JsonValueKind.Object, supplies.ValueKind);
        Assert.Empty(supplies.EnumerateObject());
        // docs/GARAGE_2017_2019_SPEC.md §6.2: the skins map is always written, empty for a fresh player; the keys of the removed
        // Loadout screen are gone (decision G-12: the released 0.2.3 client then reads {} and shows none).
        var skinsMap = root.GetProperty("skins");
        Assert.Equal(0, skinsMap.GetProperty("owned").GetArrayLength());
        Assert.Empty(skinsMap.GetProperty("mounted").EnumerateObject());

        // The weapon alterations are gone (2026-10-09 and again 2026-10-15): the state carries no key for them.
        Assert.False(root.TryGetProperty("alterations", out _));
        Assert.False(root.TryGetProperty("microUpgrades", out _));
        Assert.False(root.TryGetProperty("weaponConfigurations", out _));
        // The micro-upgrades are gone too: the state carries no key for their quotes.
        Assert.False(root.TryGetProperty("upgrades", out _));
    }

    [Theory]
    [InlineData("/api/garage/micro-upgrade")]
    [InlineData("/api/garage/micro-upgrade/speed-up")]
    [InlineData("/api/garage/weapon-configuration")]
    public async Task RemovedLoadoutRoutes_AreGone(string path)
    {
        // docs/GARAGE_2017_2019_SPEC.md §6.3: the three routes of the removed Loadout screen no longer exist.
        var auth = await RegisterAsync();

        using var response = await PostAsync(path, auth.AccessToken, new GarageItemRequest("smoky"));

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Theory]
    [InlineData("/api/garage/alterations/buy")]
    [InlineData("/api/garage/alterations/mount")]
    public async Task TheRemovedAlterationRoutes_AreGone(string path)
    {
        // The alterations of 2026-10-09 and the two of 2026-10-14 (Zenith, Cinder) were removed: the routes no longer exist, for a
        // signed-in player and for nobody.
        var auth = await RegisterAsync();

        using var signedIn = await PostAsync(path, auth.AccessToken, new GarageItemRequest("striker"));
        Assert.Equal(HttpStatusCode.NotFound, signedIn.StatusCode);

        using var anonymous = await _client.SendAsync(new HttpRequestMessage(HttpMethod.Post, path));
        Assert.Equal(HttpStatusCode.NotFound, anonymous.StatusCode);
    }

    [Theory]
    [InlineData("/api/garage/item-upgrade")]
    [InlineData("/api/garage/item-upgrade/speed-up")]
    public async Task TheRemovedItemUpgradeRoutes_AreGone(string path)
    {
        // The micro-upgrades were removed: the two routes no longer exist, for a signed-in player and for nobody.
        var auth = await RegisterAsync();

        using var signedIn = await PostAsync(path, auth.AccessToken, new GarageItemRequest("hammer"));
        Assert.Equal(HttpStatusCode.NotFound, signedIn.StatusCode);

        using var anonymous = await _client.SendAsync(new HttpRequestMessage(HttpMethod.Post, path));
        Assert.Equal(HttpStatusCode.NotFound, anonymous.StatusCode);
    }

    [Fact]
    public async Task GetMe_OutsideABattle_HasNoRemountDelay()
    {
        // The re-mount delay seeds are an in-battle garage's (K/client/UserSocket.kt:722): out of a battle the key is omitted.
        var auth = await RegisterAsync();

        using var response = await _client.SendAsync(TestApi.Get(MePath, auth.AccessToken));

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.False(document.RootElement.TryGetProperty("remountDelay", out _));
    }

    [Fact]
    public async Task GetMe_WithLoginToken_ReturnsTheSameLoadout()
    {
        var username = TestApi.NewUsername("g");
        await TestApi.RegisterAsync(_client, username);
        var login = await TestApi.LoginAsync(_client, username);

        using var response = await _client.SendAsync(TestApi.Get(MePath, login.AccessToken));

        AssertDefaultLoadout(await ReadOkAsync<GarageStateDto>(response));
    }

    [Fact]
    public async Task GetMe_WithoutToken_Returns401Unauthorized()
    {
        using var response = await _client.SendAsync(TestApi.Get(MePath));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Unauthorized, ErrorCodes.Unauthorized);
    }

    [Theory]
    [InlineData("not.a.jwt")]
    [InlineData("")]
    public async Task GetMe_WithGarbageToken_Returns401Unauthorized(string token)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, MePath);
        request.Headers.TryAddWithoutValidation("Authorization", "Bearer " + token);

        using var response = await _client.SendAsync(request);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Unauthorized, ErrorCodes.Unauthorized);
    }

    [Fact]
    public async Task GetMe_WithTokenForUnknownPlayer_Returns401Unauthorized()
    {
        var sameSecretIssuer = new TokenService(new JwtOptions { Secret = ArenaWebApplicationFactory.JwtSecret });
        var orphan = sameSecretIssuer.CreateToken(Guid.NewGuid().ToString("D"), "deleted_user");

        using var response = await _client.SendAsync(TestApi.Get(MePath, orphan.Token));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Unauthorized, ErrorCodes.Unauthorized);
    }

    [Theory]
    [MemberData(nameof(MutationPaths))]
    public async Task Mutations_WithoutToken_Return401Unauthorized(string path)
    {
        using var response = await PostAsync(path, token: null, new BuySupplyRequest("repair_kit", 1));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Unauthorized, ErrorCodes.Unauthorized);
    }

    // ── kits ─────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Kits_AreListedInTheCatalog_OfferedInTheState_AndBoughtWithTheUsualAnswer()
    {
        using var catalogResponse = await _client.GetAsync(CatalogPath);
        var catalog = await ReadOkAsync<GarageCatalogDto>(catalogResponse);
        Assert.Equal(75, catalog.Kits.Count); // 61 wiki tank kits + 14 supply kits
        var kit = catalog.Kits.Single(k => k.Id == "supplies_100");
        Assert.Equal(50, kit.DiscountPercent);
        Assert.Equal("sergeant", kit.MinRankId);

        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "sergeant", crystals: 100_000);

        // The factory sale (50 %) is on: 100 x (75 + 4 x 25) = 17 500 at the items, then the kit discount of 50 % = 8 750.
        var state = await GetGarageAsync(auth.AccessToken);
        var offer = state.Kits.Single(k => k.KitId == "supplies_100");
        Assert.Equal(17_500, offer.FullPrice);
        Assert.Equal(8_750, offer.Price);
        Assert.Null(offer.ExpiresAtUtc);

        using var bought = await PostAsync(KitBuyPath, auth.AccessToken, new KitBuyRequest("supplies_100", 8_750));
        var result = await ReadOkAsync<GarageActionResponse>(bought);
        Assert.Equal(100_000 - 8_750, result.Player.Crystals);
        Assert.Equal(100, result.Garage.Supplies["repair_kit"]);
        Assert.Equal(100, result.Garage.Supplies["mine"]);
        Assert.Contains(result.Garage.Kits, k => k.KitId == "supplies_100");
    }

    [Fact]
    public async Task BuyKit_Refusals_AnswerTheirStatusAndCode()
    {
        var auth = await RegisterAsync();

        async Task Refused(string body, HttpStatusCode status, string code)
        {
            using var response = await PostRawAsync(KitBuyPath, auth.AccessToken, body);
            await TestApi.AssertErrorAsync(response, status, code);
        }

        // A recruit: the Supplies 100 kit asks for sergeant.
        await Refused("""{"kitId":"supplies_100"}""", HttpStatusCode.Conflict, ErrorCodes.RankTooLow);
        await Refused("""{"kitId":"no_such_kit"}""", HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        await Refused("""{"kitId":"railgun"}""", HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        await Refused("""{"expectedPrice":5}""", HttpStatusCode.BadRequest, ErrorCodes.InvalidPayload);
        await Refused("{ not json", HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);

        await SetProgressAsync(auth.Player.Id, rankId: "sergeant", crystals: 100_000);
        await Refused("""{"kitId":"supplies_100","expectedPrice":1}""", HttpStatusCode.Conflict, ErrorCodes.KitPriceChanged);

        await SetProgressAsync(auth.Player.Id, rankId: "sergeant", crystals: 10);
        await Refused("""{"kitId":"supplies_100"}""", HttpStatusCode.Conflict, ErrorCodes.NotEnoughCrystals);
    }

    // ── buy ──────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Buy_Railgun_DeductsTheDiscountedPrice_AndReturnsProfileAndGarage()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: RailgunRank, crystals: Progression.StartingCrystals);

        using var response = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("railgun"));

        var result = await ReadOkAsync<GarageActionResponse>(response);
        Assert.Equal(auth.Player.Id, result.Player.Id);
        Assert.Equal(auth.Player.Username, result.Player.Username);
        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, result.Player.Crystals);
        Assert.Equal(5, result.Garage.Items.Count); // smoky, hunter, green, holiday + the railgun
        Assert.Contains(result.Garage.Items, i => i.ItemId == "railgun" && i.Modification == 0);
        Assert.Equal("railgun", result.Garage.Equipped.TurretId); // RSC mounts what it sells (K/commands/handlers/GarageHandler.kt:395)
        Assert.Empty(result.Garage.Supplies);

        // Persisted: both the profile and the garage endpoints agree.
        var profile = await GetProfileAsync(auth.AccessToken);
        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, profile.Crystals);
        var state = await GetGarageAsync(auth.AccessToken);
        Assert.Contains(state.Items, i => i.ItemId == "railgun" && i.Modification == 0);
    }

    [Fact]
    public async Task Buy_WireShape_HasPlayerAndGarage()
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("sandstone"));

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        var root = document.RootElement;
        Assert.Equal(Progression.StartingCrystals - 900, root.GetProperty("player").GetProperty("crystals").GetInt32());
        Assert.Equal("recruit", root.GetProperty("player").GetProperty("rank").GetProperty("id").GetString());
        var garage = root.GetProperty("garage");
        Assert.Equal(5, garage.GetProperty("items").GetArrayLength());
        Assert.Equal("sandstone", garage.GetProperty("equipped").GetProperty("paintId").GetString()); // the purchase mounts it
        Assert.Equal(JsonValueKind.Object, garage.GetProperty("supplies").ValueKind);
    }

    [Fact]
    public async Task Buy_SameItemTwice_Returns409AlreadyOwned()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: RailgunRank, crystals: Progression.StartingCrystals);
        using var first = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("railgun"));
        await ReadOkAsync<GarageActionResponse>(first);

        using var second = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("railgun"));

        await TestApi.AssertErrorAsync(second, HttpStatusCode.Conflict, ErrorCodes.AlreadyOwned);
        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, (await GetProfileAsync(auth.AccessToken)).Crystals);
    }

    [Fact]
    public async Task Buy_WhenBroke_Returns409NotEnoughCrystals()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: RailgunRank, crystals: RailgunSalePrice - 1);

        using var response = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("railgun"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Conflict, ErrorCodes.NotEnoughCrystals);
        Assert.Equal(RailgunSalePrice - 1, (await GetProfileAsync(auth.AccessToken)).Crystals);
        Assert.DoesNotContain((await GetGarageAsync(auth.AccessToken)).Items, i => i.ItemId == "railgun");
    }

    [Fact]
    public async Task Buy_HighRankItem_Returns409RankTooLow_UntilTheRankIsReached()
    {
        var auth = await RegisterAsync(); // recruit; vulcan M0 needs master_corporal (3 700 total xp, owner turret table 2026-11-05)

        using var tooLow = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("vulcan"));
        await TestApi.AssertErrorAsync(tooLow, HttpStatusCode.Conflict, ErrorCodes.RankTooLow);
        Assert.Equal(Progression.StartingCrystals, (await GetProfileAsync(auth.AccessToken)).Crystals);

        await SetProgressAsync(auth.Player.Id, rankId: "master_corporal", crystals: Progression.StartingCrystals);
        using var allowed = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("vulcan"));

        var result = await ReadOkAsync<GarageActionResponse>(allowed);
        Assert.Equal("master_corporal", result.Player.Rank.Id);
        Assert.Equal(5, result.Player.Level);
        Assert.Equal(Progression.ThresholdForRank("master_corporal"), result.Player.TotalXp);
        Assert.Equal(0, result.Player.Xp);
        Assert.Equal(Progression.StartingCrystals - VulcanSalePrice, result.Player.Crystals);
        Assert.Contains(result.Garage.Items, i => i.ItemId == "vulcan");
    }

    [Fact]
    public async Task Buy_UnknownItem_Returns404ItemNotFound()
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("plasma_cannon"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
    }

    [Fact]
    public async Task Buy_Supply_Returns400InvalidPayload()
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("repair_kit"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidPayload);
        Assert.Equal(Progression.StartingCrystals, (await GetProfileAsync(auth.AccessToken)).Crystals);
    }

    [Theory]
    [InlineData("{}")]
    [InlineData("{\"itemId\":\"\"}")]
    [InlineData("{\"itemId\":\"   \"}")]
    [InlineData("{\"itemId\":null}")]
    public async Task Buy_WithoutAnItemId_Returns400InvalidPayload(string body)
    {
        var auth = await RegisterAsync();

        using var response = await PostRawAsync(BuyPath, auth.AccessToken, body);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidPayload);
    }

    [Theory]
    [InlineData("{ definitely not json")]
    [InlineData("")]
    [InlineData("[]")]
    [InlineData("null")]
    [InlineData("\"railgun\"")]
    public async Task Buy_WithMalformedBody_Returns400ValidationFailed(string body)
    {
        var auth = await RegisterAsync();

        using var response = await PostRawAsync(BuyPath, auth.AccessToken, body);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    [Fact]
    public async Task Buy_NormalisesTheItemId()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: RailgunRank, crystals: Progression.StartingCrystals);

        using var response = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest(" RAILGUN "));

        var result = await ReadOkAsync<GarageActionResponse>(response);
        Assert.Contains(result.Garage.Items, i => i.ItemId == "railgun");
    }

    // ── upgrade ──────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Upgrade_UnownedItem_Returns409NotOwned()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "corporal", crystals: 1_000_000);

        using var response = await PostAsync(UpgradePath, auth.AccessToken, new GarageItemRequest("railgun"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Conflict, ErrorCodes.NotOwned);
        Assert.Equal(1_000_000, (await GetProfileAsync(auth.AccessToken)).Crystals);
    }

    [Fact]
    public async Task Upgrade_OwnedTurret_ChargesTheNextLevelPrice()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "master_sergeant", crystals: 100_000); // master_sergeant: smoky M1 allowed

        using var response = await PostAsync(UpgradePath, auth.AccessToken, new GarageItemRequest("smoky"));

        var result = await ReadOkAsync<GarageActionResponse>(response);
        Assert.Equal(100_000 - SmokyM1SalePrice, result.Player.Crystals);
        Assert.Equal("master_sergeant", result.Player.Rank.Id);
        Assert.Contains(result.Garage.Items, i => i.ItemId == "smoky" && i.Modification == 1);
        Assert.Equal(4, result.Garage.Items.Count);
        Assert.Contains((await GetGarageAsync(auth.AccessToken)).Items, i => i.ItemId == "smoky" && i.Modification == 1);
    }

    [Fact]
    public async Task Upgrade_BelowTheRequiredRank_Returns409RankTooLow()
    {
        var auth = await RegisterAsync(); // recruit; smoky M1 needs master_sergeant
        await SetProgressAsync(auth.Player.Id, rankId: "recruit", crystals: 100_000);

        using var response = await PostAsync(UpgradePath, auth.AccessToken, new GarageItemRequest("smoky"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Conflict, ErrorCodes.RankTooLow);
        Assert.Equal(100_000, (await GetProfileAsync(auth.AccessToken)).Crystals);
        Assert.Contains((await GetGarageAsync(auth.AccessToken)).Items, i => i.ItemId == "smoky" && i.Modification == 0);
    }

    [Fact]
    public async Task Upgrade_ThroughM4_ThenReturns409MaxModification()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "legend", crystals: 1_000_000); // smoky M4's gate (owner turret table, 2026-11-05)
        var expectedTotal = SmokyM1SalePrice + SmokyM2SalePrice + SmokyM3SalePrice + SmokyM4SalePrice;
        Assert.Equal(321_400, expectedTotal);   // 3 550 + 30 700 + 100 000 (W/smoky.json:125 / :232 / :339 at −50 %) + 187 150

        for (var level = 1; level <= 4; level++)
        {
            using var step = await PostAsync(UpgradePath, auth.AccessToken, new GarageItemRequest("smoky"));
            var result = await ReadOkAsync<GarageActionResponse>(step);
            Assert.Contains(result.Garage.Items, i => i.ItemId == "smoky" && i.Modification == level);
        }

        using var fifth = await PostAsync(UpgradePath, auth.AccessToken, new GarageItemRequest("smoky"));

        await TestApi.AssertErrorAsync(fifth, HttpStatusCode.Conflict, ErrorCodes.MaxModification);
        Assert.Equal(1_000_000 - expectedTotal, (await GetProfileAsync(auth.AccessToken)).Crystals);
        Assert.Contains((await GetGarageAsync(auth.AccessToken)).Items, i => i.ItemId == "smoky" && i.Modification == 4);
    }

    [Fact]
    public async Task Upgrade_WithTooFewCrystals_Returns409NotEnoughCrystals()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "master_sergeant", crystals: SmokyM1SalePrice - 1);

        using var response = await PostAsync(UpgradePath, auth.AccessToken, new GarageItemRequest("smoky"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Conflict, ErrorCodes.NotEnoughCrystals);
        Assert.Equal(SmokyM1SalePrice - 1, (await GetProfileAsync(auth.AccessToken)).Crystals);
    }

    [Theory]
    [InlineData("green")]
    [InlineData("nitro")]
    public async Task Upgrade_PaintOrSupply_Returns400NotUpgradable(string itemId)
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(UpgradePath, auth.AccessToken, new GarageItemRequest(itemId));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.NotUpgradable);
    }

    [Fact]
    public async Task Upgrade_UnknownItem_Returns404ItemNotFound()
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(UpgradePath, auth.AccessToken, new GarageItemRequest("laser"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
    }

    // ── equip ────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Equip_OwnedItem_ReplacesTheEquippedIdOfItsCategory()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: RailgunRank, crystals: Progression.StartingCrystals);
        using var bought = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("railgun"));
        await ReadOkAsync<GarageActionResponse>(bought);

        using var response = await PostAsync(EquipPath, auth.AccessToken, new GarageItemRequest("railgun"));

        var result = await ReadOkAsync<GarageActionResponse>(response);
        Assert.Equal(new EquippedDto("railgun", "hunter", "green"), result.Garage.Equipped);
        Assert.Equal(Progression.StartingCrystals - RailgunSalePrice, result.Player.Crystals); // equipping is free
        Assert.Equal(result.Garage.Equipped, (await GetGarageAsync(auth.AccessToken)).Equipped);
    }

    [Fact]
    public async Task Equip_OwnedPaint_ReplacesOnlyThePaint()
    {
        var auth = await RegisterAsync();
        using var bought = await PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("sandstone"));
        await ReadOkAsync<GarageActionResponse>(bought);

        using var response = await PostAsync(EquipPath, auth.AccessToken, new GarageItemRequest("sandstone"));

        var result = await ReadOkAsync<GarageActionResponse>(response);
        Assert.Equal(new EquippedDto("smoky", "hunter", "sandstone"), result.Garage.Equipped);
    }

    [Fact]
    public async Task Equip_UnownedItem_Returns409NotOwned()
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(EquipPath, auth.AccessToken, new GarageItemRequest("hornet"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Conflict, ErrorCodes.NotOwned);
        AssertDefaultLoadout(await GetGarageAsync(auth.AccessToken));
    }

    [Fact]
    public async Task Equip_Supply_Returns400NotEquippable()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "warrant_officer_1", crystals: Progression.StartingCrystals); // the gold box's rank
        using var bought = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("gold", 1));
        await ReadOkAsync<GarageActionResponse>(bought);

        using var response = await PostAsync(EquipPath, auth.AccessToken, new GarageItemRequest("gold"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.NotEquippable);
    }

    [Fact]
    public async Task Equip_AlreadyEquippedItem_Returns200Unchanged()
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(EquipPath, auth.AccessToken, new GarageItemRequest("smoky"));

        var result = await ReadOkAsync<GarageActionResponse>(response);
        AssertDefaultLoadout(result.Garage);
        Assert.Equal(Progression.StartingCrystals, result.Player.Crystals);
    }

    [Fact]
    public async Task Equip_UnknownItem_Returns404ItemNotFound()
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(EquipPath, auth.AccessToken, new GarageItemRequest("laser"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
    }

    // ── supplies ─────────────────────────────────────────────────────────────────

    [Fact]
    public async Task BuySupplies_ChargesUnitPriceTimesQuantity_AndAccumulates()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "gefreiter", crystals: Progression.StartingCrystals); // the kit's rang_m0 3

        using var first = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", 10));
        var firstResult = await ReadOkAsync<GarageActionResponse>(first);
        Assert.Equal(Progression.StartingCrystals - (10 * RepairKitUnitPrice), firstResult.Player.Crystals);
        Assert.Equal(10, firstResult.Garage.Supplies["repair_kit"]);
        Assert.Single(firstResult.Garage.Supplies);
        Assert.Equal(4, firstResult.Garage.Items.Count); // supplies are not owned items

        using var second = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", 10));
        var secondResult = await ReadOkAsync<GarageActionResponse>(second);
        Assert.Equal(Progression.StartingCrystals - (20 * RepairKitUnitPrice), secondResult.Player.Crystals);
        Assert.Equal(20, secondResult.Garage.Supplies["repair_kit"]);

        var state = await GetGarageAsync(auth.AccessToken);
        Assert.Equal(20, state.Supplies["repair_kit"]);
        Assert.Equal(Progression.StartingCrystals - (20 * RepairKitUnitPrice), (await GetProfileAsync(auth.AccessToken)).Crystals);
    }

    /// <summary>1..9999, the reference's stepper and server bounds (ItemInfoPanel.as:154-155, LobbyManager.java:1146).</summary>
    [Theory]
    [InlineData(1)]
    [InlineData(9_999)]
    public async Task BuySupplies_AcceptsTheQuantityBounds(int quantity)
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "gefreiter", crystals: quantity * RepairKitUnitPrice);

        using var response = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", quantity));

        var result = await ReadOkAsync<GarageActionResponse>(response);
        Assert.Equal(0, result.Player.Crystals);
        Assert.Equal(quantity, result.Garage.Supplies["repair_kit"]);
    }

    /// <summary>The supply's rank (rang_m0): a Recruit buys only the Gold Box (LobbyManager.java:1157-1163), and nothing is written.</summary>
    [Fact]
    public async Task BuySupplies_BelowTheSupplysRank_Returns409RankTooLow()
    {
        var auth = await RegisterAsync();

        using (var refused = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", 1)))
            await TestApi.AssertErrorAsync(refused, HttpStatusCode.Conflict, ErrorCodes.RankTooLow);
        using (var mine = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("mine", 1)))
            await TestApi.AssertErrorAsync(mine, HttpStatusCode.Conflict, ErrorCodes.RankTooLow);
        Assert.Equal(Progression.StartingCrystals, (await GetProfileAsync(auth.AccessToken)).Crystals);
        Assert.Empty((await GetGarageAsync(auth.AccessToken)).Supplies);

        using (var refusedGold = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("gold", 1)))
            await TestApi.AssertErrorAsync(refusedGold, HttpStatusCode.Conflict, ErrorCodes.RankTooLow);

        await SetProgressAsync(auth.Player.Id, rankId: "warrant_officer_1", crystals: Progression.StartingCrystals);
        using var gold = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("gold", 1));
        Assert.Equal(1, (await ReadOkAsync<GarageActionResponse>(gold)).Garage.Supplies["gold"]);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(10_000)]
    [InlineData(-1)]
    public async Task BuySupplies_QuantityOutsideOneTo9999_Returns400InvalidQuantity(int quantity)
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "gefreiter", crystals: Progression.StartingCrystals);

        using var response = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", quantity));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidQuantity);
        Assert.Equal(Progression.StartingCrystals, (await GetProfileAsync(auth.AccessToken)).Crystals);
        Assert.Empty((await GetGarageAsync(auth.AccessToken)).Supplies);
    }

    [Theory]
    [InlineData("{\"itemId\":\"repair_kit\"}")]
    [InlineData("{\"itemId\":\"repair_kit\",\"quantity\":null}")]
    public async Task BuySupplies_WithoutAQuantity_Returns400InvalidQuantity(string body)
    {
        var auth = await RegisterAsync();

        using var response = await PostRawAsync(BuySupplyPath, auth.AccessToken, body);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidQuantity);
    }

    [Theory]
    [InlineData("railgun")]
    [InlineData("green")]
    public async Task BuySupplies_NonSupplyItem_Returns400InvalidQuantity(string itemId)
    {
        var auth = await RegisterAsync();

        using var response = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest(itemId, 1));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.InvalidQuantity);
    }

    [Fact]
    public async Task BuySupplies_AcceptsAnIntegralFloatQuantity()
    {
        // The Godot client stores every JSON number as a float and serialises 2 as 2.0.
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "corporal", crystals: Progression.StartingCrystals); // nitro's rang_m0 4

        using var response = await PostRawAsync(BuySupplyPath, auth.AccessToken, "{\"itemId\":\"nitro\",\"quantity\":2.0}");

        var result = await ReadOkAsync<GarageActionResponse>(response);
        Assert.Equal(Progression.StartingCrystals - (2 * FiftySupplyUnitPrice), result.Player.Crystals);
        Assert.Equal(2, result.Garage.Supplies["nitro"]);
    }

    [Theory]
    [InlineData("{\"itemId\":\"nitro\",\"quantity\":1.5}")]
    [InlineData("{\"itemId\":\"nitro\",\"quantity\":\"ten\"}")]
    [InlineData("{ not json")]
    [InlineData("")]
    public async Task BuySupplies_WithMalformedBody_Returns400ValidationFailed(string body)
    {
        var auth = await RegisterAsync();

        using var response = await PostRawAsync(BuySupplyPath, auth.AccessToken, body);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    [Theory]
    [InlineData("{\"itemId\":\"potion\",\"quantity\":1}")]
    [InlineData("{\"quantity\":1}")]
    public async Task BuySupplies_UnknownOrMissingItem_Returns404ItemNotFound(string body)
    {
        var auth = await RegisterAsync();

        using var response = await PostRawAsync(BuySupplyPath, auth.AccessToken, body);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
    }

    [Fact]
    public async Task BuySupplies_WithTooFewCrystals_Returns409NotEnoughCrystals()
    {
        var auth = await RegisterAsync();
        // The mine's rang_m0 8; 201 mines at 25 = 5 025 > 5 000.
        await SetProgressAsync(auth.Player.Id, rankId: "master_sergeant", crystals: Progression.StartingCrystals);

        using var response = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("mine", 201));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Conflict, ErrorCodes.NotEnoughCrystals);
        Assert.Equal(Progression.StartingCrystals, (await GetProfileAsync(auth.AccessToken)).Crystals);
        Assert.Empty((await GetGarageAsync(auth.AccessToken)).Supplies);
    }

    // ── concurrency ──────────────────────────────────────────────────────────────

    [Fact]
    public async Task Buy_TwoParallelRequestsWithCrystalsForOnlyOne_CommitExactlyOne()
    {
        var auth = await RegisterAsync();
        var budget = RailgunSalePrice + HornetSalePrice - 75; // 675: each purchase alone fits, both together do not
        await SetProgressAsync(auth.Player.Id, rankId: RailgunRank, crystals: budget); // reaches both (a hull's level 0 is recruit)

        var responses = await Task.WhenAll(
            PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("railgun")),
            PostAsync(BuyPath, auth.AccessToken, new GarageItemRequest("hornet")));

        try
        {
            var ok = responses.Where(r => r.StatusCode == HttpStatusCode.OK).ToArray();
            var failed = responses.Where(r => r.StatusCode != HttpStatusCode.OK).ToArray();
            var winner = Assert.Single(ok);
            var loser = Assert.Single(failed);
            await TestApi.AssertErrorAsync(loser, HttpStatusCode.Conflict, ErrorCodes.NotEnoughCrystals);

            var result = await ReadOkAsync<GarageActionResponse>(winner);
            var boughtRailgun = result.Garage.Items.Any(i => i.ItemId == "railgun");
            var expectedCrystals = budget - (boughtRailgun ? RailgunSalePrice : HornetSalePrice);
            Assert.Equal(expectedCrystals, result.Player.Crystals);

            Assert.Equal(expectedCrystals, (await GetProfileAsync(auth.AccessToken)).Crystals);
            var state = await GetGarageAsync(auth.AccessToken);
            Assert.Equal(5, state.Items.Count);
            Assert.Equal(1, state.Items.Count(i => i.ItemId is "railgun" or "hornet"));
        }
        finally
        {
            foreach (var response in responses)
            {
                response.Dispose();
            }
        }
    }

    [Fact]
    public async Task BuySupplies_TwentyParallelRequests_NeverOverspend()
    {
        var auth = await RegisterAsync();
        // double_damage is 25 after the sale (50, inventory.json:35; rang_m0 4 = corporal): only 4 of 20 fit.
        await SetProgressAsync(auth.Player.Id, rankId: "corporal", crystals: 110);

        var responses = await Task.WhenAll(
            Enumerable.Range(0, 20).Select(_ => PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("double_damage", 1))));

        try
        {
            // Final fix pass (review: one full-suite run saw 15 conflicts and one answer that was neither): name any such
            // answer with its body, so the rare failure says what it was instead of only "Expected 16, Actual 15".
            var unexpected = responses.Where(r => r.StatusCode is not (HttpStatusCode.OK or HttpStatusCode.Conflict)).ToArray();
            if (unexpected.Length > 0)
            {
                var details = await Task.WhenAll(unexpected.Select(async r => $"{(int)r.StatusCode} {await r.Content.ReadAsStringAsync()}"));
                Assert.Fail("Answers that were neither 200 nor 409: " + string.Join(" | ", details));
            }

            Assert.Equal(4, responses.Count(r => r.StatusCode == HttpStatusCode.OK));
            Assert.Equal(16, responses.Count(r => r.StatusCode == HttpStatusCode.Conflict));
            foreach (var rejected in responses.Where(r => r.StatusCode == HttpStatusCode.Conflict))
            {
                await TestApi.AssertErrorAsync(rejected, HttpStatusCode.Conflict, ErrorCodes.NotEnoughCrystals);
            }

            Assert.Equal(10, (await GetProfileAsync(auth.AccessToken)).Crystals);
            Assert.Equal(4, (await GetGarageAsync(auth.AccessToken)).Supplies["double_damage"]);
        }
        finally
        {
            foreach (var response in responses)
            {
                response.Dispose();
            }
        }
    }

    // ── supplies/use (BATTLE_HUD_SPEC.md §3) ─────────────────────────────────────

    // Supplies rebuild (docs/SUPPLIES_SPEC.md §2.7, design D19): supplies/use is the legacy wrapper of the one activation
    // path (BattleSupplyService): only in a battle (409 not_in_battle outside one, for every supply), then the item.

    [Fact]
    public async Task UseSupply_DecrementsOneUnit_AndReturnsProfileAndGarage()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "gefreiter", crystals: Progression.StartingCrystals);
        await PrepareDamagedTankAsync(auth);
        using (var bought = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", 3)))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        var crystalsAfterPurchase = (await GetProfileAsync(auth.AccessToken)).Crystals;
        using var response = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("repair_kit"));

        var body = await ReadOkAsync<GarageActionResponse>(response);
        Assert.Equal(2, body.Garage.Supplies["repair_kit"]);
        Assert.Equal(crystalsAfterPurchase, body.Player.Crystals);
        Assert.Equal(auth.Player.Id, body.Player.Id);

        // The HUD's counts are the server's: a re-read agrees with the response.
        Assert.Equal(2, (await GetGarageAsync(auth.AccessToken)).Supplies["repair_kit"]);
    }

    [Fact]
    public async Task UseSupply_WithNoneOwned_Returns409NoSupplies()
    {
        var auth = await RegisterAsync();
        await PrepareDamagedTankAsync(auth);

        using var response = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("nitro"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.Conflict, ErrorCodes.NoSupplies);
        Assert.Empty((await GetGarageAsync(auth.AccessToken)).Supplies);
    }

    [Fact]
    public async Task UseSupply_WithAnUnknownItem_Returns404ItemNotFound()
    {
        var auth = await RegisterAsync();
        await PrepareDamagedTankAsync(auth);

        using var response = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("gold_box"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
    }

    [Fact]
    public async Task UseSupply_EmptyingTheStack_RemovesItFromTheState_AndTheNextUseIsRefused()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "warrant_officer_1", crystals: Progression.StartingCrystals); // the gold box's rank
        // A PARKOUR battle starts no cooldown (ServerInventoryModel.as:82-84), so the second use meets the empty stack itself.
        await PrepareDamagedTankAsync(auth, format: "PARKOUR");
        using (var bought = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("gold", 1)))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        using (var spent = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("gold")))
        {
            var body = await ReadOkAsync<GarageActionResponse>(spent);
            Assert.False(body.Garage.Supplies.ContainsKey("gold"));
        }

        using var refused = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("gold"));

        await TestApi.AssertErrorAsync(refused, HttpStatusCode.Conflict, ErrorCodes.NoSupplies);
    }

    [Fact]
    public async Task UseSupply_WithANonSupplyItem_Returns404ItemNotFound()
    {
        var auth = await RegisterAsync();
        await PrepareDamagedTankAsync(auth);

        using var response = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("smoky"));

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        AssertDefaultLoadout(await GetGarageAsync(auth.AccessToken));
    }

    [Fact]
    public async Task UseSupply_WithAMalformedBody_Returns400ValidationFailed()
    {
        var auth = await RegisterAsync();

        using var response = await PostRawAsync(UseSupplyPath, auth.AccessToken, "{ not json");

        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    [Fact]
    public async Task UseSupply_DoesNotDisturbThePurchasePath()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "gefreiter", crystals: Progression.StartingCrystals);
        await PrepareDamagedTankAsync(auth);
        using (var bought = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", 2)))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        using (var spent = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("repair_kit")))
        {
            Assert.Equal(HttpStatusCode.OK, spent.StatusCode);
        }

        // Buying after a use still accumulates on top of what is left, at the same (sale) unit price.
        var before = (await GetProfileAsync(auth.AccessToken)).Crystals;
        using var again = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", 4));

        var body = await ReadOkAsync<GarageActionResponse>(again);
        Assert.Equal(5, body.Garage.Supplies["repair_kit"]);
        Assert.Equal(before - (4 * RepairKitUnitPrice), body.Player.Crystals);
    }

    // ── skins (docs/GARAGE_2017_2019_SPEC.md §6.3) ─────────────────────────────────

    [Fact]
    public async Task Skins_BuyAndMount_AnswerPlayerAndGarage()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "recruit", crystals: 10_000);

        // Buy: the listed price (the sale runs, and does not touch a skin), no rank, owned but not mounted.
        using var bought = await PostRawAsync(SkinBuyPath, auth.AccessToken, """{"skinId":"smoky_xt"}""");
        var json = await bought.Content.ReadAsStringAsync();
        Assert.True(bought.StatusCode == HttpStatusCode.OK, json);
        using (var document = JsonDocument.Parse(json))
        {
            Assert.Equal(5_000, document.RootElement.GetProperty("player").GetProperty("crystals").GetInt32());
            var skins = document.RootElement.GetProperty("garage").GetProperty("skins");
            Assert.Equal("smoky_xt", skins.GetProperty("owned")[0].GetString());
            Assert.Equal(1, skins.GetProperty("owned").GetArrayLength());
            Assert.Empty(skins.GetProperty("mounted").EnumerateObject());
        }

        // A second 5 000 skin, of the hull (hunter_tx until the Tanki X XT skins left on 2026-10-25).
        using (var second = await PostAsync(SkinBuyPath, auth.AccessToken, new SkinBuyRequest("hunter_xt")))
        {
            Assert.Equal(0, (await ReadOkAsync<GarageActionResponse>(second)).Player.Crystals);
        }

        // Mount: { itemId, skinId }.
        using (var mounted = await PostRawAsync(SkinMountPath, auth.AccessToken, """{"itemId":"smoky","skinId":"smoky_xt"}"""))
        {
            var mountedJson = await mounted.Content.ReadAsStringAsync();
            Assert.True(mounted.StatusCode == HttpStatusCode.OK, mountedJson);
            using var document = JsonDocument.Parse(mountedJson);
            var skins = document.RootElement.GetProperty("garage").GetProperty("skins");
            Assert.Equal("smoky_xt", skins.GetProperty("mounted").GetProperty("smoky").GetString());
            Assert.Equal(2, skins.GetProperty("owned").GetArrayLength());
            Assert.Equal(0, document.RootElement.GetProperty("player").GetProperty("crystals").GetInt32());
        }

        Assert.Equal("smoky_xt", (await GetGarageAsync(auth.AccessToken)).Skins.Mounted["smoky"]);

        // The standard look: an explicit null, and a body without the key, both take the skin off.
        using (var standard = await PostRawAsync(SkinMountPath, auth.AccessToken, """{"itemId":"smoky","skinId":null}"""))
        {
            Assert.Empty((await ReadOkAsync<GarageActionResponse>(standard)).Garage.Skins.Mounted);
        }

        using (var again = await PostAsync(SkinMountPath, auth.AccessToken, new SkinMountRequest("smoky", "smoky_xt")))
        {
            Assert.Equal("smoky_xt", (await ReadOkAsync<GarageActionResponse>(again)).Garage.Skins.Mounted["smoky"]);
        }

        using var missingKey = await PostRawAsync(SkinMountPath, auth.AccessToken, """{"itemId":"smoky"}""");
        var result = await ReadOkAsync<GarageActionResponse>(missingKey);
        Assert.Empty(result.Garage.Skins.Mounted);
        Assert.Equal(new[] { "smoky_xt", "hunter_xt" }, result.Garage.Skins.Owned);
    }

    [Fact]
    public async Task Skins_StatusCodes()
    {
        var auth = await RegisterAsync();

        async Task Refused(string path, string body, HttpStatusCode status, string code)
        {
            using var response = await PostRawAsync(path, auth.AccessToken, body);
            await TestApi.AssertErrorAsync(response, status, code);
        }

        await Refused(SkinBuyPath, """{"skinId":"no_such_skin"}""", HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        await Refused(SkinBuyPath, """{"skinId":"smoky"}""", HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        await Refused(SkinBuyPath, "{}", HttpStatusCode.BadRequest, ErrorCodes.InvalidPayload);
        await Refused(SkinBuyPath, "{ not json", HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
        // The skins of the types removed on 2026-10-15 (Prime, Demonic, Ultra, Dark) are no skins: 404, whatever they cost.
        await Refused(SkinBuyPath, """{"skinId":"thunder_pr"}""", HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        await Refused(SkinBuyPath, """{"skinId":"firebird_dc"}""", HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        await Refused(SkinMountPath, """{"itemId":"thunder","skinId":"thunder_ut"}""", HttpStatusCode.Conflict, ErrorCodes.SkinNotOwned);
        // So are the Tanki X XT skins removed on 2026-10-25 (owner: "remove tanki x skins for hulls / weapons").
        await Refused(SkinBuyPath, """{"skinId":"smoky_tx"}""", HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        await Refused(SkinMountPath, """{"itemId":"hunter","skinId":"hunter_tx"}""", HttpStatusCode.Conflict, ErrorCodes.SkinNotOwned);

        // The default refusal of the e2e run (§9.2): mount-skin:smoky:smoky_xt = skin_not_owned.
        await Refused(SkinMountPath, """{"itemId":"smoky","skinId":"smoky_xt"}""", HttpStatusCode.Conflict, ErrorCodes.SkinNotOwned);
        await Refused(SkinMountPath, """{"itemId":"no_such_item","skinId":"smoky_xt"}""", HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        await Refused(SkinMountPath, """{"itemId":"green","skinId":null}""", HttpStatusCode.BadRequest, ErrorCodes.InvalidPayload);
        await Refused(SkinMountPath, """{"skinId":"smoky_xt"}""", HttpStatusCode.BadRequest, ErrorCodes.InvalidPayload);
        await Refused(SkinMountPath, "{ not json", HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
        Assert.Equal(Progression.StartingCrystals, (await GetProfileAsync(auth.AccessToken)).Crystals);

        using (var bought = await PostAsync(SkinBuyPath, auth.AccessToken, new SkinBuyRequest("hunter_xt")))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        await Refused(SkinBuyPath, """{"skinId":"hunter_xt"}""", HttpStatusCode.Conflict, ErrorCodes.SkinOwned);
        // The 5 000 crystals are spent: no skin costs less (XT 5 000, Legacy 2 000 — and 0 left is short of all).
        await Refused(SkinBuyPath, """{"skinId":"railgun_xt"}""", HttpStatusCode.Conflict, ErrorCodes.NotEnoughCrystals);
        // Owned, but a skin of another item.
        await Refused(SkinMountPath, """{"itemId":"smoky","skinId":"hunter_xt"}""", HttpStatusCode.Conflict, ErrorCodes.SkinNotOwned);
        Assert.Equal(0, (await GetProfileAsync(auth.AccessToken)).Crystals);
    }

    [Fact]
    public async Task SkinMount_IsAllowedInABattleThatForbidsEquipmentChange_WhereEquipIsRefused()
    {
        // §4.1 S7, §4.5: skins are changed in a battle without limits, even where changing equipment is switched off.
        var auth = await RegisterAsync();
        using (var bought = await PostAsync(SkinBuyPath, auth.AccessToken, new SkinBuyRequest("hunter_xt")))
        {
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        }

        var battles = _factory.Services.GetRequiredService<BattleService>();
        var battle = battles.Create(auth.Player.Id, new CreateBattleRequest("polygon_summer", "DM", 8, null, null, EquipmentChange: false)).Battle!;
        Assert.False(battle.EquipmentChange);
        Assert.True(battles.Join(new PlayerRefDto(auth.Player.Id, auth.Player.Username), battle.Id, Team.Red).IsSuccess);

        using (var equip = await PostAsync(EquipPath, auth.AccessToken, new GarageItemRequest("green")))
        {
            await TestApi.AssertErrorAsync(equip, HttpStatusCode.Conflict, ErrorCodes.EquipmentChangeDisabled);
        }

        using (var mounted = await PostAsync(SkinMountPath, auth.AccessToken, new SkinMountRequest("hunter", "hunter_xt")))
        {
            Assert.Equal("hunter_xt", (await ReadOkAsync<GarageActionResponse>(mounted)).Garage.Skins.Mounted["hunter"]);
        }

        using var standard = await PostAsync(SkinMountPath, auth.AccessToken, new SkinMountRequest("hunter", null));
        Assert.Empty((await ReadOkAsync<GarageActionResponse>(standard)).Garage.Skins.Mounted);
        battles.Leave(auth.Player.Id);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private Task<AuthResponse> RegisterAsync() => TestApi.RegisterAsync(_client, TestApi.NewUsername("g"));

    [Fact]
    public async Task RepairKit_RestoresAuthoritativeHealth_AndConcurrentUsesConsumeOnlyOne()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "gefreiter", crystals: Progression.StartingCrystals);
        var combat = await PrepareDamagedTankAsync(auth);
        var before = combat.TryGetCombatant(auth.Player.Id)!.Health;
        using (var bought = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", 3)))
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        var uses = await Task.WhenAll(Enumerable.Range(0, 4)
            .Select(_ => PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("repair_kit"))));
        try
        {
            Assert.Single(uses, r => r.StatusCode == HttpStatusCode.OK);
            Assert.Equal(3, uses.Count(r => r.StatusCode == HttpStatusCode.Conflict));
            combat.TickRepairs();
            Assert.True(combat.TryGetCombatant(auth.Player.Id)!.Health > before);
            Assert.Equal(2, (await GetGarageAsync(auth.AccessToken)).Supplies["repair_kit"]);
        }
        finally
        {
            foreach (var response in uses) response.Dispose();
        }
    }

    [Fact]
    public async Task RepairKit_OutsideBattleOrDead_DoesNotSpendInventory()
    {
        var auth = await RegisterAsync();
        await SetProgressAsync(auth.Player.Id, rankId: "gefreiter", crystals: Progression.StartingCrystals);
        using (var bought = await PostAsync(BuySupplyPath, auth.AccessToken, new BuySupplyRequest("repair_kit", 1)))
            Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
        // Supplies rebuild: 409 not_in_battle for every supply outside a battle (docs/SUPPLIES_SPEC.md §2.7).
        using (var outside = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("repair_kit")))
            await TestApi.AssertErrorAsync(outside, HttpStatusCode.Conflict, ErrorCodes.NotInBattle);
        var combat = await PrepareDamagedTankAsync(auth);
        combat.SelfDestruct(auth.Player.Id);
        using (var dead = await PostAsync(UseSupplyPath, auth.AccessToken, new GarageItemRequest("repair_kit")))
            await TestApi.AssertErrorAsync(dead, HttpStatusCode.Conflict, ErrorCodes.NotAlive);
        Assert.Equal(1, (await GetGarageAsync(auth.AccessToken)).Supplies["repair_kit"]);
    }

    private async Task<CombatService> PrepareDamagedTankAsync(AuthResponse auth, string? format = null)
    {
        var battles = _factory.Services.GetRequiredService<BattleService>();
        var combat = _factory.Services.GetRequiredService<CombatService>();
        var battle = battles.Create(auth.Player.Id, new CreateBattleRequest("polygon_summer", "TDM", 8, null, null, Format: format)).Battle!;
        battles.Join(new PlayerRefDto(auth.Player.Id, auth.Player.Username), battle.Id, Team.Red);
        combat.SeedCombatant(battle.Id, auth.Player.Id, new CombatLoadout("smoky", 0, "titan", 0, 1_000));
        await combat.ResolveHitAsync(new CombatHitRequest(battle.Id, auth.Player.Id, "smoky", 0,
            [new CombatHitTarget(auth.Player.Id, new(0, 0, 0), 0, 0, false)], null), CancellationToken.None);
        return combat;
    }

    /// <summary>
    /// Sets total xp (to the threshold of <paramref name="rankId"/>) and crystals directly in the shared database
    /// (there is no REST route for it).
    /// </summary>
    private async Task SetProgressAsync(string playerId, string rankId, int crystals)
    {
        Assert.Contains(rankId, Progression.RankIds);
        var players = _factory.Services.GetRequiredService<PlayerRepository>();
        var updated = await players.UpdateProgressAsync(playerId, Progression.ThresholdForRank(rankId), crystals, Progression.StartingStars, CancellationToken.None);
        Assert.True(updated, "player row should exist");
    }

    private async Task<HttpResponseMessage> PostAsync(string path, string? token, object body)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = JsonContent.Create(body, body.GetType(), options: ArenaJson.Options),
        };
        if (token is not null)
        {
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        }

        return await _client.SendAsync(request);
    }

    private async Task<HttpResponseMessage> PostRawAsync(string path, string token, string json)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = new StringContent(json, Encoding.UTF8, "application/json"),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        return await _client.SendAsync(request);
    }

    private async Task<GarageStateDto> GetGarageAsync(string token)
    {
        using var response = await _client.SendAsync(TestApi.Get(MePath, token));
        return await ReadOkAsync<GarageStateDto>(response);
    }

    private async Task<PlayerProfileDto> GetProfileAsync(string token)
    {
        using var response = await _client.SendAsync(TestApi.Get(TestApi.MePath, token));
        return await ReadOkAsync<PlayerProfileDto>(response);
    }

    private static async Task<T> ReadOkAsync<T>(HttpResponseMessage response)
    {
        var json = await response.Content.ReadAsStringAsync();
        Assert.True(response.StatusCode == HttpStatusCode.OK, $"expected 200 but got {(int)response.StatusCode}: {json}");
        Assert.Equal("application/json", response.Content.Headers.ContentType?.MediaType);
        var body = JsonSerializer.Deserialize<T>(json, ArenaJson.Options);
        Assert.NotNull(body);
        return body!;
    }

    private static void AssertDefaultLoadout(GarageStateDto state)
    {
        Assert.Equal(
            new[] { new OwnedItemDto("smoky", 0), new OwnedItemDto("hunter", 0), new OwnedItemDto("green", 0), new OwnedItemDto("holiday", 0) },
            state.Items.ToArray());
        Assert.Equal(new EquippedDto("smoky", "hunter", "green"), state.Equipped);
        Assert.Empty(state.Supplies);
    }
}
