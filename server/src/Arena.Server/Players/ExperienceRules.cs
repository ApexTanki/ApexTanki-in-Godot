using System.Collections.Immutable;
using Arena.Server.Battles;
using Arena.Server.Options;

namespace Arena.Server.Players;

/// <summary>One player's whole points of a split award (a shared kill, a carry, a point capture).</summary>
public readonly record struct PointShare(string PlayerId, int Points);

/// <summary>
/// The arithmetic of the 2015 experience ruleset (docs/EXPERIENCE_2015.md §2-§4, <see cref="ExperienceOptions"/>). Pure and
/// side-effect free: the combat layer, the objectives and the hub decide WHO earned; this decides HOW MUCH. Battle points are
/// whole numbers, so every pot that is split goes through <see cref="LargestRemainder"/> and its parts always add up to the
/// pot exactly.
/// </summary>
public static class ExperienceRules
{
    // Fractions closer than this are a tie (0.5 vs 0.4999999 after a division), decided by the callers' order instead.
    private const int FractionDigits = 9;

    /// <summary>
    /// Splits <paramref name="total"/> whole points in proportion to <paramref name="weights"/> (Hamilton's largest-remainder
    /// method): each part gets the floor of its quota, and the points left over go one each to the largest fractional parts;
    /// a tie goes to the EARLIER index, so callers list the parts in their order of precedence. Weights that are all zero (or
    /// negative) split evenly. ASSUMPTION: 2015 sources say "proportionally" and do not say how a fraction is rounded.
    /// </summary>
    public static ImmutableArray<int> LargestRemainder(int total, IReadOnlyList<double> weights)
    {
        ArgumentNullException.ThrowIfNull(weights);
        if (weights.Count == 0 || total <= 0)
        {
            return [.. Enumerable.Repeat(0, weights.Count)];
        }

        var clean = weights.Select(w => double.IsFinite(w) && w > 0.0 ? w : 0.0).ToArray();
        var sum = clean.Sum();
        if (sum <= 0.0)
        {
            Array.Fill(clean, 1.0);
            sum = clean.Length;
        }

        var parts = new int[clean.Length];
        var fractions = new double[clean.Length];
        var given = 0;
        for (var i = 0; i < clean.Length; i++)
        {
            var quota = total * clean[i] / sum;
            parts[i] = (int)Math.Floor(quota);
            fractions[i] = Math.Round(quota - parts[i], FractionDigits);
            given += parts[i];
        }

        var order = Enumerable.Range(0, clean.Length)
            .OrderByDescending(i => fractions[i])
            .ThenBy(i => i)
            .ToArray();
        for (var k = 0; given < total; k = (k + 1) % order.Length)
        {
            parts[order[k]]++;
            given++;
        }

        return [.. parts];
    }

    /// <summary>
    /// Who gets what for a kill (rules K1-K4). <paramref name="contributors"/> is the damage enemies of the victim dealt it
    /// inside <see cref="ExperienceOptions.SharedKillWindowMs"/>, one entry per player, only players still in the battle and
    /// hostile to the victim (the caller filters).
    /// <list type="bullet">
    /// <item>Deathmatch: <see cref="ExperienceOptions.DmKillPoints"/> to the killer alone.</item>
    /// <item>Team modes: a flag carrier is worth <see cref="ExperienceOptions.FlagCarrierKillPoints"/>; otherwise two or more
    /// contributors make a shared kill worth <see cref="ExperienceOptions.SharedKillPoints"/>, and one is a lone kill worth
    /// <see cref="ExperienceOptions.TeamSoloKillPoints"/>. With two or more contributors the pot is split by damage;
    /// ties go to more damage, then to the killer, then by player id.</item>
    /// </list>
    /// A kill with no contributor (the killer's own damage was not recorded) pays the killer alone. Null or empty
    /// <paramref name="killerId"/> pays nobody.
    /// </summary>
    public static ImmutableArray<PointShare> KillShares(
        bool teamMode,
        string? killerId,
        IReadOnlyList<KillContribution> contributors,
        bool victimCarriedFlag,
        ExperienceOptions options)
    {
        ArgumentNullException.ThrowIfNull(contributors);
        ArgumentNullException.ThrowIfNull(options);
        if (string.IsNullOrEmpty(killerId))
        {
            return [];
        }

        if (!teamMode)
        {
            return [new PointShare(killerId, Math.Max(0, options.DmKillPoints))];
        }

        var damaging = contributors.Where(c => c.Damage > 0.0 && !string.IsNullOrEmpty(c.PlayerId)).ToList();
        var shared = damaging.Count >= 2;
        var pot = victimCarriedFlag
            ? options.FlagCarrierKillPoints
            : shared ? options.SharedKillPoints : options.TeamSoloKillPoints;
        pot = Math.Max(0, pot);
        if (!shared)
        {
            return [new PointShare(killerId, pot)];
        }

        var ordered = damaging
            .OrderByDescending(c => c.Damage)
            .ThenBy(c => string.Equals(c.PlayerId, killerId, StringComparison.Ordinal) ? 0 : 1)
            .ThenBy(c => c.PlayerId, StringComparer.Ordinal)
            .ToList();
        var parts = LargestRemainder(pot, [.. ordered.Select(c => c.Damage)]);
        var shares = ImmutableArray.CreateBuilder<PointShare>(ordered.Count);
        for (var i = 0; i < ordered.Count; i++)
        {
            if (parts[i] > 0)
            {
                shares.Add(new PointShare(ordered[i].PlayerId, parts[i]));
            }
        }

        return shares.ToImmutable();
    }

    /// <summary>CTF's full wipe W: <see cref="ExperienceOptions.CtfPointsPerEnemy"/> × the enemy team size (rule C1).</summary>
    public static int CtfFullWipe(int enemyCount, ExperienceOptions options)
        => Math.Max(0, enemyCount) * Math.Max(0, options.CtfPointsPerEnemy);

    /// <summary>Taking the enemy flag from its stand: <c>round(0.2 W)</c> (rule C2).</summary>
    public static int CtfTakePoints(int enemyCount, ExperienceOptions options)
        => RoundPoints(options.CtfTakeShare * CtfFullWipe(enemyCount, options));

    /// <summary>The deliverer's own part of a delivery: <c>round(0.5 W)</c> (rule C4), carry shares apart.</summary>
    public static int CtfDeliveryPoints(int enemyCount, ExperienceOptions options)
        => RoundPoints(options.CtfDeliveryShare * CtfFullWipe(enemyCount, options));

    /// <summary>
    /// The carry pot <c>round(0.3 W)</c> split evenly among <paramref name="carrierCount"/> carriers in the order they first
    /// carried the flag, the earlier carrier taking a leftover point (rule C3).
    /// </summary>
    public static ImmutableArray<int> CtfCarryShares(int enemyCount, int carrierCount, ExperienceOptions options)
    {
        if (carrierCount <= 0)
        {
            return [];
        }

        var pot = RoundPoints(options.CtfCarryShare * CtfFullWipe(enemyCount, options));
        return LargestRemainder(pot, [.. Enumerable.Repeat(1.0, carrierCount)]);
    }

    /// <summary>
    /// A return by touch (rule C5, ASSUMPTION <see cref="CtfReturnScoring.ThreatScaled"/>): <c>round(0.5 W × clamp(1 − d / D))</c>,
    /// <paramref name="distanceToEnemyStand"/> d from the dropped flag to the stand the enemy carrier was heading for,
    /// <paramref name="standToStand"/> D between the two stands. A degenerate D pays the full half. 0 under
    /// <see cref="CtfReturnScoring.None"/>.
    /// </summary>
    public static int CtfReturnPoints(int enemyCount, double distanceToEnemyStand, double standToStand, ExperienceOptions options)
    {
        if (options.CtfReturn == CtfReturnScoring.None)
        {
            return 0;
        }

        var factor = standToStand > 0.0 && double.IsFinite(standToStand) && double.IsFinite(distanceToEnemyStand)
            ? Math.Clamp(1.0 - distanceToEnemyStand / standToStand, 0.0, 1.0)
            : 1.0;
        return RoundPoints(options.CtfReturnShare * CtfFullWipe(enemyCount, options) * factor);
    }

    /// <summary>
    /// A control point captured or neutralised (rule P1): n/m to each of the m allies on it, n the enemy team size — n points
    /// split evenly, the earlier arrivals taking the leftover points.
    /// </summary>
    public static ImmutableArray<int> CpShares(int enemyCount, int occupantCount)
        => occupantCount <= 0 ? [] : LargestRemainder(Math.Max(0, enemyCount), [.. Enumerable.Repeat(1.0, occupantCount)]);

    /// <summary>Whole points of an Isida heal session: the hundredths, floored (rule H1; the rest is dropped, REF).</summary>
    public static int HealPoints(long centiPoints) => centiPoints <= 0 ? 0 : (int)Math.Min(centiPoints / 100, int.MaxValue);

    /// <summary>
    /// The Premium bonus on <paramref name="points"/> at <paramref name="percent"/> with the carried
    /// <paramref name="remainderCenti"/> (hundredths of a point): whole bonus points now, and the hundredths carried to the
    /// next award, so no fraction is ever lost (ASSUMPTION: 2015 sources do not say how the bonus was rounded).
    /// </summary>
    public static (int Bonus, int RemainderCenti) PremiumBonus(int points, int remainderCenti, int percent)
    {
        if (points <= 0 || percent <= 0)
        {
            return (0, Math.Max(0, remainderCenti));
        }

        var centi = (long)points * percent + Math.Max(0, remainderCenti);
        return ((int)Math.Min(centi / 100, int.MaxValue), (int)(centi % 100));
    }

    /// <summary>
    /// The ranks reached on the way from <paramref name="oldTotalXp"/> to <paramref name="newTotalXp"/>, ascending, as 1-based
    /// rank indexes (Recruit 1 … Legend 31); empty when the rank did not rise. One award can cross several.
    /// </summary>
    public static ImmutableArray<int> RanksCrossed(int oldTotalXp, int newTotalXp)
    {
        var before = Progression.RankIndexForTotalXp(oldTotalXp);
        var after = Progression.RankIndexForTotalXp(newTotalXp);
        return after <= before ? [] : [.. Enumerable.Range(before + 1, after - before)];
    }

    /// <summary>Points are whole: round half away from zero, never below 0 (ASSUMPTION: no 2015 source on rounding).</summary>
    public static int RoundPoints(double value)
        => !double.IsFinite(value) || value <= 0.0 ? 0 : (int)Math.Min(Math.Round(value, MidpointRounding.AwayFromZero), int.MaxValue);
}
