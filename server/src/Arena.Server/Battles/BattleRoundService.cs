using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;

namespace Arena.Server.Battles;

/// <summary>What the prize calculation and the results table of one finished round need (<see cref="BattleRoundService.TakeFinishes"/>).</summary>
public sealed record BattleRoundFinish(string BattleId, int Round, BattleMode Mode, int Fund, int RedScore, int BlueScore);

/// <summary>
/// One step of a battle's fund, in the order it happened (<see cref="BattleRoundService.TakeFundUpdates"/>; goldbox port):
/// the fund after an <c>addFund</c> — the moment the reference calls <c>bonusesSpawnService.updatedFund()</c>
/// (TankKillModel.java:447-452) — or, with <paramref name="RoundFinished"/>, the round's finish, where the reference
/// zeroes the fund and calls <c>bonusesSpawnService.battleFinished()</c> (BattlefieldModel.java:223-226).
/// </summary>
public sealed record BattleFundUpdate(string BattleId, int Fund, bool RoundFinished);

/// <summary>
/// What the round clock needs of a live battle — its id, mode, creation time and the two limits of its settings, all fixed
/// for the battle's lifetime (perf pass S1: <see cref="BattleService.RoundClocks"/> hands these out instead of a full
/// <see cref="BattleDto"/> of every battle, whose ping and counter stamps took two more locks per player every 100 ms).
/// </summary>
/// <remarks>
/// Supplies rebuild (docs/SUPPLIES_SPEC.md §3.5): <paramref name="MapId"/> and <paramref name="BonusesEnabled"/> (the battle's
/// <see cref="BattleSettings.BonusesEnabled"/>) ride along for the gold clock, which makes every bonus battle's supply-crate
/// match from this view (<see cref="GoldBoxService.TickLive"/>); both are fixed for the battle's lifetime too. So is
/// <paramref name="GoldDropZones"/> (map settings of 2026-09-24, <see cref="BattleSettings.GoldDropZones"/>), which that
/// match keeps to know that a battle with Goldboxes Off has no gold box to announce, remove or snapshot (owner request of
/// 2026-09-30, docs/HOTFIX_0_2_3.md); until then it decided whether a gold's drop zone was revealed before the drop.
/// </remarks>
public sealed record BattleClockInfo(string Id, BattleMode Mode, DateTime CreatedAtUtc, int TimeLimitSeconds, int ScoreLimit,
    string MapId = "", bool BonusesEnabled = false, bool GoldDropZones = true, IReadOnlyList<string>? BonusKinds = null)
{
    /// <summary>The same view of a published battle record.</summary>
    public static BattleClockInfo Of(BattleDto battle)
    {
        ArgumentNullException.ThrowIfNull(battle);
        return new(battle.Id, battle.Mode, battle.CreatedAtUtc, battle.TimeLimitSeconds, battle.ScoreLimit,
            battle.MapId, GoldBoxService.BonusesEnabled(battle), battle.GoldDropZones, battle.BonusKinds);
    }
}

/// <summary>
/// The round of every battle, whatever its mode: the time limit, the per-battle score limits of DM and TDM, the battle fund,
/// the TDM team scores, and the finish → 10 s → restart cycle (objectives port, owner request of 2026-09-24: TankiVerse
/// parity, DECISIONS O5-O7; docs/OBJECTIVE_MODES.md "Rounds"). CTF and CP scores and their limits are
/// <see cref="ObjectiveService"/>'s; the hub copies them in (<see cref="SetTeamScores"/>) and asks for the finish.
/// <para>
/// Reference, server-main/.../battles:
/// <list type="bullet">
/// <item>The clock starts when the battle is created (<c>BattlefieldModel</c> constructor → <c>startTimeBattle</c>,
/// BattlefieldModel.java:97-99, :130-136) and again at every restart (:196-199); <c>time</c> 0 means no clock.</item>
/// <item>The fund grows by <c>value × 10 × 1.4 × 3.0</c> (<c>addFund</c>, TankKillModel.java:443-453): a kill adds
/// <c>0.037 × (killerRank + 1) + 0.01</c> (:354, the 0-based rank), a CTF delivery and a CP capture add their own values
/// (<see cref="ObjectiveService"/>). The wire shows <c>(int) battleFund</c>.</item>
/// <item>DM and TDM end when a killer's kills reach <c>numKills</c> (TankKillModel.java:356-358). TDM counts one team point
/// per enemy kill (:261-279).</item>
/// <item><c>restartBattle</c> (:380-397): prizes, <c>battleFinish</c> (fund 0, scores 0 once the table is out,
/// BattlefieldModel.java:206-234), <c>battle_finish</c>, and <c>battleRestart</c> 10 000 ms later.</item>
/// </list>
/// Every finish is taken exactly once (<see cref="TakeFinishes"/>): a second request while the round is finished is
/// refused, which is what keeps a round's prizes from being credited twice.
/// </para>
/// One lock; every public member returns immutable values.
/// </summary>
public sealed class BattleRoundService(TimeProvider time) : IBattleClockSource
{
    /// <summary><c>time_to_restart</c> 10 000 and the <c>battleRestart</c> job 10 000 ms later (TankKillModel.java:386-393).</summary>
    public const int FinishWindowMs = 10_000;

    /// <summary><c>addFund</c>'s multipliers: <c>value * 10 * fundMultiplier(1.4) * eventfundMultiplier(3.0)</c> (TankKillModel.java:443-448).</summary>
    public const double FundScale = 10.0 * 1.4 * 3.0;

    /// <summary>Kill fund: <c>0.037 * (killer.getRang() + 1) + 0.01</c> (TankKillModel.java:354).</summary>
    public const double KillFundPerRank = 0.037;

    /// <summary>The constant term of the kill fund (TankKillModel.java:354).</summary>
    public const double KillFundBase = 0.01;

    private readonly object _gate = new();
    private readonly Dictionary<string, Round> _rounds = new(StringComparer.Ordinal);
    private readonly Queue<BattleRoundFinish> _finishes = new();
    private readonly Queue<string> _restarts = new();
    private readonly HashSet<string> _changed = new(StringComparer.Ordinal);
    // ── goldbox port: every fund step in order, for the gold box's threshold (GoldBoxService.ApplyFund) ──
    private readonly Queue<BattleFundUpdate> _fundUpdates = new();

    /// <summary>The live battle ids of the running <see cref="TickLive"/>, reused from one pass to the next (perf pass S1). Under the lock.</summary>
    private readonly HashSet<string> _live = new(StringComparer.Ordinal);

    /// <summary>
    /// The most fund steps kept between two <see cref="TakeFundUpdates"/> calls (the gold clock drains them every 100 ms).
    /// A service nobody drains (a hand-built one in a test) drops the oldest past this; that is harmless, because a step
    /// carries the fund's total and the gold threshold only reads the difference to the last total it saw.
    /// </summary>
    public const int MaxPendingFundUpdates = 4096;

    /// <summary>Creates the round of <paramref name="battle"/> if it has none: round 1, its clock started at the battle's creation.</summary>
    public void Ensure(BattleDto battle)
    {
        ArgumentNullException.ThrowIfNull(battle);
        lock (_gate)
        {
            GetOrCreate(battle);
        }
    }

    /// <summary>True while the round of <paramref name="battleId"/> is in its finish window.</summary>
    public bool IsFinished(string? battleId)
    {
        lock (_gate)
        {
            return battleId is not null && _rounds.TryGetValue(battleId, out var round) && round.Finished;
        }
    }

    /// <summary>
    /// One pass of the clock over the live battles: rounds of battles that no longer exist are forgotten (the sweeper's
    /// removal), a running round whose time is up finishes, a finished round whose window is over is queued for its restart.
    /// </summary>
    public void Tick(IReadOnlyCollection<BattleDto> battles)
    {
        ArgumentNullException.ThrowIfNull(battles);
        TickLive(battles.Select(BattleClockInfo.Of).ToArray());
    }

    /// <summary>
    /// <see cref="Tick(IReadOnlyCollection{BattleDto})"/> over the clock's own view of the live battles
    /// (<see cref="BattleService.RoundClocks"/>) — what the hub's 100 ms pass calls. Allocates nothing when no battle came
    /// or went (perf pass S1).
    /// </summary>
    public void TickLive(IReadOnlyCollection<BattleClockInfo> battles)
    {
        ArgumentNullException.ThrowIfNull(battles);
        lock (_gate)
        {
            _live.Clear();
            foreach (var battle in battles)
            {
                _live.Add(battle.Id);
                GetOrCreate(battle.Id, battle.Mode, battle.CreatedAtUtc, battle.TimeLimitSeconds, battle.ScoreLimit);
            }

            // Every live battle has a round now, so some round belongs to a battle that is gone exactly when there are
            // more rounds than live battles.
            if (_rounds.Count > _live.Count)
            {
                foreach (var gone in _rounds.Keys.Where(id => !_live.Contains(id)).ToArray())
                {
                    _rounds.Remove(gone);
                    _changed.Remove(gone);
                }
            }

            var now = time.GetUtcNow();
            foreach (var round in _rounds.Values)
            {
                if (!round.Finished && round.EndsAt is { } endsAt && now >= endsAt)
                {
                    FinishCore(round, now);
                }
                else if (round.Finished && !round.RestartQueued && now >= round.RestartAt)
                {
                    round.RestartQueued = true;
                    _restarts.Enqueue(round.BattleId);
                }
            }
        }
    }

    /// <summary>
    /// Ends the running round of <paramref name="battleId"/> now (a score limit). False when there is no such round or it
    /// has already finished — the one-finish-per-round guard.
    /// </summary>
    public bool RequestFinish(string battleId)
    {
        lock (_gate)
        {
            if (!_rounds.TryGetValue(battleId, out var round) || round.Finished) return false;
            FinishCore(round, time.GetUtcNow());
            return true;
        }
    }

    /// <summary>Every finish since the last call, each exactly once.</summary>
    public BattleRoundFinish[] TakeFinishes()
    {
        lock (_gate)
        {
            var result = _finishes.ToArray();
            _finishes.Clear();
            return result;
        }
    }

    /// <summary>Every battle whose finish window has ended since the last call, each once per round.</summary>
    public string[] TakeRestarts()
    {
        lock (_gate)
        {
            var result = _restarts.ToArray();
            _restarts.Clear();
            return result;
        }
    }

    /// <summary>
    /// <c>battleRestart</c> (BattlefieldModel.java:142-200): the next round starts now — scores and fund zero, the clock
    /// restarted from the battle's own time limit. False when the battle has no finished round.
    /// </summary>
    public bool Restart(string battleId)
    {
        lock (_gate)
        {
            if (!_rounds.TryGetValue(battleId, out var round) || !round.Finished) return false;
            var now = time.GetUtcNow();
            round.Number++;
            round.Finished = false;
            round.RestartQueued = false;
            round.Fund = 0.0;
            round.RedScore = round.BlueScore = 0;
            round.Results = null;
            round.EndsAt = round.TimeLimitSec > 0 ? now.AddSeconds(round.TimeLimitSec) : null;
            _changed.Add(battleId);
            return true;
        }
    }

    /// <summary>
    /// <c>addFund(value)</c>: the fund of a RUNNING round grows by <paramref name="value"/> × <see cref="FundScale"/>. The
    /// round is marked changed when the whole-crystal amount moved. Ignored while finished (the reference zeroes the fund
    /// and no objective or kill can happen then).
    /// </summary>
    public void AddFund(string battleId, double value)
    {
        if (!double.IsFinite(value) || value <= 0.0) return;
        lock (_gate)
        {
            if (!_rounds.TryGetValue(battleId, out var round) || round.Finished) return;
            var before = (int)round.Fund;
            round.Fund += value * FundScale;
            if ((int)round.Fund != before) _changed.Add(battleId);
            QueueFundUpdate(new BattleFundUpdate(battleId, (int)round.Fund, false));
        }
    }

    /// <summary>
    /// Every fund step since the last call, in order (goldbox port): the fund after each <see cref="AddFund"/> and each kill
    /// of <see cref="RecordKill"/> that paid into it, and a <c>RoundFinished</c> step at every finish. The gold box's clock
    /// (<c>WebSocketHub.PublishGoldTicksAsync</c>) feeds them to <see cref="GoldBoxService"/>, which runs the reference's
    /// <c>updatedFund</c> once per step, as the reference runs it once per <c>addFund</c> (TankKillModel.java:447-452).
    /// </summary>
    public BattleFundUpdate[] TakeFundUpdates()
    {
        lock (_gate)
        {
            var result = _fundUpdates.ToArray();
            _fundUpdates.Clear();
            return result;
        }
    }

    /// <summary>Queues one fund step; called under the lock. Past <see cref="MaxPendingFundUpdates"/> the oldest is dropped.</summary>
    private void QueueFundUpdate(BattleFundUpdate update)
    {
        _fundUpdates.Enqueue(update);
        while (_fundUpdates.Count > MaxPendingFundUpdates) _fundUpdates.Dequeue();
    }

    /// <summary>
    /// One kill in <paramref name="battle"/> (every kill site of the hub): the fund of a kill by another player
    /// (TankKillModel.java:354, inside the <c>controller != killer</c> branch, so a self-destruct or a fall adds nothing), a
    /// TDM team point for an enemy kill (:261-279), and the DM / TDM kill limit on the killer's kills after this kill
    /// (:356-358). Returns true when the kill ended the round.
    /// </summary>
    /// <param name="killerRank">The killer's rank index 1..31 (<c>PlayerRefDto.Rank</c>); the reference's 0-based
    /// <c>getRang()</c> is this minus one. Null reads as Recruit.</param>
    /// <param name="paysFund">False for a kill a bot took part in: it still scores and counts towards the limit, but adds
    /// nothing to the fund, which is paid out in crystals. ASSUMPTION: the reference has no bots; without this a person could
    /// fill the fund by shooting the bots of a battle of their own.</param>
    public bool RecordKill(BattleDto battle, string? killerId, string victimId, int? killerRank, int killerKills,
        bool paysFund = true)
    {
        ArgumentNullException.ThrowIfNull(battle);
        if (string.IsNullOrEmpty(killerId) || string.Equals(killerId, victimId, StringComparison.Ordinal)) return false;
        var killerTeam = TeamOf(battle, killerId);
        var victimTeam = TeamOf(battle, victimId);
        lock (_gate)
        {
            var round = GetOrCreate(battle);
            if (round.Finished) return false;
            if (paysFund)
            {
                var rang = Math.Max(0, (killerRank ?? 1) - 1);
                var before = (int)round.Fund;
                round.Fund += ((KillFundPerRank * (rang + 1)) + KillFundBase) * FundScale;
                if ((int)round.Fund != before) _changed.Add(battle.Id);
                QueueFundUpdate(new BattleFundUpdate(battle.Id, (int)round.Fund, false));
            }

            if (battle.Mode == BattleMode.TDM && killerTeam is { } team && victimTeam is { } other && team != other)
            {
                if (team == Team.Red) round.RedScore++;
                else round.BlueScore++;
                _changed.Add(battle.Id);
            }

            if (battle.Mode is BattleMode.DM or BattleMode.TDM && round.ScoreLimit > 0 && killerKills >= round.ScoreLimit)
            {
                FinishCore(round, time.GetUtcNow());
                return true;
            }

            return false;
        }
    }

    /// <summary>
    /// A self-destruction in TDM costs the player's team one kill of its score (2015 ruleset, docs/EXPERIENCE_2015.md §4: ru
    /// wiki «Командный бой» 2015, "ваша команда — 1 фраг"), never below 0 (ASSUMPTION). Other modes, a finished round and
    /// a player in no team change nothing. True when the score moved.
    /// </summary>
    public bool RecordSelfDestruct(BattleDto battle, string victimId)
    {
        ArgumentNullException.ThrowIfNull(battle);
        if (battle.Mode != BattleMode.TDM || TeamOf(battle, victimId) is not { } team) return false;
        lock (_gate)
        {
            var round = GetOrCreate(battle);
            if (round.Finished) return false;
            if (team == Team.Red)
            {
                if (round.RedScore <= 0) return false;
                round.RedScore--;
            }
            else
            {
                if (round.BlueScore <= 0) return false;
                round.BlueScore--;
            }

            _changed.Add(battle.Id);
            return true;
        }
    }

    /// <summary>The CTF / CP team scores as <see cref="ObjectiveService"/> has them; ignored while finished.</summary>
    public void SetTeamScores(string battleId, int redScore, int blueScore)
    {
        lock (_gate)
        {
            if (!_rounds.TryGetValue(battleId, out var round) || round.Finished) return;
            if (round.RedScore == redScore && round.BlueScore == blueScore) return;
            round.RedScore = redScore;
            round.BlueScore = blueScore;
            _changed.Add(battleId);
        }
    }

    /// <summary>The battles whose <see cref="Snapshot"/> changed since the last call.</summary>
    public string[] TakeChanged()
    {
        lock (_gate)
        {
            var result = _changed.ToArray();
            _changed.Clear();
            return result;
        }
    }

    /// <summary>The wire state of the round of <paramref name="battleId"/>, or null when it has none.</summary>
    public BattleRoundStatePayload? Snapshot(string battleId)
    {
        lock (_gate)
        {
            if (!_rounds.TryGetValue(battleId, out var round)) return null;
            var now = time.GetUtcNow();
            var remaining = !round.Finished && round.EndsAt is { } endsAt
                ? (int)Math.Clamp(Math.Ceiling((endsAt - now).TotalMilliseconds), 0, int.MaxValue)
                : 0;
            return new BattleRoundStatePayload(round.BattleId, round.Number,
                round.Finished ? BattleRoundPhases.Finished : BattleRoundPhases.Running,
                round.TimeLimitSec, remaining, round.ScoreLimit, (int)round.Fund, round.RedScore, round.BlueScore);
        }
    }

    /// <summary>
    /// The lobby's round clock (<see cref="IBattleClockSource"/>, the battle record's <c>timeLeftMs</c>; the reference's
    /// battle info <c>timeCurrent</c>, JSONUtils.java:674): the running round's time left, 0 in the finish window (as
    /// <see cref="Snapshot"/> reads it), null without a time limit. Before the battle's round exists — the record
    /// <c>battle.created</c> carries is built before the first clock pass — it is the clock the round will be created
    /// with (<see cref="GetOrCreate"/>: started at the battle's creation). Takes this service's lock only.
    /// </summary>
    public int? TimeLeftMs(string battleId, DateTime createdAtUtc, int timeLimitSeconds)
    {
        lock (_gate)
        {
            var now = time.GetUtcNow();
            DateTimeOffset? endsAt;
            if (_rounds.TryGetValue(battleId, out var round))
            {
                if (round.Finished) return round.TimeLimitSec > 0 ? 0 : null;
                endsAt = round.EndsAt;
            }
            else
            {
                endsAt = timeLimitSeconds > 0
                    ? new DateTimeOffset(DateTime.SpecifyKind(createdAtUtc, DateTimeKind.Utc)).AddSeconds(timeLimitSeconds)
                    : null;
            }

            return endsAt is { } end ? (int)Math.Clamp(Math.Ceiling((end - now).TotalMilliseconds), 0, int.MaxValue) : null;
        }
    }

    /// <summary>The round number and phase of <paramref name="battleId"/> (0 and running when it has no round).</summary>
    public (int Round, bool Finished, int RemainingMs) Clock(string battleId)
    {
        var snapshot = Snapshot(battleId);
        return snapshot is null ? (0, false, 0)
            : (snapshot.Round, snapshot.Phase == BattleRoundPhases.Finished, snapshot.RemainingMs);
    }

    /// <summary>Keeps the published results of the finished round, for a player who joins during the window.</summary>
    public void RememberResults(string battleId, int round, BattleFinishedPayload results)
    {
        lock (_gate)
        {
            if (_rounds.TryGetValue(battleId, out var state) && state.Finished && state.Number == round)
                state.Results = results;
        }
    }

    /// <summary>
    /// The results of the finished round with the restart countdown as it stands now, or null outside the window. Late
    /// join: ASSUMPTION — the reference sends a joiner nothing about a round that is over; the port shows the true state.
    /// </summary>
    public BattleFinishedPayload? Results(string battleId)
    {
        lock (_gate)
        {
            if (!_rounds.TryGetValue(battleId, out var round) || !round.Finished || round.Results is null) return null;
            var left = (int)Math.Clamp(Math.Ceiling((round.RestartAt - time.GetUtcNow()).TotalMilliseconds), 0, FinishWindowMs);
            return round.Results with { RestartInMs = left };
        }
    }

    /// <summary>Drops the round of a battle that no longer exists.</summary>
    public void ForgetBattle(string battleId)
    {
        lock (_gate)
        {
            _rounds.Remove(battleId);
            _changed.Remove(battleId);
        }
    }

    private Round GetOrCreate(BattleDto battle)
        => GetOrCreate(battle.Id, battle.Mode, battle.CreatedAtUtc, battle.TimeLimitSeconds, battle.ScoreLimit);

    private Round GetOrCreate(string battleId, BattleMode mode, DateTime createdAtUtc, int timeLimitSeconds, int scoreLimit)
    {
        if (_rounds.TryGetValue(battleId, out var round)) return round;
        var started = new DateTimeOffset(DateTime.SpecifyKind(createdAtUtc, DateTimeKind.Utc));
        round = new Round(battleId, mode, Math.Max(0, timeLimitSeconds), Math.Max(0, scoreLimit))
        {
            EndsAt = timeLimitSeconds > 0 ? started.AddSeconds(timeLimitSeconds) : null,
        };
        _rounds.Add(battleId, round);
        return round;
    }

    /// <summary>
    /// <c>restartBattle</c> + <c>battleFinish</c>: the round is over, its fund and scores are queued for the prizes and
    /// the results table, the fund on the wire becomes 0 (BattlefieldModel.java:226) and the restart is due in
    /// <see cref="FinishWindowMs"/>. The team scores stay on the wire until the restart, as the reference's field shows them
    /// until <c>battle_restart</c> resets it (FieldStatistics.resetFields).
    /// </summary>
    private void FinishCore(Round round, DateTimeOffset now)
    {
        round.Finished = true;
        round.RestartQueued = false;
        round.RestartAt = now.AddMilliseconds(FinishWindowMs);
        _finishes.Enqueue(new BattleRoundFinish(round.BattleId, round.Number, round.Mode, (int)round.Fund, round.RedScore, round.BlueScore));
        round.Fund = 0.0;
        _changed.Add(round.BattleId);
        // goldbox port: battleFinish → bonusesSpawnService.battleFinished() + setBattleFund(0) (BattlefieldModel.java:223-226).
        QueueFundUpdate(new BattleFundUpdate(round.BattleId, 0, true));
    }

    private static Team? TeamOf(BattleDto battle, string playerId)
    {
        if (battle.Red.Any(p => string.Equals(p.Id, playerId, StringComparison.Ordinal))) return Team.Red;
        if (battle.Blue.Any(p => string.Equals(p.Id, playerId, StringComparison.Ordinal))) return Team.Blue;
        return null;
    }

    private sealed class Round(string battleId, BattleMode mode, int timeLimitSec, int scoreLimit)
    {
        public readonly string BattleId = battleId;
        public readonly BattleMode Mode = mode;
        public readonly int TimeLimitSec = timeLimitSec;
        public readonly int ScoreLimit = scoreLimit;
        public int Number = 1;
        public bool Finished;
        public bool RestartQueued;
        public DateTimeOffset? EndsAt;
        public DateTimeOffset RestartAt;
        public double Fund;
        public int RedScore, BlueScore;
        public BattleFinishedPayload? Results;
    }
}
