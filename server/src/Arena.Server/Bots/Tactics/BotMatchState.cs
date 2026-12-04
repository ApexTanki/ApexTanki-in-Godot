using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

/// <summary>
/// How hard a team plays for the score, from the round's clock and score (bot plan phase 15, timer-aware CTF): behind in
/// the last minute, all in — nobody stays home; ahead in the last two minutes, the lead is kept — two stay home; otherwise,
/// and with no clock at all, the usual balance. ASSUMPTION (AI tuning): the minute and the two minutes.
/// </summary>
public static class BotMatchState
{
    public const double AllIn = 1, Balanced = .5, Protect = 0;
    private const int LastStretchMs = 60_000, ClosingMs = 120_000;

    public static double Aggression(BattleObjectivesPayload? state, string team)
    {
        if (state is null || state.RemainingMs <= 0) return Balanced;
        var own = team == "red" ? state.RedScore : state.BlueScore;
        var other = team == "red" ? state.BlueScore : state.RedScore;
        if (own < other && state.RemainingMs <= LastStretchMs) return AllIn;
        if (own > other && state.RemainingMs <= ClosingMs) return Protect;
        return Balanced;
    }
}
