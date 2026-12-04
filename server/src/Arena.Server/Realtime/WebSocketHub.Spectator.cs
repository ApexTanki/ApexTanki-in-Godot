using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Chat;
using Arena.Contracts.Realtime;
using Arena.Server.Chat;
using Arena.Server.Players;

namespace Arena.Server.Realtime;

/// <summary>
/// Spectator mode, the server half (0.2.1, docs/BATTLE_SPEC.md §8.9, docs/PROTOCOL.md <c>battle.spectate</c>; owner request
/// of 2026-09-26: the reference's admin spectator, TankiVerse parity). A port of the reference's spectator path:
/// <list type="bullet">
/// <item><c>enter_battle_spectator</c> is ignored from a <c>TypeUser.DEFAULT</c> (server-main/.../lobby/LobbyManager.java:279-284)
/// → here the role <c>admin</c> is required, re-read per command like a chat command's, else <c>error forbidden</c>;</item>
/// <item><c>enterInBattleBySpectator</c> (:662-673): the spectator is added to the battle's spectator model and gets
/// <c>init_battle_model</c> with <c>"spectator": true</c> (JSONUtils.java:699-707) → <c>battle.joined { battleId, spectator: true }</c>
/// with no team, then this battle's <c>battle.upserted</c> to the spectator alone (the client builds the remote tanks from
/// the roster — the reference's <c>sendAllTanks</c>, SpectatorController.java:66), then the same late-join snapshots a joiner
/// gets (<c>SpectatorController.initUser</c>, :52-76 → <see cref="SendBattleSnapshotsAsync"/>);</item>
/// <item>every battle broadcast reaches the spectators (<c>sendToAllPlayers</c>, BattlefieldModel.java:508-528 →
/// <see cref="BattleTargets"/>, <see cref="RelayTankState"/>, the battle chat), and spectators are never on a roster;</item>
/// <item>a spectator sends only chat and leave (<c>SpectatorController.executeCommand</c>, :32-50): every combat, objective,
/// supply and bonus message from one is <c>not_in_battle</c>, the hub's existing answer for a connection with no seat;</item>
/// <item>a spectator's <c>/command</c> runs the battle chat's command set (<c>SpectatorChatModel.onMessage</c>, :40-172;
/// <c>spawngold</c> :118-122 → <c>/dropgold</c>), plain text goes out as <c>spectator_message</c> to players and spectators
/// (:172) → <see cref="HandleSpectatorChatAsync"/>;</item>
/// <item>leave, disconnect and the 4409 replacement end the stay (<c>spectatorController.onDisconnect()</c>,
/// LobbyManager.java:870-895, :1201-1203) — <see cref="HandleBattleLeaveAsync"/> and <see cref="DropSeat"/>.</item>
/// </list>
/// </summary>
public sealed partial class WebSocketHub
{
    /// <summary>
    /// <c>battle.spectate</c>: a malformed payload or a blank id is <c>invalid_payload</c>; a non-admin is <c>forbidden</c>
    /// (the role is read from the account on every call, no cache, as <see cref="HandleChatCommandAsync"/> does, so a
    /// <c>set-role</c> applies at once); the rest is <see cref="Arena.Server.Battles.BattleService.Spectate"/>'s
    /// (<c>battle_not_found</c>, <c>already_in_battle</c>). Success: <c>battle.joined</c> with <c>spectator: true</c>, the
    /// watched battle's record to the spectator alone, the snapshots. The roster did not change, so nothing is broadcast.
    /// </summary>
    private async Task HandleBattleSpectateAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<SpectateBattleRequest>(payload, out var request) || string.IsNullOrWhiteSpace(request.BattleId))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleSpectate, cancellationToken).ConfigureAwait(false);
            return;
        }

        var record = await _players.GetByIdAsync(connection.PlayerId, cancellationToken).ConfigureAwait(false);
        if (record is null || !string.Equals(record.Role, PlayerRoles.Admin, StringComparison.Ordinal))
        {
            LogRefusal(MessageTypes.BattleSpectate, ErrorCodes.Forbidden, connection.PlayerId, string.Empty);
            await SendErrorAsync(connection, ErrorCodes.Forbidden, MessageTypes.BattleSpectate, cancellationToken).ConfigureAwait(false);
            return;
        }

        var result = _battles.Spectate(connection.PlayerId, request.BattleId.Trim());
        if (!result.IsSuccess)
        {
            LogRefusal(MessageTypes.BattleSpectate, result.ErrorCode ?? ErrorCodes.InternalError, connection.PlayerId, string.Empty);
            await SendErrorAsync(connection, result.ErrorCode ?? ErrorCodes.InternalError, MessageTypes.BattleSpectate, cancellationToken)
                .ConfigureAwait(false);
            return;
        }

        var battle = result.Battle!;
        // "User X enter in battle by spectator." (LobbyManager.java:672).
        _logger.LogInformation("Player {PlayerId} enters battle {BattleId} as spectator", connection.PlayerId, battle.Id);

        await SendAsync(connection, MessageTypes.BattleJoined, new BattleJoinedPayload(battle.Id, null, Spectator: true), cancellationToken)
            .ConfigureAwait(false);
        await SendAsync(connection, MessageTypes.BattleUpserted, new BattleUpsertedPayload(battle), cancellationToken).ConfigureAwait(false);
        await SendBattleSnapshotsAsync(connection, battle, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// A spectator's <c>battle.chat.send</c> (<c>SpectatorChatModel.onMessage</c>, SpectatorChatModel.java:40-172). A
    /// <c>/command</c> runs through <see cref="HandleChatCommandAsync"/> on the battle channel with the watched battle —
    /// <c>/dropgold</c> works with no seat (the reference's <c>spawngold</c>, :118-122), <c>/addcry</c> and <c>/addscore</c>
    /// too (a roster re-stamp finds no row and is skipped). A text takes the sender's rate window and length gate exactly
    /// as a player's line does (<see cref="ChatService.TryConsume"/>, the same <c>error</c> codes) and goes out as
    /// <c>battle.spectator.message</c> to every player AND spectator of the battle (<c>sendToAllPlayers</c>, :172). The
    /// <c>team</c> flag is ignored (ASSUMPTION S4: the reference has no spectator team channel).
    /// </summary>
    private async Task HandleSpectatorChatAsync(
        PlayerConnection connection, BattleChatSendRequest request, string battleId, CancellationToken cancellationToken)
    {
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

        var message = new BattleSpectatorMessagePayload(
            battleId,
            Interlocked.Increment(ref _battleChatNextId),
            connection.Username,
            text,
            _timeProvider.GetUtcNow().UtcDateTime);

        // State already changed (the rate window): delivered whatever happens to the sender's own socket, bounded per peer
        // (ConnectionRegistry.SendTimeout) like every broadcast. BattleTargets is the audience (players + spectators).
        var targets = BattleTargets(battleId) ?? [];
        await _registry.SendToAllAsync(targets, _registry.Serialize(MessageTypes.BattleSpectatorMessage, message), CancellationToken.None)
            .ConfigureAwait(false);
    }
}
