using Arena.Server.Chat;
using Arena.Server.Players;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// docs/CHAT_COMMANDS_SPEC.md §3.1 and §2.4: recognising a command, the reference's tokenising
/// (<c>replace('/', ' ').trim().split(" ")</c>, BattlefieldChatModel.java:74, ChatLobby.java:87-88) with runs of whitespace
/// as one separator (A7), the strict saturating integer grammar (A4) and the permission table
/// (<see cref="ChatCommandPolicy"/>).
/// </summary>
public sealed class ChatCommandParserTests
{
    // ── IsCommand ────────────────────────────────────────────────────────────────

    [Theory]
    [InlineData("/addcry 100", true)]
    [InlineData("/", true)]
    [InlineData("hello /addcry 100", false)]
    [InlineData(" /addcry", true)] // the caller trims first anyway; leading whitespace is skipped with format characters (A50)
    [InlineData("", false)]
    [InlineData(null, false)]
    public void IsCommand_IsAFirstCharacterSlash(string? text, bool expected)
        => Assert.Equal(expected, ChatCommandParser.IsCommand(text));

    [Theory]
    [InlineData("​/addcry 100")] // zero-width space, e.g. pasted from a web page or a messenger
    [InlineData("﻿/addcry 100")] // byte order mark
    [InlineData("‎⁠/addcry 100")] // left-to-right mark + word joiner
    [InlineData("/add​cry 1​00")] // inside the name and the amount
    [InlineData("​ /addcry 100")] // whitespace behind the format character, which Sanitize's trim cannot reach
    public void AnInvisibleFormatCharacter_NeitherHidesACommand_NorBreaksItsTokens(string text)
    {
        // ASSUMPTION A50: Sanitize strips control characters and whitespace only, so these reach the parser.
        Assert.True(ChatCommandParser.IsCommand(ChatService.Sanitize(text)));
        var command = ChatCommandParser.Parse(ChatService.Sanitize(text));
        Assert.Equal((ChatCommandNames.AddCry, 1), (command.Name, command.Args.Count));
        Assert.Equal("100", command.Args[0]);
    }

    [Theory]
    [InlineData("​hello")]
    [InlineData("​")]
    [InlineData("​ hello /addcry 1")]
    public void AFormatCharacterBeforeAnythingButASlash_IsNoCommand(string text)
        => Assert.False(ChatCommandParser.IsCommand(text));

    // ── Parse ────────────────────────────────────────────────────────────────────

    [Theory]
    [InlineData("/addcry 100")]
    [InlineData("/ addcry  100")]
    [InlineData("/addcry/100")]
    [InlineData("/addcry  100")]
    public void Parse_EverySlashIsASpace_AndRunsOfWhitespaceAreOneSeparator(string text)
    {
        var command = ChatCommandParser.Parse(text);

        Assert.Equal(ChatCommandNames.AddCry, command.Name);
        Assert.Equal(["100"], command.Args);
    }

    [Fact]
    public void Parse_ABareSlash_HasAnEmptyNameAndNoArguments()
    {
        var command = ChatCommandParser.Parse("/");

        Assert.Equal("", command.Name);
        Assert.Empty(command.Args);
        Assert.False(ChatCommandPolicy.IsAllowed(command.Name, PlayerRoles.Admin));
    }

    [Fact]
    public void Parse_KeepsExtraArguments_AndTheNamesCase()
    {
        var command = ChatCommandParser.Parse("/AddCry 1 2 three");

        Assert.Equal("AddCry", command.Name);
        Assert.Equal(["1", "2", "three"], command.Args);
        // Names are case-sensitive, as the reference's switch (A8): /AddCry is not a known command.
        Assert.False(ChatCommandPolicy.IsAllowed(command.Name, PlayerRoles.Admin));
        Assert.False(ChatCommandPolicy.IsAllowed(command.Name, PlayerRoles.Player));
    }

    // ── TryParseInt ──────────────────────────────────────────────────────────────

    [Theory]
    [InlineData("5", 5)]
    [InlineData("+5", 5)]
    [InlineData("-5", -5)]
    [InlineData("007", 7)]
    [InlineData("0", 0)]
    [InlineData("-0", 0)]
    [InlineData("2147483647", int.MaxValue)]
    [InlineData("2147483648", int.MaxValue)]
    [InlineData("-2147483648", int.MinValue)]
    [InlineData("-2147483649", int.MinValue)]
    [InlineData("99999999999999999999999999", int.MaxValue)]
    [InlineData("-1234567890123456789012345", int.MinValue)]
    public void TryParseInt_AcceptsSignedAsciiIntegers_AndSaturatesOutsideInt(string token, int expected)
    {
        Assert.True(ChatCommandParser.TryParseInt(token, out var value));
        Assert.Equal(expected, value);
    }

    [Theory]
    [InlineData("1.5")]
    [InlineData("abc")]
    [InlineData("")]
    [InlineData("5a")]
    [InlineData("٣")] // ARABIC-INDIC DIGIT THREE: not an ASCII digit
    [InlineData("+")]
    [InlineData("-")]
    [InlineData("1e3")]
    [InlineData("1,000")]
    [InlineData(" 5")]
    [InlineData("--5")]
    [InlineData(null)]
    public void TryParseInt_RefusesEverythingElse(string? token)
        => Assert.False(ChatCommandParser.TryParseInt(token, out _));

    // ── ChatCommandPolicy (§2.4) ─────────────────────────────────────────────────

    [Theory]
    [InlineData(ChatCommandNames.AddCry, PlayerRoles.Player, true)]
    [InlineData(ChatCommandNames.AddCry, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.AddScore, PlayerRoles.Player, true)]
    [InlineData(ChatCommandNames.AddScore, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.DropGold, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.DropGold, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.AddPaint, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.AddPaint, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.AddPaint, null, false)]
    [InlineData(ChatCommandNames.AddPaint, "root", false)]
    [InlineData(ChatCommandNames.AddCont, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.AddCont, "ADMIN", true)]
    [InlineData(ChatCommandNames.AddCont, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.AddCont, null, false)]
    [InlineData(ChatCommandNames.AddCont, "root", false)]
    [InlineData(ChatCommandNames.AddPrem, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.AddPrem, "ADMIN", true)]
    [InlineData(ChatCommandNames.AddPrem, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.AddPrem, null, false)]
    [InlineData(ChatCommandNames.DropCont, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.DropCont, "ADMIN", true)]
    [InlineData(ChatCommandNames.DropCont, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.DropCont, null, false)]
    [InlineData(ChatCommandNames.DropCont, "root", false)]
    [InlineData(ChatCommandNames.UnlockGarage, PlayerRoles.Player, true)]
    [InlineData(ChatCommandNames.UnlockGarage, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.UnlockGarage, null, true)]
    [InlineData(ChatCommandNames.UnlockGarage, "root", true)]
    [InlineData("spawngold", PlayerRoles.Admin, false)]
    [InlineData("system", PlayerRoles.Admin, false)]
    [InlineData("", PlayerRoles.Admin, false)]
    [InlineData("", PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.DropGold, "ADMIN", true)]
    [InlineData(ChatCommandNames.DropGold, "root", false)]      // an unknown role is a player
    [InlineData(ChatCommandNames.AddCry, "root", true)]
    [InlineData(ChatCommandNames.DropGold, null, false)]
    [InlineData(ChatCommandNames.AddScore, null, true)]
    public void Policy_MatchesThePermissionTable(string name, string? role, bool expected)
        => Assert.Equal(expected, ChatCommandPolicy.IsAllowed(name, role));

    // Chat:OpenDevCommands = false (a public server): the two dev commands need the admin role, nothing else changes.
    [Theory]
    [InlineData(ChatCommandNames.AddCry, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.AddScore, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.AddCry, null, false)]
    [InlineData(ChatCommandNames.AddCry, "root", false)]
    [InlineData(ChatCommandNames.AddCry, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.AddScore, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.DropGold, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.DropGold, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.AddPaint, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.AddPaint, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.AddCont, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.AddCont, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.DropCont, PlayerRoles.Admin, true)]
    [InlineData(ChatCommandNames.DropCont, PlayerRoles.Player, false)]
    [InlineData(ChatCommandNames.AddBot, PlayerRoles.Player, true)] // its own handler asks for the battle's creator or an admin
    [InlineData(ChatCommandNames.UnlockGarage, PlayerRoles.Player, true)] // owner request of 2026-10-07: for every player, whatever the switch says
    [InlineData(ChatCommandNames.UnlockGarage, null, true)]
    public void Policy_WithTheDevCommandsClosed_NeedsTheAdminRole(string name, string? role, bool expected)
        => Assert.Equal(expected, ChatCommandPolicy.IsAllowed(name, role, openDevCommands: false));
}
