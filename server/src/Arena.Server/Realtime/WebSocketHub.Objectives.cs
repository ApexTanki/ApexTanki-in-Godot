using System.Collections.Immutable;
using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Players;

namespace Arena.Server.Realtime;

/// <summary>
/// The objectives, the round clock, the battle fund and the prizes (objectives port, owner request of 2026-09-24:
/// TankiVerse parity, DECISIONS O1-O8; docs/OBJECTIVE_MODES.md, docs/PROTOCOL.md):
/// <list type="bullet">
/// <item><c>battle.flag.touch</c> and <c>battle.flag.drop</c>;</item>
/// <item>the kill hook every kill site calls (<see cref="RecordRoundKill"/>): the kill's fund, the TDM team point and the
/// DM / TDM kill limit;</item>
/// <item>the 100 ms clock (<see cref="PublishObjectiveTicksAsync"/>, run by <see cref="ObjectiveTicker"/>): CTF / CP, the
/// time limit of every battle, the finish — prizes credited to the accounts, <c>battle.finished</c> — and the restart 10 s
/// later with the hide + 3 s + 4 s respawn (RSC's timeline, owner decision r11; <see cref="RestartBattleRoundAsync"/>);</item>
/// <item>the join snapshot (<see cref="SendRoundSnapshotAsync"/>).</item>
/// </list>
/// </summary>
public sealed partial class WebSocketHub
{
    private readonly BattleRoundService _rounds;

    /// <summary>The objective snapshot revision last broadcast per battle, so an unchanged frozen snapshot is not re-sent at 10 Hz.</summary>
    private readonly Dictionary<string, long> _objectiveRevisionSent = new(StringComparer.Ordinal);

    /// <summary>
    /// <c>battle.flag.touch</c>: the sender's hull touched a flag's trigger box (client-main CTFModel.as:595-620). The hub
    /// supplies what it knows — the body centre of the sender's latest stored pose (at most 5 s old), its hull's bounding
    /// radius and whether it is an active tank — and <see cref="ObjectiveService.TouchFlag"/> decides. A malformed payload is
    /// <c>invalid_payload</c> and a sender in no battle <c>not_in_battle</c> (the house rule for a one-off request); every
    /// other refusal is only logged. The result travels with the next objectives snapshot (≤ 100 ms).
    /// </summary>
    private async Task HandleBattleFlagTouchAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleFlagTouchRequest>(payload, out var request) || !TeamNames.TryParse(request.Team, out var flagTeam))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleFlagTouch, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        var battle = _battles.TryGet(battleId);
        if (battleId is null || battle is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleFlagTouch, cancellationToken).ConfigureAwait(false);
            return;
        }

        if (battle.Mode != BattleMode.CTF || !_battles.TryGetTeam(battleId, connection.PlayerId, out var team))
        {
            LogRefusal(MessageTypes.BattleFlagTouch, "not_ctf", connection.PlayerId, string.Empty);
            return;
        }

        var pose = _tankStates.FreshSnapshot(battleId, [connection.PlayerId]).FirstOrDefault();
        if (pose is null)
        {
            LogRefusal(MessageTypes.BattleFlagTouch, "no_pose", connection.PlayerId, string.Empty);
            return;
        }

        var hull = HullGeometry.Of(_combat.TryGetLoadout(connection.PlayerId, battleId)?.HullId);
        var toucher = new ObjectiveToucher(connection.PlayerId, team, HullGeometry.Centre(pose.Position, pose.Rotation, hull),
            hull.BoundingRadius, _combat.IsActive(battleId, connection.PlayerId));
        var outcome = _objectives.TouchFlag(battle, toucher, flagTeam.ToWire());
        switch (outcome)
        {
            case FlagTouchOutcome.CaptureRejected:
                _logger.LogWarning("Quick flag delivery refused for {PlayerId} in {BattleId} (anticheat, CaptureTheFlagAnticheatModel)",
                    connection.PlayerId, battleId);
                break;
            case FlagTouchOutcome.OutOfReach:
            case FlagTouchOutcome.Locked:
                LogRefusal(MessageTypes.BattleFlagTouch, outcome.ToString(), connection.PlayerId, string.Empty);
                break;
        }
    }

    /// <summary>
    /// <c>battle.flag.drop</c>, the F key: the carried flag drops at the sender's latest stored pose, or — with
    /// <c>overGround</c> false, the reference's <c>suicide_flag</c> — drops and returns at once. An empty payload (a client
    /// that predates the field) is a drop over ground. Not answered: the next objectives snapshot shows it.
    /// </summary>
    private async Task HandleBattleFlagDropAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        BattleFlagDropRequest? request = null;
        if (payload.ValueKind is not (JsonValueKind.Undefined or JsonValueKind.Null))
        {
            if (!TryReadPayload<BattleFlagDropRequest>(payload, out var parsed))
            {
                await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleFlagDrop, cancellationToken).ConfigureAwait(false);
                return;
            }

            request = parsed;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null) return;
        var at = _tankStates.Latest(battleId, connection.PlayerId)?.Position;
        if (!_objectives.DropFlag(battleId, connection.PlayerId, request?.OverGround ?? true, at))
        {
            LogRefusal(MessageTypes.BattleFlagDrop, "not_carrying", connection.PlayerId, string.Empty);
        }
    }

    /// <summary>
    /// A carried flag drops and every point is left when a tank is destroyed (TankKillModel.java:359-373) or taken off the
    /// field by an equipment change (<c>kPlayer → test()</c>, BattlefieldModel.java:283-296, :412-434). Every kill site calls it.
    /// </summary>
    /// <returns>True when the destroyed tank was carrying a flag (the 2015 flag-carrier kill, <see cref="RecordRoundKill"/>).</returns>
    private bool DropKilledObjectives(string battleId, string playerId)
        => _objectives.RemovePlayer(playerId, _tankStates.Latest(battleId, playerId)?.Incarnation ?? 0);

    /// <summary>
    /// One kill for the round of <paramref name="battleId"/> (<see cref="BattleRoundService.RecordKill"/>): the killer's
    /// rank for the fund and their kills after this kill for the DM / TDM limit. The finish itself is published by the next
    /// clock pass (≤ 100 ms); the finish window's input gate is in force from this moment.
    /// <para>
    /// First the kill's points (2015 ruleset, docs/EXPERIENCE_2015.md §3): <see cref="ExperienceRules.KillShares"/> over the
    /// damage of the last 10 s that players still in the battle and hostile to the victim dealt it — 10 to the killer in
    /// Deathmatch; in team modes 10 for a lone kill, 15 shared by damage for a joint one, 20 for a flag carrier. Points are
    /// battle score and, through the ledger, experience; a bot victim gives experience only under
    /// <see cref="ExperienceOptions.BotsGiveXp"/>.
    /// </para>
    /// </summary>
    private void RecordRoundKill(string battleId, CombatKill kill, bool victimCarriedFlag = false)
    {
        var battle = _battles.TryGet(battleId);
        if (battle is null) return;
        PayKill(battle, kill, victimCarriedFlag);
        var killer = kill.KillerId is null ? null
            : battle.Red.Concat(battle.Blue).FirstOrDefault(p => string.Equals(p.Id, kill.KillerId, StringComparison.Ordinal));
        var kills = kill.KillerId is null ? 0 : _combat.GetCounters(kill.KillerId, battleId).Kills;
        // Every kill pays into the fund, one a bot took part in too (owner decision of 2026-10-01: bot kills feed the battle
        // fund); the fund is still shared out among the humans only (PublishFinishAsync).
        if (_rounds.RecordKill(battle, kill.KillerId, kill.VictimId, killer?.Rank, kills))
        {
            _logger.LogInformation("Battle {BattleId}: {KillerId} reached the kill limit", battleId, kill.KillerId);
        }
    }

    /// <summary>The points of one credited kill, split and paid (see <see cref="RecordRoundKill"/>).</summary>
    private void PayKill(BattleDto battle, CombatKill kill, bool victimCarriedFlag)
    {
        if (!kill.Credited || kill.KillerId is null) return;
        var teamMode = BattleService.IsTeamMode(battle.Mode);
        var victimTeam = teamMode && _battles.TryGetTeam(battle.Id, kill.VictimId, out var vt) ? vt : (Team?)null;
        var contributors = kill.Contributors.IsDefaultOrEmpty
            ? []
            : kill.Contributors.Where(c =>
                    _battles.GetBattleIdOf(c.PlayerId) == battle.Id
                    && (!teamMode || (_battles.TryGetTeam(battle.Id, c.PlayerId, out var team) && team != victimTeam)))
                .ToList();
        var shares = ExperienceRules.KillShares(teamMode, kill.KillerId, contributors, victimCarriedFlag, _combat.Experience);
        var reason = victimCarriedFlag ? ExperienceReason.FlagCarrierKill
            : shares.Length > 1 ? ExperienceReason.SharedKill : ExperienceReason.Kill;
        var giveXp = _combat.Experience.BotsGiveXp || !BotRuntime.IsBotId(kill.VictimId);
        _combat.AddKillScore(battle.Id, shares, reason, giveXp);
    }

    /// <summary>
    /// The joiner's round snapshot, right after the join's roster (HandleBattleJoinAsync): <c>battle.round.state</c> for
    /// every mode, <c>battle.objectives</c> for CTF / CP stamped with the round's clock, and <c>battle.finished</c> with the
    /// remaining countdown when the round is in its finish window (ASSUMPTION: the reference tells a joiner nothing about a
    /// round that is over; decision "late join must show the true state").
    /// </summary>
    private async Task SendRoundSnapshotAsync(PlayerConnection connection, BattleDto joined, CancellationToken cancellationToken)
    {
        _rounds.Ensure(joined);
        var round = _rounds.Snapshot(joined.Id);
        if (round is not null)
            await SendAsync(connection, MessageTypes.BattleRoundState, round, cancellationToken).ConfigureAwait(false);

        var objectives = _objectives.Snapshot(joined);
        if (objectives is not null)
            await SendAsync(connection, MessageTypes.BattleObjectives, Stamp(objectives, round), cancellationToken).ConfigureAwait(false);

        var results = _rounds.Results(joined.Id);
        if (results is not null)
            await SendAsync(connection, MessageTypes.BattleFinished, results, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// One pass of the 100 ms clock (<see cref="ObjectiveTicker"/>), in the order the reference's own jobs would leave the
    /// state: the time limits; the CTF / CP tick of every running round; the awards, fund and team scores it produced; the
    /// objective score limits; every finish (prizes, credit, <c>battle.finished</c>); every restart; then what changed is
    /// published — the objective snapshots and the round states.
    /// </summary>
    public async Task PublishObjectiveTicksAsync()
    {
        // Perf pass S3: this clock queues its broadcasts instead of awaiting them (FanOutAsync).
        BeginClockPass();
        // Perf pass S1: the round clock reads its own fixed view of every battle and the objective tick full records of the
        // CTF / CP battles only, neither taking a lock inside BattleService's — this pass used to build the stamped record
        // of EVERY battle (measured 415 us and 95 KB per tick at 50 battles, 53 us and 18 KB with no CTF / CP battle at
        // all; perf/before/SUMMARY.md, ObjectiveTickerPerfTests).
        _rounds.TickLive(_battles.RoundClocks());
        var objectiveBattles = _battles.ObjectiveSnapshot();
        ForgetGoneObjectiveRevisions(objectiveBattles);

        foreach (var battle in objectiveBattles)
        {
            if (_rounds.IsFinished(battle.Id))
            {
                _objectives.Finish(battle.Id);
                continue;
            }

            if (battle.Red.Count + battle.Blue.Count == 0) continue;
            // The tick's own snapshot is not needed: the one published below is taken after the finishes and restarts.
            _objectives.Advance(battle, ObjectiveTanks(battle));
        }

        HashSet<string>? rosterChanged = null;
        foreach (var award in _objectives.TakeAwards())
        {
            if (_battles.GetBattleIdOf(award.PlayerId) != award.BattleId) continue;
            _combat.AddObjectiveScore(award.BattleId, award.PlayerId, award.Score, award.Reason);
            (rosterChanged ??= new HashSet<string>(StringComparer.Ordinal)).Add(award.BattleId);
        }

        foreach (var fund in _objectives.TakeFunds()) _rounds.AddFund(fund.BattleId, fund.Value);
        foreach (var battle in objectiveBattles)
        {
            if (_objectives.Scores(battle.Id) is { } scores) _rounds.SetTeamScores(battle.Id, scores.Red, scores.Blue);
        }

        foreach (var id in _objectives.TakeLimitReached())
        {
            if (_rounds.RequestFinish(id)) _logger.LogInformation("Battle {BattleId}: objective score limit reached", id);
        }

        if (rosterChanged is not null)
        {
            foreach (var id in rosterChanged)
            {
                var battle = _battles.TryGet(id);
                if (battle is not null)
                    await PublishBattleUpsertedAsync(battle).ConfigureAwait(false);
            }
        }

        // Every round of the pass is finished (respawns cancelled, objectives frozen, roster and counters taken) before
        // anything is awaited, so no round's finish waits on another round's prize sends or broadcasts.
        List<FinishedRound>? finished = null;
        foreach (var finish in _rounds.TakeFinishes())
        {
            if (FinishRound(finish) is { } round) (finished ??= []).Add(round);
        }

        if (finished is not null)
        {
            foreach (var round in finished)
            {
                await PublishFinishAsync(round).ConfigureAwait(false);
            }
        }

        foreach (var id in _rounds.TakeRestarts())
        {
            if (!_rounds.Restart(id)) continue;
            _objectives.Restart(id);
            await RestartBattleRoundAsync(id).ConfigureAwait(false);
        }

        foreach (var battle in objectiveBattles)
        {
            if (battle.Red.Count + battle.Blue.Count == 0) continue;
            var state = _objectives.Snapshot(battle);
            if (state is null) continue;
            if (_objectiveRevisionSent.TryGetValue(battle.Id, out var sent) && sent == state.Revision) continue;
            _objectiveRevisionSent[battle.Id] = state.Revision;
            await BroadcastToBattleAsync(battle.Id, MessageTypes.BattleObjectives, Stamp(state, _rounds.Snapshot(battle.Id)))
                .ConfigureAwait(false);
        }

        foreach (var id in _rounds.TakeChanged())
        {
            var round = _rounds.Snapshot(id);
            if (round is not null)
                await BroadcastToBattleAsync(id, MessageTypes.BattleRoundState, round).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// The objective tick's view of the battle's tanks: the latest fresh pose of every member with its body centre, and its
    /// life. Decision R6: only an ACTIVE tank takes a flag or holds a point (CTFModel.java:43; Point.as:45). A joining or
    /// phantom (newcome) tank is left out altogether — it simply is not there — and a corpse is reported as not alive, which
    /// drops what it carries and takes it off every point.
    /// </summary>
    /// <summary>The live CTF / CP battle ids of the running pass (<see cref="ForgetGoneObjectiveRevisions"/>); only this clock touches it.</summary>
    private readonly HashSet<string> _liveObjectiveBattles = new(StringComparer.Ordinal);

    /// <summary>
    /// Drops the last-sent revision of every objective battle that no longer exists. Only CTF / CP battles ever get one, and
    /// a battle never changes mode, so the live CTF / CP battles are the whole test. Allocates only when one is gone (perf
    /// pass S1: it was a LINQ query over every battle for every key, every tick).
    /// </summary>
    private void ForgetGoneObjectiveRevisions(ImmutableArray<BattleDto> objectiveBattles)
    {
        if (_objectiveRevisionSent.Count == 0) return;
        _liveObjectiveBattles.Clear();
        foreach (var battle in objectiveBattles) _liveObjectiveBattles.Add(battle.Id);
        List<string>? gone = null;
        foreach (var id in _objectiveRevisionSent.Keys)
        {
            if (!_liveObjectiveBattles.Contains(id)) (gone ??= []).Add(id);
        }

        if (gone is null) return;
        foreach (var id in gone) _objectiveRevisionSent.Remove(id);
    }

    private List<ObjectiveTank> ObjectiveTanks(BattleDto battle)
    {
        var tanks = new List<ObjectiveTank>();
        foreach (var pose in _tankStates.FreshSnapshot(battle.Id, _battles.MemberIds(battle.Id)))
        {
            if (!_battles.TryGetTeam(battle.Id, pose.PlayerId, out var team)) continue;
            var life = _combat.LifeStateOf(battle.Id, pose.PlayerId);
            if (life is TankLifeState.Joining or TankLifeState.Newcome) continue;
            var hull = HullGeometry.Of(_combat.TryGetLoadout(pose.PlayerId, battle.Id)?.HullId);
            tanks.Add(new ObjectiveTank(pose.PlayerId, team, pose.Position, life == TankLifeState.Active, pose.Incarnation,
                HullGeometry.Centre(pose.Position, pose.Rotation, hull)));
        }

        return tanks;
    }

    /// <summary>
    /// The end of a round (<c>restartBattle</c>, TankKillModel.java:380-397): every pending respawn is cancelled and no tank
    /// comes back until the restart (<see cref="FinishBattleRound"/>), the objectives freeze, the fund is shared out
    /// (<see cref="BattlePrizes"/>) and each prize is credited to the player's account in the database — with a
    /// <c>profile.updated</c> to that player so the top bar's crystals follow — and <c>battle.finished</c> goes to the battle.
    /// Runs once per round (<see cref="BattleRoundService.TakeFinishes"/>), so a round's prizes are never credited twice. A
    /// credit that fails is logged and shown as 0; it never stops the table. The synchronous half — the freeze, the roster
    /// and counters — is <see cref="FinishRound"/>, run for every finish of the pass before this awaits anything.
    /// </summary>
    private async Task PublishFinishAsync(FinishedRound round)
    {
        var (finish, battle, roster, counters, teamMode) = round;
        // A bot is no account: it neither shares the fund nor takes a place in the table that sets each person's share.
        var prizes = BattlePrizes.Calculate(
            roster.Where(r => !BotRuntime.IsBotId(r.Player.Id))
                .Select(r => new PrizeEntrant(r.Player.Id, teamMode ? r.Team : null, counters[r.Player.Id].Score)).ToArray(),
            teamMode, finish.RedScore, finish.BlueScore, finish.Fund);

        // Premium account (owner request of 2026-10-25; RSC Battle.kt:576): a player whose premium runs at the round's end gets
        // the prize × Experience:PremiumCrystalMultiplier (2). The total is credited; the results row shows it as the reward and
        // the extra part as premiumBonus. The fund itself and the other players' shares are not touched.
        var premium = await ReadPremiumAtFinishAsync(
            roster.Where(r => !BotRuntime.IsBotId(r.Player.Id)).Select(r => r.Player.Id), battle.Id).ConfigureAwait(false);
        var credited = new Dictionary<string, int>(StringComparer.Ordinal);
        var bonuses = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var (playerId, basePrize) in prizes)
        {
            if (basePrize <= 0) continue;
            var prize = premium.Contains(playerId) ? PremiumPrize(basePrize, _premiumCrystalMultiplier) : basePrize;
            try
            {
                var record = await _players.AddCrystalsAsync(playerId, prize, CancellationToken.None).ConfigureAwait(false);
                if (record is null) continue;
                credited[playerId] = prize;
                if (prize > basePrize) bonuses[playerId] = prize - basePrize;
                // Bounded like every broadcast (ConnectionRegistry.SendTimeout): a player who stopped reading must not
                // hold the clock that restarts everybody's round.
                if (_registry.TryGetByPlayer(playerId, out var peer))
                {
                    await FanOutAsync([peer], _registry.Serialize(MessageTypes.ProfileUpdated,
                        new ProfileUpdatedPayload(record.ToProfile(_timeProvider.GetUtcNow().UtcDateTime)))).ConfigureAwait(false);
                }
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "Crediting the battle prize of {PlayerId} in {BattleId} failed", playerId, battle.Id);
            }
        }

        string? winner = null;
        if (teamMode && finish.RedScore != finish.BlueScore)
            winner = finish.RedScore > finish.BlueScore ? TeamNames.Red : TeamNames.Blue;

        var rows = roster.Select(r => new BattleResultRowDto(r.Player.Id, r.Player.Username,
                teamMode ? r.Team.ToWire() : "none", r.Player.Rank ?? 1, counters[r.Player.Id].Kills,
                counters[r.Player.Id].Deaths, counters[r.Player.Id].Score, credited.GetValueOrDefault(r.Player.Id),
                Premium: premium.Contains(r.Player.Id) ? true : null,
                PremiumBonus: bonuses.TryGetValue(r.Player.Id, out var bonus) ? bonus : null))
            .ToArray();
        var payload = new BattleFinishedPayload(battle.Id, finish.Round, winner, BattleRoundService.FinishWindowMs,
            finish.RedScore, finish.BlueScore, rows);
        _rounds.RememberResults(battle.Id, finish.Round, payload);
        _logger.LogInformation("Battle {BattleId} round {Round} finished: fund {Fund}, red {Red}, blue {Blue}",
            battle.Id, finish.Round, finish.Fund, finish.RedScore, finish.BlueScore);
        await BroadcastToBattleAsync(battle.Id, MessageTypes.BattleFinished, payload).ConfigureAwait(false);

        // Fix pass (BATTLE_SPEC.md §8.6): the lobby's copy of the record, whose round clock (timeLeftMs) now reads 0 until
        // the restart's battle.upserted (RestartBattleRoundAsync) starts the next one.
        var lobbyRecord = _battles.TryGet(battle.Id);
        if (lobbyRecord is not null)
        {
            await PublishBattleUpsertedAsync(lobbyRecord).ConfigureAwait(false);
        }
    }

    /// <summary>A finished round's roster and counters, taken once at the finish for its prizes and table.</summary>
    private sealed record FinishedRound(BattleRoundFinish Finish, BattleDto Battle, (PlayerRefDto Player, Team Team)[] Roster,
        Dictionary<string, CombatCounters> Counters, bool TeamMode);

    /// <summary>
    /// The synchronous half of a finish (nothing awaited): every pending respawn is cancelled (<see cref="FinishBattleRound"/>),
    /// the objectives freeze, and the roster present at the finish and its counters are taken. Null when the battle no longer
    /// exists.
    /// </summary>
    private FinishedRound? FinishRound(BattleRoundFinish finish)
    {
        FinishBattleRound(finish.BattleId);
        _objectives.Finish(finish.BattleId);
        var battle = _battles.TryGet(finish.BattleId);
        if (battle is null) return null;

        var teamMode = BattleService.IsTeamMode(battle.Mode);
        var roster = battle.Red.Select(p => (Player: p, Team: Team.Red)).Concat(battle.Blue.Select(p => (Player: p, Team: Team.Blue))).ToArray();
        var counters = roster.ToDictionary(r => r.Player.Id, r => _combat.GetCounters(r.Player.Id, battle.Id), StringComparer.Ordinal);
        return new FinishedRound(finish, battle, roster, counters, teamMode);
    }

    /// <summary>The objectives snapshot with the battle round's own number, phase and clock over the service's view.</summary>
    private static BattleObjectivesPayload Stamp(BattleObjectivesPayload state, BattleRoundStatePayload? round)
        => round is null ? state : state with
        {
            Round = round.Round,
            Phase = round.Phase,
            RemainingMs = round.RemainingMs,
            ScoreLimit = round.ScoreLimit,
        };

    /// <summary>TEST SEAM (internal): the round service, for the WebSocket tests that drive a finish without a real clock.</summary>
    internal BattleRoundService Rounds => _rounds;
}
