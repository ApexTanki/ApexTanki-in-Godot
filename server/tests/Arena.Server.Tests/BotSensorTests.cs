using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The bots' sensors beyond sight (bot plan phase 10): the mines a player would see — an armed enemy mine only within
/// <see cref="MineService.FarVisibilityMetres"/> of its tank, a blinking unarmed one in sight range, its own and its
/// teammates' never as a threat — and search points the worker sends once per navigation component.
/// </summary>
public sealed class BotSensorTests
{
    private static readonly Vector3Dto Bot = new(0, 0, 0);

    private static MineDto Mine(string id, string owner, double z, bool armed = true) => new(id, owner, new Vector3Dto(0, .7, z), armed, armed ? 0 : 900);

    private static Team? TeamOf(string playerId) => playerId.StartsWith("red", StringComparison.Ordinal) ? Team.Red : Team.Blue;

    [Fact]
    public void AnArmedEnemyMine_IsSeenOnlyWithinFarVisibility()
    {
        MineDto[] mines = [Mine("near", "blue-a", -(MineService.FarVisibilityMetres - 1)), Mine("far", "blue-a", -(MineService.FarVisibilityMetres + 1))];

        var seen = BotMineSight.Visible(mines, "red-bot", Team.Red, teamMode: true, Bot, TeamOf);

        Assert.Equal(["near"], seen.Select(m => m.Id));
    }

    [Fact]
    public void ABlinkingUnarmedEnemyMine_IsSeenInSightRange()
    {
        var seen = BotMineSight.Visible([Mine("blink", "blue-a", -40, armed: false)], "red-bot", Team.Red, teamMode: true, Bot, TeamOf);

        var mine = Assert.Single(seen);
        Assert.False(mine.Armed);
    }

    [Fact]
    public void ItsOwnAndItsTeammatesMines_AreNoThreat_ButInDeathmatchEveryOtherMineIs()
    {
        MineDto[] mines = [Mine("own", "red-bot", -3), Mine("mate", "red-mate", -3), Mine("rival", "red-rival", -3)];

        Assert.Empty(BotMineSight.Visible(mines, "red-bot", Team.Red, teamMode: true, Bot, TeamOf));
        Assert.Equal(["mate", "rival"], BotMineSight.Visible(mines, "red-bot", null, teamMode: false, Bot, TeamOf).Select(m => m.Id));
    }

    [Fact]
    public void SearchPoints_ArriveOnce_AndTheSeatKeepsThemForTheCoordinatorAndTheBrain()
    {
        var seat = new BotSeatState();
        var first = new BotObservation("bot:s", Bot, 0, 10, true, false, true, true, 1, [], [new(30, 0, 0)], null);

        Assert.Equal(first.SearchPoints, seat.WithSearchPoints(first).SearchPoints);
        Assert.Equal(first.SearchPoints, seat.WithSearchPoints(first with { SearchPoints = null! }).SearchPoints);
        Assert.Equal([new Vector3Dto(9, 0, 0)], seat.WithSearchPoints(first with { SearchPoints = [new(9, 0, 0)] }).SearchPoints);
    }
}
