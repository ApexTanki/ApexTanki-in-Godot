using Arena.Server.Players;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>docs/CHAT_COMMANDS_SPEC.md §2.1: the two chat-command roles, their parse (trim, lower-case, exact) and the read rule for stored values.</summary>
public sealed class PlayerRolesTests
{
    [Fact]
    public void All_IsPlayerThenAdmin()
        => Assert.Equal(["player", "admin"], PlayerRoles.All);

    [Theory]
    [InlineData(" Admin ", "admin")]
    [InlineData("admin", "admin")]
    [InlineData("PLAYER", "player")]
    [InlineData("\tplayer\n", "player")]
    public void TryParse_TrimsAndLowerCases(string input, string expected)
    {
        Assert.True(PlayerRoles.TryParse(input, out var role));
        Assert.Equal(expected, role);
    }

    [Theory]
    [InlineData("root")]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("ad min")]
    [InlineData("admins")]
    [InlineData(null)]
    public void TryParse_RefusesAnythingElse(string? input)
    {
        Assert.False(PlayerRoles.TryParse(input, out var role));
        Assert.Equal(PlayerRoles.Player, role);
    }

    [Theory]
    [InlineData("ADMIN", "admin")]
    [InlineData("admin", "admin")]
    [InlineData("player", "player")]
    [InlineData("garbage", "player")]
    [InlineData("", "player")]
    [InlineData(null, "player")]
    public void Normalize_KnownRolesInAnyCase_EverythingElseIsPlayer(string? stored, string expected)
        => Assert.Equal(expected, PlayerRoles.Normalize(stored));
}
