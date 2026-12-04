using System.Globalization;
using Arena.Contracts.Chat;
using Arena.Server.Chat;

namespace Arena.Server.Realtime;

/// <summary>
/// <c>/unlockgarage</c> (every player; owner request of 2026-10-07, docs/CHAT_COMMANDS_SPEC.md §3.9): gives the SENDER every paint
/// the garage has — the container-only TLVK paints included — without rank, price or sale (<see cref="Garage.GarageService.UnlockAllPaintsAsync"/>),
/// and equips nothing. Arguments are ignored. The garage is REST-only, so the paints show when the garage next loads; the sender
/// hears one system line (<c>garage_unlocked</c>, with how many paints were new to them), as <c>/addpaint</c> and <c>/addcont</c> tell
/// the admin.
/// </summary>
public sealed partial class WebSocketHub
{
    private async Task<string> RunUnlockGarageAsync(
        PlayerConnection connection, ChatCommand command, ChatChannel channel, string? battleId, CancellationToken cancellationToken)
    {
        async Task<string> Reply(string code, string? text = null)
        {
            await SendChatReplyAsync(connection, channel, battleId, code, cancellationToken, text).ConfigureAwait(false);
            return code;
        }

        if (_garage is null)
        {
            return await Reply(ChatSystemCodes.UnknownCommand).ConfigureAwait(false);
        }

        var unlocked = await _garage.UnlockAllPaintsAsync(connection.PlayerId, cancellationToken).ConfigureAwait(false);
        if (!unlocked.IsSuccess)
        {
            return $"failed: {unlocked.ErrorCode}";
        }

        var total = unlocked.Total.ToString(CultureInfo.InvariantCulture);
        var text = unlocked.Granted == 0
            ? $"You already own all {total} paints."
            : $"Unlocked {unlocked.Granted.ToString(CultureInfo.InvariantCulture)} paint(s). You now own all {total}.";
        await Reply(ChatSystemCodes.GarageUnlocked, text).ConfigureAwait(false);
        return $"ok, unlocked {unlocked.Granted} of {total}";
    }
}
