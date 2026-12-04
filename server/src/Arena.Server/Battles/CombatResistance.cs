using System.Collections.Immutable;
using System.Globalization;
using Arena.Server.Garage;

namespace Arena.Server.Battles;

/// <summary>
/// Protection modules in combat (protection modules design notes). A loadout carries its modules as
/// one canonical string, <c>"module_fox:2,module_dolphin:4"</c> in slot order (<see cref="CombatLoadout.Resistances"/>), so the
/// record keeps value equality; a combatant turns it once into source → per cent (<see cref="PercentsBySource"/>), and every hit
/// from a covered source is multiplied by <see cref="Factor"/>: RSC's <c>damage × max(1 − r/100, 0.2)</c>
/// (K/battles/DamageProcessor.kt:48-66).
/// </summary>
public static class CombatResistance
{
    /// <summary>The least share of a hit a module lets through: RSC's <c>coerceAtLeast(0.2)</c>, an 80 % ceiling.</summary>
    public const double MinDamageShare = 0.2;

    public static readonly IReadOnlyDictionary<string, double> None = ImmutableDictionary<string, double>.Empty;

    /// <summary>The share of a hit that gets through <paramref name="percent"/> % protection.</summary>
    public static double Factor(double percent) => Math.Max(1.0 - (percent / 100.0), MinDamageShare);

    /// <summary>
    /// The canonical string of the slotted modules at their owned levels (null when no slot holds an owned module).
    /// <paramref name="levelOf"/> gives an owned item's level, or null when it is not owned.
    /// </summary>
    public static string? Encode(IEnumerable<string?> slots, Func<string, int?> levelOf)
    {
        ArgumentNullException.ThrowIfNull(slots);
        ArgumentNullException.ThrowIfNull(levelOf);
        var parts = new List<string>(3);
        foreach (var id in slots)
        {
            if (id is not null && GarageCatalog.SourceOfResistance(id) is not null && levelOf(id) is int level)
            {
                parts.Add(id + ":" + level.ToString(CultureInfo.InvariantCulture));
            }
        }

        return parts.Count == 0 ? null : string.Join(',', parts);
    }

    /// <summary>The canonical string as its entries (the wire's <c>loadout.resistances</c>), null when none.</summary>
    public static IReadOnlyList<string>? Entries(string? resistances)
        => string.IsNullOrEmpty(resistances) ? null : resistances.Split(',', StringSplitOptions.RemoveEmptyEntries);

    /// <summary>Damage source (a turret id, or <c>mine</c>) → protection per cent; unknown entries are skipped.</summary>
    public static IReadOnlyDictionary<string, double> PercentsBySource(string? resistances)
    {
        if (Entries(resistances) is not { } entries)
        {
            return None;
        }

        var percents = GarageCatalog.ResistancePercents;
        var bySource = new Dictionary<string, double>(entries.Count, StringComparer.Ordinal);
        foreach (var entry in entries)
        {
            var colon = entry.LastIndexOf(':');
            if (colon <= 0
                || GarageCatalog.SourceOfResistance(entry[..colon]) is not { } source
                || !int.TryParse(entry.AsSpan(colon + 1), NumberStyles.None, CultureInfo.InvariantCulture, out var level))
            {
                continue;
            }

            bySource[source] = percents[Math.Clamp(level, 0, percents.Length - 1)];
        }

        return bySource;
    }
}
