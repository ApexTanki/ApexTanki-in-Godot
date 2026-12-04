using System.Collections.Immutable;
using Arena.Contracts.Battles;
using Arena.Contracts.Garage;
using Arena.Contracts.Maps;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;

namespace Arena.Server.Tests.Support;

/// <summary>
/// The fixed map catalog the behaviour tests run against.
/// <para>
/// WHY IT EXISTS. Until 2026-09-18 every test that needed a map used <c>new MapCatalog()</c> — the catalog embedded in
/// the server assembly — and named real map ids such as <c>polygon_summer</c> in its assertions. That coupled the
/// behaviour of <see cref="Arena.Server.Battles.BattleService"/>, the WebSocket hub and <c>/api/maps</c> to the
/// SHIPPED CONTENT: when the owner had all 163 generated entries deleted so the map list could be rebuilt, 82 tests
/// went red without a single line of server behaviour having changed. None of those tests are about which maps ship.
/// </para>
/// <para>
/// So they run against this catalog instead, which is deliberately small and frozen. The nine entries are copied
/// verbatim from the generated catalog as it stood before the deletion, precisely because the tests assert on their
/// modes, player limits and wire shape: <c>polygon_summer</c> (four modes, 16 players) is the everyday map,
/// <c>arena_summer</c> and <c>canyon_summer</c> each withhold one mode so "mode not offered by this map" has something
/// to fail on, <c>duel_summer</c> holds exactly two players and <c>dusseldorf_summer</c> forty (the ends of the
/// range), <c>madness_space</c> is the two-mode space map, <c>factory_summer</c> is the second CTF map the hub's
/// leave test needs, <c>zone_winter</c> is the entry <c>/api/maps</c> checks the wire format against, and
/// <c>camp_winter</c> is the one with no preview, which is how that endpoint proves it writes <c>""</c> rather than
/// <c>null</c> for a missing one.
/// </para>
/// <para>
/// The embedded catalog (the map XML files in server/maps, docs/MAP_XML.md) is exercised by <c>MapCatalogTests</c> and
/// <c>MapRegistryTests</c>, the places that are actually about what ships. Since the maps became one XML file each
/// (2026-10-15) the entries' <c>MapFile</c> and <c>Preview</c> follow that layout (<c>Polygon/map_polygon.xml</c>,
/// <c>Polygon/map_polygon.jpg</c>); nothing here is read from disk.
/// </para>
/// <para>
/// RANKS (2026-09-24). Since the map's rank range is enforced (BATTLE_SPEC.md §8: a battle's range must lie inside it and
/// must contain its creator, and a joiner must fit the battle's range), the three maps the integration suite creates
/// battles on with fresh Recruit accounts — <c>polygon_summer</c>, <c>canyon_summer</c> and <c>factory_summer</c> — take
/// the reference's own map range, <c>min_rank</c> 1 and <c>max_rank</c> 31 (every map of
/// TankiVerse-main/server-main/maps/config.json), instead of the old generated 5 / 11 / 4 and 30 — a test that raises an
/// account to Legend (MultiplayerRelayTests' fancy loadout) must still fit. The others keep theirs, so <c>zone_winter</c> and <c>camp_winter</c> (minimum 11) are
/// the maps a Recruit cannot create on.
/// </para>
/// </summary>
public static class TestMaps
{
    /// <summary>The map id most tests use when the map itself does not matter: four modes, 16 players.</summary>
    public const string Default = "polygon_summer";

    private static readonly ImmutableArray<MapInfoDto> Entries =
    [
        Map("arena_summer", "map_arena", "SUMMER", "Arena", "Арена",
            [BattleMode.DM, BattleMode.TDM, BattleMode.CP], 8, 11, 30,
            "Arena/map_arena.xml", "Arena/map_arena.jpg"),
        Map("camp_winter", "map_camp", "WINTER", "Camp", "Лагерь",
            [BattleMode.DM, BattleMode.TDM, BattleMode.CTF, BattleMode.CP], 12, 11, 30,
            "Camp/map_camp_winter.xml", ""),
        Map("canyon_summer", "map_canyon", "SUMMER", "Canyon", "Каньон",
            [BattleMode.DM, BattleMode.TDM, BattleMode.CTF], 12, 1, 31,
            "Canyon/map_canyon.xml", "Canyon/map_canyon.jpg"),
        Map("duel_summer", "map_duel", "SUMMER", "Duel", "Дуэль",
            [BattleMode.DM, BattleMode.TDM], 2, 9, 30,
            "Duel/map_duel.xml", "Duel/map_duel.jpg"),
        Map("dusseldorf_summer", "map_dusseldorf", "SUMMER", "Dusseldorf", "Дюссельдорф",
            [BattleMode.DM, BattleMode.TDM, BattleMode.CTF, BattleMode.CP], 40, 10, 30,
            "Dusseldorf/map_dusseldorf.xml", "Dusseldorf/map_dusseldorf.jpg"),
        Map("factory_summer", "map_factory", "SUMMER", "Factory", "Фабрика",
            [BattleMode.DM, BattleMode.TDM, BattleMode.CTF], 16, 1, 31,
            "Factory/map_factory.xml", "Factory/map_factory.jpg"),
        Map("madness_space", "map_madness", "SPACE", "Madness", "Безумие",
            [BattleMode.DM, BattleMode.TDM], 32, 10, 30,
            "Madness/map_madness_space.xml", "Madness/map_madness_space.jpg"),
        Map(Default, "map_polygon", "SUMMER", "Polygon", "Полигон",
            [BattleMode.DM, BattleMode.TDM, BattleMode.CTF, BattleMode.CP], 16, 1, 31,
            "Polygon/map_polygon.xml", "Polygon/map_polygon.jpg"),
        Map("zone_winter", "map_zone", "WINTER", "Zone", "Зона",
            [BattleMode.DM, BattleMode.TDM, BattleMode.CTF, BattleMode.CP], 12, 11, 30,
            "Zone/map_zone_winter.xml", "Zone/map_zone_winter.jpg"),
    ];

    /// <summary>The entries above, in id order — the order <c>/api/maps</c> publishes them in.</summary>
    public static ImmutableArray<MapInfoDto> All => Entries;

    /// <summary>How many maps a test that counts the catalog should expect.</summary>
    public static int Count => Entries.Length;

    /// <summary>A fresh <see cref="MapCatalog"/> over <see cref="All"/>. Cheap; each caller may keep its own.</summary>
    public static MapCatalog Catalog() => new(Entries);

    // ── goldbox port: bonus regions of the test maps (the embedded map data has its own, which <c>MapRegistryTests</c> checks) ─────────────

    /// <summary>
    /// The first gold region of every test map except <see cref="NoGoldMap"/>: a 5 m square whose release point is only
    /// 1 m up, so a tank standing on the ground at <see cref="LowGoldPosition"/> reaches the box the moment it drops — the
    /// integration tests cannot wait for a box to fall 20 m on the real clock.
    /// </summary>
    public const int LowGoldRegionIndex = 1;

    /// <summary>The second gold region: the reference's shape (Garadoki's region 1), its box released 20 m over its top.</summary>
    public const int HighGoldRegionIndex = 2;

    /// <summary>Where a tank stands (its pose origin) to reach a box of <see cref="LowGoldRegionIndex"/>: the region's centre.</summary>
    public static readonly Vector3Dto LowGoldPosition = new(-12.5, 0.0, -37.5);

    /// <summary>The test map that has bonus regions but no gold region (the Gold Box supply finds nowhere to drop).</summary>
    public const string NoGoldMap = "factory_summer";

    /// <summary>
    /// The bonus regions of every test map (goldbox port): a non-gold region 0, the low gold region
    /// <see cref="LowGoldRegionIndex"/> and the high one <see cref="HighGoldRegionIndex"/> — except <see cref="NoGoldMap"/>,
    /// which has region 0 only.
    /// </summary>
    public static BonusRegionCatalog BonusRegions() => new(Entries.Select(map => new MapBonusRegions(map.Id,
        map.Id == NoGoldMap
            ? [MedkitRegion]
            : [MedkitRegion, LowGoldRegion, HighGoldRegion])));

    /// <summary>The battle modes of the map JSON (<c>bonuses[].modes</c>); every test region is used in all of them.</summary>
    private static readonly string[] AllModes = ["DM", "TDM", "CTF", "CP"];

    private static readonly BonusRegionDefinition MedkitRegion = new(0, [BonusKinds.Health], AllModes,
        new Vector3Dto(45, 18, 35), new Vector3Dto(50, 21, 40), new Vector3Dto(47.5, 41, 37.5));

    private static readonly BonusRegionDefinition LowGoldRegion = new(LowGoldRegionIndex, [BonusKinds.Gold], AllModes,
        new Vector3Dto(-15, -22, -40), new Vector3Dto(-10, -19, -35), new Vector3Dto(-12.5, 1, -37.5));

    private static readonly BonusRegionDefinition HighGoldRegion = new(HighGoldRegionIndex, [BonusKinds.Gold], AllModes,
        new Vector3Dto(10, 18, 35), new Vector3Dto(15, 21, 40), new Vector3Dto(12.5, 41, 37.5));

    private static MapInfoDto Map(string id, string mapKey, string theme, string nameEn, string nameRu,
        BattleMode[] modes, int maxPlayers, int minRank, int maxRank,
        string mapFile, string preview) =>
        new(id, mapKey, theme, nameEn, new LocalizedTextDto(nameEn, nameRu), modes,
            maxPlayers, minRank, maxRank, mapFile, preview);
}
