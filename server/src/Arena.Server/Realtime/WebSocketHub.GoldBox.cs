using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Garage.Containers;

namespace Arena.Server.Realtime;

/// <summary>
/// The server-authoritative gold box (goldbox port, owner request of 2026-09-24: TankiVerse parity, DECISIONS X2-X3;
/// docs/DROP_ZONES_SPEC.md "Gold box", docs/PROTOCOL.md "Gold box"):
/// <list type="bullet">
/// <item>the 100 ms clock (<see cref="PublishGoldTicksAsync"/>, run by <see cref="GoldTicker"/>): the battle fund's steps
/// (<see cref="BattleRoundService.TakeFundUpdates"/>) through the reference's gold threshold, the drops, the expiries;</item>
/// <item><c>battle.bonus.take</c> (<see cref="HandleBattleBonusTakeAsync"/>): validated against the sender's stored pose and
/// life state, one winner, +1000 crystals in the database and a <c>profile.updated</c> to the taker;</item>
/// <item>the join snapshot (<see cref="SendGoldSnapshotAsync"/>, <c>battle.bonus.state</c>).</item>
/// </list>
/// Every gold event goes out in the order it happened, through one gate, with its <c>battle.notice</c> line first — the
/// reference sends its line before the state change (BonusesSpawnService.java:208-212, BonusTakeModel.java:49-58).
/// </summary>
public sealed partial class WebSocketHub
{
    private readonly GoldBoxService _gold;

    /// <summary>One publisher of gold events at a time, so the clock's and a pickup's events leave in the order they happened.</summary>
    private readonly SemaphoreSlim _goldPublishGate = new(1, 1);

    /// <summary>
    /// One pass of the gold clock: every fund step since the last pass, in order — <c>updatedFund</c> after each
    /// <c>addFund</c>, <c>battleFinished</c> at a finish (TankKillModel.java:447-452, BattlefieldModel.java:223-226) — then
    /// the drops and expiries that are due, then everything that changed is published.
    /// </summary>
    public async Task PublishGoldTicksAsync()
    {
        foreach (var update in _rounds.TakeFundUpdates())
        {
            if (update.RoundFinished)
            {
                _gold.FinishRound(update.BattleId);
                continue;
            }

            var battle = _battles.TryGet(update.BattleId);
            if (battle is not null) _gold.ApplyFund(battle, update.Fund);
        }

        // Perf pass S1: the clock's own view of the live battles is all the gold clock reads; it built the stamped record of
        // every battle every 100 ms as soon as any battle had a fund step. Supplies rebuild: it runs every pass now — it makes
        // every bonus battle's match and rolls its supply crates every 5 s — and reads a battle's member count only for a due
        // roll (the reference's players.size(), BonusesSpawnService.java:70).
        _gold.TickLive(_battles.RoundClocks(), _memberCount ??= id => _battles.MemberIds(id).Length);
        // Nothing queued, nothing to publish: an idle pass stops here (a pickup's events are published by its handler).
        if (!_gold.HasEvents) return;
        // Perf pass S3: this clock queues its broadcasts instead of awaiting them (FanOutAsync).
        BeginClockPass();
        await PublishGoldEventsAsync().ConfigureAwait(false);
    }

    /// <summary>The member count the gold clock's supply rolls read, made once instead of every 100 ms pass.</summary>
    private Func<string, int>? _memberCount;

    /// <summary>
    /// Sends every queued gold event to its battle: the <c>battle.notice</c> line (if any), the state message, and for a
    /// pickup the taker's crystals. A pickup is queued exactly once (<see cref="GoldBoxService.TryTake"/>), so it is
    /// credited exactly once. Supplies rebuild: a supply crate's pickup first gives its taker the crate's effect
    /// (<see cref="CombatService.ApplyDropEffect"/>) and publishes its <c>battle.effect.started</c> — the reference's
    /// <c>enable_effect</c> comes before <c>take_bonus_by</c> (BonusTakeModel.java:78-86, BattlefieldModel.java:262-266) —
    /// guarded like the credit: an effect that fails is logged and never un-takes the crate.
    /// <para>
    /// Final fix pass (publish gates): the broadcasts are queued, not awaited, under the gate (<see cref="QueueFanOutsHere"/>),
    /// and the database credits run after the gate is released — the gold clock of every battle used to wait on a pickup
    /// handler's broadcast to a stalled peer, and on its SQLite write. Each pickup event is still taken exactly once, so it
    /// is still credited exactly once, after its <c>battle.bonus.taken</c> was queued.
    /// </para>
    /// </summary>
    private async Task PublishGoldEventsAsync()
    {
        if (!_gold.HasEvents) return;
        List<(string BattleId, string PlayerId, int Crystals)>? credits = null;
        List<(string BattleId, string PlayerId)>? containerGrants = null;
        await _goldPublishGate.WaitAsync().ConfigureAwait(false);
        try
        {
            QueueFanOutsHere();
            foreach (var goldEvent in _gold.TakeEvents())
            {
                if (goldEvent.DropEffectPlayerId is { } taker && goldEvent.DropEffectId is { } effect)
                {
                    try
                    {
                        if (!_combat.ApplyDropEffect(goldEvent.BattleId, taker, effect))
                        {
                            _logger.LogInformation("Crate effect {Effect} of {PlayerId} in {BattleId} applied to nothing (tank gone)",
                                effect, taker, goldEvent.BattleId);
                        }

                        await PublishEffectEventsAsync().ConfigureAwait(false);
                    }
                    catch (Exception ex)
                    {
                        _logger.LogError(ex, "Applying the crate effect of {PlayerId} in {BattleId} failed", taker, goldEvent.BattleId);
                    }
                }

                // A broadcast that fails must never cost the taker the crystals the box already went to (the credit below has
                // its own guard, CreditGoldAsync), and one failed event never drops the rest of the batch (it is drained).
                try
                {
                    if (goldEvent.NoticeKind is not null)
                    {
                        await PublishBattleNoticeAsync(goldEvent.BattleId, goldEvent.NoticeKind, goldEvent.NoticePlayerId,
                            goldEvent.NoticePlayerName).ConfigureAwait(false);
                    }

                    // Kept defensively: GoldBoxEvent.Broadcast was false only for the notice-only gold of the 2026-09-24 "Dropzones
                    // Off" (its battle.gold.announced would have revealed the region before the drop). Since the owner request of
                    // 2026-09-30 a battle with Goldboxes Off has no gold box, so no event is built with it false and this branch
                    // is always taken.
                    if (goldEvent.Broadcast)
                    {
                        await BroadcastToBattleAsync(goldEvent.BattleId, goldEvent.MessageType, goldEvent.Payload).ConfigureAwait(false);
                    }
                }
                catch (Exception ex)
                {
                    _logger.LogError(ex, "Publishing {Type} of battle {BattleId} failed", goldEvent.MessageType, goldEvent.BattleId);
                }

                // A bot that takes the gold box consumes it and is credited nothing: it has no account (owner decision of 2026-10-01).
                if (goldEvent.CreditPlayerId is not null && goldEvent.CreditCrystals > 0 && !BotRuntime.IsBotId(goldEvent.CreditPlayerId))
                {
                    (credits ??= []).Add((goldEvent.BattleId, goldEvent.CreditPlayerId, goldEvent.CreditCrystals));
                }

                // A container's taker (owner request of 2026-10-14): one default container for its garage, written after the gate
                // like the crystals. A bot has no account and is given nothing (the same rule as the gold box).
                if (goldEvent.GrantContainerPlayerId is { } grantee && !BotRuntime.IsBotId(grantee))
                {
                    (containerGrants ??= []).Add((goldEvent.BattleId, grantee));
                }
            }
        }
        finally
        {
            _goldPublishGate.Release();
        }

        if (containerGrants is not null)
        {
            foreach (var (battleId, playerId) in containerGrants)
            {
                await GrantContainerAsync(battleId, playerId).ConfigureAwait(false);
            }
        }

        if (credits is null) return;
        foreach (var (battleId, playerId, crystals) in credits)
        {
            await CreditGoldAsync(battleId, playerId, crystals).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// The container's reward (owner request of 2026-10-14): one default container (<see cref="ContainerCatalog.DefaultContainerId"/>)
    /// in the taker's garage, through the same <see cref="ContainerService.GrantAsync"/> as <c>/addcont</c>. The garage is REST-only,
    /// so the taker sees the new count when it next loads (the client already showed "CONTAINER +1" from the take). A failed write
    /// is logged; the box is gone either way (ASSUMPTION: no retry, the take already won — as the gold box's crystals).
    /// </summary>
    private async Task GrantContainerAsync(string battleId, string playerId)
    {
        try
        {
            if (_containers is null)
            {
                _logger.LogWarning("Container in {BattleId}: no container service, {PlayerId} was given nothing", battleId, playerId);
                return;
            }

            var granted = await _containers.GrantAsync(playerId, ContainerCatalog.DefaultContainerId, 1, CancellationToken.None)
                .ConfigureAwait(false);
            if (!granted.IsSuccess)
            {
                _logger.LogWarning("Container in {BattleId}: granting {PlayerId} one failed: {Code}", battleId, playerId, granted.ErrorCode);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Granting the container of {PlayerId} in {BattleId} failed", playerId, battleId);
        }
    }

    /// <summary>
    /// The taker's reward: <c>addCrystall(1000)</c>, <c>set_cry</c> to the taker and <c>database.update(user)</c>
    /// (BonusTakeModel.java:49-58) — one atomic relative update in the database (<see cref="Persistence.PlayerRepository.AddCrystalsAsync"/>),
    /// then <c>profile.updated</c> to the taker alone so the top bar's crystals follow. A failed write is logged; the box is
    /// gone either way (ASSUMPTION: no retry, the take already won).
    /// </summary>
    private async Task CreditGoldAsync(string battleId, string playerId, int crystals)
    {
        try
        {
            var record = await _players.AddCrystalsAsync(playerId, crystals, CancellationToken.None).ConfigureAwait(false);
            if (record is null)
            {
                _logger.LogWarning("Gold box in {BattleId}: taker {PlayerId} has no account row; nothing credited", battleId, playerId);
                return;
            }

            if (_registry.TryGetByPlayer(playerId, out var peer))
            {
                // Bounded like every broadcast (ConnectionRegistry.SendTimeout): a taker who stopped reading must not hold
                // the gold clock (which does not even wait for it: FanOutAsync).
                await FanOutAsync([peer], _registry.Serialize(MessageTypes.ProfileUpdated,
                    new ProfileUpdatedPayload(record.ToProfile(_timeProvider.GetUtcNow().UtcDateTime)))).ConfigureAwait(false);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Crediting the gold box of {PlayerId} in {BattleId} failed", playerId, battleId);
        }
    }

    /// <summary>
    /// <c>battle.bonus.take</c> — the reference's <c>attempt_to_take_bonus</c> (client-main BattlefieldModel.as:486-505,
    /// server-main BattlefieldModel.onTakeBonus :256-271). The hub supplies what it knows — whether the sender is an active
    /// tank of the battle, the body centre and age of its latest stored pose, its hull's bounding radius — and
    /// <see cref="GoldBoxService.TryTake"/> decides. A malformed payload is <c>invalid_payload</c> and a sender in no battle
    /// <c>not_in_battle</c> (the house rule for a one-off request); any other refusal goes back as
    /// <c>battle.bonus.refused</c> to the sender only — never a toast — and a win is published at once.
    /// </summary>
    private async Task HandleBattleBonusTakeAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BonusTakeRequest>(payload, out var request) || string.IsNullOrWhiteSpace(request.BonusId))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleBonusTake, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleBonusTake, cancellationToken).ConfigureAwait(false);
            return;
        }

        var bonusId = request.BonusId.Trim();
        var pose = _tankStates.LatestWithAge(battleId, connection.PlayerId);
        var hull = HullGeometry.Of(_combat.TryGetLoadout(connection.PlayerId, battleId)?.HullId);
        var context = new GoldTakeContext(
            _combat.IsActive(battleId, connection.PlayerId),
            pose is { } stored ? HullGeometry.Centre(stored.State.Position, stored.State.Rotation, hull) : null,
            hull.BoundingRadius,
            pose?.Age);
        var refusal = _gold.TryTake(battleId, connection.PlayerId, connection.Username, bonusId, context);
        if (refusal is not null)
        {
            LogRefusal(MessageTypes.BattleBonusTake, refusal, connection.PlayerId, string.Empty);
            await SendAsync(connection, MessageTypes.BattleBonusRefused, new BonusRefusedPayload(battleId, bonusId, refusal), cancellationToken)
                .ConfigureAwait(false);
            return;
        }

        _logger.LogInformation("Battle {BattleId}: {PlayerId} took bonus {BonusId}", battleId, connection.PlayerId, bonusId);
        await PublishGoldEventsAsync().ConfigureAwait(false);
    }

    /// <summary>
    /// The joiner's gold snapshot, after the round snapshot and before <c>battle.combat.states</c> (HandleBattleJoinAsync):
    /// every gold still being announced — its icon and the time left to its drop — and every box out with its age, so the
    /// joiner sees the crate where everybody else sees it (the reference's <c>sendAlreadyDroppedBonuses</c> re-drops it
    /// from the top and forgets an announced one, BonusesSpawnService.java:469-485; both fixed). Never the notice lines:
    /// the reference replays none (decision N5). Only when there is something in it.
    /// <para>
    /// Final fix pass (late-join race, as the mine and effect snapshots): taken and queued under <see cref="_goldPublishGate"/>.
    /// The joiner is already a battle member, so a take or an expiry published between the snapshot and its send could reach
    /// the joiner first, and the client's wholesale replace (app_state.gd record_bonus_state) would then keep a ghost crate
    /// for its whole lifetime. The send is queued under the gate — the joiner's send lock is taken or queued when
    /// <see cref="ConnectionRegistry.SendToAllAsync"/> returns — and awaited after it is released, so a joiner that stops
    /// reading holds no gate.
    /// </para>
    /// </summary>
    private async Task SendGoldSnapshotAsync(PlayerConnection connection, BattleDto joined, CancellationToken cancellationToken)
    {
        var delivery = Task.CompletedTask;
        await _goldPublishGate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            var snapshot = _gold.Snapshot(joined.Id);
            if (snapshot is not null)
            {
                delivery = _registry.SendToAllAsync([connection], _registry.Serialize(MessageTypes.BattleBonusState, snapshot),
                    cancellationToken);
            }
        }
        finally
        {
            _goldPublishGate.Release();
        }

        await delivery.ConfigureAwait(false);
    }

    /// <summary>TEST SEAM (internal): the gold box service, for the WebSocket tests.</summary>
    internal GoldBoxService Gold => _gold;
}
