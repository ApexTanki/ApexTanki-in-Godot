using System.Collections.Immutable;
using Arena.Contracts.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// One broadcast owed to <paramref name="BattleId"/> after a supply effect changed (<see cref="CombatService.TakeEffectEvents"/>):
/// <paramref name="MessageType"/> with <paramref name="Payload"/> about <paramref name="PlayerId"/>'s tank.
/// </summary>
public sealed record CombatEffectEvent(string BattleId, string PlayerId, string MessageType, object Payload)
{
    /// <summary>
    /// A death's <c>battle.effect.ended</c> "cleared": held back from every drain but its own kill site's
    /// (<see cref="CombatService.TakeEffectEvents"/> with that player), so it leaves after the kill line
    /// (docs/SUPPLIES_SPEC.md §2.4 rule 4) even when a clock pass drains the queue first.
    /// </summary>
    public bool HeldForKill { get; init; }

    /// <summary>
    /// Fix pass (review finding 4): a WebSocket supply use's <c>battle.effect.started</c>, held back from every drain but the
    /// use handler's own (<see cref="CombatService.TakeEffectEvents"/> with <c>answeredPlayerId</c> = that player), so the
    /// sender reads its <c>battle.supply.used</c> first (docs/SUPPLIES_SPEC.md §2.4 rule 1) even when a clock pass drains
    /// the queue in between; any drain releases it once <see cref="CombatService.HeldForAnswerMaxMs"/> old.
    /// </summary>
    public bool HeldForAnswer { get; init; }

    /// <summary>When it was queued (a held event is released by any drain once it is old enough).</summary>
    public DateTime QueuedAtUtc { get; init; }
}

/// <summary>
/// A supply use held open between the combat checks and the inventory write (<see cref="CombatService.ReserveSupply"/>): at
/// most one per player (design D36). <paramref name="Incarnation"/> is the life it was made in.
/// </summary>
public sealed record SupplyReservation(long Token, string BattleId, string PlayerId, string ItemId, int Incarnation);

/// <summary>
/// What a committed supply use started (<see cref="CombatService.CommitSupply"/>): the slot effect time and the cooldowns,
/// own first — the body of <c>battle.supply.used</c> without the count.
/// </summary>
public sealed record SupplyActivation(string ItemId, int EffectMs, ImmutableArray<SupplyCooldownDto> Cooldowns);

/// <summary>What one mine explosion did to its victim (<see cref="CombatService.ApplyMineDamage"/>): the damage and, at zero health, the kill.</summary>
public sealed record CombatMineHit(CombatDamage Damage, CombatKill? Kill);

/// <summary>
/// The supply effects of <see cref="CombatService"/> (docs/SUPPLIES_SPEC.md §1.2-§1.4, §3.2; owner request of 2026-09-24:
/// "rebuild entire supplies system", TankiVerse parity): per tank the running effects (repair kit, double armour, double
/// damage, nitro), the supply cooldown locks and the one open supply reservation. A port of
/// server-main/.../battles/effects/Effect.java + impl/*.java, InventoryController.java and the damage formula of
/// TankKillModel.java:112-120, with the cooldown table of client-main ServerInventoryModel.as:85-118 enforced here
/// (<see cref="SupplyRules"/>).
/// <para>
/// Every change is queued in order as a <see cref="CombatEffectEvent"/> (<c>battle.effect.started</c> / <c>ended</c>) under the
/// service's lock and drained by the hub (<see cref="TakeEffectEvents"/>). An effect ends by its own time on the 50 ms combat
/// clock (<see cref="TickClocks"/>, at most one pass late — ASSUMPTION) or by <c>clearEffects</c>: a death
/// (<see cref="BeginDeath"/>, which also covers the equipment change), a round restart and joining. Leaving drops it silently
/// (the clients drop the tank). A round's finish keeps it (the reference's <c>battleFinish</c> clears nothing, design D23).
/// </para>
/// </summary>
public sealed partial class CombatService
{
    /// <summary>The effect events not yet drained by the hub, in the order they happened. Under <see cref="_gate"/>.</summary>
    private readonly Queue<CombatEffectEvent> _effectEvents = new();

    /// <summary>Last supply reservation token handed out. Under <see cref="_gate"/>.</summary>
    private long _nextSupplyToken;

    /// <summary>
    /// The first half of a supply use (<c>activateItem</c>, InventoryController.java:64-84), in this order: the player has
    /// combat state in <paramref name="battleId"/> (else <c>not_in_battle</c>); the round is not over and the tank is an ACTIVE
    /// one (else <c>not_alive</c> — the reference client locks every slot with PLAYER_INACTIVE while dead, joining, a phantom or
    /// finished, InventoryModel.as:64-77, :274-295; its server checks nothing, a P5 hardening); no other supply of the player is
    /// being committed (design D36), no effect of that type is running from any source (<c>isUsedEffect</c>, :78) and its
    /// cooldown lock is over — each give or take <see cref="SupplyRules.AcceptSlackMs"/> (the lock's slack skipped in
    /// PARKOUR) — else <c>too_soon</c>; a repair kit at full health is <c>health_full</c> (the target's rule, design D26: the
    /// reference consumes it). On success the reservation is recorded and returned; follow with <see cref="CommitSupply"/> or
    /// <see cref="ReleaseSupply"/>.
    /// <para>
    /// Fix pass (review finding 2): a same-type effect whose end is at most <see cref="SupplyRules.AcceptSlackMs"/> away — or
    /// already past, not yet swept by the 50 ms clock — counts as over, the way the lock does: the client's copy ends when
    /// its <c>battle.effect.started</c> arrived + the duration, about the server's end on a LAN, so without the slack a press
    /// the HUD allows would be refused silently. Once every other check passed, that effect ends here (<c>battle.effect.ended</c>
    /// "expired", what the clock would have queued; the reference's order: <c>disnable_effect</c>, then the new
    /// <c>enable_effect</c>) and the use starts a fresh one — the repair kit's heal with its full 20 ticks. ASSUMPTION: an
    /// effect so ended runs at most 150 ms short.
    /// </para>
    /// </summary>
    public string? ReserveSupply(string battleId, string playerId, string itemId, bool parkour, out SupplyReservation? reservation)
    {
        reservation = null;
        if (string.IsNullOrWhiteSpace(battleId) || string.IsNullOrWhiteSpace(playerId) || !SupplyRules.IsSupply(itemId))
        {
            return ErrorCodes.NotInBattle;
        }

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId)
            {
                return ErrorCodes.NotInBattle;
            }

            if (_finishedBattles.Contains(battleId) || tank.State != TankLifeState.Active)
            {
                return ErrorCodes.NotAlive;
            }

            if (tank.OpenReservation is not null)
            {
                return ErrorCodes.TooSoon;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            var effectSlot = EffectSlot(itemId);
            var endsRunningEffect = false;
            if (effectSlot >= 0 && tank.Effects[effectSlot] is { } running)
            {
                // Fix pass (review finding 2): the effect's own end gets the lock's accept slack.
                if ((running.EndsAtUtc - now).TotalMilliseconds > SupplyRules.AcceptSlackMs)
                {
                    return ErrorCodes.TooSoon;
                }

                endsRunningEffect = true;
            }

            var lockSlot = SupplyRules.SlotOrder.IndexOf(itemId);
            if (!parkour && (tank.SupplyLockUntil[lockSlot] - now).TotalMilliseconds > SupplyRules.AcceptSlackMs)
            {
                return ErrorCodes.TooSoon;
            }

            if (itemId == SupplyRules.RepairKitId && tank.Health >= tank.MaxHealth)
            {
                return ErrorCodes.HealthFull;
            }

            if (endsRunningEffect)
            {
                EndEffect(tank, effectSlot, EffectEndReasons.Expired);
            }

            reservation = new SupplyReservation(++_nextSupplyToken, battleId, playerId, itemId, tank.Incarnation);
            tank.OpenReservation = reservation;
            return null;
        }
    }

    /// <summary>The reservation's use failed after <see cref="ReserveSupply"/> (nothing was spent): it is dropped. A stale one is ignored.</summary>
    public void ReleaseSupply(SupplyReservation reservation)
    {
        ArgumentNullException.ThrowIfNull(reservation);
        lock (_gate)
        {
            if (_byPlayer.TryGetValue(reservation.PlayerId, out var tank) && ReferenceEquals(tank.OpenReservation, reservation))
            {
                tank.OpenReservation = null;
            }
        }
    }

    /// <summary>
    /// The second half of a supply use, after its unit was spent (<c>effect.activate(player, true, pos)</c> +
    /// <c>onActivatedItem</c>, InventoryController.java:78-84, :122-125). Null — and nothing starts, although the unit is spent
    /// (ASSUMPTION, like the gold box's commit race) — when the reservation is stale or the tank is no longer the active tank
    /// of the same life. Otherwise, unless <paramref name="parkour"/>: the own cooldown (<c>activateCooldown</c>) and every
    /// dependent one (<c>activateDependedCooldown</c>) of <see cref="SupplyRules"/> — a dependent only on a slot the player
    /// still holds after the spend (<paramref name="countsAfterSpend"/> &gt; 0, InventoryPanelSlot.as:377-385, ASSUMPTION A1) and
    /// only when it ends more than <see cref="SupplyRules.DependentToleranceMs"/> after the running lock (CooldownController.as:195-235);
    /// then the effect of a repair / armour / damage / nitro (<c>battle.effect.started</c> queued; the repair kit's heal armed).
    /// Returns what the <c>battle.supply.used</c> answer carries.
    /// <para>
    /// Fix pass (review finding 1): a crate of the same type taken while this use waited on its database write
    /// (<see cref="ApplyDropEffect"/> does not look at the reservation) has started the effect already. The use then REPLACES
    /// it, the reference's rule for any activation over a running effect (Effect.java:19-42, design D40): its end moves to now
    /// + the use's time, its source becomes <c>supply</c>, <c>battle.effect.started</c> is queued again and the action is NOT
    /// run again (the running heal keeps what is left of its 20 ticks; nitro is not stacked). The cooldowns start as usual.
    /// </para>
    /// <para>
    /// <paramref name="holdForAnswer"/> (the WebSocket use): the <c>battle.effect.started</c> is held for the use handler's own
    /// drain (<see cref="CombatEffectEvent.HeldForAnswer"/>), so it leaves after the sender's <c>battle.supply.used</c>. The
    /// legacy REST use holds nothing (its broadcast leaves from the next clock pass).
    /// </para>
    /// </summary>
    public SupplyActivation? CommitSupply(SupplyReservation reservation, IReadOnlyDictionary<string, int> countsAfterSpend, bool parkour,
        bool holdForAnswer = false)
    {
        ArgumentNullException.ThrowIfNull(reservation);
        ArgumentNullException.ThrowIfNull(countsAfterSpend);
        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(reservation.PlayerId, out var tank) || !ReferenceEquals(tank.OpenReservation, reservation))
            {
                _logger.LogInformation("Supply {ItemId} of {PlayerId} was spent after its reservation went stale; nothing starts",
                    reservation.ItemId, reservation.PlayerId);
                return null;
            }

            tank.OpenReservation = null;
            if (tank.BattleId != reservation.BattleId || tank.State != TankLifeState.Active || tank.Incarnation != reservation.Incarnation
                || _finishedBattles.Contains(tank.BattleId))
            {
                _logger.LogInformation("Supply {ItemId} of {PlayerId} was spent after its tank left the field; nothing starts",
                    reservation.ItemId, reservation.PlayerId);
                return null;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            var itemId = reservation.ItemId;
            var cooldowns = ImmutableArray.CreateBuilder<SupplyCooldownDto>();
            if (!parkour)
            {
                var own = SupplyRules.OwnCooldownMs(itemId);
                var ownSlot = SupplyRules.SlotOrder.IndexOf(itemId);
                var ownEnd = now.AddMilliseconds(own);
                if (ownEnd > tank.SupplyLockUntil[ownSlot]) tank.SupplyLockUntil[ownSlot] = ownEnd;
                cooldowns.Add(new SupplyCooldownDto(itemId, own, false));

                foreach (var dependent in SupplyRules.Dependents(itemId))
                {
                    if (countsAfterSpend.GetValueOrDefault(dependent.ItemId) <= 0) continue;
                    var slot = SupplyRules.SlotOrder.IndexOf(dependent.ItemId);
                    var end = now.AddMilliseconds(dependent.Ms);
                    if ((end - tank.SupplyLockUntil[slot]).TotalMilliseconds <= SupplyRules.DependentToleranceMs) continue;
                    tank.SupplyLockUntil[slot] = end;
                    cooldowns.Add(new SupplyCooldownDto(dependent.ItemId, dependent.Ms, true));
                }
            }

            if (SupplyRules.StartsEffect(itemId))
            {
                // ReserveSupply refused a running effect of this type, but a crate may have started one since (see above).
                if (tank.Effects[EffectSlot(itemId)] is { } running)
                {
                    ReplaceEffect(tank, running, EffectSources.Supply, now, holdForAnswer);
                }
                else
                {
                    StartEffect(tank, itemId, EffectSources.Supply, now, holdForAnswer);
                }
            }

            return new SupplyActivation(itemId, SupplyRules.SlotEffectMs(itemId, parkour), cooldowns.ToImmutable());
        }
    }

    /// <summary>
    /// A supply crate's effect on its taker (<c>activateDrop</c> → <c>effect.activate(player, false, …)</c>,
    /// BonusTakeModel.java:59-86): only for an active tank of <paramref name="battleId"/>. A running effect of the same type is
    /// REPLACED — its end moves to now + the drop time, its source becomes <c>bonus</c>, its action is NOT run again (the
    /// running heal keeps what is left of its 20 ticks, nitro is not stacked; Effect.java:29-35) and
    /// <c>battle.effect.started</c> is queued again; otherwise the effect starts, the repair kit's heal even at full health
    /// (its first tick then fails and ends it, as HealthEffect's loop does). Crates set no cooldown lock (drop effects never
    /// touch <c>lockEffects</c>). False when nothing applied.
    /// </summary>
    public bool ApplyDropEffect(string battleId, string playerId, string effectId)
    {
        var slot = EffectSlot(effectId);
        if (slot < 0 || playerId is null)
        {
            return false;
        }

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId || tank.State != TankLifeState.Active)
            {
                return false;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            if (tank.Effects[slot] is { } running)
            {
                ReplaceEffect(tank, running, EffectSources.Bonus, now);
                return true;
            }

            StartEffect(tank, effectId, EffectSources.Bonus, now);
            return true;
        }
    }

    /// <summary>True while <paramref name="effectId"/> runs on <paramref name="playerId"/>'s tank.</summary>
    public bool HasEffect(string playerId, string effectId)
    {
        var slot = EffectSlot(effectId);
        if (slot < 0 || playerId is null) return false;
        lock (_gate)
        {
            return _byPlayer.TryGetValue(playerId, out var tank) && tank.Effects[slot] is not null;
        }
    }

    /// <summary>
    /// Fix pass (review findings 3 and 5): true while the reservation's tank is still the ACTIVE tank of the same life in its
    /// battle and that battle's round is not over — the guard of what a committed use lays after <see cref="CommitSupply"/>
    /// (the mine, <see cref="MineService.TryCommitPlacement"/>, which evaluates it under its own lock: the mine service's lock is
    /// only ever taken before this service's, never the reverse). A use whose tank died or whose round finished in the
    /// meantime lays nothing: its unit is spent (ASSUMPTION, like the gold box's commit race).
    /// </summary>
    public bool IsOnFieldInLife(SupplyReservation reservation)
    {
        ArgumentNullException.ThrowIfNull(reservation);
        lock (_gate)
        {
            return _byPlayer.TryGetValue(reservation.PlayerId, out var tank) && tank.BattleId == reservation.BattleId
                && tank.State == TankLifeState.Active && tank.Incarnation == reservation.Incarnation
                && !_finishedBattles.Contains(tank.BattleId);
        }
    }

    /// <summary>
    /// ASSUMPTION: the longest a death's held <c>ended</c> waits for its kill site (a few milliseconds in practice); after it
    /// any drain releases it, so a kill site that never asks cannot strand it.
    /// </summary>
    public const int HeldEffectEventMaxMs = 1_000;

    /// <summary>
    /// Fix pass (review finding 4), ASSUMPTION: the longest a WebSocket use's held <c>battle.effect.started</c> waits for the
    /// use's answer to be written (well under a millisecond on a healthy socket). Bounded tighter than a kill's, because the
    /// other members see the effect that much later: past it, the sender may read the broadcast before its answer, which the
    /// clients accept (a duplicate slot time is absorbed by the 300 ms tolerance).
    /// </summary>
    public const int HeldForAnswerMaxMs = 250;

    /// <summary>
    /// Every effect event since the last call, in the order it happened, each exactly once — except the held ones, which stay
    /// queued in order until their own drain takes them: a death's <c>ended</c> events
    /// (<see cref="CombatEffectEvent.HeldForKill"/>) the drain of their kill site (<paramref name="releasePlayerId"/> = the
    /// victim), a WebSocket use's <c>started</c> (<see cref="CombatEffectEvent.HeldForAnswer"/>) the use handler's drain
    /// (<paramref name="answeredPlayerId"/> = the user) — or any drain once they are <see cref="HeldEffectEventMaxMs"/> /
    /// <see cref="HeldForAnswerMaxMs"/> old. Every later event of a player with a held event stays behind it (fix pass: one
    /// player's lines never overtake each other; another player's are not delayed).
    /// </summary>
    public CombatEffectEvent[] TakeEffectEvents(string? releasePlayerId = null, string? answeredPlayerId = null)
    {
        lock (_gate)
        {
            if (_effectEvents.Count == 0) return [];
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            List<CombatEffectEvent>? taken = null;
            List<CombatEffectEvent>? kept = null;
            HashSet<string>? blocked = null;
            foreach (var effectEvent in _effectEvents)
            {
                var ageMs = (now - effectEvent.QueuedAtUtc).TotalMilliseconds;
                var held = (effectEvent.HeldForKill && ageMs < HeldEffectEventMaxMs
                        && !string.Equals(effectEvent.PlayerId, releasePlayerId, StringComparison.Ordinal))
                    || (effectEvent.HeldForAnswer && ageMs < HeldForAnswerMaxMs
                        && !string.Equals(effectEvent.PlayerId, answeredPlayerId, StringComparison.Ordinal));
                if (held || (blocked is not null && blocked.Contains(effectEvent.PlayerId)))
                {
                    (kept ??= []).Add(effectEvent);
                    (blocked ??= new HashSet<string>(StringComparer.Ordinal)).Add(effectEvent.PlayerId);
                }
                else
                {
                    (taken ??= []).Add(effectEvent);
                }
            }

            _effectEvents.Clear();
            if (kept is not null)
            {
                foreach (var held in kept) _effectEvents.Enqueue(held);
            }

            return taken is null ? [] : [.. taken];
        }
    }

    /// <summary>Whether any effect event waits for <see cref="TakeEffectEvents"/> (the idle clock skips its publish step).</summary>
    public bool HasEffectEvents
    {
        get
        {
            lock (_gate)
            {
                return _effectEvents.Count > 0;
            }
        }
    }

    /// <summary>
    /// The joiner's <c>battle.effect.state</c> (the reference's <c>init_effects</c>, EffectsVisualizationModel.java:25-43): every
    /// running effect of <paramref name="members"/> in <paramref name="battleId"/> with the time it has left — the reference's
    /// fixed 60 000 is a defect not copied (design D24) — and <paramref name="joinerId"/>'s own running cooldowns. Null when
    /// both are empty (nothing is sent then).
    /// </summary>
    public BattleEffectStatePayload? SnapshotEffects(string battleId, IReadOnlyCollection<string> members, string joinerId)
    {
        ArgumentNullException.ThrowIfNull(members);
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            List<EffectStateEntryDto>? effects = null;
            foreach (var playerId in members)
            {
                if (!_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId) continue;
                foreach (var effect in tank.Effects)
                {
                    if (effect is null) continue;
                    var remaining = (int)Math.Ceiling((effect.EndsAtUtc - now).TotalMilliseconds);
                    if (remaining <= 0) continue;
                    (effects ??= []).Add(new EffectStateEntryDto(tank.PlayerId, effect.EffectId, remaining, effect.DurationMs, effect.Source));
                }
            }

            List<SupplyCooldownStateDto>? cooldowns = null;
            if (joinerId is not null && _byPlayer.TryGetValue(joinerId, out var joiner) && joiner.BattleId == battleId)
            {
                for (var slot = 0; slot < SupplyRules.SlotOrder.Length; slot++)
                {
                    var remaining = (int)Math.Ceiling((joiner.SupplyLockUntil[slot] - now).TotalMilliseconds);
                    if (remaining > 0) (cooldowns ??= []).Add(new SupplyCooldownStateDto(SupplyRules.SlotOrder[slot], remaining));
                }
            }

            return effects is null && cooldowns is null
                ? null
                : new BattleEffectStatePayload(battleId, effects ?? [], cooldowns ?? []);
        }
    }

    /// <summary>
    /// A mine exploded under <paramref name="victimId"/> (<c>hitMine</c>, BattleMinesModel.java:92-108 →
    /// <c>damageTank(victim, owner, getRandom(800, 1800), considerDD = false)</c>, :106): the roll is uniform over the closed
    /// <see cref="MineService.DamageMin"/>..<see cref="MineService.DamageMax"/> (decision D-12), halved by the victim's double
    /// armour, never doubled by the owner's double damage; then the weapon path's <see cref="ApplyDamage"/> with the owner as
    /// the damager, at <paramref name="anchor"/>, no impulse (it travels in <c>battle.mine.exploded</c>) and <c>turretId</c>
    /// <c>"mine"</c> — so the death, the owner's kill +1 and score +10, and the killer id are a weapon kill's. Null when either
    /// tank has no combat state in the battle or the victim is not an active tank (TankKillModel.java:57-59). The
    /// friendly-fire gate is unreachable: a teammate's touch is refused before (<see cref="MineService.Touch"/>).
    /// <para>
    /// The owner's life is checked by the touch, not here (fix pass, review finding 3): a mine whose owner is no longer an
    /// active tank is refused <c>mine_not_found</c> under the mines' lock (<see cref="MineTouchContext.OwnerOnField"/>), as the
    /// reference removes it at the death (BattleMinesModel.java:84-90). A touch that won while its owner was still alive has
    /// exploded (its <c>battle.mine.exploded</c> is out) and does its damage here even if the owner died in the microseconds
    /// since — the reference's order, the hit before the death.
    /// </para>
    /// </summary>
    public CombatMineHit? ApplyMineDamage(string battleId, string ownerId, string victimId, Vector3Dto anchor)
    {
        ArgumentNullException.ThrowIfNull(anchor);
        if (ownerId is null || victimId is null) return null;
        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(ownerId, out var owner) || owner.BattleId != battleId
                || !_byPlayer.TryGetValue(victimId, out var victim) || victim.BattleId != battleId
                || victim.State != TankLifeState.Active)
            {
                return null;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            var roll = (_damageRoll ?? UniformRoll)(MineService.DamageMin, MineService.DamageMax);
            var damage = Multiplied(owner, victim, roll, MineService.KillTurretId, considerDoubleDamage: false);
            // Supplies fix pass (rt): the roll before the victim's armour, at Debug, so an end-to-end run can prove the halving
            // exactly (e2e_multiplayer.ps1 -Supplies reads this line; invariant numbers).
            _logger.LogDebug("Battle {BattleId}: mine of {OwnerId} rolled {Roll} -> {Damage} to {VictimId}", battleId, ownerId,
                roll.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture),
                damage.ToString("0.###", System.Globalization.CultureInfo.InvariantCulture), victimId);
            var damaged = ImmutableArray.CreateBuilder<CombatDamage>(1);
            var killed = ImmutableArray.CreateBuilder<CombatKill>(1);
            ApplyDamage(owner, victim, damage, 0.0, anchor, Zero, MineService.KillTurretId, damaged, killed, now);
            return new CombatMineHit(damaged[0], killed.Count > 0 ? killed[0] : null);
        }
    }

    /// <summary>
    /// TEST SEAM ONLY (internal, <c>InternalsVisibleTo</c> the test project): the tank's running-effect counter, the clock's
    /// fast path — which must equal the effects actually running (fix pass, review finding 1: a double start left it at 2
    /// with one effect and at 1 with none). −1 without combat state. Never called by the server.
    /// </summary>
    internal int EffectCountForTests(string playerId)
    {
        lock (_gate)
        {
            return _byPlayer.TryGetValue(playerId, out var tank) ? tank.EffectCount : -1;
        }
    }

    // ── internals (caller holds _gate) ─────────────────────────────────────────────────────────────────────────────────

    /// <summary>
    /// The damage formula's supply half (TankKillModel.java:112-120): the victim's double armour halves, the damager's double
    /// damage doubles when <paramref name="considerDoubleDamage"/> (every weapon; not a mine). The multiplied value is what is
    /// subtracted and reported. RSC port (docs/RSC_PORT_SPEC.md §4.1.3, decision D4): double damage applies unconditionally, as
    /// RSC's <c>DamageProcessor</c> does (<c>K/battles/DamageProcessor.kt:77-81</c>); the 0.2.3 hotfix rule that a frozen
    /// shooter lost it is gone.
    /// <para>
    /// Protection modules first (protection modules design notes): the victim's module against
    /// <paramref name="sourceId"/> (the attacker's turret, or <c>mine</c>) lets <c>max(1 − r/100, 0.2)</c> of the hit through,
    /// before the supplies — RSC's order (K/battles/DamageProcessor.kt:48-85), a self-hit included.
    /// </para>
    /// </summary>
    private static double Multiplied(Combatant damager, Combatant victim, double damage, string? sourceId, bool considerDoubleDamage = true)
    {
        if (sourceId is not null && victim.ResistancePercents.TryGetValue(sourceId, out var percent))
        {
            damage *= CombatResistance.Factor(percent);
        }

        if (victim.Effects[EffectSlotDoubleArmor] is not null) damage /= SupplyRules.ArmourDamageDivisor;
        if (considerDoubleDamage && damager.Effects[EffectSlotDoubleDamage] is not null) damage *= SupplyRules.DoubleDamageFactor;
        return damage;
    }

    /// <summary>Starts <paramref name="effectId"/> on <paramref name="tank"/> (no same-type effect running) and queues its <c>battle.effect.started</c>.</summary>
    private void StartEffect(Combatant tank, string effectId, string source, DateTime now, bool holdForAnswer = false)
    {
        var duration = SupplyRules.EffectDurationMs(effectId);
        var effect = new ActiveEffect(effectId, source, duration, now.AddMilliseconds(duration));
        tank.Effects[EffectSlot(effectId)] = effect;
        tank.EffectCount++;
        if (effectId == SupplyRules.RepairKitId)
        {
            // HealthEffect.activateAction (HealthEffect.java:24-46): the first heal at once, then every 100 ms, 20 at most.
            tank.NextRepairAtUtc = now;
            tank.RepairTicksRemaining = SupplyRules.RepairMaxTicks;
            // RSC port (docs/RSC_PORT_SPEC.md §4.7, A-7): a FREEZE user's repair kit releases the tanks its freeze holds, at × 1.0
            // (K/battles/effect/RepairKitEffect.kt:49-52 → FreezeWeaponHandler.kt:107-120; CombatThermal.cs). The user's own
            // temperature and slow stay as they are (r9: no cleanse).
            ReleaseFreezeHoldsOfRepairKitUser(tank);
            // Owner request of 2026-11-05 ("repair kit: stops freezing/burning effects", it replaces r9's "no cleanses"): the user's own
            // freeze slow, firebird heat and burn go at once, and HeatByFirebird / FreezeHit leave the tank alone while the kit runs.
            ClearTemperature(tank);
        }

        QueueStarted(tank, effect, holdForAnswer);
    }

    /// <summary>
    /// A same-type activation over the running <paramref name="effect"/> (Effect.java:19-42, design D40): the end moves to
    /// now + the effect's time, the source becomes <paramref name="source"/>, <c>battle.effect.started</c> is queued again —
    /// and nothing else: the action is not run again (no second nitro, the heal's remaining ticks unchanged) and
    /// <see cref="Combatant.EffectCount"/> does not move.
    /// </summary>
    private void ReplaceEffect(Combatant tank, ActiveEffect effect, string source, DateTime now, bool holdForAnswer = false)
    {
        var duration = SupplyRules.EffectDurationMs(effect.EffectId);
        effect.DurationMs = duration;
        effect.EndsAtUtc = now.AddMilliseconds(duration);
        effect.Source = source;
        QueueStarted(tank, effect, holdForAnswer);
    }

    private void QueueStarted(Combatant tank, ActiveEffect effect, bool holdForAnswer = false)
        => _effectEvents.Enqueue(new CombatEffectEvent(tank.BattleId, tank.PlayerId, MessageTypes.BattleEffectStarted,
            new BattleEffectStartedPayload(tank.BattleId, tank.PlayerId, effect.EffectId, effect.DurationMs, effect.Source))
        {
            HeldForAnswer = holdForAnswer,
            QueuedAtUtc = _timeProvider.GetUtcNow().UtcDateTime,
        });

    /// <summary>
    /// Ends the effect in <paramref name="slot"/> (<c>deactivate()</c>, Effect.java:44-49) and queues its <c>battle.effect.ended</c>
    /// — held for the kill site when <paramref name="holdForKill"/> (<see cref="CombatEffectEvent.HeldForKill"/>).
    /// </summary>
    private void EndEffect(Combatant tank, int slot, string reason, bool holdForKill = false)
    {
        if (tank.Effects[slot] is not { } effect) return;
        tank.Effects[slot] = null;
        tank.EffectCount--;
        if (slot == EffectSlotRepair) tank.RepairTicksRemaining = 0;
        _effectEvents.Enqueue(new CombatEffectEvent(tank.BattleId, tank.PlayerId, MessageTypes.BattleEffectEnded,
            new BattleEffectEndedPayload(tank.BattleId, tank.PlayerId, effect.EffectId, reason))
        {
            HeldForKill = holdForKill,
            QueuedAtUtc = _timeProvider.GetUtcNow().UtcDateTime,
        });
    }

    /// <summary>
    /// <c>clearEffects()</c> (BattlefieldPlayerController.java:351-358): every running effect ends (<c>cleared</c>), every
    /// cooldown lock and the open reservation go, the heal stops. Death (<paramref name="holdForKill"/>: the <c>ended</c> lines
    /// wait for the kill site, which sends them after its kill line), round restart, joining.
    /// </summary>
    private void ClearEffects(Combatant tank, bool holdForKill = false)
    {
        if (tank.EffectCount > 0)
        {
            for (var slot = 0; slot < tank.Effects.Length; slot++)
            {
                EndEffect(tank, slot, EffectEndReasons.Cleared, holdForKill);
            }
        }

        Array.Clear(tank.SupplyLockUntil);
        tank.OpenReservation = null;
        tank.RepairTicksRemaining = 0;
    }

    /// <summary>
    /// One tank's effect step of the 50 ms combat clock (<see cref="TickClocks"/>): every effect whose time is up ends
    /// (<c>expired</c>). Allocation-free, and a single test when the tank has no effect (perf pass S5 style).
    /// </summary>
    private void EffectStep(Combatant tank, DateTime now)
    {
        if (tank.EffectCount == 0) return;
        for (var slot = 0; slot < tank.Effects.Length; slot++)
        {
            if (tank.Effects[slot] is { } effect && now >= effect.EndsAtUtc)
            {
                EndEffect(tank, slot, EffectEndReasons.Expired);
            }
        }
    }

    private const int EffectSlotRepair = 0;
    private const int EffectSlotDoubleArmor = 1;
    private const int EffectSlotDoubleDamage = 2;
    private const int EffectSlotNitro = 3;

    /// <summary>The slot of <paramref name="effectId"/> in <see cref="Combatant.Effects"/> (the reference's order), or −1.</summary>
    private static int EffectSlot(string? effectId) => effectId switch
    {
        SupplyRules.RepairKitId => EffectSlotRepair,
        SupplyRules.DoubleArmorId => EffectSlotDoubleArmor,
        SupplyRules.DoubleDamageId => EffectSlotDoubleDamage,
        SupplyRules.NitroId => EffectSlotNitro,
        _ => -1,
    };

    /// <summary>One running effect of a tank (<c>Tank.activeEffects</c>, Tank.java:64). Mutable only under <see cref="_gate"/>.</summary>
    private sealed class ActiveEffect(string effectId, string source, int durationMs, DateTime endsAtUtc)
    {
        public string EffectId { get; } = effectId;
        public string Source { get; set; } = source;
        public int DurationMs { get; set; } = durationMs;
        public DateTime EndsAtUtc { get; set; } = endsAtUtc;
    }

    /// <summary>The supplies half of <see cref="Combatant"/>.</summary>
    private sealed partial class Combatant
    {
        /// <summary>The running effects by slot: repair, double armour, double damage, nitro (null = not running).</summary>
        public ActiveEffect?[] Effects { get; } = new ActiveEffect?[4];

        /// <summary>How many of <see cref="Effects"/> are running (the clock's fast path).</summary>
        public int EffectCount { get; set; }

        /// <summary>When each supply slot's cooldown lock ends, in <see cref="SupplyRules.SlotOrder"/>; <c>default</c> = none.</summary>
        public DateTime[] SupplyLockUntil { get; } = new DateTime[6];

        /// <summary>The supply use being committed right now, or null (design D36: one per player).</summary>
        public SupplyReservation? OpenReservation { get; set; }
    }
}
