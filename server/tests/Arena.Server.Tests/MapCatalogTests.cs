using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Garage;
using Arena.Contracts.Maps;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// BATTLE_SPEC.md §1: the map catalog, and the shipped one — one entry per map XML file in <c>server/maps</c> as
/// <see cref="MapRegistry"/> derives it (docs/MAP_XML.md).
/// <para>
/// THIS IS THE ONE PLACE THAT IS ABOUT WHAT SHIPS (with <see cref="MapRegistryTests"/>). Everything else in the suite runs
/// against <see cref="Support.TestMaps"/>, so a change to the shipped list can only ever turn these files red. The checks
/// derive their expectations from the files on disk (<see cref="MapXmlDisk"/>), so adding a map needs no edit here. The catalog
/// MACHINERY — validation, <c>TryGet</c> — is tested on small catalogs of its own.
/// </para>
/// </summary>
public sealed class MapCatalogTests
{
    private static readonly string[] Themes = ["SUMMER", "WINTER", "SUMMER_NIGHT", "SPACE", "HALLOWEEN"];

    private static readonly Dictionary<string, string> ThemeSuffixes = new(StringComparer.Ordinal)
    {
        ["SUMMER"] = "summer",
        ["WINTER"] = "winter",
        ["SUMMER_NIGHT"] = "night",
        ["SPACE"] = "space",
        ["HALLOWEEN"] = "halloween",
    };

    private readonly MapCatalog _catalog = new();

    // ── the shipped catalog ──────────────────────────────────────────────────────

    [Fact]
    public void DefaultConstructor_ListsEveryXmlFileOfServerMaps_InPathOrder()
    {
        var files = MapXmlDisk.MapFiles();

        Assert.NotEmpty(files);
        Assert.Equal(files, _catalog.All.Select(m => m.MapFile));
        // The Garadoki pair: '.' sorts before '_', so the summer file comes first.
        Assert.Equal(["garadoki_summer", "garadoki_winter"],
            _catalog.All.Where(m => m.MapFile.StartsWith("Garadoki/", StringComparison.Ordinal)).Select(m => m.Id));
    }

    [Fact]
    public void Catalog_IdsAreUnique_AndFollowTheIdRule()
    {
        var maps = _catalog.All;

        Assert.Equal(maps.Length, maps.Select(m => m.Id).Distinct(StringComparer.Ordinal).Count());
        foreach (var map in maps)
        {
            Assert.Contains(map.Theme, Themes);
            Assert.StartsWith("map_", map.MapKey);
            // <key>_<summer|winter|night|space|halloween> with the map_ prefix off; a key that already ends in its theme word keeps
            // its id (MapRegistry rule 3).
            var key = map.MapKey["map_".Length..];
            var suffix = ThemeSuffixes[map.Theme];
            var expectedId = key.EndsWith("_" + suffix, StringComparison.Ordinal) ? key : key + "_" + suffix;
            Assert.Equal(expectedId, map.Id);
        }
    }

    [Fact]
    public void Catalog_EntriesAreValid_AndTakeTheirFieldsFromTheXml()
    {
        foreach (var map in _catalog.All)
        {
            var settings = MapXmlDisk.Document(map.MapFile).Root!.Element("map-settings");
            int? Setting(string name) => settings?.Attribute(name) is { } a ? int.Parse(a.Value, System.Globalization.CultureInfo.InvariantCulture) : null;

            Assert.True(map.MaxPlayers >= 2 && map.MaxPlayers % 2 == 0, $"{map.Id}: maxPlayers must be even and >= 2");
            Assert.Equal(Setting("max-players") ?? 20, map.MaxPlayers);
            Assert.Equal(Setting("min-rank") ?? 1, map.MinRank);
            Assert.Equal(Setting("max-rank") ?? 31, map.MaxRank);
            Assert.InRange(map.MinRank, 1, 31);
            Assert.InRange(map.MaxRank, map.MinRank, 31);

            Assert.NotEmpty(map.Modes);
            Assert.Equal(map.Modes.OrderBy(m => (int)m).ToArray(), map.Modes.ToArray());
            Assert.True(map.Modes.Contains(BattleMode.DM) || map.Modes.Contains(BattleMode.TDM), $"{map.Id}: neither DM nor TDM");

            Assert.False(string.IsNullOrWhiteSpace(map.Names.En), $"{map.Id}: names.en");
            Assert.Equal(map.Name, map.Names.En);
            Assert.Equal(map.Names.En, map.Names.Ru);
        }
    }

    [Fact]
    public void Catalog_MapFilesAndPreviews_ResolveToTheFilesOfServerMaps()
    {
        var pictures = MapXmlDisk.Pictures().ToHashSet(StringComparer.Ordinal);
        foreach (var map in _catalog.All)
        {
            // The XML, relative to server/maps, forward slashes.
            Assert.EndsWith(".xml", map.MapFile);
            Assert.DoesNotContain('\\', map.MapFile);
            Assert.True(File.Exists(Path.Combine(MapXmlDisk.Root, map.MapFile)), $"{map.Id}: maps/{map.MapFile} is not on disk");

            // Preview: the picture beside the file with the same stem (.jpg first, then .png), "" when there is none.
            var stem = map.MapFile[..^".xml".Length];
            var expected = pictures.Contains(stem + ".jpg") ? stem + ".jpg" : pictures.Contains(stem + ".png") ? stem + ".png" : "";
            Assert.Equal(expected, map.Preview);
        }
    }

    [Fact]
    public void Garadoki_IsInTheLobbyList_AsTwoVariantsOfOneMap()
    {
        Assert.True(_catalog.TryGet("garadoki_summer", out var summer));
        Assert.True(_catalog.TryGet("garadoki_winter", out var winter));

        Assert.Equal("map_garadoki", summer.MapKey);
        Assert.Equal("SUMMER", summer.Theme);
        Assert.Equal("Garadoki", summer.Name);
        Assert.Equal(new LocalizedTextDto("Garadoki", "Garadoki"), summer.Names);
        Assert.Equal(new[] { BattleMode.DM, BattleMode.TDM, BattleMode.CTF, BattleMode.CP }, summer.Modes.ToArray());
        Assert.Equal((20, 1, 31), (summer.MaxPlayers, summer.MinRank, summer.MaxRank));
        Assert.Equal("Garadoki/map_garadoki.xml", summer.MapFile);
        Assert.Equal("Garadoki/map_garadoki.jpg", summer.Preview);

        Assert.Equal("map_garadoki", winter.MapKey);
        Assert.Equal("WINTER", winter.Theme);
        Assert.Equal(summer.Modes, winter.Modes);
        Assert.Equal("Garadoki/map_garadoki_winter.xml", winter.MapFile);
        Assert.Equal("Garadoki/map_garadoki_winter.jpg", winter.Preview);

        // Same key, a summer and a winter file: neither is winter-only.
        Assert.False(_catalog.IsWinterOnly(summer));
        Assert.False(_catalog.IsWinterOnly(winter));
        // An id no file makes is no map in any of the four catalogs (the FlashTanki ids went with their data; a map file
        // brings its id back, as Sandbox's did).
        Assert.False(_catalog.TryGet("no_such_map_summer", out _));
        Assert.Null(new SpawnPointCatalog().Find("no_such_map_summer"));
        Assert.Null(new ObjectiveMapCatalog().Find("no_such_map_summer"));
        Assert.Empty(new BonusRegionCatalog().Regions("no_such_map_summer"));
    }

    [Fact]
    public void IsWinterOnly_IsTrueWhenEveryFileOfTheKeyIsWinter()
    {
        string Xml(string library) => "<map><static-geometry><prop library-name=\"" + library + "\"/></static-geometry><spawn-points>"
            + "<spawn-point type=\"dm\"><position><x>0</x><y>0</y><z>0</z></position></spawn-point></spawn-points></map>";

        var registry = MapRegistry.Parse(new Dictionary<string, string>
        {
            ["A/map_only_winter.xml"] = Xml("Rocks Winter"),
            ["B/map_both.xml"] = Xml("Rocks"),
            ["B/map_both_winter.xml"] = Xml("Rocks Winter"),
        }, new HashSet<string>());
        var catalog = new MapCatalog(registry.Maps);

        Assert.True(catalog.TryGet("only_winter", out var only));
        Assert.True(catalog.IsWinterOnly(only));
        Assert.True(catalog.TryGet("both_winter", out var winter));
        Assert.False(catalog.IsWinterOnly(winter));
        Assert.True(catalog.TryGet("both_summer", out var summer));
        Assert.False(catalog.IsWinterOnly(summer));
    }

    [Fact]
    public void Catalog_SerialisesWithoutPreviewFallback()
    {
        var json = JsonSerializer.Serialize(_catalog.All[0], Arena.Contracts.ArenaJson.Options);
        Assert.DoesNotContain("previewFallback", json);
        Assert.Contains("\"preview\":", json);
    }

    [Fact]
    public async Task GetMaps_OnTheRealStartup_ServesTheShippedCatalog_WithExactlyTheDocumentedFields()
    {
        await using var factory = new ArenaWebApplicationFactory { UseEmbeddedMapCatalogs = true };
        using var client = factory.CreateClient();

        using var response = await client.GetAsync(TestApi.MapsPath);
        response.EnsureSuccessStatusCode();
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());

        var entries = document.RootElement.EnumerateArray().ToArray();
        Assert.Equal(_catalog.All.Length, entries.Length);
        Assert.Equal(["id", "mapKey", "theme", "name", "names", "modes", "maxPlayers", "minRank", "maxRank", "mapFile", "preview", "nightOnly"],
            entries[0].EnumerateObject().Select(p => p.Name));
        Assert.Equal(_catalog.All.Select(m => m.Id), entries.Select(e => e.GetProperty("id").GetString()));
        Assert.All(entries, e => Assert.Equal(JsonValueKind.String, e.GetProperty("preview").ValueKind));
        var garadoki = entries.Single(e => e.GetProperty("id").GetString() == "garadoki_winter");
        Assert.Equal("Garadoki/map_garadoki_winter.xml", garadoki.GetProperty("mapFile").GetString());
        Assert.Equal("Garadoki/map_garadoki_winter.jpg", garadoki.GetProperty("preview").GetString());
    }

    // ── machinery: TryGet / validation ───────────────────────────────────────────

    [Fact]
    public void TryGet_IsExactAndCaseSensitive()
    {
        // Its own catalog: this is about how TryGet matches, not about which maps ship.
        var catalog = new MapCatalog([Map("zone_summer")]);

        Assert.True(catalog.TryGet("zone_summer", out _));
        Assert.False(catalog.TryGet("Zone_Summer", out _));
        Assert.False(catalog.TryGet("map_zone_summer", out _));
        Assert.False(catalog.TryGet(null, out _));
    }

    [Fact]
    public void TryGet_OnAnEmptyCatalog_MissesEverything()
    {
        var catalog = new MapCatalog([]);

        Assert.Empty(catalog.All);
        Assert.False(catalog.TryGet("zone_summer", out _));
    }

    [Fact]
    public void Constructor_WithDuplicateIds_Throws()
    {
        var ex = Assert.Throws<InvalidOperationException>(() => new MapCatalog([Map("a_summer"), Map("a_summer")]));
        Assert.Contains("a_summer", ex.Message);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(1)]
    [InlineData(3)]
    [InlineData(-2)]
    public void Constructor_WithInvalidMaxPlayers_Throws(int maxPlayers)
    {
        Assert.Throws<InvalidOperationException>(() => new MapCatalog([Map("a_summer", maxPlayers: maxPlayers)]));
    }

    [Fact]
    public void Constructor_WithoutModes_Throws()
    {
        Assert.Throws<InvalidOperationException>(() => new MapCatalog([Map("a_summer", modes: [])]));
    }

    [Fact]
    public void Constructor_WithValidCustomMaps_KeepsThemInOrder()
    {
        var catalog = new MapCatalog([Map("b_winter"), Map("a_summer", maxPlayers: 2)]);

        Assert.Equal(new[] { "b_winter", "a_summer" }, catalog.All.Select(m => m.Id).ToArray());
        Assert.True(catalog.TryGet("a_summer", out var map));
        Assert.Equal(2, map.MaxPlayers);
    }

    [Fact]
    public void Constructor_AcceptsEveryThemeIncludingHalloween()
    {
        foreach (var theme in Themes) _ = new MapCatalog([Map("a_summer") with { Theme = theme }]);
    }

    [Theory]
    [InlineData("mapFile")]
    [InlineData("mapKey")]
    [InlineData("theme")]
    [InlineData("names.ru")]
    [InlineData("preview")]
    [InlineData("undefined mode")]
    [InlineData("repeated mode")]
    public void Constructor_WithAMissingOrInvalidField_Throws(string field)
    {
        var map = Map("a_summer");
        var broken = field switch
        {
            "mapFile" => map with { MapFile = " " },
            "mapKey" => map with { MapKey = "" },
            "theme" => map with { Theme = "AUTUMN" },
            "names.ru" => map with { Names = new LocalizedTextDto("A", null!) },
            "preview" => map with { Preview = null! },
            "undefined mode" => map with { Modes = [(BattleMode)7] },
            _ => map with { Modes = [BattleMode.DM, BattleMode.DM] },
        };

        Assert.Throws<InvalidOperationException>(() => new MapCatalog([broken]));
    }

    [Fact]
    public void Constructor_AcceptsAnEmptyPreview()
    {
        // "" is the value for a map with no picture beside its XML.
        Assert.True(new MapCatalog([Map("a_summer") with { Preview = "" }]).TryGet("a_summer", out _));
    }

    private static MapInfoDto Map(string id, int maxPlayers = 8, BattleMode[]? modes = null) => new(
        id,
        "map_" + id,
        "SUMMER",
        id,
        new LocalizedTextDto(id, id),
        modes ?? [BattleMode.DM],
        maxPlayers,
        1,
        31,
        id + "/map_" + id + ".xml",
        "");
}
