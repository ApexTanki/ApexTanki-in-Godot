using System.Text.Json;
using Arena.Server.Garage;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>One cell of the 2018 profile: parameter <paramref name="Key"/> of item <paramref name="Id"/> at <paramref name="Level"/> (0..4 = the file's columns M0, M1, M2, M3, M3+; the garage has the first four).</summary>
internal sealed record ProfileCell(string Kind, string Id, string Key, string Label, int Level, double? Value, string Status);

/// <summary>One published garage stat and the number the 2018 profile says it has at each level of the file.</summary>
internal sealed record ExpectedStat(string Stat, Func<int, double> At, double? AbsoluteTolerance = null);

/// <summary>
/// The evidence the 2018-10-15 balance is held against: <c>server/tools/balance/balance_2018/balance_2018_pre_oct16.json</c> (the
/// wiki's turret and hull pages as they stood the day before Patch 529, copied beside the tests by the csproj), read as data,
/// plus the unit conversions the catalog applies (GarageCatalog.cs): the vulcan's damage per second x its 0.25 s report.
/// Expected numbers are read here and never from <see cref="GarageCatalog"/>. The file still holds all twelve turrets and seven
/// hulls; since 2026-10-18 (D6, docs/RSC_PORT_SPEC.md) it governs hammer, vulcan and striker only (<see cref="TurretIds"/>,
/// <see cref="HullIds"/>): the nine RSC turrets and the seven hulls run on the RSC data again.
/// </summary>
internal static class Balance2018Profile
{
    public const string Turrets = "turrets";
    public const string Hulls = "hulls";

    /// <summary>The five columns of every row of the file: M0, M1, M2, M3 and the wiki's fully upgraded M3 (M3+), a column the garage does not have.</summary>
    public static readonly string[] LevelNames = ["M0", "M1", "M2", "M3", "M3+"];

    /// <summary>The turrets the profile governs (hammer, vulcan, striker; the RSC turrets left it on 2026-10-18, D6).</summary>
    public static readonly string[] TurretIds = ["hammer", "vulcan", "striker"];

    /// <summary>The hulls the profile governs: none since 2026-10-18 (D6), the seven hulls run on the RSC data again.</summary>
    public static readonly string[] HullIds = [];

    private static readonly Lazy<JsonElement> Root = new(() =>
        JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Balance", "balance_2018_pre_oct16.json"))).RootElement);

    public static JsonElement Document => Root.Value;

    private static JsonElement ParametersOf(string kind, string id) => Root.Value.GetProperty(kind).GetProperty(id).GetProperty("parameters");

    public static bool Has(string kind, string id, string key) => ParametersOf(kind, id).TryGetProperty(key, out _);

    /// <summary>The five values of a parameter, null where the profile has none.</summary>
    public static double?[] Cells(string kind, string id, string key)
        => [.. ParametersOf(kind, id).GetProperty(key).GetProperty("values").EnumerateArray()
            .Select(e => e.ValueKind == JsonValueKind.Null ? (double?)null : e.GetDouble())];

    /// <summary>The five values of a parameter; a null cell is an error (the caller needs a number).</summary>
    public static double[] Values(string kind, string id, string key)
        => [.. Cells(kind, id, key).Select((v, level) => v ?? throw new InvalidOperationException($"{kind}/{id}/{key} has no value at {LevelNames[level]}"))];

    /// <summary>Every cell of every parameter of every turret and hull.</summary>
    public static IEnumerable<ProfileCell> AllCells()
    {
        foreach (var kind in new[] { Turrets, Hulls })
        {
            foreach (var item in Root.Value.GetProperty(kind).EnumerateObject())
            {
                foreach (var parameter in item.Value.GetProperty("parameters").EnumerateObject())
                {
                    var label = parameter.Value.GetProperty("label").GetString()!;
                    var values = parameter.Value.GetProperty("values").EnumerateArray().ToArray();
                    var statuses = parameter.Value.GetProperty("status").EnumerateArray().ToArray();
                    for (var level = 0; level < values.Length; level++)
                    {
                        double? value = values[level].ValueKind == JsonValueKind.Null ? null : values[level].GetDouble();
                        yield return new ProfileCell(kind, item.Name, parameter.Name, label, level, value, statuses[level].GetString()!);
                    }
                }
            }
        }
    }

    /// <summary>The garage row of a level: M0..M3 are the item's four modifications.</summary>
    public static GarageModification At(GarageCatalogItem item, int level) => item.Modifications[level];

    public static GarageCatalogItem Item(GarageCatalog catalog, string id)
    {
        Assert.True(catalog.TryGet(id, out var item), id);
        return item;
    }

    /// <summary><c>|actual - expected|</c> within float noise (1e-6 relative, at least 1e-6), or <paramref name="absolute"/> when given.</summary>
    public static void AssertClose(double actual, double expected, string where, double? absolute = null)
    {
        var tolerance = absolute ?? (1e-6 * Math.Max(1.0, Math.Abs(expected)));
        Assert.True(Math.Abs(actual - expected) <= tolerance, $"{where}: the catalog has {actual}, the profile says {expected}");
    }

    // ── what each published stat is, per item ────────────────────────────────────

    /// <summary>The garage stats of a turret the profile governs and the profile rows they come from, per level of the file.</summary>
    public static IReadOnlyList<ExpectedStat> TurretStats(string id)
    {
        ExpectedStat Row(string stat, string key, double factor = 1.0)
        {
            var values = Values(Turrets, id, key);
            return new ExpectedStat(stat, level => values[level] * factor);
        }

        // Both rotation numbers are in degrees on the wire (rad/s in the code, converted once).
        List<ExpectedStat> stats = [Row("turnSpeed", "rotation_speed_deg_sec"), Row("turnAcceleration", "rotation_acceleration_deg_sec2")];

        stats.AddRange(id switch
        {
            "hammer" => new[]
            {
                // "Damage per shot" is the whole nine-pellet shot; the gate is the reload between shots.
                Row("damageMin", "damage_per_shot_hp"), Row("damageMax", "damage_per_shot_hp"),
                Row("reloadSeconds", "reload_between_shots_sec"), Row("impact", "impact_force"), Row("range", "range_of_min_damage_m"),
            },
            "vulcan" => new[]
            {
                // The vulcan reports damage every 250 ms: the roll is the wiki's damage per second x 0.25 s. The garage's reload is a
                // fixed 1 s the page has no row for (vulcan.cfg's reloadMsec, never used by the held weapon).
                Row("damageMin", "damage_hp_sec", 0.25), Row("damageMax", "damage_hp_sec", 0.25),
                new ExpectedStat("reloadSeconds", _ => 1.0), Row("impact", "impact_force"), Row("range", "range_of_min_damage_m"),
                // Display only: the damage per second and the overheat time the 2018 garage listed as its reload.
                Row("dps", "damage_hp_sec"), Row("reloadDisplay", "overheat_resistance_sec"),
            },
            "striker" => new[]
            {
                // The roll of ONE rocket; the "range" is the laser's reach.
                Row("damageMin", "min_damage_hp"), Row("damageMax", "max_damage_hp"), Row("reloadSeconds", "reload_time_sec"),
                Row("impact", "impact_force"), Row("range", "range_m"),
                Row("shellSpeed", "max_projectile_speed_m_sec"),
            },
            _ => throw new ArgumentOutOfRangeException(nameof(id), id, null),
        });

        return stats;
    }
}

/// <summary>
/// The 2018-10-15 balance (the day before Patch 529) beyond the stat tables, for the items it governs since 2026-10-18 (D6): the
/// striker's splash curve. Every expected value is typed here with the wiki parameter it is; none is read from the catalog.
/// <see cref="WikiBalanceTests"/> holds every other number of hammer, vulcan and striker to <see cref="Balance2018Profile"/>
/// (<c>server/tools/balance/balance_2018/balance_2018_pre_oct16.json</c>).
/// </summary>
public sealed class Balance2018Tests
{
    private static readonly GarageCatalog Catalog = new();

    // ── the splash curve of the striker (Update 518) ─────────────────────────────

    /// <summary>
    /// Update 518 (2018-07-20) gave the splash a middle point: 100 % inside 1 m, 90 % at 5 m, 25 % at the outer radius (the
    /// striker's 8 m, the page's "radius of min splash damage"), and the rule it replaces: a splash without a middle point is the
    /// RSC line from 100 % at the first radius to the minimum at the outer one (the thunder's again since 2026-10-18, D6).
    /// </summary>
    [Fact]
    public void StrikerSplashCurve_IsTheSameShapeToItsEightMetres_AndWithoutAMiddlePointItIsTheRscLine()
    {
        var splash = Balance2018Profile.Item(Catalog, "striker").Modifications[0].Mechanics!.Splash!;
        Assert.Equal((1.0, 8.0, 25.0, 5.0, 90.0), (splash.MaxDamageRadiusM, splash.RadiusM, splash.MinPercent, splash.AvgRadiusM, splash.AvgPercent));
        Assert.Equal(1.0, splash.Falloff(0.5), 9);
        Assert.Equal(0.95, splash.Falloff(3.0), 9);
        Assert.Equal(0.9, splash.Falloff(5.0), 9);
        Assert.Equal(0.575, splash.Falloff(6.5), 9);   // 0.25 + (8 - 6.5) / (8 - 5) x (0.9 - 0.25)
        Assert.Equal(0.25, splash.Falloff(8.0), 9);
        Assert.Equal(0.0, splash.Falloff(8.1));

        // RSC's own line (no middle point): 25 % at 12 m, 100 % at 1 m, straight between (at 5 m: 0.25 + 7/11 x 0.75).
        var rsc = new TurretSplash(1.0, 12.0, 25.0, 2.0);
        Assert.Equal(1.0, rsc.Falloff(0.5), 9);
        Assert.Equal(0.25 + (7.0 / 11.0 * 0.75), rsc.Falloff(5.0), 9);
        Assert.Equal(0.25, rsc.Falloff(12.0), 9);
        Assert.Equal(0.0, rsc.Falloff(12.1));
    }
}
