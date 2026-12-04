using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Chat;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Chat;

namespace Arena.Server.Realtime;

/// <summary>
/// The battle chat (docs/CHAT_COMMANDS_SPEC.md §4; owner request of 2026-09-24: a battle chat copied from the decompiled
/// original client): <c>battle.chat.send</c> in, <c>battle.chat.message</c> out to the battle — or, on the team channel,
/// to the sender's team only, as the original's separate <c>addMessage</c> / <c>addTeamMessage</c> imply
/// (client-to-original BattleChatModel.as:74-84; ASSUMPTION A19: the TankiVerse server instead sends team lines to
/// everyone, BattlefieldChatModel.java:290-293, :349-351, which is not ported). A text starting with <c>/</c> is a
/// command (WebSocketHub.Commands.cs). No history and no join snapshot (A37: the reference keeps none).
/// <para>
/// Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): every line — team-only ones included — also reaches the battle's
/// spectators (ASSUMPTION S3: the reference delivers every chat line to spectators, BattlefieldChatModel.java:350 →
/// <c>sendToAllPlayers</c>, so the port's team-only rule A19 applies to players only). A spectator's own line is
/// <c>battle.spectator.message</c> (WebSocketHub.Spectator.cs).
/// </para>
/// </summary>
public sealed partial class WebSocketHub
{
    /// <summary>Last <see cref="BattleChatMessagePayload.Id"/> handed out: hub-wide, strictly increasing.</summary>
    private long _battleChatNextId;

    /// <summary>
    /// <c>battle.chat.send</c>. A malformed payload is <c>invalid_payload</c> and a sender in no battle <c>not_in_battle</c>
    /// (the house rule for a one-off request); a command goes to <see cref="HandleChatCommandAsync"/>; a line takes the
    /// sender's rate window (<see cref="ChatService.TryConsume"/>, shared with the lobby chat and the commands, A17) and is
    /// then delivered. Not in the finish window's drop gate: the chat and its commands work there, as the reference's chat
    /// is not locked then (A29).
    /// </summary>
    private async Task HandleBattleChatSendAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleChatSendRequest>(payload, out var request))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleChatSend, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            // Spectator mode: no seat, but watching a battle → the spectator chat (WebSocketHub.Spectator.cs).
            var watched = _battles.SpectatedBattleIdOf(connection.PlayerId);
            if (watched is not null)
            {
                await HandleSpectatorChatAsync(connection, request, watched, cancellationToken).ConfigureAwait(false);
                return;
            }

            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleChatSend, cancellationToken).ConfigureAwait(false);
            return;
        }

        if (ChatCommandParser.IsCommand(ChatService.Sanitize(request.Text)))
        {
            await HandleChatCommandAsync(connection, request.Text, ChatChannel.Battle, battleId, cancellationToken).ConfigureAwait(false);
            return;
        }

        var refused = _chat.TryConsume(connection.PlayerId, request.Text, out var text);
        if (refused is not null)
        {
            LogRefusal(MessageTypes.BattleChatSend, refused, connection.PlayerId, string.Empty);
            await SendErrorAsync(connection, refused, MessageTypes.BattleChatSend, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battle = _battles.TryGet(battleId);
        if (battle is null || !_battles.TryGetTeam(battleId, connection.PlayerId, out var senderTeam))
        {
            // The battle ended, or the sender left it, between the seat lookup and now.
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleChatSend, cancellationToken).ConfigureAwait(false);
            return;
        }

        var teamMode = BattleService.IsTeamMode(battle.Mode);
        // The server forces the team flag off outside a team mode (BattlefieldChatModel.java:69-71): the original client
        // sends its raw _teamOnly, true on the first open even in DM (client-to-original BattleChat.as:158-162, :346).
        var teamOnly = request.Team == true && teamMode;
        var row = battle.Red.Concat(battle.Blue).FirstOrDefault(p => string.Equals(p.Id, connection.PlayerId, StringComparison.Ordinal));
        var message = new BattleChatMessagePayload(
            battle.Id,
            Interlocked.Increment(ref _battleChatNextId),
            connection.PlayerId,
            connection.Username,
            row?.Rank ?? BattleService.RecruitRank,
            teamMode ? senderTeam.ToWire() : BattleChatTeams.None,
            teamOnly,
            text,
            _timeProvider.GetUtcNow().UtcDateTime,
            // Premium account (owner request of 2026-10-25): the sender's roster stamp, kept current by grants and the expiry sweep.
            Premium: row?.Premium == true ? true : null);

        // The audience (spectator mode): members and spectators; a team-only line skips the OTHER team's players, never a
        // spectator (S3) — a spectator is on no roster, so TryGetTeam is false for them.
        var members = _battles.AudienceIds(battle.Id);
        var targets = new List<PlayerConnection>(members.Length);
        foreach (var memberId in members)
        {
            if (teamOnly && _battles.TryGetTeam(battle.Id, memberId, out var memberTeam) && memberTeam != senderTeam)
            {
                continue;
            }

            if (_registry.TryGetByPlayer(memberId, out var peer))
            {
                targets.Add(peer);
            }
        }

        // State already changed (the rate window): delivered whatever happens to the sender's own socket, bounded per peer
        // (ConnectionRegistry.SendTimeout) like every broadcast.
        await _registry.SendToAllAsync(targets, _registry.Serialize(MessageTypes.BattleChatMessage, message), CancellationToken.None)
            .ConfigureAwait(false);
    }
}
