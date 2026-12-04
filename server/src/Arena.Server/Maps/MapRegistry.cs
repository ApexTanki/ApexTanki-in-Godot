using System.Collections.Immutable;
using System.Globalization;
using System.Text;
using System.Xml;
using Arena.Contracts.Battles;
using Arena.Contracts.Garage;
using Arena.Contracts.Maps;
using Arena.Contracts.Realtime;

namespace Arena.Server.Maps;

/// <summary>
/// The one reader of the maps: every map is ONE XML file, the format of Tanki Online's Flash-era map files
/// (<c>server/maps/&lt;folder&gt;/&lt;file&gt;.xml</c>; the format and every derivation rule are in docs/MAP_XML.md). Nothing else describes a
/// map: the lobby entry (<see cref="Maps"/>), its spawn points (<see cref="Spawns"/>), its flag bases, control points and lower
/// death zone (<see cref="Objectives"/>) and its bonus regions (<see cref="BonusRegions"/>) are all derived from the file by the
/// rules below. <see cref="MapCatalog"/>, <see cref="SpawnPointCatalog"/>, <see cref="ObjectiveMapCatalog"/> and
/// <see cref="BonusRegionCatalog"/> are the consumer-facing views of those four lists; each takes its list from here.
/// <para>
/// The XML files and the preview pictures beside them (<c>map_x.jpg</c> / <c>map_x.png</c>) are compiled into the assembly straight from
/// <c>server/maps</c> (Arena.Server.csproj), so the client, which reads the very same files from disk, and the server cannot drift apart,
/// and the server reads nothing from disk at run time. Each file is streamed once (<see cref="XmlReader"/>; the huge
/// <c>&lt;static-geometry&gt;</c> is only counted, never built) and only what the server needs is kept. All four lists are in
/// relative-path order (ordinal) and index-aligned with <see cref="Maps"/>. Loading fails fast
/// (<see cref="InvalidOperationException"/> naming the file) on anything missing or malformed; no map files at all is legal (an empty
/// registry, the server still starts).
/// </para>
/// <para>
/// UNITS. The XML is in Tanki centimetres, Z up. Everything the registry hands out is in Godot space, metres, Y up: a Tanki point
/// (x, y, z) is (x, z, −y) × 0.01 (client/game/scenes/battle/map/tanki_space.gd), rounded to 5 decimals; a spawn's
/// <c>rotation/z</c> is the yaw, unchanged (radians; a Tanki Z rotation is a rotation about Godot +Y by the same angle).
/// </para>
/// </summary>
public sealed class MapRegistry
{
    /// <summary>Manifest-name prefix of the embedded map files: <c>maps/&lt;folder&gt;/&lt;file&gt;.xml</c> (Arena.Server.csproj <c>LogicalName</c>).</summary>
    public const string MapResourcePrefix = "maps/";

    /// <summary>Tanki centimetres to metres (TankiSpace.DEFAULT_UNITS_TO_METERS).</summary>
    public const double MetresPerUnit = 0.01;

    /// <summary>
    /// A gold box is released 2000 units (20 m) above the top of its region (<c>getSpawnPostitonGold</c>,
    /// server-main/.../battles/bonuses/BonusesSpawnService.java:448).
    /// </summary>
    public const double GoldReleaseAboveTopMetres = 20.0;

    /// <summary>The highest rank index (Legend, rank 31: docs/BATTLE_SPEC.md §8); a map without a <c>max-rank</c> has no ceiling.</summary>
    public const int LegendRank = 31;

    /// <summary>The <c>maxPlayers</c> of a map whose <c>&lt;map-settings&gt;</c> does not say.</summary>
    public const int DefaultMaxPlayers = 20;

    /// <summary>The capture radius of every control point, Tanki units (10 m): the XML names none.</summary>
    public const double ControlPointRadiusUnits = 1000.0;

    /// <summary>How far under the lowest collision point the lower death zone lies when the file names none, Tanki units (6 m).</summary>
    public const double LowerDeathZoneBelowCollisionUnits = 600.0;

    /// <summary>The lower death zone of a map with no collision geometry and no <c>lower-death-zone</c>, Tanki units.</summary>
    public const double LowerDeathZoneWithoutCollisionUnits = -1000.0;

    /// <summary>The catalog theme words with the words <c>&lt;map-settings theme&gt;</c> also accepts and the suffix of the catalog id.</summary>
    private static readonly (string Catalog, string Alias, string Suffix)[] Themes =
    [
        ("SUMMER", "summer_day", "summer"),
        ("WINTER", "winter_day", "winter"),
        ("SUMMER_NIGHT", "summer_night", "night"),
        ("SPACE", "space", "space"),
        ("HALLOWEEN", "halloween", "halloween"),
    ];

    /// <summary>The suffixes a file stem may end in that are not part of the map's key (rule 3).</summary>
    private static readonly string[] KeySuffixes = ["_winter", "_summer", "_night", "_space", "_halloween"];

    private static readonly Lazy<MapRegistry> EmbeddedRegistry = new(LoadEmbedded);

    private MapRegistry(ImmutableArray<MapInfoDto> maps, ImmutableArray<MapSpawnDefinition> spawns,
        ImmutableArray<ObjectiveMapDefinition> objectives, ImmutableArray<MapBonusRegions> bonusRegions)
    {
        Maps = maps;
        Spawns = spawns;
        Objectives = objectives;
        BonusRegions = bonusRegions;
    }

    /// <summary>The registry over the embedded files, parsed on first use. Throws (every time) when they are invalid; empty with no files.</summary>
    public static MapRegistry Embedded => EmbeddedRegistry.Value;

    /// <summary>The catalog entry of every variant, in relative-path order (<see cref="MapCatalog"/>).</summary>
    public ImmutableArray<MapInfoDto> Maps { get; }

    /// <summary>The spawn points of every variant, index-aligned with <see cref="Maps"/> (<see cref="SpawnPointCatalog"/>).</summary>
    public ImmutableArray<MapSpawnDefinition> Spawns { get; }

    /// <summary>The flag bases, control points and lower death zone of every variant, index-aligned with <see cref="Maps"/> (<see cref="ObjectiveMapCatalog"/>).</summary>
    public ImmutableArray<ObjectiveMapDefinition> Objectives { get; }

    /// <summary>The bonus regions of every variant, index-aligned with <see cref="Maps"/> (<see cref="BonusRegionCatalog"/>).</summary>
    public ImmutableArray<MapBonusRegions> BonusRegions { get; }

    /// <summary>
    /// Parses map files given as text. <paramref name="xmlByPath"/> maps the path of each XML file relative to the maps root, forward
    /// slashes (<c>Garadoki/map_garadoki.xml</c>), to its text; <paramref name="previews"/> holds the relative paths of the sidecar
    /// pictures that exist (<c>Garadoki/map_garadoki.jpg</c>). The variants come out in ordinal path order whatever the dictionary's.
    /// </summary>
    public static MapRegistry Parse(IReadOnlyDictionary<string, string> xmlByPath, IReadOnlySet<string> previews)
    {
        ArgumentNullException.ThrowIfNull(xmlByPath);
        ArgumentNullException.ThrowIfNull(previews);

        var sources = new List<MapSource>(xmlByPath.Count);
        foreach (var (path, text) in xmlByPath)
        {
            var captured = text ?? throw new ArgumentException($"Map file '{path}' has no text.", nameof(xmlByPath));
            sources.Add(new MapSource(path.Replace('\\', '/'), () => new StringReader(captured)));
        }

        return Build(sources, new HashSet<string>(previews.Select(p => p.Replace('\\', '/')), StringComparer.Ordinal));
    }

    /// <summary>A Tanki length in centimetres as metres, rounded to 5 decimals and never −0.</summary>
    public static double Metres(double units) => Math.Round(units * MetresPerUnit, 5) + 0.0;

    /// <summary>A Tanki point (x, y, z) in centimetres, Z up, as Godot metres (x, z, −y), Y up.</summary>
    public static Vector3Dto ToGodot(Vector3Dto tanki) => new(Metres(tanki.X), Metres(tanki.Z), Metres(-tanki.Y));

    // ── loading ─────────────────────────────────────────────────────────────────────────────────────────────────────────

    private static MapRegistry LoadEmbedded()
    {
        var assembly = typeof(MapRegistry).Assembly;
        var sources = new List<MapSource>();
        var previews = new HashSet<string>(StringComparer.Ordinal);
        foreach (var name in assembly.GetManifestResourceNames())
        {
            // A build on Windows names a nested resource with a backslash, one on Linux with a slash.
            var path = name.Replace('\\', '/');
            if (!path.StartsWith(MapResourcePrefix, StringComparison.Ordinal)) continue;
            var relative = path[MapResourcePrefix.Length..];
            if (relative.EndsWith(".xml", StringComparison.OrdinalIgnoreCase))
            {
                var resource = name;
                sources.Add(new MapSource(relative, () => new StreamReader(
                    assembly.GetManifestResourceStream(resource)
                        ?? throw new InvalidOperationException($"Embedded map file '{resource}' is missing."),
                    Encoding.UTF8, detectEncodingFromByteOrderMarks: true)));
            }
            else if (relative.EndsWith(".jpg", StringComparison.OrdinalIgnoreCase) || relative.EndsWith(".png", StringComparison.OrdinalIgnoreCase))
            {
                previews.Add(relative);
            }
        }

        return Build(sources, previews);
    }

    private sealed record MapSource(string Path, Func<TextReader> Open);

    private static MapRegistry Build(List<MapSource> sources, HashSet<string> previews)
    {
        // Rule 1: every map file, in ordinal path order.
        sources.Sort((a, b) => string.CompareOrdinal(a.Path, b.Path));

        var maps = ImmutableArray.CreateBuilder<MapInfoDto>(sources.Count);
        var spawns = ImmutableArray.CreateBuilder<MapSpawnDefinition>(sources.Count);
        var objectives = ImmutableArray.CreateBuilder<ObjectiveMapDefinition>(sources.Count);
        var bonusRegions = ImmutableArray.CreateBuilder<MapBonusRegions>(sources.Count);
        var fileOfId = new Dictionary<string, string>(StringComparer.Ordinal);

        foreach (var source in sources)
        {
            var data = Read(source);
            var path = source.Path;

            // Rule 2: the theme.
            var themeIndex = ThemeOf(data, path);
            var theme = Themes[themeIndex];

            // Rule 3: key and id.
            var stem = System.IO.Path.GetFileNameWithoutExtension(path);
            foreach (var suffix in KeySuffixes)
            {
                if (stem.EndsWith(suffix, StringComparison.Ordinal))
                {
                    stem = stem[..^suffix.Length];
                    break;
                }
            }

            var mapKey = stem.StartsWith("map_", StringComparison.Ordinal) ? stem : "map_" + stem;
            var keyPart = mapKey[4..];
            if (keyPart.Length == 0)
                throw new InvalidOperationException($"Map file '{path}' has no map key: its file name is only a theme word.");
            var id = keyPart.EndsWith("_" + theme.Suffix, StringComparison.Ordinal) ? keyPart : keyPart + "_" + theme.Suffix;
            if (!fileOfId.TryAdd(id, path))
                throw new InvalidOperationException($"Map files '{fileOfId[id]}' and '{path}' both give the map id '{id}'.");

            // Rule 4: the name.
            var name = !string.IsNullOrWhiteSpace(data.Name) ? data.Name : Humanize(keyPart);

            // Rule 5: spawn points (document order).
            var points = new SpawnPoint[data.Spawns.Count];
            int dm = 0, red = 0, blue = 0;
            for (var i = 0; i < points.Length; i++)
            {
                var spawn = data.Spawns[i];
                points[i] = spawn.Kind switch
                {
                    SpawnKind.Red => new SpawnPoint(ToGodot(spawn.Position), spawn.Yaw, null, Team.Red, null),
                    SpawnKind.Blue => new SpawnPoint(ToGodot(spawn.Position), spawn.Yaw, null, Team.Blue, null),
                    _ => new SpawnPoint(ToGodot(spawn.Position), spawn.Yaw, BattleMode.DM, null, null),
                };
                switch (spawn.Kind)
                {
                    case SpawnKind.Red: red++; break;
                    case SpawnKind.Blue: blue++; break;
                    default: dm++; break;
                }
            }

            // Rule 6: the modes.
            var team = red > 0 && blue > 0;
            var modes = new List<BattleMode>(4);
            if (dm > 0) modes.Add(BattleMode.DM);
            if (team) modes.Add(BattleMode.TDM);
            if (team && data.FlagRed is not null && data.FlagBlue is not null) modes.Add(BattleMode.CTF);
            if (team && data.Keypoints.Count > 0) modes.Add(BattleMode.CP);
            if (!modes.Contains(BattleMode.DM) && !modes.Contains(BattleMode.TDM))
                throw new InvalidOperationException(
                    $"Map file '{path}' plays no mode: it has {dm} dm, {red} red and {blue} blue spawn points (needs a dm one, or a red and a blue one).");

            // Rule 7: players and ranks.
            var maxPlayers = data.MaxPlayers ?? DefaultMaxPlayers;
            if (maxPlayers < 2 || maxPlayers % 2 != 0)
                throw new InvalidOperationException($"Map file '{path}': max-players {maxPlayers} must be even and at least 2.");
            var minRank = data.MinRank ?? 1;
            var maxRank = data.MaxRank ?? LegendRank;
            if (minRank < 1 || maxRank > LegendRank || minRank > maxRank)
                throw new InvalidOperationException($"Map file '{path}': ranks {minRank}..{maxRank} must lie inside 1..{LegendRank}.");
            // …and the time of day: night="always" makes every battle on the map a night one.
            var nightOnly = data.Night?.Trim().ToLowerInvariant() switch
            {
                null => false,
                "always" => true,
                _ => throw new InvalidOperationException($"Map file '{path}' has an unknown night '{data.Night}' in its map-settings (only \"always\")."),
            };

            // Rule 8: the preview picture beside the file.
            var preview = PreviewOf(path, previews);

            maps.Add(new MapInfoDto(id, mapKey, theme.Catalog, name, new LocalizedTextDto(name, name), [.. modes],
                maxPlayers, minRank, maxRank, path, preview, nightOnly));
            spawns.Add(new MapSpawnDefinition(id, points));
            objectives.Add(ToObjectives(id, data));
            var regions = data.Bonuses.Select(ToRegion).ToList();
            // Rule 12 (gold fallback): a file that names no gold region at all (the corrected wiki maps hold only the four supply
            // kinds) lets every one of its regions drop gold too, or the gold box and the container fall would have nowhere to land.
            if (regions.Count > 0 && !regions.Any(r => r.IsGold))
                regions = [.. regions.Select(r => r with { Types = [.. r.Types, BonusKinds.Gold] })];
            bonusRegions.Add(new MapBonusRegions(id, [.. regions]));
        }

        return new MapRegistry(maps.ToImmutable(), spawns.ToImmutable(), objectives.ToImmutable(), bonusRegions.ToImmutable());
    }

    /// <summary>Rule 2: the index into <see cref="Themes"/>.</summary>
    private static int ThemeOf(MapXml data, string path)
    {
        if (data.Theme is { } word)
        {
            for (var i = 0; i < Themes.Length; i++)
            {
                if (string.Equals(word, Themes[i].Catalog, StringComparison.OrdinalIgnoreCase)
                    || string.Equals(word, Themes[i].Alias, StringComparison.OrdinalIgnoreCase))
                    return i;
            }

            throw new InvalidOperationException($"Map file '{path}' has an unknown theme '{word}' in its map-settings.");
        }

        // More than half of the props in a " Winter" library: a winter map.
        return data.WinterProps * 2 > data.Props ? 1 : 0;
    }

    /// <summary>Rule 4: <c>halloween_2016</c> → <c>Halloween 2016</c>: words split at underscores, each first letter upper case, the rest as it is.</summary>
    private static string Humanize(string keyPart)
    {
        var words = keyPart.Split('_', StringSplitOptions.RemoveEmptyEntries);
        return words.Length == 0 ? keyPart : string.Join(' ', words.Select(w => char.ToUpperInvariant(w[0]) + w[1..]));
    }

    /// <summary>Rule 8: <c>&lt;folder&gt;/&lt;stem&gt;.jpg</c>, else <c>.png</c>, when the picture is there; "" otherwise.</summary>
    private static string PreviewOf(string path, HashSet<string> previews)
    {
        var withoutExtension = path[..^System.IO.Path.GetExtension(path).Length];
        foreach (var extension in new[] { ".jpg", ".png" })
        {
            if (previews.Contains(withoutExtension + extension)) return withoutExtension + extension;
        }

        return "";
    }

    /// <summary>Rules 9-11: the flag bases, the control points and the lower death zone.</summary>
    private static ObjectiveMapDefinition ToObjectives(string id, MapXml data)
    {
        // Rule 10: the point ids are the file's own names when every keypoint has its own, else A, B, C … by document order.
        var named = data.Keypoints.All(k => !string.IsNullOrWhiteSpace(k.Name))
            && data.Keypoints.Select(k => k.Name).Distinct(StringComparer.Ordinal).Count() == data.Keypoints.Count;
        var points = new ObjectivePointDefinition[data.Keypoints.Count];
        for (var i = 0; i < points.Length; i++)
        {
            points[i] = new ObjectivePointDefinition(
                named ? data.Keypoints[i].Name! : Letters(i),
                ToGodot(data.Keypoints[i].Position),
                Metres(ControlPointRadiusUnits));
        }

        // Rule 11: the lower death zone, Tanki units, then metres.
        var lower = data.LowerDeathZone
            ?? (double.IsFinite(data.LowestCollision) ? data.LowestCollision - LowerDeathZoneBelowCollisionUnits : LowerDeathZoneWithoutCollisionUnits);

        // The in-map kill boxes, Tanki (x, y, z) -> Godot (x, z, -y) metres as the client turns them into AABBs
        // (PlayerTank.set_map_kill_zones): the Godot min corner takes the Tanki max y, the max corner the min y.
        var killBoxes = data.KillBoxes
            .Select(b => new KillBoxDefinition(
                new Vector3Dto(Metres(b.Min.X), Metres(b.Min.Z), Metres(-b.Max.Y)),
                new Vector3Dto(Metres(b.Max.X), Metres(b.Max.Z), Metres(-b.Min.Y))))
            .ToArray();

        return new ObjectiveMapDefinition(
            id,
            data.FlagRed is { } red ? ToGodot(red) : null,
            data.FlagBlue is { } blue ? ToGodot(blue) : null,
            points,
            Metres(lower),
            killBoxes);
    }

    /// <summary>A, B, … Z, AA, AB, … (spreadsheet columns) for the 0-based <paramref name="index"/>.</summary>
    private static string Letters(int index)
    {
        var text = new StringBuilder();
        for (var n = index + 1; n > 0; n = (n - 1) / 26) text.Insert(0, (char)('A' + (n - 1) % 26));
        return text.ToString();
    }

    /// <summary>
    /// Rule 12: one <c>&lt;bonus-region&gt;</c>. The box is converted corner by corner and then sorted per axis, so it stays
    /// min ≤ max whatever the order of the two Tanki corners and the sign flip of Y; the release point is the box's XY centre
    /// <see cref="GoldReleaseAboveTopMetres"/> above its top.
    /// </summary>
    private static BonusRegionDefinition ToRegion(BonusXml bonus, int index)
    {
        var a = ToGodot(bonus.Min);
        var b = ToGodot(bonus.Max);
        var min = new Vector3Dto(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Min(a.Z, b.Z));
        var max = new Vector3Dto(Math.Max(a.X, b.X), Math.Max(a.Y, b.Y), Math.Max(a.Z, b.Z));
        var release = new Vector3Dto(Math.Round((min.X + max.X) / 2.0, 5) + 0.0, Math.Round(max.Y + GoldReleaseAboveTopMetres, 5), Math.Round((min.Z + max.Z) / 2.0, 5) + 0.0);
        return new BonusRegionDefinition(index, [.. bonus.Types.Select(BonusTypeOf)], [.. bonus.Modes.Select(BattleModeOf)], min, max, release,
            string.IsNullOrWhiteSpace(bonus.Name) ? null : bonus.Name.Trim());
    }

    /// <summary>The original Tanki spelling of a bonus type as the name this server uses; a server spelling passes through, anything else is kept lower case.</summary>
    private static string BonusTypeOf(string type)
    {
        var lower = type.Trim().ToLowerInvariant();
        return lower switch
        {
            "medkit" => BonusKinds.Health,
            "armorup" => BonusKinds.DoubleArmor,
            "damageup" => BonusKinds.DoubleDamage,
            "nitro" => BonusKinds.Nitro,
            "crystal_100" or "crystal_500" => BonusKinds.Gold,
            "crystal" => BonusKinds.Crystal,
            _ => lower,
        };
    }

    /// <summary>A <c>&lt;game-mode&gt;</c> as the upper-case name <see cref="BonusRegionDefinition.UsedIn"/> compares with; an unknown one is kept upper case.</summary>
    private static string BattleModeOf(string mode)
    {
        var lower = mode.Trim().ToLowerInvariant();
        return lower switch
        {
            "dm" => nameof(BattleMode.DM),
            "tdm" => nameof(BattleMode.TDM),
            "ctf" => nameof(BattleMode.CTF),
            "dom" or "cp" => nameof(BattleMode.CP),
            _ => lower.ToUpperInvariant(),
        };
    }

    // ── the XML ────────────────────────────────────────────────────────────────────────────────────────────────────────

    private enum SpawnKind { Dm, Red, Blue }

    private readonly record struct SpawnXml(SpawnKind Kind, double Yaw, Vector3Dto Position);

    private readonly record struct KeypointXml(string? Name, Vector3Dto Position);

    private readonly record struct BonusXml(List<string> Types, List<string> Modes, Vector3Dto Min, Vector3Dto Max, string? Name = null);

    /// <summary>What the registry keeps of one map file.</summary>
    private sealed class MapXml
    {
        public string? Name;
        public string? Theme;
        public string? Night;
        public int? MaxPlayers;
        public int? MinRank;
        public int? MaxRank;
        public double? LowerDeathZone;
        public int Props;
        public int WinterProps;
        public readonly List<SpawnXml> Spawns = [];
        public Vector3Dto? FlagRed;
        public Vector3Dto? FlagBlue;
        public readonly List<KeypointXml> Keypoints = [];
        public readonly List<BonusXml> Bonuses = [];
        /// <summary>The <c>&lt;special-box&gt;</c> kill boxes the client keeps, Tanki units (<see cref="ReadSpecialBox"/>).</summary>
        public readonly List<(Vector3Dto Min, Vector3Dto Max)> KillBoxes = [];

        /// <summary>The lowest point of the collision geometry, Tanki units; +∞ while there is none.</summary>
        public double LowestCollision = double.PositiveInfinity;
    }

    private static MapXml Read(MapSource source)
    {
        var path = source.Path;
        try
        {
            using var text = source.Open();
            var settings = new XmlReaderSettings
            {
                DtdProcessing = DtdProcessing.Ignore,
                XmlResolver = null,
                IgnoreWhitespace = true,
                IgnoreComments = true,
                IgnoreProcessingInstructions = true,
                CloseInput = false,
            };
            using var xml = XmlReader.Create(text, settings);
            if (xml.MoveToContent() != XmlNodeType.Element || xml.LocalName != "map")
                throw new InvalidOperationException($"Map file '{path}' has no <map> root element.");

            var data = new MapXml();
            Children(xml, section => ReadSection(section, data, path));
            // Read to the end so that anything wrong after the root (a second root, stray text) is found too.
            while (xml.Read())
            {
            }

            return data;
        }
        catch (XmlException ex)
        {
            throw new InvalidOperationException($"Map file '{path}' is not well-formed XML: {ex.Message}", ex);
        }
    }

    /// <summary>One direct child of <c>&lt;map&gt;</c>; consumes it.</summary>
    private static void ReadSection(XmlReader xml, MapXml data, string path)
    {
        switch (xml.LocalName)
        {
            case "map-settings":
                data.Name = xml.GetAttribute("name") ?? data.Name;
                data.Theme = xml.GetAttribute("theme") ?? data.Theme;
                data.Night = xml.GetAttribute("night") ?? data.Night;
                data.LowerDeathZone = Number(xml.GetAttribute("lower-death-zone"), "lower-death-zone", path) ?? data.LowerDeathZone;
                data.MaxPlayers = Integer(xml.GetAttribute("max-players"), "max-players", path) ?? data.MaxPlayers;
                data.MinRank = Integer(xml.GetAttribute("min-rank"), "min-rank", path) ?? data.MinRank;
                data.MaxRank = Integer(xml.GetAttribute("max-rank"), "max-rank", path) ?? data.MaxRank;
                xml.Skip();
                break;

            case "static-geometry":
                // Only counted: the props are the client's. Each <prop> is skipped whole, never built.
                Children(xml, prop =>
                {
                    if (prop.LocalName == "prop")
                    {
                        data.Props++;
                        if (prop.GetAttribute("library-name") is { } library && library.EndsWith(" Winter", StringComparison.OrdinalIgnoreCase))
                            data.WinterProps++;
                    }

                    prop.Skip();
                });
                break;

            case "collision-geometry":
                Children(xml, shape => ReadCollisionShape(shape, data, path));
                break;

            case "spawn-points":
                Children(xml, spawn =>
                {
                    if (spawn.LocalName == "spawn-point") data.Spawns.Add(ReadSpawn(spawn, path));
                    else spawn.Skip();
                });
                break;

            case "bonus-regions":
                Children(xml, region =>
                {
                    if (region.LocalName == "bonus-region") data.Bonuses.Add(ReadBonusRegion(region, data.Bonuses.Count, path));
                    else region.Skip();
                });
                break;

            case "ctf-flags":
                // The coordinates are direct children of <flag-red> / <flag-blue> (no <position> wrapper here).
                Children(xml, flag =>
                {
                    switch (flag.LocalName)
                    {
                        case "flag-red": data.FlagRed = ReadVector(flag, "flag-red", path); break;
                        case "flag-blue": data.FlagBlue = ReadVector(flag, "flag-blue", path); break;
                        default: flag.Skip(); break;
                    }
                });
                break;

            case "dom-keypoints":
                Children(xml, keypoint =>
                {
                    if (keypoint.LocalName == "dom-keypoint") data.Keypoints.Add(ReadKeypoint(keypoint, data.Keypoints.Count, path));
                    else keypoint.Skip();
                });
                break;

            case "special-geometry":
                // The in-map kill boxes, read as the client reads them (ReadSpecialBox).
                Children(xml, box =>
                {
                    if (box.LocalName == "special-box") ReadSpecialBox(box, data);
                    else box.Skip();
                });
                break;

            default:
                xml.Skip();
                break;
        }
    }

    private static SpawnXml ReadSpawn(XmlReader xml, string path)
    {
        // The original server read any type other than red / blue as a deathmatch point.
        var kind = xml.GetAttribute("type") switch { "red" => SpawnKind.Red, "blue" => SpawnKind.Blue, _ => SpawnKind.Dm };
        Vector3Dto? position = null;
        var yaw = 0.0;
        Children(xml, child =>
        {
            switch (child.LocalName)
            {
                case "position": position = ReadVector(child, "spawn-point position", path); break;
                case "rotation": yaw = ReadRotationZ(child, path); break;
                default: child.Skip(); break;
            }
        });
        return new SpawnXml(kind, yaw, position ?? throw new InvalidOperationException($"Map file '{path}': a spawn-point has no position."));
    }

    private static KeypointXml ReadKeypoint(XmlReader xml, int index, string path)
    {
        var name = xml.GetAttribute("name");
        Vector3Dto? position = null;
        Children(xml, child =>
        {
            if (child.LocalName == "position") position = ReadVector(child, "dom-keypoint position", path);
            else child.Skip();
        });
        return new KeypointXml(name, position ?? throw new InvalidOperationException($"Map file '{path}': dom-keypoint {index} has no position."));
    }

    private static BonusXml ReadBonusRegion(XmlReader xml, int index, string path)
    {
        List<string> types = [], modes = [];
        Vector3Dto? min = null, max = null;
        // The crystal zones (owner request of 2026-11-04): regions that share a name are one zone (GoldBoxService crystal clock).
        var name = xml.GetAttribute("name");
        Children(xml, child =>
        {
            switch (child.LocalName)
            {
                case "min": min = ReadVector(child, "bonus-region min", path); break;
                case "max": max = ReadVector(child, "bonus-region max", path); break;
                case "bonus-type": types.Add(child.ReadElementContentAsString()); break;
                case "game-mode": modes.Add(child.ReadElementContentAsString()); break;
                default: child.Skip(); break;
            }
        });
        return new BonusXml(types, modes,
            min ?? throw new InvalidOperationException($"Map file '{path}': bonus-region {index} has no min."),
            max ?? throw new InvalidOperationException($"Map file '{path}': bonus-region {index} has no max."), name);
    }

    /// <summary>
    /// One <c>&lt;special-box&gt;</c> of <c>&lt;special-geometry&gt;</c>, kept as a kill box exactly when the client keeps it
    /// (client/game/scenes/battle/map/map_xml_reader.gd <c>_close_record</c>): the action lower-cased is <c>kill</c>, the six bounds
    /// <c>minX</c> … <c>maxZ</c> are finite numbers and every max is above its min. Anything else is dropped without an error,
    /// as the client drops it, so a box neither side draws never refuses a map. Tanki units; consumes the element.
    /// </summary>
    private static void ReadSpecialBox(XmlReader xml, MapXml data)
    {
        var bounds = new Dictionary<string, double>(StringComparer.Ordinal);
        string? action = null;
        Children(xml, child =>
        {
            // Read the name first: ReadElementContentAsString moves the reader on to the next element.
            var name = child.LocalName;
            switch (name)
            {
                case "minX" or "minY" or "minZ" or "maxX" or "maxY" or "maxZ":
                    if (double.TryParse(child.ReadElementContentAsString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var value)
                        && double.IsFinite(value))
                    {
                        bounds[name] = value;
                    }
                    break;
                case "action": action = child.ReadElementContentAsString(); break;
                default: child.Skip(); break;
            }
        });

        if (action?.Trim().ToLowerInvariant() != "kill" || bounds.Count != 6) return;
        var min = new Vector3Dto(bounds["minX"], bounds["minY"], bounds["minZ"]);
        var max = new Vector3Dto(bounds["maxX"], bounds["maxY"], bounds["maxZ"]);
        if (max.X <= min.X || max.Y <= min.Y || max.Z <= min.Z) return;
        data.KillBoxes.Add((min, max));
    }

    /// <summary>One shape of <c>&lt;collision-geometry&gt;</c>: only its lowest point matters (rule 11, rotations ignored on purpose).</summary>
    private static void ReadCollisionShape(XmlReader xml, MapXml data, string path)
    {
        var shape = xml.LocalName;
        if (shape is not ("collision-plane" or "collision-box" or "collision-triangle"))
        {
            xml.Skip();
            return;
        }

        Vector3Dto? position = null, size = null;
        var vertexZ = double.PositiveInfinity;
        var vertices = 0;
        Children(xml, child =>
        {
            switch (child.LocalName)
            {
                case "position": position = ReadVector(child, shape + " position", path); break;
                case "size" when shape == "collision-box": size = ReadVector(child, "collision-box size", path); break;
                case "v0" or "v1" or "v2" when shape == "collision-triangle":
                    vertexZ = Math.Min(vertexZ, ReadVector(child, "collision-triangle vertex", path).Z);
                    vertices++;
                    break;
                default: child.Skip(); break;
            }
        });

        if (position is null) throw new InvalidOperationException($"Map file '{path}': a {shape} has no position.");
        double lowest;
        switch (shape)
        {
            case "collision-plane":
                lowest = position.Z;
                break;
            case "collision-box":
                if (size is null) throw new InvalidOperationException($"Map file '{path}': a collision-box has no size.");
                lowest = position.Z - 0.5 * Math.Max(size.X, Math.Max(size.Y, size.Z));
                break;
            default:
                if (vertices != 3) throw new InvalidOperationException($"Map file '{path}': a collision-triangle needs v0, v1 and v2.");
                lowest = position.Z + vertexZ;
                break;
        }

        if (lowest < data.LowestCollision) data.LowestCollision = lowest;
    }

    /// <summary>An element whose children <c>x</c>, <c>y</c> and <c>z</c> are all there; consumes it.</summary>
    private static Vector3Dto ReadVector(XmlReader xml, string what, string path)
    {
        double? x = null, y = null, z = null;
        Children(xml, child =>
        {
            switch (child.LocalName)
            {
                case "x": x = ReadNumber(child, what, path); break;
                case "y": y = ReadNumber(child, what, path); break;
                case "z": z = ReadNumber(child, what, path); break;
                default: child.Skip(); break;
            }
        });
        if (x is null || y is null || z is null)
            throw new InvalidOperationException($"Map file '{path}': {what} needs x, y and z.");
        return new Vector3Dto(x.Value, y.Value, z.Value);
    }

    /// <summary>A <c>&lt;rotation&gt;</c>'s <c>z</c> (0 when it has none); consumes the element.</summary>
    private static double ReadRotationZ(XmlReader xml, string path)
    {
        var z = 0.0;
        Children(xml, child =>
        {
            if (child.LocalName == "z") z = ReadNumber(child, "rotation z", path);
            else child.Skip();
        });
        return z;
    }

    private static double ReadNumber(XmlReader xml, string what, string path)
    {
        var text = xml.ReadElementContentAsString();
        return Number(text, what, path) ?? throw new InvalidOperationException($"Map file '{path}': {what} has an empty number.");
    }

    /// <summary>A finite number in the invariant culture, or null for a missing / empty value; throws for text that is not one.</summary>
    private static double? Number(string? text, string what, string path)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        if (!double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var value) || !double.IsFinite(value))
            throw new InvalidOperationException($"Map file '{path}': {what} '{text}' is not a number.");
        return value;
    }

    private static int? Integer(string? text, string what, string path)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        if (!int.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var value))
            throw new InvalidOperationException($"Map file '{path}': {what} '{text}' is not a whole number.");
        return value;
    }

    /// <summary>
    /// Calls <paramref name="visit"/> for each child element of the element the reader is on, then leaves the reader after that
    /// element's end tag. <paramref name="visit"/> must consume the child it is given (<c>Skip</c>, <c>ReadElementContentAsString</c>
    /// or another <see cref="Children"/>); anything that is not an element is skipped here.
    /// </summary>
    private static void Children(XmlReader xml, Action<XmlReader> visit)
    {
        if (xml.IsEmptyElement)
        {
            xml.Skip();
            return;
        }

        xml.Read();
        while (xml.NodeType != XmlNodeType.EndElement)
        {
            if (xml.NodeType == XmlNodeType.Element) visit(xml);
            else if (!xml.EOF) xml.Skip();
            else throw new XmlException("Unexpected end of file.");
        }

        xml.Read();
    }
}
