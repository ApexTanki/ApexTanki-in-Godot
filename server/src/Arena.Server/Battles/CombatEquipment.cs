using System.Collections.Immutable;
using Arena.Contracts.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// One applied equipment change (<see cref="CombatService.ChangeLoadout"/>): the loadout the tank now has,
/// whether it was on the field and has just been taken off it (<paramref name="Destroyed"/>), and its new combat state —
/// what the hub's <c>battle.equipment.changed</c> carries.
/// </summary>
public sealed record CombatEquipmentChange(
    string BattleId,
    string PlayerId,
    CombatLoadout Loadout,
    bool Destroyed,
    BattleCombatStatePayload State);

/// <summary>
/// A garage change the server's own clock has made due (<see cref="CombatService.TakeDueEquipmentChanges"/>): whose, in
/// which battle, and the <c>seq</c> of the player's last <c>battle.garage.close</c> / <c>battle.equipment.apply</c>, which
/// the answer echoes.
/// </summary>
public sealed record CombatEquipmentDue(string BattleId, string PlayerId, int Seq);

/// <summary>What <see cref="CombatService.RequestEquipmentApply"/> decided about a <c>battle.equipment.apply</c>.</summary>
public enum EquipmentApplyVerdict
{
    /// <summary>Apply it now: the tank is off the field, or its garage countdown has run out on the server's clock.</summary>
    Now,

    /// <summary>Too early for a tank on the field: the server's clock applies it when the countdown runs out.</summary>
    Deferred,
}

/// <summary>
/// The garage-in-battle half of <see cref="CombatService"/> (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of
/// 2026-09-24: TankiVerse parity, DECISIONS G1-G5): the per-player "off the field without a death" entry the reference's
/// <c>battle;suicide1</c> runs — <c>BattlefieldModel.kPlayer(ctrl, true)</c> then <c>rPlayer(ctrl)</c>
/// (server-main/.../battles/BattlefieldModel.java:283-296, :328-346, called from BattlefieldPlayerController.java:149-171).
/// <para>
/// What it keeps from the reference: the tank is taken off the field with NO death and NO kill counted (<c>kPlayer</c>
/// calls no <c>addDeaths</c> and credits nobody), its supply effects end (<c>clearEffects</c>, :288), it gets a new weapon
/// model and so a fresh reload clock (<c>setWeapon(weaponsFactory.getWeapon(...))</c>, BattlefieldPlayerController.java:157),
/// and it comes back through the ordinary respawn — 3 000 + 4 000 ms here, RSC's timeline since owner decision r11 (the
/// reference's 3 000 + 5 000; <c>spawnPlayerAfterGarage</c> →
/// <c>TankRespawnScheduler.startRespawn(player, false)</c>, :365-369) — the one-schedule rule of
/// <see cref="CombatService"/> (CombatLifecycle.cs) included. A tank that is already dead keeps the respawn it has
/// (<c>rPlayer</c> only schedules one for a tank not in <c>suicide</c>, :342-345); a tank still joining keeps waiting for
/// its first spawn, which brings the new loadout. Kills, deaths, score and team are untouched.
/// </para>
/// <para>
/// Deliberate differences: the change is one server call instead of the reference's two client messages 500 ms apart
/// (the clients replay that gap themselves), and during a finished round the tank still leaves the field — the
/// reference's <c>kPlayer</c> does nothing while <c>battleFinish</c> but its <c>rPlayer</c> still re-creates the tank
/// with no spawn (:283-284, :336-345) — so the round restart brings it back (ASSUMPTION; <see cref="CombatService.RestartBattle"/>).
/// Whether the battle allows a change at all is the hub's check (<c>equipmentChange</c>, DECISIONS G3), not this one's.
/// </para>
/// </summary>
public sealed partial class CombatService
{
    /// <summary>
    /// <c>GARAGE_SUICIDE_DELAY</c> = 3 000 ms (client-main TankModel.as:135): how long a tank that is on the field still
    /// fights after its player closed the garage with a change (<c>startGarageSuicide</c>, :1613-1618).
    /// </summary>
    public const int GarageSuicideDelayMs = 3_000;

    /// <summary>
    /// <c>battle.garage.close</c> answered "changed" (<c>init_suicide_garage</c>, BattlefieldPlayerController.java:127-148):
    /// for a tank on the field (newcome or active) the garage countdown starts on the SERVER's clock now, and the change is
    /// due <see cref="GarageSuicideDelayMs"/> later (<see cref="TakeDueEquipmentChanges"/>). A countdown already running
    /// keeps its due time — a second close can neither cut it short nor push it back — and only takes the newer
    /// <paramref name="seq"/>. A tank off the field starts nothing: its client applies at once (the reference's
    /// "not controllable" branch, TankModel.as:1620-1628).
    /// <para>
    /// DECISIONS P5 hardening (ASSUMPTION): the reference trusts its client's 3 000 ms countdown (<c>before_garage_change</c>
    /// + <c>suicide1</c> are accepted whenever they come), so a modified client could take a live tank off the field with
    /// no death at the instant of its choosing and deny its attacker the kill. Here the server times the countdown.
    /// </para>
    /// </summary>
    public void OfferEquipmentChange(string battleId, string playerId, int seq)
    {
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId)
            {
                return;
            }

            tank.EquipmentChangeSeq = seq;
            if (tank.IsAlive && tank.EquipmentChangeDueUtc is null)
            {
                tank.EquipmentChangeDueUtc = _timeProvider.GetUtcNow().UtcDateTime.AddMilliseconds(GarageSuicideDelayMs);
            }
        }
    }

    /// <summary>
    /// The garage no longer differs from the tank (a close or an apply answered "changed: false"): a countdown the
    /// server is running for <paramref name="playerId"/> ends with nothing to change.
    /// </summary>
    public void CancelEquipmentChange(string battleId, string playerId)
    {
        lock (_gate)
        {
            if (playerId is not null && _byPlayer.TryGetValue(playerId, out var tank) && tank.BattleId == battleId)
            {
                tank.EquipmentChangeDueUtc = null;
            }
        }
    }

    /// <summary>
    /// <c>battle.equipment.apply</c> for a garage that differs from the tank: <see cref="EquipmentApplyVerdict.Now"/> for a
    /// tank that is not on the field (dead or joining — nobody is denied a kill) and for one whose server-side countdown
    /// has run out, give or take <see cref="ClockToleranceMs"/> (ASSUMPTION: the tolerance the activation and the reload
    /// gate use); <see cref="EquipmentApplyVerdict.Deferred"/> otherwise, and the server's clock applies the change when
    /// it is due (<see cref="TakeDueEquipmentChanges"/>). An apply from a tank on the field with no countdown running —
    /// the close was never sent, or a modified client skipped it — starts one now, as a close would have: whatever the
    /// client does, a tank on the field leaves it no sooner than <see cref="GarageSuicideDelayMs"/> after the server
    /// learned of the change.
    /// </summary>
    public EquipmentApplyVerdict RequestEquipmentApply(string battleId, string playerId, int seq)
    {
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId)
            {
                // No combat state: ChangeLoadout answers "nothing changed".
                return EquipmentApplyVerdict.Now;
            }

            tank.EquipmentChangeSeq = seq;
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            if (!tank.IsAlive)
            {
                tank.EquipmentChangeDueUtc = null;
                return EquipmentApplyVerdict.Now;
            }

            if (tank.EquipmentChangeDueUtc is not { } due)
            {
                tank.EquipmentChangeDueUtc = now.AddMilliseconds(GarageSuicideDelayMs);
                return EquipmentApplyVerdict.Deferred;
            }

            if ((due - now).TotalMilliseconds > ClockToleranceMs)
            {
                return EquipmentApplyVerdict.Deferred;
            }

            tank.EquipmentChangeDueUtc = null;
            return EquipmentApplyVerdict.Now;
        }
    }

    /// <summary>
    /// One pass of the garage countdown clock (the hub's <c>PublishEquipmentTicksAsync</c>, on the 50 ms lifecycle clock):
    /// every countdown that has run out, and every one whose tank has left the field another way meanwhile — killed, a
    /// self-destruct, a round restart: the change is applied at once instead of being lost, DECISIONS G4 — is taken off
    /// the list and returned, for the hub to apply. The player's client needs to send nothing more for it.
    /// </summary>
    public ImmutableArray<CombatEquipmentDue> TakeDueEquipmentChanges()
    {
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            ImmutableArray<CombatEquipmentDue>.Builder? due = null;
            foreach (var tank in _byPlayer.Values)
            {
                EquipmentStep(tank, now, ref due);
            }

            return due?.ToImmutable() ?? [];
        }
    }

    /// <summary>One tank's share of <see cref="TakeDueEquipmentChanges"/> (also run by <see cref="TickClocks"/>). Caller holds the gate.</summary>
    private static void EquipmentStep(Combatant tank, DateTime now, ref ImmutableArray<CombatEquipmentDue>.Builder? due)
    {
        if (tank.EquipmentChangeDueUtc is not { } at || (tank.IsAlive && now < at))
        {
            return;
        }

        tank.EquipmentChangeDueUtc = null;
        (due ??= ImmutableArray.CreateBuilder<CombatEquipmentDue>()).Add(
            new CombatEquipmentDue(tank.BattleId, tank.PlayerId, tank.EquipmentChangeSeq));
    }

    /// <summary>
    /// Replaces <paramref name="playerId"/>'s combat loadout in <paramref name="battleId"/> with <paramref name="loadout"/>
    /// (see the class remarks for what that does to the tank's life). Null — and nothing changed — when the player holds
    /// no combat state in that battle, or already has that equipment (turret, hull, both modifications and paint;
    /// the reference compares the <c>&lt;id&gt;_m&lt;mod&gt;</c> strings, BattlefieldPlayerController.java:128-144),
    /// so a repeated or stale request is harmless. The skins are not equipment
    /// (<see cref="CombatLoadout.SameEquipmentAs"/>, docs/GARAGE_2017_2019_SPEC.md §6.7.4): a loadout that
    /// differs only in them changes nothing here and reaches the tank at its next spawn (<see cref="RefreshLoadoutForSpawn"/>).
    /// A real change installs the whole new loadout, its health and skins included.
    /// </summary>
    public CombatEquipmentChange? ChangeLoadout(string battleId, string playerId, CombatLoadout loadout)
    {
        ArgumentNullException.ThrowIfNull(loadout);
        if (string.IsNullOrWhiteSpace(battleId) || string.IsNullOrWhiteSpace(playerId))
        {
            return null;
        }

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId)
            {
                return null;
            }

            // Whatever this call finds, the garage countdown it answers is over.
            tank.EquipmentChangeDueUtc = null;
            if (tank.Loadout.SameEquipmentAs(loadout))
            {
                return null;
            }

            var now = _timeProvider.GetUtcNow().UtcDateTime;
            // kPlayer + rPlayer: a tank on the field (newcome or active) is taken off it and scheduled like any death —
            // RespawnDelayMs (7 000 ms), or no respawn while the round is over — but no death is counted and nobody is credited.
            var destroyed = tank.IsAlive;
            if (destroyed)
            {
                BeginDeath(tank, now);
            }

            tank.Loadout = loadout;
            tank.MaxHealth = MaxHealthOf(loadout);
            // A tank still waiting for its first spawn is at its (new) full health, as a seeded one is; the spawn resets
            // it anyway (TickRespawns). A dead one stays at 0.
            tank.Health = tank.State == TankLifeState.Joining ? tank.MaxHealth : 0.0;
            // A new weapon model: its reload and tick clocks start afresh (BattlefieldPlayerController.java:157).
            tank.ResetWeaponClocks();
            tank.IsAiming = false;
            tank.IsBurning = false;
            _logger.LogInformation(
                "{PlayerId} changed equipment in {BattleId}: {TurretId} m{TurretModification} on {HullId} m{HullModification}{Destroyed}",
                playerId, battleId, loadout.TurretId, loadout.TurretModification, loadout.HullId, loadout.HullModification,
                destroyed ? " (taken off the field)" : string.Empty);
            return new CombatEquipmentChange(battleId, playerId, loadout, destroyed, ToWire(tank, now));
        }
    }

    /// <summary>
    /// The spawn-time refresh of docs/GARAGE_2017_2019_SPEC.md §6.7.4 (§4.5 for the skins): a tank that is OFF the field takes
    /// the garage's skins (<see cref="CombatLoadout.RefreshedFrom"/>) — never
    /// its equipment, which only <see cref="ChangeLoadout"/> replaces. The hub calls it with a fresh garage read when the
    /// spawn is prepared, <see cref="RespawnSpawnDelayMs"/> before the tank appears; the spawn that follows starts at the
    /// new <c>MaxHealth</c> and its <c>battle.respawned.loadout</c> carries the values to every client. A tank on the
    /// field is left alone (no value changes mid-life), as is a player with no combat state in that battle. True when
    /// something changed.
    /// </summary>
    public bool RefreshLoadoutForSpawn(string battleId, string playerId, CombatLoadout garage)
    {
        ArgumentNullException.ThrowIfNull(garage);
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId || tank.IsAlive)
            {
                return false;
            }

            var refreshed = tank.Loadout.RefreshedFrom(garage);
            if (refreshed == tank.Loadout)
            {
                return false;
            }

            tank.Loadout = refreshed;
            tank.MaxHealth = MaxHealthOf(refreshed);
            // Off the field: a tank waiting for its first spawn is at its (new) full health, a dead one stays at 0.
            tank.Health = tank.State == TankLifeState.Joining ? tank.MaxHealth : 0.0;
            tank.LoadoutRefreshed = true;
            return true;
        }
    }

    /// <summary>The garage-in-battle half of <see cref="Combatant"/>: the server-timed garage countdown.</summary>
    private sealed partial class Combatant
    {
        /// <summary>When the running garage countdown makes the change due, or null (<see cref="OfferEquipmentChange"/>).</summary>
        public DateTime? EquipmentChangeDueUtc { get; set; }

        /// <summary>The <c>seq</c> of the player's last garage close or apply, which the answer to it echoes.</summary>
        public int EquipmentChangeSeq { get; set; }

        /// <summary>
        /// <see cref="RefreshLoadoutForSpawn"/> changed the loadout since the last spawn: the spawn says so
        /// (<see cref="CombatRespawn.LoadoutChanged"/>), for the hub to publish the roster row again.
        /// </summary>
        public bool LoadoutRefreshed { get; set; }
    }
}
