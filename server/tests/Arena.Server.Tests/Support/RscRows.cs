using System.Text.Json;
using System.Text.Json.Nodes;

namespace Arena.Server.Tests.Support;

/// <summary>
/// The rows the RSC part of the garage catalog is generated from: server/tools/rsc/rsc_items.json (M0..M3) with the owner's
/// 2026-10-25 progression merged over it the way generate_catalogs.js merges it — every modification re-gated to
/// <c>m4_progression.json</c>'s ranks and its derived M4 row appended. Both files are copied beside the tests by the csproj.
/// </summary>
internal static class RscRows
{
    /// <summary>server/tools/progression/m4_progression.json as written by derive_m4.js.</summary>
    public static readonly Lazy<JsonDocument> Progression = new(() =>
        JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Rsc", "m4_progression.json"))));

    /// <summary>rsc_items.json with the progression merged: <c>turrets|hulls.&lt;id&gt;.modifications[0..4]</c>.</summary>
    public static readonly Lazy<JsonDocument> Merged = new(() =>
    {
        var items = JsonNode.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Rsc", "rsc_items.json")))!;
        var progression = JsonNode.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Rsc", "m4_progression.json")))!["items"]!;
        foreach (var kind in new[] { "turrets", "hulls" })
        {
            foreach (var (id, item) in items[kind]!.AsObject())
            {
                var p = progression[id]!;
                var modifications = item!["modifications"]!.AsArray();
                for (var level = 0; level < modifications.Count; level++)
                {
                    modifications[level]!["rankId"] = p["ranks"]![level]!.GetValue<string>();
                }

                modifications.Add(p["m4"]!.DeepClone());
            }
        }

        return JsonDocument.Parse(items.ToJsonString());
    });

    /// <summary>
    /// One item's progression entry (<c>items.&lt;id&gt;</c>): ranks[5], prices[5], oldRanks[4], tier. A turret's ranks are the
    /// owner's table of 2026-11-05 (derive_m4.js OWNER_TURRET_RANKS); a hull's still follow the t / t+6 / t+12 / t+17 rule but only
    /// gate its generated M4 row, since the catalog publishes hull levels 0..30 (GarageCatalog.HullLevels.cs).
    /// </summary>
    public static JsonElement Of(string id) => Progression.Value.RootElement.GetProperty("items").GetProperty(id);

    /// <summary>The five rank ids M0..M4 of <paramref name="id"/>.</summary>
    public static string[] Ranks(string id) => [.. Of(id).GetProperty("ranks").EnumerateArray().Select(r => r.GetString()!)];

    /// <summary>The five prices M0..M4 of <paramref name="id"/>.</summary>
    public static int[] Prices(string id) => [.. Of(id).GetProperty("prices").EnumerateArray().Select(p => p.GetInt32())];

    /// <summary>
    /// The five generated rows M0..M4 of hull <paramref name="id"/> as GarageCatalog.Rsc.g.cs holds them (the private
    /// <c>GarageCatalog.RscHullRows</c>, read by reflection). Since 2026-11-05 a hull publishes levels 0..30 built from rows 0 and 4
    /// (GarageCatalog.HullLevels.cs), so the RSC M1..M3 rows are no longer on the catalog; this is where the tests still see them.
    /// <see cref="GeneratedHullRow.Stats"/> is the row in the published units (degrees for the angular stats), the way
    /// <c>GarageCatalog.RscHullModification</c> turns it into stats.
    /// </summary>
    public static IReadOnlyList<GeneratedHullRow> GeneratedHullRows(string id)
    {
        var method = typeof(Arena.Server.Garage.GarageCatalog).GetMethod(
            "RscHullRows", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Static)
            ?? throw new InvalidOperationException("GarageCatalog.RscHullRows is gone");
        var rows = (Array?)method.Invoke(null, [id]) ?? throw new InvalidOperationException($"no generated rows for hull '{id}'");
        var result = new List<GeneratedHullRow>(rows.Length);
        foreach (var row in rows)
        {
            T Get<T>(string name) => (T)row!.GetType().GetProperty(name)!.GetValue(row)!;
            const double degrees = 180.0 / Math.PI;
            var stats = new Dictionary<string, double>(StringComparer.Ordinal)
            {
                ["armor"] = Get<int>("MaxHealth"),
                ["speed"] = Get<double>("Speed"),
                ["acceleration"] = Get<double>("Acceleration"),
                ["reverseAcceleration"] = Get<double>("ReverseAcceleration"),
                ["sideAcceleration"] = Get<double>("SideAcceleration"),
                ["turnSpeed"] = Get<double>("TurnSpeed") * degrees,
                ["turnAcceleration"] = Get<double>("TurnAcceleration") * degrees,
                ["reverseTurnAcceleration"] = Get<double>("ReverseTurnAcceleration") * degrees,
                ["damping"] = Get<double>("Damping"),
                ["massKg"] = Get<double>("MassKg"),
            };
            result.Add(new GeneratedHullRow(Get<int>("Level"), Get<string>("RankId"), Get<int>("Price"), stats,
                Get<Arena.Contracts.Garage.GaragePropertyDto[]>("Table")));
        }

        return result;
    }
}

/// <summary>One generated hull row (see <see cref="RscRows.GeneratedHullRows"/>).</summary>
internal sealed record GeneratedHullRow(
    int Level, string RankId, int Price, IReadOnlyDictionary<string, double> Stats, Arena.Contracts.Garage.GaragePropertyDto[] Table);
