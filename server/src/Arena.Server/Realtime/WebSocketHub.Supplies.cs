using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;

namespace Arena.Server.Realtime;

/// <summary>
/// The in-battle inventory (supplies rebuild, docs/SUPPLIES_SPEC.md §2-§3, docs/PROTOCOL.md "Supplies"; owner request of
/// 2026-09-24: "rebuild entire supplies system", TankiVerse parity):
/// <list type="bullet">
/// <item><c>battle.supply.use</c> (<see cref="HandleBattleSupplyUseAsync"/>): <see cref="BattleSupplyService.UseAsync"/>, answered
/// <c>battle.supply.used</c> or <c>battle.supply.refused</c> to the sender alone, then the effect / mine / gold broadcasts it
/// caused;</item>
/// <item>the effect events of <see cref="CombatService"/> (<see cref="PublishEffectEventsAsync"/>): <c>battle.effect.started</c> /
/// <c>ended</c> to the battle, in the order they happened, through one gate;</item>
/// <item>a tank leaving the field (<see cref="OnTankOffFieldAsync"/>): its mines and its effects, after the kill line;</item>
/// <item>the joiner's <c>battle.effect.state</c> (<see cref="SendEffectSnapshotAsync"/>).</item>
/// </list>
/// </summary>
public sealed partial class WebSocketHub
{
    /// <summary>The one activation path of every supply (WS and legacy REST); null only in a hand-built hub, which then uses no supply.</summary>
    private readonly BattleSupplyService? _supplies;

    /// <summary>One publisher of effect events at a time, so the clock's and a handler's leave in the order they happened.</summary>
    private readonly SemaphoreSlim _effectPublishGate = new(1, 1);

    /// <summary>
    /// <c>battle.supply.use</c> — the reference's <c>battle;activate_item;&lt;id&gt;;x;y;z</c> (client-main InventoryItemModel.as:81-84 →
    /// BattlefieldPlayerController.java:246-254). A malformed payload is <c>invalid_payload</c> and a sender in no battle
    /// <c>not_in_battle</c> (the house rule, as <c>error</c>); every other refusal is <c>battle.supply.refused</c> to the sender
    /// alone — never a toast, the reference refuses silently. An accepted use is <c>battle.supply.used</c> to the sender (the
    /// reference's <c>activate_item;&lt;id&gt;</c> before its <c>enable_effect</c>, InventoryController.java:122-125) and then what it
    /// started: the effect (<c>battle.effect.started</c>), the mine (<c>battle.mine.placed</c>) or the gold box
    /// (<c>battle.notice</c> + <c>battle.gold.announced</c>). Fix pass (review finding 4): the effect's and the mine's
    /// broadcasts are held by their services for this handler (<see cref="BattleSupplyService.UseAsync"/> with
    /// <c>holdBroadcastsForAnswer</c>), which releases them right after the answer — also when the answer's send throws — so a
    /// server clock running in the moment between the commit and the answer cannot put them first (docs/SUPPLIES_SPEC.md §2.4
    /// rule 1). ASSUMPTION: past <see cref="CombatService.HeldForAnswerMaxMs"/> (a stalled socket) any drain releases them, and
    /// the gold path's lines (the goldbox port's queue, not held) may still precede the answer; the clients accept both orders
    /// (a started effect restarts nothing, a duplicate slot time is absorbed by the 300 ms tolerance).
    /// Deliberately NOT in the finish window's drop gate: the service answers <c>not_alive</c>, which releases the client's
    /// in-flight guard.
    /// Returns the supply service's outcome — null when the request never reached it — for a bot's use (<see cref="UseBotSupplyAsync"/>).
    /// </summary>
    private async Task<SupplyUseOutcome?> HandleBattleSupplyUseAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleSupplyUseRequest>(payload, out var request) || string.IsNullOrWhiteSpace(request.ItemId)
            || request.Seq is not int seq)
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleSupplyUse, cancellationToken).ConfigureAwait(false);
            return null;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleSupplyUse, cancellationToken).ConfigureAwait(false);
            return null;
        }

        var requested = request.ItemId.Trim();
        SupplyUseOutcome outcome;
        if (_supplies is null)
        {
            _logger.LogWarning("battle.supply.use from {PlayerId} with no supply service registered", connection.PlayerId);
            outcome = SupplyUseOutcome.Fail(ErrorCodes.ItemNotFound, battleId, requested);
        }
        else
        {
            outcome = await _supplies.UseAsync(connection.PlayerId, requested, cancellationToken, holdBroadcastsForAnswer: true)
                .ConfigureAwait(false);
        }

        var itemId = outcome.ItemId ?? requested;
        if (!outcome.IsSuccess)
        {
            if (outcome.Error == ErrorCodes.NotInBattle)
            {
                await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleSupplyUse, cancellationToken).ConfigureAwait(false);
                return null;
            }

            LogRefusal(MessageTypes.BattleSupplyUse, outcome.Error!, connection.PlayerId, itemId);
            await SendAsync(connection, MessageTypes.BattleSupplyRefused,
                new BattleSupplyRefusedPayload(outcome.BattleId ?? battleId, itemId, seq, outcome.Error!), cancellationToken).ConfigureAwait(false);
            return outcome;
        }

        var activation = outcome.Activation;
        _logger.LogInformation("Battle {BattleId}: {PlayerId} used {ItemId} ({Count} left)", outcome.BattleId, connection.PlayerId, itemId, outcome.Count);
        // The unit is spent whatever happens to the sender's socket: the broadcasts below go out regardless (the answer's send
        // can throw on a cancelled connection), and only after the answer — they were held for it (fix pass, finding 4).
        try
        {
            await SendAsync(connection, MessageTypes.BattleSupplyUsed, new BattleSupplyUsedPayload(
                outcome.BattleId ?? battleId, itemId, seq, outcome.Count, activation?.EffectMs ?? 0,
                activation is null ? [] : activation.Cooldowns), cancellationToken).ConfigureAwait(false);
        }
        finally
        {
            await PublishEffectEventsAsync(answeredPlayerId: connection.PlayerId).ConfigureAwait(false);
            await PublishMineEventsAsync(answeredPlayerId: connection.PlayerId).ConfigureAwait(false);
            await PublishGoldEventsAsync().ConfigureAwait(false);
        }

        return outcome;
    }

    /// <summary>
    /// Sends every queued effect event (<see cref="CombatService.TakeEffectEvents"/>) to its battle, in order, through one gate.
    /// An event about a player who is no longer in that battle is dropped (the clients have dropped the tank). Called after
    /// every handler that can change an effect and at the end of every combat clock pass, which catches the expiries, the
    /// legacy REST uses and the clock's own kills. A death's <c>ended</c> lines are held for their kill site: only
    /// <paramref name="releasePlayerId"/> = the victim (<see cref="OnTankOffFieldAsync"/>) sends them, after the kill line.
    /// A WebSocket use's <c>started</c> is held for its answer: only <paramref name="answeredPlayerId"/> = the user
    /// (<see cref="HandleBattleSupplyUseAsync"/>) sends it, after <c>battle.supply.used</c>.
    /// </summary>
    private async Task PublishEffectEventsAsync(string? releasePlayerId = null, string? answeredPlayerId = null)
    {
        if (!_combat.HasEffectEvents) return;
        await _effectPublishGate.WaitAsync().ConfigureAwait(false);
        try
        {
            // Final fix pass (publish gates): never hold the gate for a peer's send bound (QueueFanOutsHere).
            QueueFanOutsHere();
            foreach (var effectEvent in _combat.TakeEffectEvents(releasePlayerId, answeredPlayerId))
            {
                if (_battles.GetBattleIdOf(effectEvent.PlayerId) != effectEvent.BattleId) continue;
                try
                {
                    await BroadcastToBattleAsync(effectEvent.BattleId, effectEvent.MessageType, effectEvent.Payload).ConfigureAwait(false);
                }
                catch (Exception ex)
                {
                    _logger.LogError(ex, "Publishing {Type} of battle {BattleId} failed", effectEvent.MessageType, effectEvent.BattleId);
                }
            }
        }
        finally
        {
            _effectPublishGate.Release();
        }
    }

    /// <summary>
    /// A tank left the field (a death of any kind, with <see cref="MineRemovedReasons.Death"/>, or an equipment change, with
    /// <see cref="MineRemovedReasons.Equipment"/>): its mines go (<c>playerDied</c>, BattlefieldModel.java:310, :286 →
    /// <c>battle.mine.removed</c>) and its effects' <c>battle.effect.ended</c> "cleared" (queued by the death,
    /// <c>clearEffects</c>) are published — after the kill line, before the roster, in the reference's order
    /// (TankKillModel.java:229-376). Every kill site calls it next to <see cref="DropKilledObjectives"/>.
    /// </summary>
    private async Task OnTankOffFieldAsync(string battleId, string playerId, string reason)
    {
        await RemoveMinesAsync(battleId, playerId, reason).ConfigureAwait(false);
        await PublishEffectEventsAsync(releasePlayerId: playerId).ConfigureAwait(false);
    }

    /// <summary>
    /// The joiner's <c>battle.effect.state</c>, right after the mine snapshot and before <c>battle.combat.states</c>
    /// (HandleBattleJoinAsync): every running effect of the battle with the time it has left, and the joiner's own running
    /// cooldowns — the reference's <c>init_effects</c> (EffectsVisualizationModel.java:25-43; its fixed 60 000 is not copied).
    /// Only when there is something in it. Supplies fix pass (rt, late-join race): taken AND sent under
    /// <see cref="_effectPublishGate"/>, so no <c>started</c> / <c>ended</c> broadcast reaches the joiner between the snapshot's
    /// creation and its send (the client replaces its effects with the snapshot wholesale); an event already queued when the
    /// snapshot is taken is in it, and arrives after it as a harmless repeat. Final fix pass (publish gates): the send is
    /// only QUEUED under the gate — <see cref="ConnectionRegistry.SendToAllAsync"/> has taken or queued the joiner's send lock
    /// when it returns, so every later broadcast still reaches the joiner after the snapshot — and awaited after the gate is
    /// released, so a joiner that stops reading holds no gate (it held every battle's effect events for the 10 s bound).
    /// </summary>
    private async Task SendEffectSnapshotAsync(PlayerConnection connection, BattleDto joined, CancellationToken cancellationToken)
    {
        var delivery = Task.CompletedTask;
        await _effectPublishGate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            var snapshot = _combat.SnapshotEffects(joined.Id, _battles.MemberIds(joined.Id), connection.PlayerId);
            if (snapshot is not null)
            {
                // Bounded like a broadcast (ConnectionRegistry.SendTimeout).
                delivery = _registry.SendToAllAsync([connection], _registry.Serialize(MessageTypes.BattleEffectState, snapshot),
                    cancellationToken);
            }
        }
        finally
        {
            _effectPublishGate.Release();
        }

        await delivery.ConfigureAwait(false);
    }
}
