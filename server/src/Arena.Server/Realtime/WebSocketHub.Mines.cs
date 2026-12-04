using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;

namespace Arena.Server.Realtime;

/// <summary>
/// The mines (supplies rebuild, docs/SUPPLIES_SPEC.md §1.7 / §3.4 / §3.6, docs/PROTOCOL.md "Mines"; owner request of 2026-09-24:
/// TankiVerse parity):
/// <list type="bullet">
/// <item>the 50 ms arming clock (<see cref="PublishMineTicksAsync"/>, run by <see cref="MineTicker"/>);</item>
/// <item><c>battle.mine.touch</c> (<see cref="HandleBattleMineTouchAsync"/>): validated by <see cref="MineService.Touch"/>, then the
/// explosion, the damage and — at zero health — the kill, in the reference's order (<c>hit_mine</c> → <c>change_health</c> →
/// <c>kill_tank;…;mine;…</c> → the victim's <c>remove_mines</c>);</item>
/// <item>an owner's mines removed (<see cref="RemoveMinesAsync"/>) and the joiner's <c>battle.mine.state</c>
/// (<see cref="SendMineSnapshotAsync"/>).</item>
/// </list>
/// Every mine event goes out in the order it happened, through one gate.
/// </summary>
public sealed partial class WebSocketHub
{
    private readonly MineService _mines;

    /// <summary>One publisher of mine events at a time, so the clock's and a handler's leave in the order they happened.</summary>
    private readonly SemaphoreSlim _minePublishGate = new(1, 1);

    /// <summary>One pass of the mines' clock: the mines whose 2 000 ms are up arm, and every queued mine event is published.</summary>
    public async Task PublishMineTicksAsync()
    {
        _mines.Tick();
        if (!_mines.HasEvents) return;
        BeginClockPass();
        await PublishMineEventsAsync().ConfigureAwait(false);
    }

    /// <summary>
    /// Sends every queued mine event (<see cref="MineService.TakeEvents"/>) to its battle, in order, through one gate. A
    /// WebSocket use's <c>battle.mine.placed</c> is held for its answer: only <paramref name="answeredPlayerId"/> = the owner
    /// (<see cref="HandleBattleSupplyUseAsync"/>) sends it, after <c>battle.supply.used</c> (fix pass, review finding 4).
    /// </summary>
    private async Task PublishMineEventsAsync(string? answeredPlayerId = null)
    {
        if (!_mines.HasEvents) return;
        await _minePublishGate.WaitAsync().ConfigureAwait(false);
        try
        {
            // Final fix pass (publish gates): never hold the gate for a peer's send bound (QueueFanOutsHere).
            QueueFanOutsHere();
            foreach (var mineEvent in _mines.TakeEvents(answeredPlayerId))
            {
                try
                {
                    await BroadcastToBattleAsync(mineEvent.BattleId, mineEvent.MessageType, mineEvent.Payload).ConfigureAwait(false);
                }
                catch (Exception ex)
                {
                    _logger.LogError(ex, "Publishing {Type} of battle {BattleId} failed", mineEvent.MessageType, mineEvent.BattleId);
                }
            }
        }
        finally
        {
            _minePublishGate.Release();
        }
    }

    /// <summary>
    /// Every mine of <paramref name="ownerId"/> in <paramref name="battleId"/> goes (<c>playerDied</c>, BattleMinesModel.java:84-90)
    /// and, when one did, <c>battle.mine.removed</c> of <paramref name="reason"/> is published. The owner's death, leave,
    /// equipment change or team switch.
    /// </summary>
    private async Task RemoveMinesAsync(string? battleId, string ownerId, string reason)
    {
        if (string.IsNullOrEmpty(battleId)) return;
        _mines.RemoveOwner(battleId, ownerId, reason);
        await PublishMineEventsAsync().ConfigureAwait(false);
    }

    /// <summary>
    /// <c>battle.mine.touch</c> — the reference's <c>battle;mine_hit;&lt;mineId&gt;</c> (client-main BattleMinesModel.as:302-348 →
    /// BattlefieldPlayerController.java:263-266 → BattleMinesModel.java:92-108). The hub supplies what it knows — whether the
    /// sender is an active tank, its team, the body centre and age of its latest stored pose, its hull's bounding radius — and
    /// <see cref="MineService.Touch"/> decides. A malformed payload is <c>invalid_payload</c> and a sender in no battle
    /// <c>not_in_battle</c> (errors, the house rule); any other refusal is <c>battle.mine.refused</c> to the sender only. A valid
    /// touch: <c>battle.mine.exploded</c> → <c>battle.damaged</c> (<see cref="CombatService.ApplyMineDamage"/>: the owner as the
    /// source, the anchor as the point, no impulse — it travels in the explosion) → on a kill the flag drop and point leave, the
    /// round's kill, <c>battle.killed</c> with <c>turretId</c> "mine" and the owner as the killer, the victim's own mines and
    /// effects (<see cref="OnTankOffFieldAsync"/>) and the roster. Dropped silently in the finish window (the dispatch gate).
    /// </summary>
    private async Task HandleBattleMineTouchAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleMineTouchRequest>(payload, out var request) || string.IsNullOrWhiteSpace(request.MineId))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleMineTouch, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null || _battles.ModeOf(battleId) is not BattleMode mode)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleMineTouch, cancellationToken).ConfigureAwait(false);
            return;
        }

        var mineId = request.MineId.Trim();
        var pose = _tankStates.LatestWithAge(battleId, connection.PlayerId);
        var hull = HullGeometry.Of(_combat.TryGetLoadout(connection.PlayerId, battleId)?.HullId);
        Team? team = _battles.TryGetTeam(battleId, connection.PlayerId, out var side) ? side : null;
        var context = new MineTouchContext(
            _combat.IsActive(battleId, connection.PlayerId),
            team,
            pose is { } stored ? HullGeometry.Centre(stored.State.Position, stored.State.Rotation, hull) : null,
            pose?.Age,
            hull.BoundingRadius,
            BattleService.IsTeamMode(mode),
            // Fix pass (review finding 3): a dead (or phantom, joining, gone) owner's mine is already gone in the reference
            // (removed at the death, BattleMinesModel.java:84-90); here its removal follows the kill line, so in between a touch
            // is refused mine_not_found instead of crediting the dead owner.
            OwnerOnField: owner => _combat.IsActive(battleId, owner));
        var verdict = _mines.Touch(battleId, connection.PlayerId, mineId, context);
        if (!verdict.Exploded)
        {
            LogRefusal(MessageTypes.BattleMineTouch, verdict.Refusal!, connection.PlayerId, mineId);
            await SendAsync(connection, MessageTypes.BattleMineRefused, new BattleMineRefusedPayload(battleId, mineId, verdict.Refusal!),
                cancellationToken).ConfigureAwait(false);
            return;
        }

        // The state already changed (the mine is gone): everything below goes out whatever happens to the sender's socket.
        _logger.LogInformation("Battle {BattleId}: mine {MineId} of {OwnerId} exploded under {PlayerId}", battleId, mineId, verdict.OwnerId,
            connection.PlayerId);
        await PublishMineEventsAsync().ConfigureAwait(false);
        // A player's client throws its own tank on `battle.mine.exploded`; a bot has no client, its worker throws it.
        _bots?.ObserveMineBlast(battleId, connection.PlayerId, verdict.Anchor!, MineService.Impulse);
        var hit = _combat.ApplyMineDamage(battleId, verdict.OwnerId!, connection.PlayerId, verdict.Anchor!);
        if (hit is null)
        {
            return;
        }

        var damage = hit.Damage;
        // The victim's health to its audience only (WC-5): the victim, the mine's owner, the spectators and the victim's team.
        await PublishHealthAsync(battleId, MessageTypes.BattleDamaged, new BattleDamagedPayload(
            damage.PlayerId, damage.Health, damage.MaxHealth, damage.SourcePlayerId, damage.Damage,
            damage.Impulse, damage.Point, damage.Direction), damage.PlayerId, damage.SourcePlayerId).ConfigureAwait(false);
        if (hit.Kill is not { } kill)
        {
            return;
        }

        RecordRoundKill(battleId, kill, DropKilledObjectives(battleId, kill.VictimId));
        await BroadcastToBattleAsync(battleId, MessageTypes.BattleKilled,
            new BattleKilledPayload(kill.VictimId, kill.KillerId, kill.TurretId, kill.RespawnInMs)).ConfigureAwait(false);
        await OnTankOffFieldAsync(battleId, kill.VictimId, MineRemovedReasons.Death).ConfigureAwait(false);
        var battle = _battles.TryGet(battleId);
        if (battle is not null)
        {
            await PublishBattleUpsertedAsync(battle).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// The joiner's <c>battle.mine.state</c>, right after the gold snapshot (HandleBattleJoinAsync): every mine of the battle with
    /// its arming state — <c>init_mines</c> (BattleMinesModel.java:46-48), whose "all armed" is not copied. Only when non-empty.
    /// Supplies fix pass (rt, late-join race): taken AND sent under <see cref="_minePublishGate"/>. The joiner is already a battle
    /// member, so without the gate a <c>placed</c> / <c>armed</c> / <c>removed</c> broadcast could reach it between the snapshot's
    /// creation and its send, and the client's wholesale replace would then keep the stale state (an armed mine left blinking
    /// unarmed for good). Under the gate every event published before the snapshot is already in it, and every later one
    /// reaches the joiner after it (one queued before the snapshot arrives after it as a harmless repeat). Final fix pass
    /// (publish gates): the send is only QUEUED under the gate (the joiner's send lock is taken or queued when
    /// <see cref="ConnectionRegistry.SendToAllAsync"/> returns, which keeps that order) and awaited after it is released, so a
    /// joiner that stops reading holds no gate.
    /// </summary>
    private async Task SendMineSnapshotAsync(PlayerConnection connection, BattleDto joined, CancellationToken cancellationToken)
    {
        var delivery = Task.CompletedTask;
        await _minePublishGate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            var snapshot = _mines.Snapshot(joined.Id);
            if (snapshot is not null)
            {
                // Bounded like a broadcast (ConnectionRegistry.SendTimeout; a joiner that stops reading is aborted and resyncs).
                delivery = _registry.SendToAllAsync([connection], _registry.Serialize(MessageTypes.BattleMineState, snapshot),
                    cancellationToken);
            }
        }
        finally
        {
            _minePublishGate.Release();
        }

        await delivery.ConfigureAwait(false);
    }

    /// <summary>TEST SEAM (internal): the mine service, for the WebSocket tests.</summary>
    internal MineService Mines => _mines;
}
