using System.Collections.Immutable;
using Arena.Contracts.Realtime;
using Arena.Server.Garage;

namespace Arena.Server.Battles;

public sealed record OverdriveCharge(string BattleId, string PlayerId, double Charge);

public sealed partial class CombatService
{
    public const double OverdriveChargeSeconds = 100;
    private readonly Dictionary<string, OverdriveCharge> _overdriveUpdates = new(StringComparer.Ordinal);

    private void OverdriveStep(Combatant tank, DateTime now)
    {
        // Owner request of 2026-10-14 ("it must not reset on death"): the charge belongs to the player, not to the life. A tank
        // that is not an active one - dead, spawning, joining, or in a finished round - neither charges nor loses it; the time it
        // spends so does not count towards the 100 s. Only a round restart (RestartBattle) and a join (SetJoining) clear it, and a
        // use spends it (TryActivateOverdrive). Until then every death, respawn and loadout change zeroed it.
        if (tank.State != TankLifeState.Active || _finishedBattles.Contains(tank.BattleId))
        {
            tank.OverdriveLastUtc = now;
            return;
        }
        if (tank.OverdriveLastUtc == default) { tank.OverdriveLastUtc = now; return; }
        var next = Math.Min(1, tank.OverdriveCharge + Math.Max(0, (now - tank.OverdriveLastUtc).TotalSeconds) / OverdriveChargeSeconds);
        tank.OverdriveLastUtc = now;
        if ((int)(next * 100) != (int)(tank.OverdriveCharge * 100)) QueueOverdrive(tank, next);
        tank.OverdriveCharge = next;
    }
    private void QueueOverdrive(Combatant tank, double charge)
    {
        tank.OverdriveCharge = charge;
        _overdriveUpdates[tank.PlayerId] = new(tank.BattleId, tank.PlayerId, charge);
    }
    public ImmutableArray<OverdriveCharge> TakeOverdriveUpdates()
    {
        lock (_gate)
        {
            var result = _overdriveUpdates.Values.Where(u => _byPlayer.TryGetValue(u.PlayerId, out var tank)
                && tank.BattleId == u.BattleId).ToImmutableArray();
            _overdriveUpdates.Clear();
            return result;
        }
    }
    public bool TryActivateOverdrive(string battleId, string playerId)
    {
        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var tank) || tank.BattleId != battleId
                || tank.State != TankLifeState.Active || _finishedBattles.Contains(battleId)) return false;
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            OverdriveStep(tank, now);
            if (tank.OverdriveCharge < 1) return false;
            QueueOverdrive(tank, 0);
            // The overdrive no longer cleanses its user's temperature (r9; C-09 kept otherwise).
            foreach (var id in new[] { EffectIds.RepairKit, EffectIds.DoubleDamage, EffectIds.DoubleArmor, EffectIds.Nitro })
            {
                var slot = EffectSlot(id);
                if (tank.Effects[slot] is { } running) ReplaceEffect(tank, running, EffectSources.Bonus, now);
                else StartEffect(tank, id, EffectSources.Bonus, now);
            }
            return true;
        }
    }
    private sealed partial class Combatant
    {
        public double OverdriveCharge { get; set; }
        public DateTime OverdriveLastUtc { get; set; }
    }
}
