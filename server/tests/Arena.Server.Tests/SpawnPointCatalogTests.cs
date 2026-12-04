using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The server-picked spawn points (docs/BATTLE_LIFECYCLE.md "Respawn"): FlashTanki's <c>BattleTank.updateSpawnPosition</c>
/// (candidates = <c>point.mode == null || point.mode == battle mode</c> and <c>point.team == null || point.team == player's team</c>,
/// one picked at random) over the points of the embedded map XML files (<c>server/maps</c>).
/// </summary>
public sealed class SpawnPointCatalogTests
{
    // One point of every tag combination the JSON uses, each at its own x so a pick can be named.
    private static readonly SpawnPoint Plain = new(new Vector3Dto(0, 0, 0), 0.0);
    private static readonly SpawnPoint RedOnly = new(new Vector3Dto(1, 0, 0), 0.1, Team: Team.Red);
    private static readonly SpawnPoint BlueOnly = new(new Vector3Dto(2, 0, 0), 0.2, Team: Team.Blue);
    private static readonly SpawnPoint DmOnly = new(new Vector3Dto(3, 0, 0), 0.3, Mode: BattleMode.DM);
    private static readonly SpawnPoint CpAny = new(new Vector3Dto(4, 0, 0), 0.4, Mode: BattleMode.CP, PointId: "A");
    private static readonly SpawnPoint CpRed = new(new Vector3Dto(5, 0, 0), 0.5, BattleMode.CP, Team.Red);
    private static readonly SpawnPoint CpBlue = new(new Vector3Dto(6, 0, 0), 0.6, BattleMode.CP, Team.Blue);
    private static readonly MapSpawnDefinition Mixed = new("map", [Plain, RedOnly, BlueOnly, DmOnly, CpAny, CpRed, CpBlue]);

    [Fact]
    public void Deathmatch_NeverGetsACpOrTeamTaggedPoint()
    {
        // team null, mode DM: only points with no team tag whose mode tag is empty or DM.
        Assert.Equal(new[] { Plain, DmOnly }, SpawnPointCatalog.Candidates(Mixed, BattleMode.DM, null));
        var catalog = new SpawnPointCatalog([Mixed]);
        var random = new Random(3);
        for (var i = 0; i < 100; i++) Assert.Contains(catalog.Choose("map", BattleMode.DM, null, random), new[] { Plain, DmOnly });
    }

    [Theory]
    [InlineData(BattleMode.TDM)]
    [InlineData(BattleMode.CTF)]
    public void TeamDeathmatchAndCtf_GetTheirTeamsPointsThatHaveNoModeTag(BattleMode mode)
    {
        // The JSON only tags DM and CP, so neither battle mode ever equals a mode tag.
        Assert.Equal(new[] { Plain, RedOnly }, SpawnPointCatalog.Candidates(Mixed, mode, Team.Red));
        Assert.Equal(new[] { Plain, BlueOnly }, SpawnPointCatalog.Candidates(Mixed, mode, Team.Blue));
    }

    [Fact]
    public void ControlPoints_GetCpTaggedAndUntaggedPointsOfTheirTeam()
    {
        Assert.Equal(new[] { Plain, RedOnly, CpAny, CpRed }, SpawnPointCatalog.Candidates(Mixed, BattleMode.CP, Team.Red));
        Assert.Equal(new[] { Plain, BlueOnly, CpAny, CpBlue }, SpawnPointCatalog.Candidates(Mixed, BattleMode.CP, Team.Blue));
    }

    [Fact]
    public void Choose_FallsBackToEveryPointOfTheMap_WhenNothingQualifies_AndIsNullForAnUnknownMap()
    {
        // Only a blue, CP-tagged point: a red deathmatch tank has no candidate. FlashTanki throws; the port picks any point.
        var catalog = new SpawnPointCatalog([new MapSpawnDefinition("map", [CpBlue])]);
        Assert.Empty(SpawnPointCatalog.Candidates(catalog.Find("map")!, BattleMode.DM, Team.Red));
        Assert.Equal(CpBlue, catalog.Choose("map", BattleMode.DM, Team.Red, new Random(1)));
        Assert.Null(catalog.Choose("elsewhere", BattleMode.DM, Team.Red, new Random(1)));
        Assert.Null(catalog.Choose(null, BattleMode.DM, null, new Random(1)));
    }

    [Fact]
    public void Choose_IsUniformOverTheCandidates()
    {
        var points = Enumerable.Range(0, 4).Select(i => new SpawnPoint(new Vector3Dto(i, 0, 0), 0)).ToArray();
        var catalog = new SpawnPointCatalog([new MapSpawnDefinition("map", [.. points, DmOnly, BlueOnly])]);
        var random = new Random(12345);
        var seen = new HashSet<double>();
        for (var i = 0; i < 400; i++) seen.Add(catalog.Choose("map", BattleMode.TDM, Team.Red, random)!.Position.X);
        Assert.Equal(new HashSet<double> { 0, 1, 2, 3 }, seen);
    }

    [Fact]
    public void InvalidEntries_AreRefusedAtLoad()
    {
        Assert.Throws<InvalidOperationException>(() => new SpawnPointCatalog([new MapSpawnDefinition("map", [])]));
        Assert.Throws<InvalidOperationException>(() => new SpawnPointCatalog(
            [new MapSpawnDefinition("map", [new SpawnPoint(new Vector3Dto(double.NaN, 0, 0), 0)])]));
        Assert.Throws<InvalidOperationException>(() => new SpawnPointCatalog(
            [new MapSpawnDefinition("map", [Plain]), new MapSpawnDefinition("map", [Plain])]));
    }

    [Fact]
    public void TheShippedCatalog_CoversEveryMapOfTheMapCatalog_WithEveryXmlPoint()
    {
        var spawns = new SpawnPointCatalog();
        var maps = new MapCatalog();
        Assert.NotEmpty(maps.All);
        Assert.Equal(maps.All.Length, spawns.MapIds.Count);
        foreach (var map in maps.All)
        {
            var entry = spawns.Find(map.Id);
            Assert.True(entry is not null, $"{map.Id} has no spawn points");
            var raw = MapXmlDisk.Document(map.MapFile).Root!.Element("spawn-points")?.Elements("spawn-point").ToArray() ?? [];
            Assert.Equal(raw.Length, entry!.Points.Count);
            for (var i = 0; i < raw.Length; i++)
            {
                var (x, y, z) = MapXmlDisk.Godot(raw[i].Element("position")!);
                var point = entry.Points[i];
                Assert.True(Math.Abs(point.Position.X - x) < 1e-5 && Math.Abs(point.Position.Y - y) < 1e-5 && Math.Abs(point.Position.Z - z) < 1e-5,
                    $"{map.Id} spawn {i}: {point.Position} is not {(x, y, z)}");
                Assert.Equal(double.Parse((string?)raw[i].Element("rotation")?.Element("z") ?? "0", System.Globalization.CultureInfo.InvariantCulture), point.Yaw);
                // type="red" / "blue": a team's point with no mode tag; anything else (dm): a deathmatch point with no team.
                var type = (string?)raw[i].Attribute("type");
                BattleMode? expectedMode = type is "red" or "blue" ? null : BattleMode.DM;
                Team? expectedTeam = type switch { "red" => Team.Red, "blue" => Team.Blue, _ => null };
                Assert.Equal(expectedMode, point.Mode);
                Assert.Equal(expectedTeam, point.Team);
                Assert.Null(point.PointId);
            }
        }
    }

    [Fact]
    public void TheShippedCatalog_SelectionMatchesTheFilterOnTheRawXml_ForEveryMapModeAndTeam()
    {
        var spawns = new SpawnPointCatalog();
        foreach (var map in new MapCatalog().All)
        {
            var raw = MapXmlDisk.Document(map.MapFile).Root!.Element("spawn-points")?.Elements("spawn-point").ToArray() ?? [];
            var entry = spawns.Find(map.Id)!;
            foreach (var mode in map.Modes)
            {
                foreach (var team in mode == BattleMode.DM ? new Team?[] { null } : new Team?[] { Team.Red, Team.Blue })
                {
                    var expected = raw.Count(p =>
                    {
                        var type = (string?)p.Attribute("type");
                        BattleMode? modeTag = type is "red" or "blue" ? null : BattleMode.DM;
                        Team? teamTag = type switch { "red" => Team.Red, "blue" => Team.Blue, _ => null };
                        return (modeTag is null || modeTag == mode) && (teamTag is null || teamTag == team);
                    });
                    var candidates = SpawnPointCatalog.Candidates(entry, mode, team);
                    Assert.Equal(expected, candidates.Count);
                    // The mode is only offered when the data has a candidate for it (MapRegistry rule 6): the fallback to the
                    // whole map never runs for an offered mode.
                    Assert.True(candidates.Count > 0, $"{map.Id} {mode} {team}: no spawn point qualifies");
                }
            }
        }
    }

    [Fact]
    public void GaradokiSummer_HasTheMeasuredCandidateCounts()
    {
        // server/maps/Garadoki/map_garadoki.xml: 160 points, 103 type="dm", 14 "red", 43 "blue", counted from the XML.
        var entry = new SpawnPointCatalog().Find("garadoki_summer")!;
        Assert.Equal(160, entry.Points.Count);
        Assert.Equal(103, SpawnPointCatalog.Candidates(entry, BattleMode.DM, null).Count);
        Assert.Equal(14, SpawnPointCatalog.Candidates(entry, BattleMode.TDM, Team.Red).Count);
        Assert.Equal(43, SpawnPointCatalog.Candidates(entry, BattleMode.TDM, Team.Blue).Count);
        Assert.Equal(14, SpawnPointCatalog.Candidates(entry, BattleMode.CTF, Team.Red).Count);
        Assert.Equal(43, SpawnPointCatalog.Candidates(entry, BattleMode.CP, Team.Blue).Count);
        // The first point of the file: dm, <z>37.612</z>, <x>-5750.000</x><y>-5750.000</y><z>0.000</z>, in Godot metres (x, z, -y).
        Assert.Equal(new SpawnPoint(new Vector3Dto(-57.5, 0, 57.5), 37.612, BattleMode.DM), entry.Points[0]);
    }
}
