using System.Globalization;
using Arena.Contracts.Chat;
using Arena.Server.Chat;
using Arena.Server.Players;

namespace Arena.Server.Realtime;

/// <summary>
/// <c>/addprem &lt;player&gt; &lt;days&gt;</c> (admin only; owner request of 2026-10-25, docs/CHAT_COMMANDS_SPEC.md §3.10): gives a named
/// player <c>days</c> days of Premium (1..<see cref="PremiumService.MaxGrantDays"/>), from now or from the end of the premium they
/// already have — with the premium paint and the welcome greeting in the same transaction (<see cref="PremiumService.GrantDaysAsync"/>).
/// RSC's <c>/addpremium</c> credits the admin who typed it instead of the player it names; that defect is not ported: the TARGET
/// gets the days. The target, when online, hears <c>profile.updated</c> (the new <c>premiumUntilUtc</c>, and <c>premiumWelcome</c>
/// when this started a premium) and <c>garage.updated</c> (the paint), and their battle roster row is re-stamped; the admin hears
/// one system line (<c>premium_added</c>), as for <c>/addcont</c>.
/// </summary>
public sealed partial class WebSocketHub
{
    /// <summary>
    /// The first argument is the account name (never contains a space), the second a whole number of days; a token that is not
    /// one, or one outside 1..<see cref="PremiumService.MaxGrantDays"/>, answers <c>invalid_number</c> before the player is looked
    /// up. The outcome string is what the command log line prints: who got how many days.
    /// </summary>
    private async Task<string> RunAddPremAsync(
        PlayerConnection connection, ChatCommand command, ChatChannel channel, string? battleId, CancellationToken cancellationToken)
    {
        async Task<string> Reply(string code, string? text = null)
        {
            await SendChatReplyAsync(connection, channel, battleId, code, cancellationToken, text).ConfigureAwait(false);
            return code;
        }

        if (command.Args.Count < 2)
        {
            return await Reply(ChatSystemCodes.NotEnoughArguments).ConfigureAwait(false);
        }

        if (_premium is null)
        {
            return await Reply(ChatSystemCodes.UnknownCommand).ConfigureAwait(false);
        }

        if (!ChatCommandParser.TryParseInt(command.Args[1], out var days) || days < 1 || days > PremiumService.MaxGrantDays)
        {
            return await Reply(ChatSystemCodes.InvalidNumber).ConfigureAwait(false);
        }

        var target = await _players.GetByUsernameAsync(command.Args[0], cancellationToken).ConfigureAwait(false);
        if (target is null)
        {
            return await Reply(ChatSystemCodes.PlayerNotFound).ConfigureAwait(false);
        }

        var granted = await _premium.GrantDaysAsync(target.Id, days, cancellationToken).ConfigureAwait(false);
        if (!granted.IsSuccess)
        {
            return $"failed: {granted.ErrorCode}";
        }

        var profile = granted.Player!.ToProfile(_premium.UtcNow);
        await PublishPremiumChangedAsync(target.Id, profile, granted.State).ConfigureAwait(false);
        var until = (granted.Player.PremiumUntilUtc ?? _premium.UtcNow).ToString("yyyy-MM-dd HH:mm 'UTC'", CultureInfo.InvariantCulture);
        await Reply(ChatSystemCodes.PremiumAdded, $"Added {days} day(s) of Premium to {target.Username} (until {until}).").ConfigureAwait(false);
        return $"ok, gave {days} day(s) to {target.Username}, until {until}";
    }
}
