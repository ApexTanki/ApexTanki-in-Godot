namespace Arena.Server.Bots;

/// <summary>How a dodging bot drives this frame: its throttle and, for a threat coming straight down its axis, a turn.</summary>
public readonly record struct BotDodge(double Throttle, double Steer);

/// <summary>
/// Dodging (bot plan phase 11): a tank only drives along its own axis, so it gets out of a shell's or a railgun line's way
/// by driving away from the point where the threat will pass (<see cref="BotThreat.Ahead"/>: ahead of its centre → back
/// up, behind → drive on). A threat that comes straight down its axis (the point near its centre on that axis) is
/// dodged by driving on with a hard turn, which swings the hull aside. Only a threat that would hit (closer than the
/// hull's reach) and that arrives no sooner than the bot can react (its rank's reaction time) is dodged — the earliest
/// such one.
/// </summary>
public static class BotEvasion
{
    /// <summary>ASSUMPTION (AI tuning): a threat passing within this of the centre along the bot's axis comes head-on.</summary>
    private const double HeadOnMetres = .3;

    public static BotDodge? Dodge(IReadOnlyList<BotThreat> incoming, double reactionSeconds, double hullReach)
    {
        ArgumentNullException.ThrowIfNull(incoming);
        BotThreat? first = null;
        foreach (var threat in incoming)
            if (threat.Time >= reactionSeconds && threat.Miss <= hullReach && (first is null || threat.Time < first.Time)) first = threat;
        if (first is null) return null;
        if (Math.Abs(first.Ahead) >= HeadOnMetres) return new BotDodge(-Math.Sign(first.Ahead), 0);
        // Head-on: turn away from the side the point lies on (Side is along the hull's right, a positive steer turns left).
        return new BotDodge(1, first.Side > 0 ? 1 : -1);
    }
}
