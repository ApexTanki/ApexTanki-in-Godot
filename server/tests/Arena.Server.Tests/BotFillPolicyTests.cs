using Arena.Contracts.Battles;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Fill to target (owner decision of 2026-10-01): a permanent battle keeps about its target number of tanks, bots fill
/// what the humans leave, teams stay even, and a bot never takes a team's last free seat (it stays open for a player).
/// </summary>
public sealed class BotFillPolicyTests
{
    [Theory]
    // Sandbox DM, 8 seats, target 6: bots make up the difference, and the last seat stays free.
    [InlineData(8, 6, 0, 6)]
    [InlineData(8, 6, 1, 5)]
    [InlineData(8, 6, 6, 0)]
    [InlineData(8, 6, 7, 0)]
    [InlineData(8, 10, 0, 7)] // a target past the battle's size: never the last seat
    [InlineData(20, 12, 3, 9)]
    public void Deathmatch_FillsUpToTheTarget_AndNeverTheLastSeat(int maxPlayers, int target, int humans, int bots)
    {
        var fill = BotFillPolicy.Plan(BattleMode.DM, maxPlayers, target, humans, 0);

        Assert.Equal(new BotFill(bots, 0), fill);
    }

    [Theory]
    // Sandbox TDM, 8 seats (4 a team), target 6 = 3 a side.
    [InlineData(BattleMode.TDM, 8, 6, 0, 0, 3, 3)]
    [InlineData(BattleMode.TDM, 8, 6, 1, 0, 2, 3)]
    [InlineData(BattleMode.TDM, 8, 6, 3, 0, 0, 3)]
    [InlineData(BattleMode.TDM, 8, 6, 4, 0, 0, 3)] // a full human side: the other side's last seat stays free
    [InlineData(BattleMode.TDM, 8, 6, 2, 2, 1, 1)]
    [InlineData(BattleMode.TDM, 8, 6, 4, 4, 0, 0)]
    [InlineData(BattleMode.TDM, 8, 8, 0, 0, 3, 3)] // 4 a side would take each team's last seat
    // Garadoki CTF, 20 seats (10 a team), target 12 = 6 a side.
    [InlineData(BattleMode.CTF, 20, 12, 0, 0, 6, 6)]
    [InlineData(BattleMode.CTF, 20, 12, 1, 0, 5, 6)]
    [InlineData(BattleMode.CTF, 20, 12, 7, 2, 0, 5)] // the larger human side sets the size: 7 against 7
    [InlineData(BattleMode.CP, 20, 12, 10, 0, 0, 9)]
    public void TeamModes_KeepBothSidesEven(BattleMode mode, int maxPlayers, int target, int humansRed, int humansBlue,
        int botsRed, int botsBlue)
    {
        var fill = BotFillPolicy.Plan(mode, maxPlayers, target, humansRed, humansBlue);

        Assert.Equal(new BotFill(botsRed, botsBlue), fill);
    }

    [Fact]
    public void ANegativeOrZeroTarget_WantsNoBots()
    {
        Assert.Equal(new BotFill(0, 0), BotFillPolicy.Plan(BattleMode.TDM, 8, 0, 0, 0));
        Assert.Equal(new BotFill(0, 0), BotFillPolicy.Plan(BattleMode.DM, 8, -3, 0, 0));
    }
}
