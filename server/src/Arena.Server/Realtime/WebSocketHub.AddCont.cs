using Arena.Contracts.Chat;
using Arena.Server.Chat;
using Arena.Server.Garage.Containers;

namespace Arena.Server.Realtime;

/// <summary>
/// <c>/addcont &lt;player&gt; &lt;count&gt;</c> (admin only; owner request of 2026-10-06, docs/CHAT_COMMANDS_SPEC.md §3.8): adds
/// <c>count</c> of the default container to a named player's garage, with no price or rank — the reference's
/// <c>ContainerSystem.giveContainer</c> behind <see cref="ContainerService.GrantAsync"/>, which the shop, promo codes and battle
/// pass of the reference would call and this server has none of. The stack stops at <see cref="ContainerCatalog.MaxContainerStack"/>.
/// The garage is REST-only, so the target sees the new count when its garage next loads; the admin hears one system line
/// (<c>containers_added</c>, with the count and the player's name), as for <c>/addpaint</c>.
/// </summary>
public sealed partial class WebSocketHub
{
    private readonly ContainerService? _containers;

    /// <summary>
    /// The first argument is the account name (never contains a space), the second a whole number of at least 1; a token that is
    /// not one answers <c>invalid_number</c> before the player is looked up. The outcome string is what the command log line
    /// prints: who got how many.
    /// </summary>
    private async Task<string> RunAddContAsync(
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

        if (_containers is null)
        {
            return await Reply(ChatSystemCodes.UnknownCommand).ConfigureAwait(false);
        }

        if (!ChatCommandParser.TryParseInt(command.Args[1], out var count) || count < 1)
        {
            return await Reply(ChatSystemCodes.InvalidNumber).ConfigureAwait(false);
        }

        var target = await _players.GetByUsernameAsync(command.Args[0], cancellationToken).ConfigureAwait(false);
        if (target is null)
        {
            return await Reply(ChatSystemCodes.PlayerNotFound).ConfigureAwait(false);
        }

        var granted = await _containers.GrantAsync(target.Id, ContainerCatalog.DefaultContainerId, count, cancellationToken)
            .ConfigureAwait(false);
        if (!granted.IsSuccess)
        {
            return $"failed: {granted.ErrorCode}";
        }

        await Reply(ChatSystemCodes.ContainersAdded, $"Added {count} container(s) to {target.Username}.").ConfigureAwait(false);
        return $"ok, gave {count} to {target.Username}";
    }
}
