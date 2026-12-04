using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;

namespace Arena.Server.Bots;

/// <summary>
/// The mines a bot sees, by the rule a player's client draws them with (proximity_mine.gd <c>update</c>): an armed enemy
/// mine only within <see cref="MineService.FarVisibilityMetres"/> of the tank, a blinking unarmed one wherever the bot can
/// see (<see cref="SightMetres"/>); its own and, in a team battle, its teammates' mines are no threat and are left out.
/// Computed on the server, which holds every mine and pose (no line of sight is involved in the client's rule either).
/// </summary>
public static class BotMineSight
{
    /// <summary>How far a bot sees anything: the worker's perception bound (bot_world.gd perceive, 80 m).</summary>
    public const double SightMetres = 80;

    public static IReadOnlyList<BotMine> Visible(IReadOnlyList<MineDto> mines, string botId, Team? botTeam, bool teamMode,
        Vector3Dto from, Func<string, Team?> teamOf)
    {
        ArgumentNullException.ThrowIfNull(mines);
        ArgumentNullException.ThrowIfNull(teamOf);
        List<BotMine>? seen = null;
        foreach (var mine in mines)
        {
            if (string.Equals(mine.OwnerId, botId, StringComparison.Ordinal)) continue;
            if (teamMode && botTeam is { } team && teamOf(mine.OwnerId) == team) continue;
            var distance = BotBrain.Distance(from, mine.Position);
            if (distance > (mine.Armed ? MineService.FarVisibilityMetres : SightMetres)) continue;
            (seen ??= []).Add(new BotMine(mine.MineId, mine.Position, mine.Armed));
        }

        return seen ?? (IReadOnlyList<BotMine>)[];
    }
}
