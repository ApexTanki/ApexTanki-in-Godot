using System.Globalization;
using System.Xml.Linq;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// <see cref="MapRegistry"/>: the one reader of the maps, one XML file each (<c>server/maps</c>, docs/MAP_XML.md). Every rule of
/// that document is pinned on a small synthetic XML string through <see cref="MapRegistry.Parse"/>; the embedded copies are the
/// files on disk byte for byte (what the client reads, so the two cannot drift); and the real Garadoki maps are checked against
/// the numbers measured in their XML and re-derived, variant by variant, from the raw files.
/// </summary>
public sealed class MapRegistryTests
{
    private const string DefaultPath = "Test/map_test.xml";

    // ── the embedded files ───────────────────────────────────────────────────────

    [Fact]
    public void EmbeddedResources_AreTheFilesOfServerMaps_ByteForByte()
    {
        var assembly = typeof(MapRegistry).Assembly;
        // A build on Windows names a nested resource with a backslash, one on Linux with a slash: look up by the slash form.
        var manifest = assembly.GetManifestResourceNames()
            .Where(n => n.Replace('\\', '/').StartsWith(MapRegistry.MapResourcePrefix, StringComparison.Ordinal))
            .ToDictionary(n => n.Replace('\\', '/')[MapRegistry.MapResourcePrefix.Length..], StringComparer.Ordinal);
        byte[] Embedded(string name)
        {
            using var stream = assembly.GetManifestResourceStream(manifest[name]) ?? throw new FileNotFoundException(name);
            using var memory = new MemoryStream();
            stream.CopyTo(memory);
            return memory.ToArray();
        }

        var files = MapXmlDisk.MapFiles();
        var pictures = MapXmlDisk.Pictures();
        Assert.NotEmpty(files);
        // Exactly the XML files and their pictures are compiled in, nothing else of maps/.
        Assert.Equal([.. files.Concat(pictures).Order(StringComparer.Ordinal)], [.. manifest.Keys.Order(StringComparer.Ordinal)]);
        foreach (var file in files.Concat(pictures)) Assert.Equal(MapXmlDisk.Bytes(file), Embedded(file));
    }

    [Fact]
    public void Embedded_IsParsedOnce_AndAllFourViewsAreIndexAlignedWithTheCatalog()
    {
        var registry = MapRegistry.Embedded;

        Assert.Same(registry, MapRegistry.Embedded);
        Assert.Equal(MapXmlDisk.MapFiles().Length, registry.Maps.Length);
        // Rule 1: one entry per file, in ordinal path order.
        Assert.Equal(MapXmlDisk.MapFiles(), registry.Maps.Select(m => m.MapFile));
        Assert.Equal(registry.Maps.Select(m => m.Id), registry.Spawns.Select(s => s.MapId));
        Assert.Equal(registry.Maps.Select(m => m.Id), registry.Objectives.Select(o => o.MapId));
        Assert.Equal(registry.Maps.Select(m => m.Id), registry.BonusRegions.Select(b => b.MapId));
        Assert.True(registry.Maps.SequenceEqual(new MapCatalog().All));
    }

    // ── the real Garadoki maps ───────────────────────────────────────────────────

    [Fact]
    public void Garadoki_IsTwoVariants_WithTheMeasuredNumbers()
    {
        var registry = MapRegistry.Embedded;
        var garadoki = registry.Maps.Where(m => m.MapFile.StartsWith("Garadoki/", StringComparison.Ordinal)).ToArray();
        Assert.Equal(["garadoki_summer", "garadoki_winter"], garadoki.Select(m => m.Id));

        var summer = garadoki[0];
        var winter = garadoki[1];
        Assert.Equal(("map_garadoki", "SUMMER", "Garadoki"), (summer.MapKey, summer.Theme, summer.Name));
        Assert.Equal(("map_garadoki", "WINTER", "Garadoki"), (winter.MapKey, winter.Theme, winter.Name));
        Assert.Equal("Garadoki/map_garadoki.xml", summer.MapFile);
        Assert.Equal("Garadoki/map_garadoki_winter.xml", winter.MapFile);
        Assert.Equal("Garadoki/map_garadoki.jpg", summer.Preview);
        Assert.Equal("Garadoki/map_garadoki_winter.jpg", winter.Preview);
        Assert.Equal(new Arena.Contracts.Garage.LocalizedTextDto("Garadoki", "Garadoki"), summer.Names);
        foreach (var map in garadoki)
        {
            Assert.Equal([BattleMode.DM, BattleMode.TDM, BattleMode.CTF, BattleMode.CP], map.Modes);
            Assert.Equal((20, 1, 31), (map.MaxPlayers, map.MinRank, map.MaxRank));
        }

        // Counted from the XML: 103 / 14 / 43 and 102 / 15 / 43 dm / red / blue points, 160 each.
        int At(string id) => registry.Maps.ToList().FindIndex(m => m.Id == id);
        var s = At("garadoki_summer");
        var w = At("garadoki_winter");
        Assert.Equal(160, registry.Spawns[s].Points.Count);
        Assert.Equal(160, registry.Spawns[w].Points.Count);
        Assert.Equal((103, 14, 43), Tags(registry.Spawns[s]));
        Assert.Equal((102, 15, 43), Tags(registry.Spawns[w]));
        Assert.Equal(29, registry.BonusRegions[s].Regions.Count);
        Assert.Equal(34, registry.BonusRegions[w].Regions.Count);
        Assert.Equal(12, registry.BonusRegions[s].Regions.Count(r => r.IsGold));
        Assert.Equal(14, registry.BonusRegions[w].Regions.Count(r => r.IsGold));

        foreach (var objectives in new[] { registry.Objectives[s], registry.Objectives[w] })
        {
            // <flag-red> (1250, 250, 600) cm and <flag-blue> (-17750, 750, 0) cm, raw (no +50), as Godot metres.
            Assert.Equal(new Vector3Dto(12.5, 6, -2.5), objectives.RedBase);
            Assert.Equal(new Vector3Dto(-177.5, 0, -7.5), objectives.BlueBase);
            // Three keypoints, all named "A" in the file: A, B, C.
            Assert.Equal(["A", "B", "C"], objectives.Points.Select(p => p.Id));
            Assert.Equal(new Vector3Dto(-72.5, 0, -2.5), objectives.Points[0].Position);
            Assert.Equal(new Vector3Dto(-72.5, 0, 37.5), objectives.Points[1].Position);
            Assert.Equal(new Vector3Dto(-92.5, 0, -57.5), objectives.Points[2].Position);
            Assert.All(objectives.Points, p => Assert.Equal(10.0, p.Radius));
            // The lowest collision point is a box at -700 cm; 600 under it is -1300 cm.
            Assert.Equal(-13.0, objectives.KillHeight);
        }

        static (int Dm, int Red, int Blue) Tags(MapSpawnDefinition map) => (
            map.Points.Count(p => p.Mode == BattleMode.DM && p.Team is null),
            map.Points.Count(p => p.Mode is null && p.Team == Team.Red),
            map.Points.Count(p => p.Mode is null && p.Team == Team.Blue));
    }

    [Fact]
    public void EmbeddedMaps_AreWhatTheRulesDeriveFromTheirRawXml()
    {
        // Every embedded variant re-derived by an independent reader (LINQ to XML over the file on disk), so a map added later
        // is covered without an edit here. The counts are the rules of docs/MAP_XML.md in the test's own words.
        var registry = MapRegistry.Embedded;
        for (var i = 0; i < registry.Maps.Length; i++)
        {
            var map = registry.Maps[i];
            var root = MapXmlDisk.Document(map.MapFile).Root!;
            var label = map.Id;

            // Spawn points: document order, tags, raw yaw.
            var raw = root.Element("spawn-points")?.Elements("spawn-point").ToArray() ?? [];
            var points = registry.Spawns[i].Points;
            Assert.Equal(raw.Length, points.Count);
            for (var p = 0; p < raw.Length; p++)
            {
                var (x, y, z) = MapXmlDisk.Godot(raw[p].Element("position")!);
                Near((x, y, z), points[p].Position, $"{label} spawn {p}");
                Assert.Equal(double.Parse((string?)raw[p].Element("rotation")?.Element("z") ?? "0", CultureInfo.InvariantCulture), points[p].Yaw);
                var type = (string?)raw[p].Attribute("type");
                BattleMode? expectedMode = type is "red" or "blue" ? null : BattleMode.DM;
                Team? expectedTeam = type switch { "red" => Team.Red, "blue" => Team.Blue, _ => null };
                Assert.Equal(expectedMode, points[p].Mode);
                Assert.Equal(expectedTeam, points[p].Team);
                Assert.Null(points[p].PointId);
            }

            // Modes.
            var red = raw.Count(r => (string?)r.Attribute("type") == "red");
            var blue = raw.Count(r => (string?)r.Attribute("type") == "blue");
            var dm = raw.Length - red - blue;
            var flags = root.Element("ctf-flags");
            var bothFlags = flags?.Element("flag-red") is not null && flags.Element("flag-blue") is not null;
            var keypoints = root.Element("dom-keypoints")?.Elements("dom-keypoint").ToArray() ?? [];
            var expectedModes = new List<BattleMode>();
            if (dm > 0) expectedModes.Add(BattleMode.DM);
            if (red > 0 && blue > 0) expectedModes.Add(BattleMode.TDM);
            if (red > 0 && blue > 0 && bothFlags) expectedModes.Add(BattleMode.CTF);
            if (red > 0 && blue > 0 && keypoints.Length > 0) expectedModes.Add(BattleMode.CP);
            Assert.Equal(expectedModes, map.Modes);

            // Flags: raw positions.
            var objectives = registry.Objectives[i];
            foreach (var (name, actual) in new[] { ("flag-red", objectives.RedBase), ("flag-blue", objectives.BlueBase) })
            {
                var flag = flags?.Element(name);
                if (flag is null) Assert.Null(actual);
                else
                {
                    Assert.NotNull(actual);
                    Near(MapXmlDisk.Godot(flag), actual, $"{label} {name}");
                }
            }

            // Kill boxes: every <special-box> whose action is "kill" with six finite, ordered bounds, in document order.
            var expectedBoxes = new List<((double X, double Y, double Z) Min, (double X, double Y, double Z) Max)>();
            foreach (var box in root.Element("special-geometry")?.Elements("special-box") ?? [])
            {
                if (((string?)box.Element("action"))?.Trim().ToLowerInvariant() != "kill") continue;
                var b = new[] { "minX", "minY", "minZ", "maxX", "maxY", "maxZ" }
                    .Select(n => double.TryParse((string?)box.Element(n), NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : double.NaN)
                    .ToArray();
                if (b.Any(v => !double.IsFinite(v)) || b[3] <= b[0] || b[4] <= b[1] || b[5] <= b[2]) continue;
                expectedBoxes.Add(((b[0] * 0.01, b[2] * 0.01, -b[4] * 0.01), (b[3] * 0.01, b[5] * 0.01, -b[1] * 0.01)));
            }

            Assert.Equal(expectedBoxes.Count, objectives.KillBoxes.Count);
            for (var k = 0; k < expectedBoxes.Count; k++)
            {
                Near(expectedBoxes[k].Min, objectives.KillBoxes[k].Min, $"{label} kill box {k} min");
                Near(expectedBoxes[k].Max, objectives.KillBoxes[k].Max, $"{label} kill box {k} max");
            }

            // Control points.
            Assert.Equal(keypoints.Length, objectives.Points.Count);
            var names = keypoints.Select(k => (string?)k.Attribute("name")).ToArray();
            var useNames = names.All(n => !string.IsNullOrWhiteSpace(n)) && names.Distinct().Count() == names.Length;
            for (var k = 0; k < keypoints.Length; k++)
            {
                Near(MapXmlDisk.Godot(keypoints[k].Element("position")!), objectives.Points[k].Position, $"{label} point {k}");
                Assert.Equal(10.0, objectives.Points[k].Radius);
                if (useNames) Assert.Equal(names[k], objectives.Points[k].Id);
                else Assert.Equal(((char)('A' + k)).ToString(), objectives.Points[k].Id);
            }

            // Lower death zone: the settings' value, else 600 units under the lowest collision point, else -1000 units.
            var settings = root.Element("map-settings");
            var lower = (string?)settings?.Attribute("lower-death-zone");
            double expectedLower;
            if (lower is not null) expectedLower = double.Parse(lower, CultureInfo.InvariantCulture);
            else
            {
                var lows = new List<double>();
                double Z(XElement e, string child) => double.Parse((string)e.Element(child)!.Element("z")!, CultureInfo.InvariantCulture);
                double Num(XElement e, string child) => double.Parse((string)e.Element(child)!, CultureInfo.InvariantCulture);
                foreach (var shape in root.Element("collision-geometry")?.Elements() ?? [])
                {
                    var position = Z(shape, "position");
                    if (shape.Name == "collision-plane") lows.Add(position);
                    else if (shape.Name == "collision-box")
                    {
                        var size = shape.Element("size")!;
                        lows.Add(position - 0.5 * new[] { Num(size, "x"), Num(size, "y"), Num(size, "z") }.Max());
                    }
                    else if (shape.Name == "collision-triangle")
                        lows.Add(position + new[] { Z(shape, "v0"), Z(shape, "v1"), Z(shape, "v2") }.Min());
                }

                expectedLower = lows.Count > 0 ? lows.Min() - 600 : -1000;
            }

            // The registry rounds metres to 5 decimals (MapRegistry.Metres).
            Assert.True(Math.Abs(expectedLower * 0.01 - objectives.KillHeight) < 1e-5,
                $"{label}: kill height {objectives.KillHeight} for {expectedLower} units");

            // Bonus regions: document order is the index; types and modes mapped; the box sorted; 20 m above the top.
            var regions = root.Element("bonus-regions")?.Elements("bonus-region").ToArray() ?? [];
            var converted = registry.BonusRegions[i].Regions;
            Assert.Equal(regions.Length, converted.Count);
            var hasGoldRegion = regions.Any(x => x.Elements("bonus-type").Any(t => TypeName((string)t) == "gold"));
            for (var r = 0; r < regions.Length; r++)
            {
                var region = converted[r];
                Assert.Equal(r, region.Index);
                // A file that names no gold region lets every region drop gold too (rule 12, the gold fallback).
                var expectedTypes = regions[r].Elements("bonus-type").Select(t => TypeName((string)t)).ToList();
                if (!hasGoldRegion && !expectedTypes.Contains("gold")) expectedTypes.Add("gold");
                Assert.Equal(expectedTypes, region.Types);
                Assert.Equal(regions[r].Elements("game-mode").Select(t => ModeName((string)t)), region.Modes);
                var a = MapXmlDisk.Godot(regions[r].Element("min")!);
                var b = MapXmlDisk.Godot(regions[r].Element("max")!);
                Near((Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Min(a.Z, b.Z)), region.Min, $"{label} region {r} min");
                Near((Math.Max(a.X, b.X), Math.Max(a.Y, b.Y), Math.Max(a.Z, b.Z)), region.Max, $"{label} region {r} max");
                Near(((region.Min.X + region.Max.X) / 2, region.Max.Y + 20, (region.Min.Z + region.Max.Z) / 2), region.Release, $"{label} region {r} release");
            }
        }

        static string TypeName(string xml) => xml switch
        {
            "medkit" => "health",
            "armorup" => "double_armor",
            "damageup" => "double_damage",
            "crystal_100" or "crystal_500" => "gold",
            _ => xml,
        };

        static string ModeName(string xml) => xml switch { "dom" => "CP", _ => xml.ToUpperInvariant() };
    }

    // ── rule 1: variants ─────────────────────────────────────────────────────────

    [Fact]
    public void Variants_AreInOrdinalPathOrder_AndMapFileHasForwardSlashes()
    {
        var registry = MapRegistry.Parse(
            new Dictionary<string, string>
            {
                ["b/map_b.xml"] = MapXml(),
                ["a/map_b_winter.xml"] = MapXml(props: Props("Rocks Winter", 1)),
                ["a\\map_a.xml"] = MapXml(),          // a Windows path is normalised
                ["a/map_a_zz.xml"] = MapXml(),
            },
            new HashSet<string>());

        // '.' sorts before '_', so map_a.xml comes before map_a_zz.xml.
        Assert.Equal(["a/map_a.xml", "a/map_a_zz.xml", "a/map_b_winter.xml", "b/map_b.xml"], registry.Maps.Select(m => m.MapFile));
        Assert.Equal(["a_summer", "a_zz_summer", "b_winter", "b_summer"], registry.Maps.Select(m => m.Id));
        Assert.Equal(registry.Maps.Select(m => m.Id), registry.Spawns.Select(s => s.MapId));
        Assert.Equal(registry.Maps.Select(m => m.Id), registry.Objectives.Select(o => o.MapId));
        Assert.Equal(registry.Maps.Select(m => m.Id), registry.BonusRegions.Select(b => b.MapId));
    }

    [Fact]
    public void NoMapFiles_IsAnEmptyRegistry()
    {
        var registry = MapRegistry.Parse(new Dictionary<string, string>(), new HashSet<string>());

        Assert.Empty(registry.Maps);
        Assert.Empty(registry.Spawns);
        Assert.Empty(registry.Objectives);
        Assert.Empty(registry.BonusRegions);
        Assert.Empty(new MapCatalog(registry.Maps).All);
    }

    // ── rule 2: theme ────────────────────────────────────────────────────────────

    [Theory]
    [InlineData("SUMMER", "SUMMER")]
    [InlineData("summer", "SUMMER")]
    [InlineData("summer_day", "SUMMER")]
    [InlineData("WINTER", "WINTER")]
    [InlineData("winter_day", "WINTER")]
    [InlineData("SUMMER_NIGHT", "SUMMER_NIGHT")]
    [InlineData("summer_night", "SUMMER_NIGHT")]
    [InlineData("Space", "SPACE")]
    [InlineData("space", "SPACE")]
    [InlineData("HALLOWEEN", "HALLOWEEN")]
    [InlineData("halloween", "HALLOWEEN")]
    public void Theme_FromTheSettings_AcceptsCatalogAndJsonWords_AndBeatsTheProps(string word, string expected)
    {
        // Every prop is winter: only the settings can say otherwise.
        var map = Assert.Single(Parse(MapXml(settings: $"<map-settings theme=\"{word}\"/>", props: Props("Rocks Winter", 5))).Maps);

        Assert.Equal(expected, map.Theme);
    }

    [Theory]
    [InlineData(3, 2, "WINTER")]   // 3 of 5 is more than half
    [InlineData(2, 2, "SUMMER")]   // exactly half is not
    [InlineData(1, 4, "SUMMER")]
    [InlineData(0, 0, "SUMMER")]   // no props at all
    [InlineData(5, 0, "WINTER")]
    public void Theme_WithoutSettings_IsWinterWhenMoreThanHalfOfThePropsAreInAWinterLibrary(int winter, int other, string expected)
    {
        var map = Assert.Single(Parse(MapXml(props: Props("Concrete Walls Winter", winter) + Props("Concrete Walls", other))).Maps);

        Assert.Equal(expected, map.Theme);
    }

    [Fact]
    public void Theme_WinterLibraries_AreMatchedByTheirSuffixCaseInsensitively()
    {
        // "ice winter" counts (case-insensitive suffix " Winter"); "Winterized" and "Winter Stuff" do not.
        Assert.Equal("WINTER", Assert.Single(Parse(MapXml(props: Props("ice winter", 2) + Props("Bush", 1))).Maps).Theme);
        Assert.Equal("SUMMER", Assert.Single(Parse(MapXml(props: Props("Winterized", 2) + Props("Winter Stuff", 2) + Props("Trees", 1))).Maps).Theme);
    }

    [Fact]
    public void Theme_AnUnknownWordInTheSettings_IsAnError()
    {
        var ex = Assert.Throws<InvalidOperationException>(() => Parse(MapXml(settings: "<map-settings theme=\"autumn\"/>")));
        Assert.Contains(DefaultPath, ex.Message);
    }

    // ── rule 3: key and id ───────────────────────────────────────────────────────

    [Theory]
    [InlineData("Garadoki/map_garadoki.xml", null, "map_garadoki", "garadoki_summer")]
    [InlineData("Garadoki/map_garadoki_winter.xml", "WINTER", "map_garadoki", "garadoki_winter")]
    [InlineData("Garadoki/map_garadoki_winter.xml", null, "map_garadoki", "garadoki_summer")]   // the file name never sets the theme
    [InlineData("Madness/map_madness_space.xml", "SPACE", "map_madness", "madness_space")]
    [InlineData("Madness/madness_space.xml", "SPACE", "map_madness", "madness_space")]
    [InlineData("Zone/zone.xml", null, "map_zone", "zone_summer")]
    [InlineData("Zone/map_zone_night.xml", "SUMMER_NIGHT", "map_zone", "zone_night")]
    [InlineData("Hw/map_halloween_2016.xml", "HALLOWEEN", "map_halloween_2016", "halloween_2016_halloween")]
    [InlineData("Hw/map_halloween_2016_halloween.xml", "HALLOWEEN", "map_halloween_2016", "halloween_2016_halloween")]
    [InlineData("Deep/er/Folders/map_x_halloween.xml", null, "map_x", "x_summer")]
    [InlineData("X/map_a_winter_winter.xml", "WINTER", "map_a_winter", "a_winter")]   // the key part already ends in its suffix: kept
    public void KeyAndId_FollowTheRules(string path, string? theme, string expectedKey, string expectedId)
    {
        var settings = theme is null ? null : $"<map-settings theme=\"{theme}\"/>";
        var map = Assert.Single(Parse(MapXml(settings: settings), path).Maps);

        Assert.Equal(expectedKey, map.MapKey);
        Assert.Equal(expectedId, map.Id);
    }

    [Fact]
    public void KeyAndId_AKeyThatAlreadyEndsInItsThemeWord_KeepsItsId_InTheCatalog()
    {
        // map_madness_space.xml: MapKey drops _space, the id is madness_space (never madness_space_space).
        var catalog = new MapCatalog(Parse(MapXml(settings: "<map-settings theme=\"space\"/>"), "M/map_madness_space.xml").Maps);

        Assert.True(catalog.TryGet("madness_space", out _));
        Assert.False(catalog.TryGet("madness_space_space", out _));
    }

    [Fact]
    public void DuplicateIds_AreAnError_NamingBothFiles()
    {
        var ex = Assert.Throws<InvalidOperationException>(() => MapRegistry.Parse(
            new Dictionary<string, string> { ["A/map_x.xml"] = MapXml(), ["B/x.xml"] = MapXml() }, new HashSet<string>()));

        Assert.Contains("A/map_x.xml", ex.Message);
        Assert.Contains("B/x.xml", ex.Message);
        Assert.Contains("x_summer", ex.Message);

        // The same key in two themes is fine: the ids differ.
        var both = MapRegistry.Parse(
            new Dictionary<string, string> { ["A/map_x.xml"] = MapXml(), ["A/map_x_winter.xml"] = MapXml(props: Props("Rocks Winter", 1)) },
            new HashSet<string>());
        Assert.Equal(["x_summer", "x_winter"], both.Maps.Select(m => m.Id));
    }

    [Fact]
    public void AFileNamedOnlyByAThemeWord_HasNoKey_AndIsAnError()
    {
        var ex = Assert.Throws<InvalidOperationException>(() => Parse(MapXml(), "A/_winter.xml"));
        Assert.Contains("A/_winter.xml", ex.Message);
    }

    // ── rule 4: name ─────────────────────────────────────────────────────────────

    [Fact]
    public void Name_IsTheSettingsName_ElseTheHumanisedKey_InBothLanguages()
    {
        var named = Assert.Single(Parse(MapXml(settings: "<map-settings name=\"Тестовая арена\"/>")).Maps);
        Assert.Equal("Тестовая арена", named.Name);
        Assert.Equal(new Arena.Contracts.Garage.LocalizedTextDto("Тестовая арена", "Тестовая арена"), named.Names);

        Assert.Equal("Garadoki", Assert.Single(Parse(MapXml(), "G/map_garadoki.xml").Maps).Name);
        Assert.Equal("Halloween 2016", Assert.Single(Parse(MapXml(), "H/map_halloween_2016.xml").Maps).Name);
        Assert.Equal("Big Old Map", Assert.Single(Parse(MapXml(), "H/map_big__old_map.xml").Maps).Name);
        // The rest of a word is left as it is.
        Assert.Equal("RSC Map", Assert.Single(Parse(MapXml(), "H/map_RSC_map.xml").Maps).Name);
        // A blank name is no name.
        Assert.Equal("Test", Assert.Single(Parse(MapXml(settings: "<map-settings name=\"  \"/>")).Maps).Name);
        // The name of the key, not of the id: no theme word.
        Assert.Equal("Zone", Assert.Single(Parse(MapXml(props: Props("Rocks Winter", 3)), "Z/map_zone_winter.xml").Maps).Name);
    }

    // ── rule 5: spawn points ─────────────────────────────────────────────────────

    [Fact]
    public void Spawns_AreConvertedToGodotMetres_WithTheirTags()
    {
        var map = Parse(MapXml(spawns:
            Spawn("dm", 1000, 2000, 300, 1.5)
            + Spawn("dm", -250, 0, 0, 37.612)
            + Spawn("red", 2952.089, 5012.903, 0, -3.14)
            + Spawn("blue", 0, 0, 0, 0)));

        var points = Assert.Single(map.Spawns).Points;
        // Tanki (x, y, z) cm → Godot (x, z, -y) m; the Z rotation is the yaw, unchanged and never wrapped.
        Assert.Equal(new SpawnPoint(new Vector3Dto(10, 3, -20), 1.5, BattleMode.DM), points[0]);
        Assert.Equal(new SpawnPoint(new Vector3Dto(-2.5, 0, 0), 37.612, BattleMode.DM), points[1]);
        Assert.Equal(new SpawnPoint(new Vector3Dto(29.52089, 0, -50.12903), -3.14, Team: Team.Red), points[2]);
        Assert.Equal(new SpawnPoint(new Vector3Dto(0, 0, 0), 0, Team: Team.Blue), points[3]);
        Assert.False(double.IsNegative(points[3].Position.Z), "-0 must not leak onto the wire");
        Assert.All(points, p => Assert.Null(p.PointId));
    }

    [Fact]
    public void Spawns_KeepDocumentOrder_AndAnUntypedOrUnknownPointIsADeathmatchOne()
    {
        var map = Parse(MapXml(spawns:
            Spawn("blue", 3, 0, 0, 0) + "<spawn-point><position><x>1</x><y>0</y><z>0</z></position></spawn-point>"
            + Spawn("dm", 2, 0, 0, 0) + Spawn("RED", 4, 0, 0, 0) + Spawn("red", 5, 0, 0, 0)));

        var points = Assert.Single(map.Spawns).Points;
        Assert.Equal([0.03, 0.01, 0.02, 0.04, 0.05], points.Select(p => p.Position.X));
        Assert.Equal([null, BattleMode.DM, BattleMode.DM, BattleMode.DM, null], points.Select(p => p.Mode));
        Assert.Equal([Team.Blue, null, null, null, Team.Red], points.Select(p => p.Team));
        Assert.Equal(0.0, points[1].Yaw);   // no <rotation>
    }

    // ── rule 6: modes ────────────────────────────────────────────────────────────

    [Theory]
    [InlineData(1, 0, 0, false, false, 0, "DM")]
    [InlineData(0, 1, 1, false, false, 0, "TDM")]
    [InlineData(2, 1, 1, false, false, 0, "DM,TDM")]
    [InlineData(2, 3, 0, false, false, 0, "DM")]                 // red without blue is not a team map
    [InlineData(1, 1, 1, true, true, 0, "DM,TDM,CTF")]
    [InlineData(1, 1, 1, true, false, 0, "DM,TDM")]              // one flag is no capture the flag
    [InlineData(0, 1, 1, false, true, 0, "TDM")]
    [InlineData(0, 1, 1, false, false, 2, "TDM,CP")]
    [InlineData(1, 0, 0, true, true, 3, "DM")]                   // flags and keypoints need the teams
    [InlineData(0, 1, 1, true, true, 1, "TDM,CTF,CP")]
    [InlineData(5, 4, 3, true, true, 3, "DM,TDM,CTF,CP")]
    public void Modes_FollowTheSpawnPointsFlagsAndKeypoints(int dm, int red, int blue, bool redFlag, bool blueFlag, int keypoints, string expected)
    {
        var spawns = string.Concat(Enumerable.Repeat(Spawn("dm", 0, 0, 0, 0), dm))
            + string.Concat(Enumerable.Repeat(Spawn("red", 0, 0, 0, 0), red))
            + string.Concat(Enumerable.Repeat(Spawn("blue", 0, 0, 0, 0), blue));
        var flags = redFlag || blueFlag ? Flags(redFlag ? (1, 1, 1) : null, blueFlag ? (2, 2, 2) : null) : "";
        var points = string.Concat(Enumerable.Range(0, keypoints).Select(i => Keypoint("P" + i, i, 0, 0)));

        var map = Assert.Single(Parse(MapXml(spawns: spawns, flags: flags, keypoints: points)).Maps);

        Assert.Equal(expected.Split(',').Select(m => Enum.Parse<BattleMode>(m)), map.Modes);
        // The catalog validates the entry: defined, distinct, at least one.
        _ = new MapCatalog([map]);
    }

    [Theory]
    [InlineData(0, 0, 0)]
    [InlineData(0, 3, 0)]   // red only
    [InlineData(0, 0, 3)]   // blue only
    public void AMapWithNeitherDmNorTdm_IsAnError_NamingTheFile(int dm, int red, int blue)
    {
        var spawns = string.Concat(Enumerable.Repeat(Spawn("dm", 0, 0, 0, 0), dm))
            + string.Concat(Enumerable.Repeat(Spawn("red", 0, 0, 0, 0), red))
            + string.Concat(Enumerable.Repeat(Spawn("blue", 0, 0, 0, 0), blue));

        var ex = Assert.Throws<InvalidOperationException>(() => Parse(MapXml(spawns: spawns), "Folder/map_none.xml"));
        Assert.Contains("Folder/map_none.xml", ex.Message);
    }

    // ── rule 7: players and ranks ────────────────────────────────────────────────

    [Fact]
    public void PlayersAndRanks_DefaultTo20_1_AndLegend_AndTakeTheSettings()
    {
        var plain = Assert.Single(Parse(MapXml()).Maps);
        Assert.Equal((20, 1, 31), (plain.MaxPlayers, plain.MinRank, plain.MaxRank));
        Assert.Equal(MapRegistry.DefaultMaxPlayers, plain.MaxPlayers);
        Assert.Equal(MapRegistry.LegendRank, plain.MaxRank);

        var set = Assert.Single(Parse(MapXml(settings: "<map-settings max-players=\"12\" min-rank=\"5\" max-rank=\"20\"/>")).Maps);
        Assert.Equal((12, 5, 20), (set.MaxPlayers, set.MinRank, set.MaxRank));

        var partial = Assert.Single(Parse(MapXml(settings: "<map-settings min-rank=\"11\"/>")).Maps);
        Assert.Equal((20, 11, 31), (partial.MaxPlayers, partial.MinRank, partial.MaxRank));
    }

    [Theory]
    [InlineData("max-players=\"7\"")]      // odd
    [InlineData("max-players=\"1\"")]
    [InlineData("max-players=\"0\"")]
    [InlineData("max-players=\"-4\"")]
    [InlineData("max-players=\"many\"")]
    [InlineData("min-rank=\"0\"")]
    [InlineData("max-rank=\"32\"")]
    [InlineData("min-rank=\"9\" max-rank=\"8\"")]
    [InlineData("min-rank=\"x\"")]
    public void WrongPlayersOrRanks_AreAnError_NamingTheFile(string attributes)
    {
        var ex = Assert.Throws<InvalidOperationException>(() => Parse(MapXml(settings: $"<map-settings {attributes}/>")));
        Assert.Contains(DefaultPath, ex.Message);
    }

    [Fact]
    public void NightAlways_MakesTheMapNightOnly_AndNothingElseDoes()
    {
        Assert.False(Assert.Single(Parse(MapXml()).Maps).NightOnly);
        Assert.True(Assert.Single(Parse(MapXml(settings: "<map-settings night=\"always\"/>")).Maps).NightOnly);
        Assert.True(Assert.Single(Parse(MapXml(settings: "<map-settings night=\" ALWAYS \"/>")).Maps).NightOnly);

        var ex = Assert.Throws<InvalidOperationException>(() => Parse(MapXml(settings: "<map-settings night=\"sometimes\"/>")));
        Assert.Contains(DefaultPath, ex.Message);
    }

    // ── rule 8: preview ──────────────────────────────────────────────────────────

    [Fact]
    public void Preview_IsTheSidecarWithTheSameStem_JpgFirst_ThenPng_ElseEmpty()
    {
        string Preview(string path, params string[] previews)
            => Assert.Single(MapRegistry.Parse(new Dictionary<string, string> { [path] = MapXml() }, new HashSet<string>(previews)).Maps).Preview;

        Assert.Equal("Garadoki/map_garadoki.jpg", Preview("Garadoki/map_garadoki.xml", "Garadoki/map_garadoki.jpg"));
        Assert.Equal("Garadoki/map_garadoki.png", Preview("Garadoki/map_garadoki.xml", "Garadoki/map_garadoki.png"));
        Assert.Equal("Garadoki/map_garadoki.jpg", Preview("Garadoki/map_garadoki.xml", "Garadoki/map_garadoki.png", "Garadoki/map_garadoki.jpg"));
        Assert.Equal("", Preview("Garadoki/map_garadoki.xml"));
        // The same stem in another folder, or another stem in the same one, is not this map's.
        Assert.Equal("", Preview("Garadoki/map_garadoki.xml", "Other/map_garadoki.jpg", "Garadoki/map_garadoki_winter.jpg", "Garadoki/preview.jpg"));
        // A Windows path in the set is normalised.
        Assert.Equal("Garadoki/map_garadoki.jpg", Preview("Garadoki/map_garadoki.xml", "Garadoki\\map_garadoki.jpg"));
    }

    // ── rule 9: flags ────────────────────────────────────────────────────────────

    [Fact]
    public void Flags_AreTheRawPositions_InGodotMetres_AndNullWhenAbsent()
    {
        var both = Assert.Single(Parse(MapXml(flags: Flags((1250, 250, 600), (-17750, 750, 0)))).Objectives);
        Assert.Equal(new Vector3Dto(12.5, 6, -2.5), both.RedBase);     // z not raised by 50
        Assert.Equal(new Vector3Dto(-177.5, 0, -7.5), both.BlueBase);

        var onlyRed = Assert.Single(Parse(MapXml(flags: Flags((100, 200, 300), null))).Objectives);
        Assert.Equal(new Vector3Dto(1, 3, -2), onlyRed.RedBase);
        Assert.Null(onlyRed.BlueBase);

        var none = Assert.Single(Parse(MapXml()).Objectives);
        Assert.Null(none.RedBase);
        Assert.Null(none.BlueBase);
    }

    // ── rule 10: control points ──────────────────────────────────────────────────

    [Fact]
    public void ControlPoints_TakeTheirOwnNames_WhenEveryOneHasADistinctOne()
    {
        var points = Assert.Single(Parse(MapXml(keypoints: Keypoint("A", 500, 500, 300) + Keypoint("E", 0, 0, 0) + Keypoint("B", -250, 100, 0))).Objectives).Points;

        Assert.Equal(["A", "E", "B"], points.Select(p => p.Id));
        Assert.Equal(new Vector3Dto(5, 3, -5), points[0].Position);
        Assert.All(points, p => Assert.Equal(10.0, p.Radius));   // 1000 Tanki units, whatever the file says
    }

    [Theory]
    [InlineData("A,A,A")]        // the sample maps
    [InlineData("A,B,A")]        // one repeated
    [InlineData("A,,C")]         // one blank
    [InlineData("A, ,C")]
    [InlineData(",,")]
    public void ControlPoints_GetLettersByDocumentOrder_WhenTheNamesAreNotAllDistinctAndNonBlank(string names)
    {
        var keypoints = string.Concat(names.Split(',').Select((n, i) => Keypoint(n, i * 100, 0, 0)));

        var points = Assert.Single(Parse(MapXml(keypoints: keypoints)).Objectives).Points;

        Assert.Equal(["A", "B", "C"], points.Select(p => p.Id));
        Assert.Equal([0.0, 1.0, 2.0], points.Select(p => p.Position.X));
    }

    [Fact]
    public void ControlPoints_AMissingNameAttribute_IsBlankToo_AndLettersContinuePastZ()
    {
        var unnamed = "<dom-keypoint><position><x>0</x><y>0</y><z>0</z></position></dom-keypoint>";
        Assert.Equal(["A", "B"], Assert.Single(Parse(MapXml(keypoints: unnamed + Keypoint("X", 0, 0, 0))).Objectives).Points.Select(p => p.Id));

        var many = string.Concat(Enumerable.Range(0, 28).Select(_ => Keypoint("A", 0, 0, 0)));
        var ids = Assert.Single(Parse(MapXml(keypoints: many)).Objectives).Points.Select(p => p.Id).ToArray();
        Assert.Equal("Z", ids[25]);
        Assert.Equal(["AA", "AB"], ids[26..]);
        Assert.Equal(28, ids.Distinct().Count());
    }

    // ── the map's kill boxes (special-geometry) ──────────────────────────────────

    [Fact]
    public void KillBoxes_AreTheSpecialBoxesWithActionKill_InGodotMetres_AsTheClientReadsThem()
    {
        // client/game/scenes/battle/map/map_xml_reader.gd _close_record: the action lower-cased must be "kill", all six bounds
        // finite and every max above its min; anything else is dropped without a word.
        var special = KillBox(2000, -5500, -600, 5000, -3500, -300, "kill")
            + KillBox(0, 0, 0, 100, 100, 100, "kick")
            + KillBox(0, 0, 0, 0, 100, 100, "kill")
            + "<special-box type=\"special-geometry\"><minX>0</minX><maxX>100</maxX><action>kill</action></special-box>"
            + KillBox(-100, -100, -100, 100, 100, 100, "KILL");

        var boxes = Assert.Single(Parse(MapXml(special: special)).Objectives).KillBoxes;

        Assert.Equal(2, boxes.Count);
        // Tanki (x, y, z) cm -> Godot (x, z, -y) m: the min corner takes -maxY, the max corner -minY.
        Assert.Equal(new Vector3Dto(20, -6, 35), boxes[0].Min);
        Assert.Equal(new Vector3Dto(50, -3, 55), boxes[0].Max);
        Assert.Equal(new Vector3Dto(-1, -1, -1), boxes[1].Min);
        Assert.Equal(new Vector3Dto(1, 1, 1), boxes[1].Max);
    }

    [Fact]
    public void InKillBox_CountsAPointInsideABox_OrWithinTheMarginOfOne()
    {
        var map = new ObjectiveMapDefinition("m", null, null, [], -10,
            [new KillBoxDefinition(new Vector3Dto(20, -6, 35), new Vector3Dto(50, -3, 55))]);

        Assert.True(map.InKillBox(new Vector3Dto(35, -4.5, 45), 0));
        Assert.False(map.InKillBox(new Vector3Dto(35, -1.5, 45), 0)); // 1.5 m above the box
        Assert.True(map.InKillBox(new Vector3Dto(35, -1.5, 45), 2));
        Assert.False(map.InKillBox(new Vector3Dto(53, -4.5, 45), 2));  // 3 m beside it
        Assert.False(new ObjectiveMapDefinition("none", null, null, [], -10).InKillBox(new Vector3Dto(0, 0, 0), 2));
    }

    // ── rule 11: lower death zone ────────────────────────────────────────────────

    [Fact]
    public void LowerDeathZone_IsTheSettingsValue_InMetres()
    {
        var map = Parse(MapXml(settings: "<map-settings lower-death-zone=\"-2500\"/>", collision: Plane(-9000)));

        Assert.Equal(-25.0, Assert.Single(map.Objectives).KillHeight);
    }

    [Theory]
    [InlineData("plane", -12.0)]       // z -600, minus 600
    [InlineData("box", -11.5)]         // z -100 - 0.5 * 900 = -550, minus 600
    [InlineData("triangle", -5.5)]     // z 100 + min(0, -50, 20) = 50, minus 600
    public void LowerDeathZone_IsSixMetresUnderTheLowestCollisionPoint(string shape, double expectedMetres)
    {
        var collision = shape switch
        {
            "plane" => Plane(-600),
            "box" => Box(400, 900, 300, -100),
            _ => Triangle(0, -50, 20, 100),
        };

        Assert.Equal(expectedMetres, Assert.Single(Parse(MapXml(collision: collision)).Objectives).KillHeight);
    }

    [Fact]
    public void LowerDeathZone_TakesTheLowestOfEveryShape_IgnoringRotationsAndSpecialBoxes()
    {
        // plane 0, box -100 - 0.5 * 200 = -200, triangle 400 + -50 = 350: the lowest is -200; 600 under it is -800 = -8 m.
        var collision = Plane(0, rotation: "<rotation><x>1.5</x><y>0.7</y><z>-3</z></rotation>") + Box(200, 100, 50, -100) + Triangle(0, -50, 20, 400);
        var map = Parse(MapXml(collision: collision, special: "<special-box><position><x>0</x><y>0</y><z>-99999</z></position></special-box>"));

        Assert.Equal(-8.0, Assert.Single(map.Objectives).KillHeight);
    }

    [Fact]
    public void LowerDeathZone_WithNoCollisionGeometry_IsTenMetresDown()
    {
        Assert.Equal(-10.0, Assert.Single(Parse(MapXml()).Objectives).KillHeight);
        Assert.Equal(-10.0, MapRegistry.Metres(MapRegistry.LowerDeathZoneWithoutCollisionUnits));
    }

    // ── rule 12: bonus regions ───────────────────────────────────────────────────

    /// <summary>Crystal boxes (owner request of 2026-11-04): a region keeps its XML <c>name</c>, which groups the crystal zones.</summary>
    [Fact]
    public void BonusRegions_KeepTheirName_AndCrystalRegionsAreListedByMode()
    {
        var map = Parse(MapXml(bonuses:
            Region((100, 200, 300), (600, 700, 800), ["crystal_100"], ["dm"])
            + Region((0, 0, 0), (1000, 1000, 300), ["crystal"], ["dm", "tdm"]).Replace("free-bonus", "crystal-zone-1")
            + Region((0, 0, 0), (1000, 1000, 300), ["crystal"], ["ctf"]).Replace(" name=\"free-bonus\"", "")));

        var regions = Assert.Single(map.BonusRegions).Regions;
        Assert.Equal(["free-bonus", "crystal-zone-1", null], regions.Select(r => r.Name));
        Assert.Equal(BonusKinds.Crystal, Assert.Single(regions[1].Types));
        var catalog = new BonusRegionCatalog(map.BonusRegions);
        var mapId = Assert.Single(map.BonusRegions).MapId;
        Assert.Equal([1], catalog.CrystalRegions(mapId, BattleMode.TDM).Select(r => r.Index));
        Assert.Equal([2], catalog.CrystalRegions(mapId, BattleMode.CTF).Select(r => r.Index));
        Assert.Empty(catalog.CrystalRegions(mapId, BattleMode.CP));
    }

    [Fact]
    public void BonusRegions_KeepDocumentOrder_AndTheirBoxStaysMinBelowMax()
    {
        var map = Parse(MapXml(bonuses:
            Region((100, 200, 300), (600, 700, 800), ["damageup", "crystal_100"], ["dm", "dom"])
            + Region((600, 700, 800), (100, 200, 300), ["medkit", "armorup", "nitro"], ["tdm", "ctf", "cp"])
            + Region((-500, -500, 0), (-250, -250, 100), ["crystal"], [])));

        var regions = Assert.Single(map.BonusRegions).Regions;
        Assert.Equal([0, 1, 2], regions.Select(r => r.Index));
        // min (100, 200, 300) max (600, 700, 800) cm → Godot x 1..6, y (Tanki z) 3..8, z (-Tanki y) -7..-2; the y flip swaps the ends.
        Assert.Equal(new Vector3Dto(1, 3, -7), regions[0].Min);
        Assert.Equal(new Vector3Dto(6, 8, -2), regions[0].Max);
        // 20 m above the top (8 m), over the XY centre ((1+6)/2, (-7-2)/2).
        Assert.Equal(new Vector3Dto(3.5, 28, -4.5), regions[0].Release);
        // The same box with its two corners the other way round comes out the same.
        Assert.Equal((regions[0].Min, regions[0].Max, regions[0].Release), (regions[1].Min, regions[1].Max, regions[1].Release));
        Assert.Equal(new Vector3Dto(-5, 0, 2.5), regions[2].Min);
        Assert.Equal(new Vector3Dto(-2.5, 1, 5), regions[2].Max);
        Assert.All(regions, r => Assert.True(r.Min.X <= r.Max.X && r.Min.Y <= r.Max.Y && r.Min.Z <= r.Max.Z));

        // The original spellings become the server's names; modes are the upper-case battle modes (dom → CP).
        Assert.Equal(["double_damage", "gold"], regions[0].Types);
        Assert.Equal(["DM", "CP"], regions[0].Modes);
        Assert.Equal(["health", "double_armor", "nitro"], regions[1].Types);
        Assert.Equal(["TDM", "CTF", "CP"], regions[1].Modes);
        Assert.Equal(["crystal"], regions[2].Types);
        Assert.Empty(regions[2].Modes);
        Assert.True(regions[0].IsGold && !regions[1].IsGold && !regions[2].IsGold);
        Assert.True(regions[0].UsedIn(BattleMode.CP) && !regions[0].UsedIn(BattleMode.TDM) && regions[1].UsedIn(BattleMode.TDM) && !regions[2].UsedIn(BattleMode.DM));

        // And the catalog built on them answers by kind and mode.
        var catalog = new BonusRegionCatalog(map.BonusRegions);
        var id = map.Maps[0].Id;
        Assert.Equal([0], catalog.GoldRegions(id, BattleMode.DM).Select(r => r.Index));
        Assert.Equal([1], catalog.SupplyRegions(id, BonusKinds.Health, BattleMode.CTF).Select(r => r.Index));
        Assert.Equal([0], catalog.SupplyRegions(id, BonusKinds.DoubleDamage, BattleMode.CP).Select(r => r.Index));
    }

    [Fact]
    public void BonusTypes_AreMappedFromTheOriginalSpellings_AndOthersAreKeptLowerCased()
    {
        var map = Parse(MapXml(bonuses:
            Region((0, 0, 0), (100, 100, 100),
                ["medkit", "armorup", "damageup", "nitro", "crystal_100", "crystal", "health", "double_armor", "double_damage", "gold", "MEDKIT", "Crystal_500", "Something_Else"],
                ["DM", "tdm", "CTF", "dom", "CP", "Weird"])
            + "<bonus-region name=\"empty\"><min><x>0</x><y>0</y><z>0</z></min><max><x>1</x><y>1</y><z>1</z></max></bonus-region>"));

        var regions = Assert.Single(map.BonusRegions).Regions;
        Assert.Equal(
            ["health", "double_armor", "double_damage", "nitro", "gold", "crystal", "health", "double_armor", "double_damage", "gold", "health",
                "gold", "something_else"],
            regions[0].Types);
        Assert.Equal(["DM", "TDM", "CTF", "CP", "CP", "WEIRD"], regions[0].Modes);
        // A region with no type and no mode is still a region (the index is the position).
        Assert.Equal(1, regions[1].Index);
        Assert.Empty(regions[1].Types);
        Assert.Empty(regions[1].Modes);
    }

    // ── rule 13: fail fast ───────────────────────────────────────────────────────

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("<map><spawn-points>")]                       // truncated
    [InlineData("<map></mop>")]                               // mismatched tags
    [InlineData("<map/><map/>")]                              // two roots
    [InlineData("<map/>trailing")]                            // text after the root
    [InlineData("not xml at all")]
    [InlineData("<root><spawn-points/></root>")]              // no <map> root
    [InlineData("<?xml version=\"1.0\"?><!-- only a comment -->")]
    public void MalformedXml_OrNoMapRoot_IsAnError_NamingTheFile(string xml)
    {
        var ex = Assert.Throws<InvalidOperationException>(() => Parse(xml, "Folder/map_bad.xml"));

        Assert.Contains("Folder/map_bad.xml", ex.Message);
    }

    [Fact]
    public void MalformedXml_OfOneFile_FailsTheWholeSet_AndNamesThatFile()
    {
        var ex = Assert.Throws<InvalidOperationException>(() => MapRegistry.Parse(
            new Dictionary<string, string> { ["A/map_ok.xml"] = MapXml(), ["B/map_broken.xml"] = "<map>" }, new HashSet<string>()));

        Assert.Contains("B/map_broken.xml", ex.Message);
        Assert.DoesNotContain("A/map_ok.xml", ex.Message);
    }

    [Theory]
    [InlineData("spawn without a position", "<spawn-points><spawn-point type=\"dm\"><rotation><z>0</z></rotation></spawn-point></spawn-points>")]
    [InlineData("spawn coordinate missing", "<spawn-points><spawn-point type=\"dm\"><position><x>0</x><y>0</y></position></spawn-point></spawn-points>")]
    [InlineData("coordinate not a number", "<spawn-points><spawn-point type=\"dm\"><position><x>zero</x><y>0</y><z>0</z></position></spawn-point></spawn-points>")]
    [InlineData("coordinate empty", "<spawn-points><spawn-point type=\"dm\"><position><x/><y>0</y><z>0</z></position></spawn-point></spawn-points>")]
    [InlineData("coordinate not finite", "<spawn-points><spawn-point type=\"dm\"><position><x>Infinity</x><y>0</y><z>0</z></position></spawn-point></spawn-points>")]
    [InlineData("yaw not a number", "<spawn-points><spawn-point type=\"dm\"><rotation><z>up</z></rotation><position><x>0</x><y>0</y><z>0</z></position></spawn-point></spawn-points>")]
    public void WrongSpawnPoints_AreAnError_NamingTheFile(string why, string spawnPoints)
    {
        var xml = "<map>" + spawnPoints + "</map>";

        var ex = Assert.Throws<InvalidOperationException>(() => Parse(xml));
        Assert.True(ex.Message.Contains(DefaultPath, StringComparison.Ordinal), why);
    }

    [Theory]
    [InlineData("<ctf-flags><flag-red><x>1</x><y>1</y></flag-red></ctf-flags>")]
    [InlineData("<dom-keypoints><dom-keypoint name=\"A\"/></dom-keypoints>")]
    [InlineData("<bonus-regions><bonus-region><min><x>0</x><y>0</y><z>0</z></min></bonus-region></bonus-regions>")]
    [InlineData("<collision-geometry><collision-plane><width>1</width></collision-plane></collision-geometry>")]
    [InlineData("<collision-geometry><collision-box><position><x>0</x><y>0</y><z>0</z></position></collision-box></collision-geometry>")]
    [InlineData("<collision-geometry><collision-triangle><v0><x>0</x><y>0</y><z>0</z></v0><position><x>0</x><y>0</y><z>0</z></position></collision-triangle></collision-geometry>")]
    public void WrongObjectivesBonusesOrCollision_AreAnError_NamingTheFile(string section)
    {
        var xml = "<map><spawn-points>" + Spawn("dm", 0, 0, 0, 0) + "</spawn-points>" + section + "</map>";

        var ex = Assert.Throws<InvalidOperationException>(() => Parse(xml));
        Assert.Contains(DefaultPath, ex.Message);
    }

    // ── the shape of a file does not matter ──────────────────────────────────────

    [Fact]
    public void ACompactFile_AndItsPrettyPrintedTwin_GiveTheSameRegistry()
    {
        var compact = MapXml(
            settings: "<map-settings max-players=\"12\"/>",
            props: Props("Rocks Winter", 3),
            collision: Plane(-600) + Box(400, 900, 300, -100) + Triangle(0, -50, 20, 100),
            spawns: Spawn("dm", 1000, 2000, 300, 37.612) + Spawn("red", 1, 2, 3, 0.5) + Spawn("blue", 4, 5, 6, -1),
            flags: Flags((1250, 250, 600), (-17750, 750, 0)),
            keypoints: Keypoint("A", 1, 2, 3) + Keypoint("A", 4, 5, 6),
            bonuses: Region((100, 200, 300), (600, 700, 800), ["medkit", "crystal_100"], ["dm", "dom"]));
        var pretty = XDocument.Parse(compact).ToString();   // indented, an element a line, no declaration

        var a = Assert.Single(Parse(compact).Maps);
        var b = Assert.Single(Parse(pretty).Maps);

        Assert.Equal((a.Id, a.Theme, a.MaxPlayers), (b.Id, b.Theme, b.MaxPlayers));
        Assert.Equal(a.Modes, b.Modes);
        var first = Parse(compact);
        var second = Parse(pretty);
        Assert.Equal(first.Spawns[0].Points, second.Spawns[0].Points);
        Assert.Equal(first.Objectives[0].RedBase, second.Objectives[0].RedBase);
        Assert.Equal(first.Objectives[0].Points, second.Objectives[0].Points);
        Assert.Equal(first.Objectives[0].KillHeight, second.Objectives[0].KillHeight);
        Assert.Equal(first.BonusRegions[0].Regions.Single().Min, second.BonusRegions[0].Regions.Single().Min);
        Assert.Equal(first.BonusRegions[0].Regions.Single().Types, second.BonusRegions[0].Regions.Single().Types);
        Assert.Equal("WINTER", a.Theme);
    }

    [Fact]
    public void PropsAndSpecialGeometry_AreNeverReadForTheirContent()
    {
        // A prop with children that look like map sections, and a special box with a position: none of it is the map's.
        var props = "<prop library-name=\"Rocks\" name=\"x\"><spawn-point type=\"red\"><position><x>9</x><y>9</y><z>9</z></position></spawn-point>"
            + "<bonus-region><min><x>0</x><y>0</y><z>0</z></min><max><x>1</x><y>1</y><z>1</z></max></bonus-region></prop>";
        var map = Parse(MapXml(props: props, special: "<special-box><position><x>5</x><y>5</y><z>5</z></position></special-box>"));

        Assert.Single(Assert.Single(map.Spawns).Points);
        Assert.Empty(Assert.Single(map.BonusRegions).Regions);
        Assert.Equal([BattleMode.DM], Assert.Single(map.Maps).Modes);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private static void Near((double X, double Y, double Z) expected, Vector3Dto actual, string what)
        => Assert.True(Math.Abs(actual.X - expected.X) < 1e-5 && Math.Abs(actual.Y - expected.Y) < 1e-5 && Math.Abs(actual.Z - expected.Z) < 1e-5,
            $"{what}: {actual} is not {expected}");

    private static MapRegistry Parse(string xml, string path = DefaultPath)
        => MapRegistry.Parse(new Dictionary<string, string> { [path] = xml }, new HashSet<string>());

    private static string N(double value) => value.ToString("0.###", CultureInfo.InvariantCulture);

    private static string Xyz(double x, double y, double z) => $"<x>{N(x)}</x><y>{N(y)}</y><z>{N(z)}</z>";

    /// <summary>A map file with the sections the registry reads; every part is replaceable. One dm spawn point by default.</summary>
    private static string MapXml(string? settings = null, string props = "", string collision = "", string? spawns = null, string flags = "",
        string keypoints = "", string bonuses = "", string special = "")
        => "<?xml version=\"1.0\" encoding=\"UTF-8\"?><map version=\"1.0\">" + settings
            + "<static-geometry>" + props + "</static-geometry>"
            + "<collision-geometry>" + collision + "</collision-geometry>"
            + "<spawn-points>" + (spawns ?? Spawn("dm", 0, 0, 0, 0)) + "</spawn-points>"
            + "<bonus-regions>" + bonuses + "</bonus-regions>"
            + "<special-geometry>" + special + "</special-geometry>"
            + flags
            + "<dom-keypoints>" + keypoints + "</dom-keypoints></map>";

    private static string KillBox(double minX, double minY, double minZ, double maxX, double maxY, double maxZ, string action)
        => $"<special-box type=\"special-geometry\"><minX>{N(minX)}</minX><minY>{N(minY)}</minY><minZ>{N(minZ)}</minZ>"
            + $"<maxX>{N(maxX)}</maxX><maxY>{N(maxY)}</maxY><maxZ>{N(maxZ)}</maxZ><action>{action}</action></special-box>";

    private static string Props(string library, int count)
        => string.Concat(Enumerable.Repeat(
            $"<prop library-name=\"{library}\" group-name=\"default\" name=\"Prop\"><rotation><z>0</z></rotation><texture-name/><position>{Xyz(0, 0, 0)}</position></prop>",
            count));

    private static string Spawn(string type, double x, double y, double z, double yaw)
        => $"<spawn-point type=\"{type}\"><rotation><z>{N(yaw)}</z></rotation><position>{Xyz(x, y, z)}</position></spawn-point>";

    private static string Flags((double X, double Y, double Z)? red, (double X, double Y, double Z)? blue)
        => "<ctf-flags>"
            + (red is { } r ? $"<flag-red>{Xyz(r.X, r.Y, r.Z)}</flag-red>" : "")
            + (blue is { } b ? $"<flag-blue>{Xyz(b.X, b.Y, b.Z)}</flag-blue>" : "")
            + "</ctf-flags>";

    private static string Keypoint(string name, double x, double y, double z)
        => $"<dom-keypoint free=\"false\" name=\"{name}\" modes=\"dom\"><position>{Xyz(x, y, z)}</position></dom-keypoint>";

    private static string Region((double X, double Y, double Z) min, (double X, double Y, double Z) max, string[] types, string[] modes)
        => "<bonus-region name=\"free-bonus\" parachute=\"true\"><rotation><z>0</z></rotation>"
            + $"<min>{Xyz(min.X, min.Y, min.Z)}</min><max>{Xyz(max.X, max.Y, max.Z)}</max><position>{Xyz(min.X, min.Y, min.Z)}</position>"
            + string.Concat(types.Select(t => $"<bonus-type>{t}</bonus-type>"))
            + string.Concat(modes.Select(m => $"<game-mode>{m}</game-mode>"))
            + "</bonus-region>";

    private static string Plane(double z, string rotation = "<rotation><x>0</x><y>0</y><z>0</z></rotation>")
        => $"<collision-plane id=\"0\"><width>100</width><length>100</length><position>{Xyz(0, 0, z)}</position>{rotation}</collision-plane>";

    private static string Box(double sx, double sy, double sz, double z)
        => $"<collision-box id=\"0\"><size>{Xyz(sx, sy, sz)}</size><position>{Xyz(0, 0, z)}</position><rotation>{Xyz(0, 0, 0)}</rotation></collision-box>";

    private static string Triangle(double z0, double z1, double z2, double z)
        => $"<collision-triangle id=\"0\"><v0>{Xyz(0, 0, z0)}</v0><v1>{Xyz(1, 0, z1)}</v1><v2>{Xyz(0, 1, z2)}</v2>"
            + $"<position>{Xyz(0, 0, z)}</position><rotation>{Xyz(0, 0, 0)}</rotation></collision-triangle>";
}
