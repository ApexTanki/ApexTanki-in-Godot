using Arena.Contracts.Players;

namespace Arena.Server.Players;

/// <summary>
/// Rank rules (docs/RANKS.md §1–§2). Rank is derived from the stored <b>total xp</b>: 31 thresholds, and Legend is the
/// top rank — there is no Legend 2, Legend 3, …; xp past the Legend threshold only adds to the total. Pure and
/// side-effect free.
/// </summary>
public static class Progression
{
    public const int StartingTotalXp = 0;
    /// <summary>Placeholder so the garage is usable from the first login (GARAGE_SPEC.md → GarageState).</summary>
    public const int StartingCrystals = 5000;
    public const int StartingStars = 0;

    /// <summary>Number of named ranks (recruit … legend).</summary>
    public const int RankCount = 31;

    /// <summary>Rank ids in ascending order: recruit &lt; private &lt; … &lt; legend (index 0..30).</summary>
    public static IReadOnlyList<string> RankIds { get; } =
    [
        "recruit",
        "private",
        "gefreiter",
        "corporal",
        "master_corporal",
        "sergeant",
        "staff_sergeant",
        "master_sergeant",
        "first_sergeant",
        "sergeant_major",
        "warrant_officer_1",
        "warrant_officer_2",
        "warrant_officer_3",
        "warrant_officer_4",
        "warrant_officer_5",
        "third_lieutenant",
        "second_lieutenant",
        "first_lieutenant",
        "captain",
        "major",
        "lieutenant_colonel",
        "colonel",
        "brigadier",
        "major_general",
        "lieutenant_general",
        "general",
        "marshal",
        "field_marshal",
        "commander",
        "generalissimo",
        "legend",
    ];

    /// <summary>
    /// Total xp at which each rank of <see cref="RankIds"/> is reached (same order). Ranks 1–30 are Tanki Online's 2015 ladder
    /// (en.tankiwiki.com Ranks, oldid 5223 of 9 Sep 2015; unchanged in every 2015 capture — docs/EXPERIENCE_2015.md §1); Legend
    /// at 1 600 000 is the value it got on 9 Nov 2016, kept by the owner as the one post-2015 rank (2026-10-15).
    /// </summary>
    public static IReadOnlyList<int> Thresholds { get; } =
    [
        0,
        100,
        500,
        1_500,
        3_700,
        7_100,
        12_300,
        20_000,
        29_000,
        41_000,
        57_000,
        76_000,
        98_000,
        125_000,
        156_000,
        192_000,
        233_000,
        280_000,
        332_000,
        390_000,
        455_000,
        527_000,
        606_000,
        692_000,
        787_000,
        889_000,
        1_000_000,
        1_122_000,
        1_255_000,
        1_400_000,
        1_600_000,
    ];

    /// <summary>English names, same order as <see cref="RankIds"/>.</summary>
    private static readonly string[] RankNames =
    [
        "Recruit",
        "Private",
        "Gefreiter",
        "Corporal",
        "Master Corporal",
        "Sergeant",
        "Staff Sergeant",
        "Master Sergeant",
        "First Sergeant",
        "Sergeant-Major",
        "Warrant Officer 1",
        "Warrant Officer 2",
        "Warrant Officer 3",
        "Warrant Officer 4",
        "Warrant Officer 5",
        "Third Lieutenant",
        "Second Lieutenant",
        "First Lieutenant",
        "Captain",
        "Major",
        "Lieutenant Colonel",
        "Colonel",
        "Brigadier",
        "Major General",
        "Lieutenant General",
        "General",
        "Marshal",
        "Field Marshal",
        "Commander",
        "Generalissimo",
        "Legend",
    ];

    /// <summary>Total xp at which the top rank, Legend, is reached.</summary>
    public static int LegendThreshold => Thresholds[RankCount - 1];

    // ── total xp → rank ──────────────────────────────────────────────────────────

    /// <summary>1-based rank index for a total: 1 (recruit) … 31 (legend, the top rank). Negative totals count as 0.</summary>
    public static int RankIndexForTotalXp(int totalXp)
    {
        var total = Math.Max(0, totalXp);
        var index = 1;
        for (var i = 1; i < RankCount; i++)
        {
            if (total < Thresholds[i])
            {
                break;
            }

            index = i + 1;
        }

        return index;
    }

    /// <summary>Rank id (lowercase) for a total.</summary>
    public static string RankIdForTotalXp(int totalXp) => RankIds[RankIndexForTotalXp(totalXp) - 1];

    /// <summary>
    /// The <see cref="RankDto"/> for a total. <c>LegendLevel</c> stays on the wire for older clients: 0 below Legend, 1
    /// at Legend (the only Legend there is).
    /// </summary>
    public static RankDto RankForTotalXp(int totalXp)
    {
        var id = RankIdForTotalXp(totalXp);
        var legendLevel = RankIndexForTotalXp(totalXp) >= RankCount ? 1 : 0;
        return new RankDto(id, RankNameForId(id), legendLevel);
    }

    // ── rank ids ─────────────────────────────────────────────────────────────────

    /// <summary>1-based position of a rank id in <see cref="RankIds"/> (recruit 1 … legend 31); unknown or null → 1.</summary>
    public static int RankIndex(string? rankId)
    {
        if (string.IsNullOrEmpty(rankId))
        {
            return 1;
        }

        for (var i = 0; i < RankCount; i++)
        {
            if (string.Equals(RankIds[i], rankId, StringComparison.OrdinalIgnoreCase))
            {
                return i + 1;
            }
        }

        return 1;
    }

    /// <summary>Total xp at which <paramref name="rankId"/> is reached; unknown → 0 (recruit).</summary>
    public static int ThresholdForRank(string? rankId) => Thresholds[RankIndex(rankId) - 1];

    /// <summary>English rank name for a rank id; unknown → "Recruit".</summary>
    public static string RankNameForId(string? rankId) => RankNames[RankIndex(rankId) - 1];

    /// <summary>True when the rank reached at <paramref name="totalXp"/> is at least <paramref name="minRankId"/>.</summary>
    public static bool MeetsRank(int totalXp, string? minRankId)
        => RankIndexForTotalXp(totalXp) >= RankIndex(minRankId);

    // ── xp arithmetic ────────────────────────────────────────────────────────────

    /// <summary><c>max(0, totalXp + max(0, amount))</c>; saturates at <see cref="int.MaxValue"/> instead of overflowing.</summary>
    public static int AddXp(int totalXp, int amount)
    {
        var sum = (long)Math.Max(0, totalXp) + Math.Max(0, amount);
        return (int)Math.Min(sum, int.MaxValue);
    }

    /// <summary>
    /// Builds the wire profile from raw stored values (negative values are clamped to 0). At the top rank (Legend) there is
    /// no next rank: <c>xp</c> and <c>xpForNextLevel</c> are both 0 and <c>totalXp</c> carries the accumulated xp.
    /// <paramref name="canSpectate"/>
    /// (spectator mode, 0.2.1, docs/BATTLE_SPEC.md §8.9) is true for an admin and puts <c>"canSpectate": true</c> on the
    /// wire; false leaves the key out, so every other profile reads exactly as before. <paramref name="premiumUntilUtc"/> and
    /// <paramref name="premiumWelcome"/> (premium account, owner request of 2026-10-25) go on the wire as given; the caller passes
    /// them only while the premium runs (<see cref="Persistence.PlayerRecord.ToProfile"/>), so null leaves both keys out.
    /// </summary>
    public static PlayerProfileDto BuildProfile(
        string id,
        string username,
        int totalXp,
        int crystals,
        int stars,
        DateTime createdAtUtc,
        bool canSpectate = false,
        DateTime? premiumUntilUtc = null,
        string? premiumWelcome = null)
    {
        var total = Math.Max(0, totalXp);
        var rankIndex = RankIndexForTotalXp(total);
        var currentThreshold = Thresholds[rankIndex - 1];

        int xpInsideRank;
        int xpForNextLevel;
        if (rankIndex >= RankCount)
        {
            xpInsideRank = 0;
            xpForNextLevel = 0;
        }
        else
        {
            xpInsideRank = total - currentThreshold;
            xpForNextLevel = Thresholds[rankIndex] - currentThreshold;
        }

        return new PlayerProfileDto(
            id,
            username,
            rankIndex,
            xpInsideRank,
            xpForNextLevel,
            total,
            RankForTotalXp(total),
            Math.Max(0, crystals),
            Math.Max(0, stars),
            DateTime.SpecifyKind(createdAtUtc, DateTimeKind.Utc),
            CanSpectate: canSpectate ? true : null,
            PremiumUntilUtc: premiumUntilUtc is { } until ? DateTime.SpecifyKind(until, DateTimeKind.Utc) : null,
            PremiumWelcome: premiumWelcome);
    }
}
