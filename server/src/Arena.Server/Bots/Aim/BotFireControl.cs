namespace Arena.Server.Bots;

/// <summary>
/// When a bot may pull the trigger (bot plan phase 9). The worker's weapon bridge checks the same things against the real
/// geometry before the shot (bot_weapon_bridge.gd); these are the brain's side of them.
/// </summary>
public static class BotFireControl
{
    /// <summary>
    /// Whether there is a line to fire along: the target in plain sight, or — for a splash gun only — a point beside a hidden
    /// target that the blast reaches (the worker finds it; <see cref="SplashPointAllowed"/> keeps it away from friends).
    /// </summary>
    public static bool HasLine(BotDelivery delivery, bool fireClear, BotVec? splashPoint)
        => fireClear || (delivery == BotDelivery.Splash && splashPoint is not null);

    /// <summary>
    /// A splash point the bot may fire at: farther than the blast plus 1 m from itself and plus 2 m from every ally — the
    /// bridge's own margins (bot_weapon_bridge.gd _safe_shot).
    /// </summary>
    public static bool SplashPointAllowed(BotVec point, double splashRadius, BotVec self, IEnumerable<BotVec> allies)
    {
        if ((point - self).Length < splashRadius + 1) return false;
        foreach (var ally in allies)
            if ((point - ally).Length < splashRadius + 2) return false;
        return true;
    }

    /// <summary>
    /// How far off the aim may be when firing, in radians: a stream's cone or a lock's angle (the worker's weapon numbers),
    /// else about a hull's half width at the target's distance (<see cref="HalfWidthMetres"/>, at least 0.012 rad).
    /// </summary>
    public static double Tolerance(BotDelivery delivery, double distance, double coneHalfAngle)
        => delivery is BotDelivery.Stream or BotDelivery.Lock && coneHalfAngle > 0
            ? coneHalfAngle
            : Math.Clamp(Math.Atan(HalfWidthMetres / Math.Max(2, distance)), .012, .5);

    /// <summary>
    /// About a hull's half width (the existing tuning's 1.1 m): the aim may be this far off the middle at the target's
    /// distance — up close that is a wide angle, as a hull fills the sight (owner report 2026-10-02: a 0.06 rad cap kept
    /// close-range guns from firing).
    /// </summary>
    public const double HalfWidthMetres = 1.1;
}
