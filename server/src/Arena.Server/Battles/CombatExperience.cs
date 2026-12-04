using System.Collections.Immutable;
using Arena.Server.Bots;
using Arena.Server.Options;
using Arena.Server.Players;

namespace Arena.Server.Battles;

/// <summary>
/// One enemy's damage to a tank inside the shared-kill window (docs/EXPERIENCE_2015.md §3): the health it actually removed,
/// summed per attacker. What <see cref="CombatKill.Contributors"/> carries to the hub, which splits the kill's points.
/// </summary>
public readonly record struct KillContribution(string PlayerId, double Damage);

/// <summary>
/// The 2015 experience half of the combat layer (docs/EXPERIENCE_2015.md; owner brief of 2026-10-15). Battle score and
/// experience are the same points, so every change of <c>Combatant.Score</c> goes through <see cref="AddScoreCore"/>, which
/// also hands a positive award to the <see cref="ExperienceLedger"/> — the only way battle points reach an account.
/// <list type="bullet">
/// <item>Every hostile hit is logged on its victim (<see cref="RecordDamage"/>, health actually removed), and a kill carries
/// the last <see cref="ExperienceOptions.SharedKillWindowMs"/> of it out as <see cref="CombatKill.Contributors"/>; the hub,
/// which knows the mode, the teams and the flags, splits the points (<see cref="AddKillScore"/>).</item>
/// <item>An Isida that heals an ally runs a heal session: hundredths of a point per successful tick, paid when the fire is
/// released, when no heal has landed for a while, or when the healer leaves or the round ends (<see cref="HealStep"/>); a
/// healer destroyed mid-session loses it (<see cref="ExperienceOptions.IsidaHealLostOnDeath"/>).</item>
/// </list>
/// Every member here runs with <c>_gate</c> held unless it takes the lock itself.
/// </summary>
public sealed partial class CombatService
{
    private readonly ExperienceLedger? _ledger;
    private readonly ExperienceOptions _experience;

    /// <summary>Battles whose battle score moved on the clock (a heal session paid), for the roster push.</summary>
    private readonly HashSet<string> _scoreChangedBattles = new(StringComparer.Ordinal);

    /// <summary>The ruleset in force (defaults when none was configured).</summary>
    public ExperienceOptions Experience => _experience;

    /// <summary>
    /// Adds <paramref name="score"/> objective points (a flag, a control point) to a player of <paramref name="battleId"/>; a
    /// player who left is skipped. Positive points also go to the ledger.
    /// </summary>
    public void AddObjectiveScore(string battleId, string playerId, int score, ExperienceReason reason)
    {
        lock (_gate)
        {
            if (playerId is not null && _byPlayer.TryGetValue(playerId, out var combatant) && combatant.BattleId == battleId)
            {
                AddScoreCore(combatant, score, reason, _timeProvider.GetUtcNow().UtcDateTime);
            }
        }
    }

    /// <summary>
    /// Pays the shares of one kill (the hub's split, <see cref="ExperienceRules.KillShares"/>) to the players of
    /// <paramref name="battleId"/>; a share whose player left is dropped. <paramref name="giveXp"/> false keeps the points off
    /// the account (a bot victim under <see cref="ExperienceOptions.BotsGiveXp"/> false). Returns the points actually paid.
    /// </summary>
    public int AddKillScore(string battleId, IReadOnlyList<PointShare> shares, ExperienceReason reason, bool giveXp = true)
    {
        ArgumentNullException.ThrowIfNull(shares);
        var paid = 0;
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            foreach (var share in shares)
            {
                if (share.Points > 0 && _byPlayer.TryGetValue(share.PlayerId, out var combatant) && combatant.BattleId == battleId)
                {
                    AddScoreCore(combatant, share.Points, reason, now, giveXp);
                    paid += share.Points;
                }
            }
        }

        return paid;
    }

    /// <summary>
    /// Battles whose score changed on the combat clock since the last call (a heal session was paid), so the hub can push
    /// their rosters. Drains.
    /// </summary>
    public ImmutableArray<string> TakeScoreChangedBattles()
    {
        lock (_gate)
        {
            if (_scoreChangedBattles.Count == 0)
            {
                return [];
            }

            var battles = _scoreChangedBattles.ToImmutableArray();
            _scoreChangedBattles.Clear();
            return battles;
        }
    }

    /// <summary>
    /// The one place battle score rises: <paramref name="points"/> on the scoreboard and, unless the earner is a bot (a bot
    /// has no account) or <paramref name="giveXp"/> is false, the same points to the ledger. Caller holds the gate.
    /// </summary>
    private void AddScoreCore(Combatant earner, int points, ExperienceReason reason, DateTime now, bool giveXp = true)
    {
        if (points <= 0)
        {
            return;
        }

        earner.Score = (int)Math.Min((long)earner.Score + points, int.MaxValue);
        if (giveXp && _ledger is not null && !BotRuntime.IsBotId(earner.PlayerId))
        {
            _ledger.Record(earner.PlayerId, earner.BattleId, points, reason, now);
        }
    }

    /// <summary>
    /// Logs <paramref name="removed"/> health taken from <paramref name="victim"/> by <paramref name="attackerId"/> (an enemy:
    /// the caller leaves out self-damage and friendly fire) and forgets what is older than the window. Caller holds the gate.
    /// </summary>
    private void RecordDamage(Combatant victim, string attackerId, double removed, DateTime now)
    {
        if (removed <= 0.0 || string.IsNullOrEmpty(attackerId))
        {
            return;
        }

        var horizon = now.AddMilliseconds(-Math.Max(0, _experience.SharedKillWindowMs));
        victim.RecentDamage.RemoveAll(entry => entry.AtUtc < horizon);
        victim.RecentDamage.Add(new DamageEntry(attackerId, removed, now));
    }

    /// <summary>
    /// The damage <paramref name="victim"/> took from each enemy inside the window ending at <paramref name="now"/>, most first.
    /// Caller holds the gate; read before <see cref="BeginDeath"/>, which clears the log.
    /// </summary>
    private ImmutableArray<KillContribution> ContributorsOf(Combatant victim, DateTime now)
    {
        if (victim.RecentDamage.Count == 0)
        {
            return [];
        }

        var horizon = now.AddMilliseconds(-Math.Max(0, _experience.SharedKillWindowMs));
        return [.. victim.RecentDamage
            .Where(entry => entry.AtUtc >= horizon)
            .GroupBy(entry => entry.AttackerId, StringComparer.Ordinal)
            .Select(group => new KillContribution(group.Key, group.Sum(entry => entry.Amount)))
            .OrderByDescending(c => c.Damage)
            .ThenBy(c => c.PlayerId, StringComparer.Ordinal)];
    }

    /// <summary>
    /// One successful Isida heal tick of <paramref name="healer"/> on an ally (the ally gained health) lasting
    /// <paramref name="tickMs"/>: <see cref="ExperienceOptions.HealCentiPointsPerTick"/> scaled to the reference's 500 ms tick.
    /// Caller holds the gate.
    /// </summary>
    private void NoteHealTick(Combatant healer, int tickMs, DateTime now)
    {
        var reference = Math.Max(1, _experience.HealReferenceTickMs);
        healer.HealCenti += (long)Math.Round((double)_experience.HealCentiPointsPerTick * Math.Max(0, tickMs) / reference);
        healer.HealLastUtc = now;
        healer.HealStopUtc = null;
    }

    /// <summary>The Isida's fire was released: its heal session is paid after the grace for the trailing tick.</summary>
    private static void NoteHealStop(Combatant healer, DateTime now)
    {
        if (healer.HealCenti > 0)
        {
            healer.HealStopUtc ??= now;
        }
    }

    /// <summary>
    /// The clock's look at a heal session: paid once the grace after a release has run out, or once no heal has landed for
    /// <see cref="ExperienceOptions.IsidaIdleTimeoutMs"/>. Caller holds the gate.
    /// </summary>
    private void HealStep(Combatant healer, DateTime now)
    {
        if (healer.HealCenti <= 0)
        {
            return;
        }

        var released = healer.HealStopUtc is { } stop && (now - stop).TotalMilliseconds >= _experience.IsidaStopGraceMs;
        var idle = healer.HealLastUtc is { } last && (now - last).TotalMilliseconds >= _experience.IsidaIdleTimeoutMs;
        if (released || idle)
        {
            CloseHealSession(healer, now);
        }
    }

    /// <summary>
    /// Pays and closes <paramref name="healer"/>'s heal session: the whole points of it, the rest dropped (REF
    /// <c>calculateHealedScore</c>). Caller holds the gate.
    /// </summary>
    private void CloseHealSession(Combatant healer, DateTime now)
    {
        var points = ExperienceRules.HealPoints(healer.HealCenti);
        healer.HealCenti = 0;
        healer.HealLastUtc = null;
        healer.HealStopUtc = null;
        if (points > 0)
        {
            AddScoreCore(healer, points, ExperienceReason.Heal, now);
            _scoreChangedBattles.Add(healer.BattleId);
        }
    }

    /// <summary>
    /// The healer died with a session open: its points are lost (<see cref="ExperienceOptions.IsidaHealLostOnDeath"/>, the 2015
    /// Isida guide) or paid (the reference server). Caller holds the gate.
    /// </summary>
    private void EndHealSessionAtDeath(Combatant healer, DateTime now)
    {
        if (!_experience.IsidaHealLostOnDeath)
        {
            CloseHealSession(healer, now);
            return;
        }

        healer.HealCenti = 0;
        healer.HealLastUtc = null;
        healer.HealStopUtc = null;
    }

    /// <summary>Pays every open heal session of <paramref name="battleId"/> (the round is ending). Caller holds the gate.</summary>
    private void CloseHealSessions(string battleId, DateTime now)
    {
        foreach (var tank in _byPlayer.Values)
        {
            if (tank.BattleId == battleId && tank.HealCenti > 0)
            {
                CloseHealSession(tank, now);
            }
        }
    }

    /// <summary>
    /// Pays every open heal session on the server (the server is stopping), so the final flush writes them.
    /// </summary>
    public void CloseAllHealSessions()
    {
        lock (_gate)
        {
            var now = _timeProvider.GetUtcNow().UtcDateTime;
            foreach (var tank in _byPlayer.Values)
            {
                if (tank.HealCenti > 0)
                {
                    CloseHealSession(tank, now);
                }
            }
        }
    }

    /// <summary>One enemy hit in a tank's damage log.</summary>
    private readonly record struct DamageEntry(string AttackerId, double Amount, DateTime AtUtc);

    private sealed partial class Combatant
    {
        /// <summary>Enemy damage inside the shared-kill window, oldest first; cleared at every death and round restart.</summary>
        public List<DamageEntry> RecentDamage { get; } = [];

        /// <summary>The running heal session's hundredths of a point (0 = none).</summary>
        public long HealCenti { get; set; }

        /// <summary>When the session's last successful heal landed.</summary>
        public DateTime? HealLastUtc { get; set; }

        /// <summary>When the Isida's fire was released during the session.</summary>
        public DateTime? HealStopUtc { get; set; }
    }
}
