using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

/// <summary>
/// The gold box's drop zone while its truce holds (bot plan phase 13; owner decision of 2026-10-01: a truce in the drop
/// zone only, about 40 m round the box, from its announcement until it is taken or gone): a circle of
/// <paramref name="Radius"/> metres on the ground plane round <paramref name="Centre"/>, the middle of the region's footprint.
/// </summary>
public sealed record BotTruceZone(Vector3Dto Centre, double Radius)
{
    /// <summary>Whether <paramref name="point"/> stands inside the zone (its height plays no part).</summary>
    public bool Holds(Vector3Dto point)
    {
        var (dx, dz) = (point.X - Centre.X, point.Z - Centre.Z);
        return (dx * dx) + (dz * dz) <= Radius * Radius;
    }
}

/// <summary>The truce's one rule, shared by the brain's trigger and its choice of target.</summary>
public static class BotTruce
{
    /// <summary>
    /// Whether the truce forbids a bot at <paramref name="from"/> to fire at <paramref name="targetId"/> at <paramref name="at"/>:
    /// a shot into or out of the zone, unless the target hurt the bot since the announcement (<paramref name="aggressors"/>).
    /// </summary>
    public static bool Spares(BotTruceZone? zone, Vector3Dto from, string targetId, Vector3Dto at, IReadOnlyList<string>? aggressors)
        => zone is not null && (zone.Holds(from) || zone.Holds(at)) && !(aggressors?.Contains(targetId) ?? false);
}
