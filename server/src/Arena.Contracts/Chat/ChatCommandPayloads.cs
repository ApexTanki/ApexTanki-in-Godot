namespace Arena.Contracts.Chat;

// Chat commands and the battle chat (docs/CHAT_COMMANDS_SPEC.md §3-§4; owner request of 2026-09-24: the TankiVerse
// server's /addcry, /addscore and /spawngold as /dropgold, and a battle chat copied from the decompiled original client).

/// <summary>
/// <c>chat.system</c> (Server → the sender only): the reply to a lobby chat command — the reference's
/// <c>lobby_chat;system;&lt;text&gt;</c> (server-main ChatLobby.java:91, :522). The client shows its translation of
/// <paramref name="Code"/> (<see cref="ChatSystemCodes"/>); <paramref name="Text"/> is the English fallback.
/// </summary>
public sealed record ChatSystemPayload(string Code, string Text);

/// <summary>
/// <c>battle.chat.send</c> (Client → Server): one battle chat line or command — the original's
/// <c>sendMessage(message, teamOnly)</c> (client-to-original BattleChatModel.as:116-119). <paramref name="Team"/> is the
/// client's raw team-only flag; the server forces it off outside a team mode (BattlefieldChatModel.java:69-71).
/// </summary>
public sealed record BattleChatSendRequest(string? Text, bool? Team);

/// <summary>
/// <c>battle.chat.message</c> (Server → every member of the battle, or on the team channel every member of the sender's
/// team; the sender included): one battle chat line — the original's <c>addMessage</c> / <c>addTeamMessage</c>
/// (client-to-original BattleChatModel.as:74-84). <paramref name="Team"/> is a <see cref="BattleChatTeams"/> value
/// (<c>none</c> in DM), <paramref name="Rank"/> the sender's roster rank index 1..31, <paramref name="Premium"/> <c>true</c> while the
/// sender's Premium runs (their roster row's <c>premium</c>; owner request of 2026-10-25) and null, absent, otherwise.
/// </summary>
public sealed record BattleChatMessagePayload(
    string BattleId,
    long Id,
    string PlayerId,
    string Username,
    int Rank,
    string Team,
    bool TeamOnly,
    string Text,
    DateTime SentAtUtc,
    bool? Premium = null);

/// <summary>
/// <c>battle.chat.system</c> (Server → the sender only): the reply to a battle chat command — the reference's
/// <c>sendSystemMessage(text, player)</c> (server-main BattlefieldChatModel.java:335-340).
/// </summary>
public sealed record BattleChatSystemPayload(string BattleId, string Code, string Text);

/// <summary>
/// <c>battle.spectator.message</c> (Server → every player and every spectator of the battle; spectator mode, 0.2.1,
/// docs/BATTLE_SPEC.md §8.9): one chat line typed by a spectator — the reference's <c>spectator_message</c>
/// (server-main SpectatorChatModel.java:172 <c>sendToAllPlayers(Type.BATTLE, CHAT_SPECTATOR_COMAND, message)</c>, which
/// players render as the dedicated spectator line, client-main ChatModel.as:181-184). ASSUMPTION S1: the reference
/// carries only the text; the port adds <paramref name="BattleId"/> (the client filters frames by battle as it does for
/// <c>battle.chat.message</c>), a hub-wide increasing <paramref name="Id"/> (the battle chat's own counter, for ordering)
/// and <paramref name="From"/> (the spectator's username) so the players' chat can label the line.
/// </summary>
public sealed record BattleSpectatorMessagePayload(string BattleId, long Id, string From, string Text, DateTime SentAtUtc);

/// <summary>The <c>team</c> values of <see cref="BattleChatMessagePayload"/>: the sender's team, or <c>none</c> in DM.</summary>
public static class BattleChatTeams
{
    public const string Red = "red";
    public const string Blue = "blue";
    public const string None = "none";
}

/// <summary>
/// The <c>code</c> of a <see cref="ChatSystemPayload"/> / <see cref="BattleChatSystemPayload"/> (docs/CHAT_COMMANDS_SPEC.md
/// §3.6). The client translates <c>CHAT_SYS_&lt;CODE&gt;</c> (in battle first <c>BATTLE_CHAT_SYS_&lt;CODE&gt;</c>).
/// </summary>
public static class ChatSystemCodes
{
    /// <summary>An unknown command, or one the sender's role may not use (ChatLobby.java:90-93, BattlefieldChatModel.java:86-89).</summary>
    public const string UnknownCommand = "unknown_command";

    /// <summary>A command without its amount (BattlefieldChatModel.java:103-106, :115-118).</summary>
    public const string NotEnoughArguments = "not_enough_arguments";

    /// <summary>An amount that is not an integer (ASSUMPTION A4/A6: the reference reads it as Integer.MAX_VALUE).</summary>
    public const string InvalidNumber = "invalid_number";

    /// <summary><c>/addscore</c> would take the total below 0 (ChatLobby.java:519-523).</summary>
    public const string NegativeExperience = "negative_experience";

    /// <summary><c>/addpaint</c> named a player no account has (owner request of 2026-10-06).</summary>
    public const string PlayerNotFound = "player_not_found";

    /// <summary><c>/addpaint</c> named a paint the garage does not have (by id, English or Russian name).</summary>
    public const string PaintNotFound = "paint_not_found";

    /// <summary><c>/addpaint</c>: the player already owns that paint.</summary>
    public const string PaintAlreadyOwned = "paint_already_owned";

    /// <summary>
    /// <c>/addpaint</c> succeeded: the one success line a command sends (to the admin alone; its text carries the paint and the
    /// player, so the server's English text is what the client shows).
    /// </summary>
    public const string PaintAdded = "paint_added";

    /// <summary>
    /// <c>/addcont</c> succeeded: the admin's one success line (its text carries the count and the player, so the server's English
    /// text is what the client shows, as for <see cref="PaintAdded"/>).
    /// </summary>
    public const string ContainersAdded = "containers_added";

    /// <summary>
    /// <c>/unlockgarage</c> answered: the sender's one line, with how many paints were new to them (or that they already had every
    /// one); the text carries the numbers, so the server's English text is what the client shows, as for <see cref="PaintAdded"/>.
    /// </summary>
    public const string GarageUnlocked = "garage_unlocked";

    /// <summary>
    /// <c>/addprem</c> succeeded (owner request of 2026-10-25): the admin's one success line; its text carries the days, the player
    /// and the new end, so the server's English text is what the client shows, as for <see cref="PaintAdded"/>.
    /// </summary>
    public const string PremiumAdded = "premium_added";

    /// <summary><c>/dropgold</c> typed in the lobby chat (ASSUMPTION A15).</summary>
    public const string NotInBattle = "not_in_battle";

    /// <summary><c>/dropgold</c> in a PRO battle without bonuses (ASSUMPTION A15).</summary>
    public const string BonusesDisabled = "bonuses_disabled";

    /// <summary><c>/dropgold</c> on a map with no free gold region (ASSUMPTION A15; the ErrorCodes text, DECISIONS X3).</summary>
    public const string NoGoldRegion = "no_gold_region";

    /// <summary><c>/dropgold</c> in the round's finish window (ASSUMPTION A15).</summary>
    public const string RoundFinished = "round_finished";

    /// <summary>
    /// The English text of <paramref name="code"/>, verbatim from docs/CHAT_COMMANDS_SPEC.md §3.6 — the fallback the client
    /// shows when it lacks the key. <paramref name="battle"/> picks the battle chat's wording of <see cref="UnknownCommand"/>
    /// ("Command unknown", BattlefieldChatModel.java:87) over the lobby's ("Unknown command", ChatLobby.java:91). An
    /// unknown code gives the code itself (ASSUMPTION: never sent; it keeps the line readable).
    /// </summary>
    public static string DefaultText(string code, bool battle) => code switch
    {
        UnknownCommand => battle ? "Command unknown" : "Unknown command",
        NotEnoughArguments => "Not enough arguments",
        InvalidNumber => "Invalid number",
        NegativeExperience => "[SERVER]: Your experience points must not be negative!",
        NotInBattle => "You are not in a battle",
        BonusesDisabled => "Bonuses are disabled in this battle",
        NoGoldRegion => "There is no free place for a gold box.",
        RoundFinished => "The round is over. Try again after the restart.",
        PlayerNotFound => "Player not found",
        PaintNotFound => "Paint not found",
        PaintAlreadyOwned => "The player already owns this paint",
        _ => code,
    };
}
