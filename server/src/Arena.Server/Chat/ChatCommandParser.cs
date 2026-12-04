using System.Globalization;
using Arena.Server.Players;

namespace Arena.Server.Chat;

/// <summary>
/// One chat command (docs/CHAT_COMMANDS_SPEC.md §3.1): <paramref name="Name"/> is the first token (<c>""</c> for a bare
/// <c>/</c>), <paramref name="Args"/> the rest.
/// </summary>
public sealed record ChatCommand(string Name, IReadOnlyList<string> Args);

/// <summary>
/// The commands this port runs (docs/CHAT_COMMANDS_SPEC.md §3): the reference's <c>addcry</c> and <c>addscore</c>
/// (BattlefieldChatModel.java:102-125, ChatLobby.java:516-532) and its <c>spawngold</c> renamed <c>dropgold</c>, the
/// owner's name (BattlefieldChatModel.java:190-195). Names compare ordinally, case-sensitive, as the reference's
/// <c>switch</c> does (ASSUMPTION A8).
/// </summary>
public static class ChatCommandNames
{
    public const string AddCry = "addcry";
    public const string AddScore = "addscore";
    public const string DropGold = "dropgold";
    public const string AddBot = "addbot";
    public const string RemoveBot = "removebot";

    /// <summary><c>/addpaint &lt;player&gt; &lt;paint&gt;</c> (admin only; owner request of 2026-10-06).</summary>
    public const string AddPaint = "addpaint";

    /// <summary><c>/addcont &lt;player&gt; &lt;count&gt;</c> (admin only; owner request of 2026-10-06): adds containers to a player.</summary>
    public const string AddCont = "addcont";

    /// <summary>
    /// <c>/addprem &lt;player&gt; &lt;days&gt;</c> (admin only; owner request of 2026-10-25): gives a named player 1..3650 days of Premium
    /// (RSC's <c>/addpremium</c>, which credited the admin instead of the target; here the target gets them).
    /// </summary>
    public const string AddPrem = "addprem";

    /// <summary>
    /// <c>/dropcont [count]</c> (admin only; owner request of 2026-10-14): <c>/dropgold</c> for containers — each is announced with the
    /// gold box's flow and falls into a free gold region; whoever takes it gets one container.
    /// </summary>
    public const string DropCont = "dropcont";

    /// <summary><c>/unlockgarage</c> (every player; owner request of 2026-10-07): gives the sender every paint the garage has.</summary>
    public const string UnlockGarage = "unlockgarage";
}

/// <summary>
/// Recognises and tokenises a chat command, shared by the lobby and the battle chat (docs/CHAT_COMMANDS_SPEC.md §3.1).
/// The input is the sanitized text (<see cref="ChatService.Sanitize"/>). Pure.
/// </summary>
public static class ChatCommandParser
{
    /// <summary>
    /// A text whose first character is <c>/</c> is a command, and never a chat line — both reference chats
    /// (<c>message.startsWith("/")</c>, BattlefieldChatModel.java:72, ChatLobby.java:85). Deviation (ASSUMPTION A50):
    /// invisible Unicode format characters (category Cf: U+200B zero-width space, U+FEFF, U+200E, U+2060, …) in front
    /// of the <c>/</c> are skipped, and so is any whitespace among them, so a command pasted with one is still a command
    /// and is never broadcast (§3.2); <see cref="ChatService.Sanitize"/> strips only control characters and trims
    /// whitespace, which stops at the first format character.
    /// </summary>
    public static bool IsCommand(string? text)
    {
        if (string.IsNullOrEmpty(text))
        {
            return false;
        }

        foreach (var ch in text)
        {
            if (!IsFormat(ch) && !char.IsWhiteSpace(ch))
            {
                return ch == '/';
            }
        }

        return false;
    }

    /// <summary>
    /// The reference's <c>message.replace('/', ' ').trim().split(" ")</c> (BattlefieldChatModel.java:74,
    /// ChatLobby.java:87-88): EVERY <c>/</c> becomes a space, then the text is trimmed and split. Deviation (ASSUMPTION A7):
    /// runs of whitespace are one separator, so a double space gives no empty token. Every format character is dropped
    /// first (A50), so none can hide inside a name or an amount.
    /// </summary>
    public static ChatCommand Parse(string? text)
    {
        var visible = new string((text ?? "").Where(ch => !IsFormat(ch)).ToArray());
        var tokens = visible.Replace('/', ' ').Trim().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (tokens.Length == 0)
        {
            return new ChatCommand("", []);
        }

        return new ChatCommand(tokens[0], tokens[1..]);
    }

    /// <summary>
    /// The amount of a command: the token must be <c>^[+-]?[0-9]+$</c> (ASCII digits only: no spaces, separators,
    /// decimals or exponents), and a value outside <see cref="int"/> SATURATES to <see cref="int.MinValue"/> or
    /// <see cref="int.MaxValue"/> however many digits it has — the battle <c>getInt</c>'s <c>Long.parseLong</c> plus clamp
    /// (BattlefieldChatModel.java:361-374). Anything else is false. Deviation (ASSUMPTION A4): the reference maps a parse
    /// failure to <c>Integer.MAX_VALUE</c> (:371-373, ChatLobby.java:611-617); here it is the <c>invalid_number</c> reply.
    /// </summary>
    public static bool TryParseInt(string? token, out int value)
    {
        value = 0;
        if (string.IsNullOrEmpty(token))
        {
            return false;
        }

        var index = 0;
        var negative = false;
        if (token[0] is '+' or '-')
        {
            negative = token[0] == '-';
            index = 1;
        }

        if (index >= token.Length)
        {
            return false;
        }

        // One past the largest magnitude either sign can hold (|int.MinValue|): accumulation stops growing there.
        const long cap = (long)int.MaxValue + 1;
        long magnitude = 0;
        for (var i = index; i < token.Length; i++)
        {
            var ch = token[i];
            if (ch < '0' || ch > '9')
            {
                return false;
            }

            if (magnitude < cap)
            {
                magnitude = Math.Min(cap, (magnitude * 10) + (ch - '0'));
            }
        }

        value = negative
            ? (int)Math.Max(int.MinValue, -magnitude)
            : (int)Math.Min(int.MaxValue, magnitude);
        return true;
    }

    private static bool IsFormat(char ch) => char.GetUnicodeCategory(ch) == UnicodeCategory.Format;
}

/// <summary>
/// Who may run what (docs/CHAT_COMMANDS_SPEC.md §2.4). The owner's decision of 2026-09-24 (ASSUMPTION A2): <c>/addcry</c>
/// and <c>/addscore</c> are open to every player — the reference gave them only to tester, chief and communitymanager
/// (server-main groups/*.group) and blocked <c>TypeUser.DEFAULT</c> from every command (BattlefieldChatModel.java:90-92,
/// ChatLobby.java:94-97). <c>/dropgold</c> is for <see cref="PlayerRoles.Admin"/>, the groups holding <c>spawngold</c>, and so is
/// <c>/addpaint</c> (owner request of 2026-10-06: it gives any paint, container-only ones included, to a named player) and
/// <c>/addcont</c> (the same day: it adds containers to a named player); <c>/dropcont</c> (owner request of 2026-10-14) drops containers
/// from the sky like <c>/dropgold</c> does gold, and <c>/addprem</c> (owner request of 2026-10-25) gives a named player days of Premium.
/// <c>/unlockgarage</c> (owner request of 2026-10-07) is open to
/// every player and not tied to <c>Chat:OpenDevCommands</c>: it gives the sender every paint of the garage.
/// Anything else, <c>""</c> included, is refused, which the caller answers exactly like an unknown command (A3).
/// </summary>
public static class ChatCommandPolicy
{
    /// <summary>
    /// Whether <paramref name="role"/> (normalised: an unknown role is a player) may run command <paramref name="name"/>.
    /// <paramref name="openDevCommands"/> is <c>Chat:OpenDevCommands</c>: with it off, <c>/addcry</c> and <c>/addscore</c> need
    /// <see cref="PlayerRoles.Admin"/> too (<c>/addbot</c> is checked by its own handler: the battle's creator or an admin).
    /// </summary>
    public static bool IsAllowed(string? name, string? role, bool openDevCommands = true)
    {
        var normalized = PlayerRoles.Normalize(role);
        return name switch
        {
            ChatCommandNames.AddCry or ChatCommandNames.AddScore => openDevCommands || normalized == PlayerRoles.Admin,
            ChatCommandNames.AddBot or ChatCommandNames.RemoveBot or ChatCommandNames.UnlockGarage => true,
            ChatCommandNames.DropGold or ChatCommandNames.DropCont or ChatCommandNames.AddPaint or ChatCommandNames.AddCont
                or ChatCommandNames.AddPrem
                => normalized == PlayerRoles.Admin,
            _ => false,
        };
    }
}
