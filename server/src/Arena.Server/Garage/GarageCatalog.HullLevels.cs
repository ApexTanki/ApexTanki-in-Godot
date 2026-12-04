using System.Collections.Immutable;
using Arena.Contracts.Garage;
using Arena.Server.Players;

namespace Arena.Server.Garage;

/// <summary>
/// Hull levels (owner rebalance of 2026-11-05, "all hulls should have levels instead of m0 - m4"): every hull has the levels
/// 0..30 in place of M0..M4, published as its <c>modifications</c> (level n = <c>modifications[n]</c>), so buying, upgrading,
/// kits, bots and combat keep working on "the modification index" unchanged.
/// <list type="bullet">
/// <item>Rank: level n is gated at rank n of docs/RANKS.md §1 (0-based): level 0, the purchase, at Recruit (every hull is
/// bought from Recruit), level 1 at Private … level 30 at Legend.</item>
/// <item>Stats: each one runs in a straight line from the hull's M0 row (level 0) to its M4 row (level 30); the RSC M1..M3 rows
/// are no longer published for hulls. The garage table (<see cref="GarageModification.Properties"/>) follows the same line.</item>
/// <item>Price: <see cref="HullLevelPrices"/>, the same for every hull: the purchase costs 1 000 and the 31 prices add up to
/// 1 000 000, each step 18.3 % dearer than the one before (rounded to 100, the last step taking the rounding).</item>
/// <item>Art: one model for every level, the hull's M3 art (the client's choice; nothing here).</item>
/// </list>
/// </summary>
public sealed partial class GarageCatalog
{
    /// <summary>The top hull level.</summary>
    public const int HullMaxLevel = 30;

    /// <summary>
    /// What reaching each hull level costs (index = level; [0] is the purchase). Geometric from 1 000 with ratio 1.183254, so that
    /// the sum is exactly 1 000 000 (owner: "the price starts at 1000 and ends at 1 million, in total").
    /// </summary>
    public static ImmutableArray<int> HullLevelPrices => HullPriceTable.Prices;

    /// <summary>Holds the table in its own type, so it exists before the catalog's static items are built (another partial file).</summary>
    private static class HullPriceTable
    {
        internal static readonly ImmutableArray<int> Prices =
        [
            1_000, 1_200, 1_400, 1_700, 2_000, 2_300, 2_700, 3_200, 3_800, 4_500,
            5_400, 6_400, 7_500, 8_900, 10_500, 12_500, 14_800, 17_500, 20_700, 24_500,
            28_900, 34_200, 40_500, 48_000, 56_700, 67_100, 79_400, 94_000, 111_200, 131_600,
            155_900,
        ];
    }

    /// <summary>
    /// The hull level a stored M0..M4 modification of before 2026-11-05 becomes: M_k → round(7.5 k), so M0 = 0, M1 = 8,
    /// M2 = 15, M3 = 23, M4 = 30 (the levels at the same fraction of the M0 → M4 line). Used by the one-time database migration
    /// and the kit table.
    /// </summary>
    public static int HullLevelOfOldModification(int modification)
        => (int)Math.Round(Math.Clamp(modification, 0, 4) * HullMaxLevel / 4.0, MidpointRounding.AwayFromZero);

    /// <summary>The 31 levels of a hull built from its generated M0 and M4 rows (<see cref="RscHullModification"/>).</summary>
    private static ImmutableArray<GarageModification> HullLevels(string id, RscHullRow m0, RscHullRow m4)
    {
        if (HullLevelPrices.Length != HullMaxLevel + 1 || HullLevelPrices.Sum() != 1_000_000)
        {
            throw new InvalidOperationException("HullLevelPrices must hold 31 prices adding up to 1 000 000");
        }

        if (Progression.RankIds.Count != HullMaxLevel + 1)
        {
            throw new InvalidOperationException($"hull '{id}': {Progression.RankIds.Count} ranks for {HullMaxLevel + 1} levels");
        }

        var first = RscHullModification(0, m0);
        var last = RscHullModification(HullMaxLevel, m4);
        var levels = ImmutableArray.CreateBuilder<GarageModification>(HullMaxLevel + 1);
        for (var level = 0; level <= HullMaxLevel; level++)
        {
            var t = (double)level / HullMaxLevel;
            var stats = new Dictionary<string, double>(first.Stats.Count, StringComparer.Ordinal);
            foreach (var (key, from) in first.Stats)
            {
                var value = Lerp(from, last.Stats[key], t);
                // Armor is whole hit points, like every RSC maxHealth; the physics keep 4 decimals.
                stats[key] = key == "armor" ? Math.Round(value, MidpointRounding.AwayFromZero) : Math.Round(value, 4);
            }

            levels.Add(new GarageModification(
                level,
                HullLevelPrices[level],
                Progression.RankIds[level],
                new System.Collections.ObjectModel.ReadOnlyDictionary<string, double>(stats),
                Properties: LerpTable(first.Properties, last.Properties, t)));
        }

        return levels.MoveToImmutable();
    }

    private static double Lerp(double from, double to, double t) => from + ((to - from) * t);

    /// <summary>The garage table at <paramref name="t"/> of the way from M0's to M4's, each cell rounded like its two ends.</summary>
    private static GaragePropertyDto[]? LerpTable(IReadOnlyList<GaragePropertyDto>? from, IReadOnlyList<GaragePropertyDto>? to, double t)
    {
        if (from is null || to is null)
        {
            return null;
        }

        var cells = new GaragePropertyDto[from.Count];
        for (var i = 0; i < from.Count; i++)
        {
            var a = from[i];
            var b = to.FirstOrDefault(c => c.Property == a.Property) ?? a;
            // The ends' own decimals, and more (up to 2) when one level's step would not show at them: speed 10.0 → 12.4 grows
            // 0.08 a level, so its levels read 10.08, 10.16 … where the ends read 10 and 12.4.
            var digits = Math.Max(Math.Max(Decimals(a.Value), Decimals(b.Value)), StepDecimals(Math.Abs(b.Value - a.Value) / HullMaxLevel));
            double? upper = a.To is { } aTo && b.To is { } bTo
                ? Math.Round(Lerp(aTo, bTo, t), Math.Max(Decimals(aTo), Decimals(bTo)), MidpointRounding.AwayFromZero)
                : a.To;
            cells[i] = new GaragePropertyDto(a.Property, Math.Round(Lerp(a.Value, b.Value, t), digits, MidpointRounding.AwayFromZero), upper);
        }

        return cells;
    }

    /// <summary>The decimals (at most 2) at which a step of <paramref name="step"/> is at least one unit of the last digit.</summary>
    private static int StepDecimals(double step)
    {
        if (step <= 0)
        {
            return 0;
        }

        for (var digits = 0; digits < 2; digits++)
        {
            if (step >= Math.Pow(10, -digits))
            {
                return digits;
            }
        }

        return 2;
    }

    /// <summary>How many decimals a table value is shown with (at most 2).</summary>
    private static int Decimals(double value)
    {
        for (var digits = 0; digits < 2; digits++)
        {
            if (Math.Abs(value - Math.Round(value, digits)) < 1e-9)
            {
                return digits;
            }
        }

        return 2;
    }
}
