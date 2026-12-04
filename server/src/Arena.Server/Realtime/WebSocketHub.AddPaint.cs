using Arena.Contracts.Chat;
using Arena.Contracts.Realtime;
using Arena.Server.Chat;
using Arena.Server.Garage;

namespace Arena.Server.Realtime;

/// <summary>
/// <c>/addpaint &lt;player&gt; &lt;paint&gt;</c> (admin only; owner request of 2026-10-06, docs/CHAT_COMMANDS_SPEC.md §3.7): gives a
/// named player any paint of the garage — the container-only TLVK paints included — without rank, price or sale. The first
/// command that acts on ANOTHER player. The garage is REST-only, so the target sees the paint when its garage next loads; the
/// admin hears one system line (<c>paint_added</c>, with the paint's and the player's names) — a deliberate deviation from "a
/// successful command sends no text reply" (the <c>/addbot</c> lines are the precedent): an admin acting on someone else has no
/// <c>profile.updated</c> of their own to look at.
/// </summary>
public sealed partial class WebSocketHub
{
    private readonly GarageService? _garage;

    /// <summary>
    /// The first argument is the account name (the 3-20 letters, digits and underscores of <c>Validation</c> never contain a space,
    /// so one token is enough); every following token is the paint, which may have spaces ("Liquid Metal"). The outcome string is
    /// what the command log line prints: who got what.
    /// </summary>
    private async Task<string> RunAddPaintAsync(
        PlayerConnection connection, ChatCommand command, ChatChannel channel, string? battleId, CancellationToken cancellationToken)
    {
        async Task<string> Reply(string code, string? text = null)
        {
            if (channel == ChatChannel.Battle && battleId is not null)
            {
                await SendAsync(connection, MessageTypes.BattleChatSystem,
                    new BattleChatSystemPayload(battleId, code, text ?? ChatSystemCodes.DefaultText(code, battle: true)), cancellationToken)
                    .ConfigureAwait(false);
            }
            else
            {
                await SendAsync(connection, MessageTypes.ChatSystem,
                    new ChatSystemPayload(code, text ?? ChatSystemCodes.DefaultText(code, battle: false)), cancellationToken)
                    .ConfigureAwait(false);
            }

            return code;
        }

        if (command.Args.Count < 2)
        {
            return await Reply(ChatSystemCodes.NotEnoughArguments).ConfigureAwait(false);
        }

        if (_garage is null)
        {
            return await Reply(ChatSystemCodes.UnknownCommand).ConfigureAwait(false);
        }

        var target = await _players.GetByUsernameAsync(command.Args[0], cancellationToken).ConfigureAwait(false);
        if (target is null)
        {
            return await Reply(ChatSystemCodes.PlayerNotFound).ConfigureAwait(false);
        }

        var query = string.Join(' ', command.Args.Skip(1));
        if (!_garage.Catalog.TryFindPaint(query, out var paint))
        {
            return await Reply(ChatSystemCodes.PaintNotFound).ConfigureAwait(false);
        }

        var granted = await _garage.GrantPaintAsync(target.Id, paint.Id, cancellationToken).ConfigureAwait(false);
        if (!granted.IsSuccess)
        {
            return granted.ErrorCode == ErrorCodes.AlreadyOwned
                ? await Reply(ChatSystemCodes.PaintAlreadyOwned).ConfigureAwait(false)
                : $"failed: {granted.ErrorCode}";
        }

        await Reply(ChatSystemCodes.PaintAdded, $"Added paint {paint.Name.En} ({paint.Id}) to {target.Username}.").ConfigureAwait(false);
        return $"ok, gave {paint.Id} to {target.Username}";
    }
}
