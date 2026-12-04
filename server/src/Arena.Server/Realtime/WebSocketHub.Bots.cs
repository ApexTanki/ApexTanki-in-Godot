using System.Diagnostics;
using System.Text.Json;
using Arena.Contracts.Battles;
using Arena.Contracts.Chat;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Chat;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Players;

namespace Arena.Server.Realtime;

public sealed partial class WebSocketHub
{
    private readonly BotRuntime? _bots;

    /// <summary>
    /// <c>/addbot</c>: asks for one more bot and answers at once (<c>bot_requested</c>). The battle's worker starts in the
    /// background if it is not running yet, and the requester hears <c>bot_added</c> (or why not) when the bot is seated on
    /// the worker's next frame — this never waits on a worker's startup inside the requester's socket loop.
    /// </summary>
    private async Task<string> RunAddBotAsync(PlayerConnection connection, ChatCommand command,
        ChatChannel channel, string? battleId, CancellationToken ct)
    {
        async Task<string> Reply(string code, string text)
        {
            if (channel == ChatChannel.Battle && battleId is not null)
                await SendAsync(connection, MessageTypes.BattleChatSystem, new BattleChatSystemPayload(battleId, code, text), ct);
            else await SendAsync(connection, MessageTypes.ChatSystem, new ChatSystemPayload(code, text), ct);
            return code;
        }
        if (channel != ChatChannel.Battle || battleId is null || _battles.GetBattleIdOf(connection.PlayerId) != battleId)
            return await Reply("not_in_battle", "Enter a battle before using /addbot.");
        if (command.Args.Count != 0) return await Reply("bot_usage", "Usage: /addbot (adds one bot).");
        var battle = _battles.TryGet(battleId);
        if (battle is null) return await Reply("not_in_battle", "The battle is no longer available.");
        var role = (await _players.GetByIdAsync(connection.PlayerId, ct))?.Role;
        if (battle.HostPlayerId != connection.PlayerId && PlayerRoles.Normalize(role) != PlayerRoles.Admin)
            return await Reply("bot_host_only", "Only the battle creator or an admin can add bots.");
        if (_bots is null || !_bots.Options.Enabled || !_bots.Options.AddBotCommand || !_bots.Options.Modes().Contains(battle.Mode.ToString(), StringComparer.OrdinalIgnoreCase))
            return await Reply("bots_disabled", "Bots are disabled for this mode on this server.");
        if (BotSkillOf(_bots.Options) is null)
            return await Reply("bots_unavailable", "The server's Bots:Skill must be easy, normal, hard or expert.");
        var turrets = _bots.Options.Loadouts();
        string[] supported = ["smoky", "twins", "thunder", "railgun", "ricochet", "hammer", "firebird", "freeze", "vulcan", "isida", "shaft"];
        if (turrets.Length == 0 || turrets.Any(t => !supported.Contains(t, StringComparer.Ordinal)))
            return await Reply("bots_unavailable", "Bots:Turrets contains an unsupported weapon.");
        if (_rounds.IsFinished(battleId)) return await Reply("round_finished", "Wait for the next round before adding a bot.");
        if (battle.Format != BattleFormat.NONE) return await Reply("bot_format", "Bots currently support battles with no equipment restriction.");
        if (battle.Red.Count + battle.Blue.Count >= battle.MaxPlayers) return await Reply("team_full", "The battle is full.");
        if (!_bots.Maps.TryGet(battle.MapId, out var map))
            return await Reply("bots_unavailable", "The bot simulation is not configured on this server.");
        // Twice at most: a battle whose supervisor is closing (it decided to stop just now) hands the request to a new one.
        for (var attempt = 0; attempt < 2; attempt++)
        {
            BotBattle bots;
            try { bots = _bots.Ensure(battleId, map.MapFile); }
            catch (InvalidOperationException)
            {
                return await Reply("bots_unavailable", "The server already runs as many bot battles as it may.");
            }
            (string Code, string Text)? answer = null;
            await bots.Gate.WaitAsync(ct);
            try
            {
                if (bots.Closing) continue;
                if (bots.RestartBlockedUntil is { } until && until > DateTimeOffset.UtcNow)
                    answer = ("bots_unavailable", $"This battle's bot simulation is restarting: try again in {Math.Ceiling((until - DateTimeOffset.UtcNow).TotalSeconds)} s.");
                else if (bots.Target >= Math.Clamp(_bots.Options.MaxBotsPerBattle, 1, 16))
                    answer = ("bot_limit", "This battle has reached its bot limit.");
                else
                {
                    bots.Target++;
                    bots.Requesters.Enqueue(connection.PlayerId);
                    answer = ("bot_requested", "A bot is on its way and joins in a moment.");
                }
            }
            finally { bots.Gate.Release(); }
            return await Reply(answer.Value.Code, answer.Value.Text);
        }
        return await Reply("bots_unavailable", "The battle's bot simulation is restarting: try again in a moment.");
    }

    /// <summary>
    /// Tells a <c>/addbot</c> requester how its request ended, without waiting for its socket: the battle's gate may be held,
    /// and a requester that stopped reading must not hold up every bot of the battle.
    /// </summary>
    private void AnswerBotRequest(string requester, string battleId, string code, string text)
    {
        if (_registry.TryGetByPlayer(requester, out var to))
            _ = _registry.SendDetachedAsync(to, _registry.Serialize(MessageTypes.BattleChatSystem, new BattleChatSystemPayload(battleId, code, text)));
    }

    /// <summary><c>/removebot</c>: the battle's creator or an admin takes its newest bot out.</summary>
    private async Task<string> RunRemoveBotAsync(PlayerConnection connection, ChatCommand command,
        ChatChannel channel, string? battleId, CancellationToken ct)
    {
        BeginClockPass();
        async Task<string> Reply(string code, string text)
        {
            if (channel == ChatChannel.Battle && battleId is not null)
                await SendAsync(connection, MessageTypes.BattleChatSystem, new BattleChatSystemPayload(battleId, code, text), ct);
            else await SendAsync(connection, MessageTypes.ChatSystem, new ChatSystemPayload(code, text), ct);
            return code;
        }
        if (channel != ChatChannel.Battle || battleId is null || _battles.GetBattleIdOf(connection.PlayerId) != battleId)
            return await Reply("not_in_battle", "Enter a battle before using /removebot.");
        if (command.Args.Count != 0) return await Reply("bot_usage", "Usage: /removebot (removes one bot).");
        var battle = _battles.TryGet(battleId);
        if (battle is null) return await Reply("not_in_battle", "The battle is no longer available.");
        var role = (await _players.GetByIdAsync(connection.PlayerId, ct))?.Role;
        if (battle.HostPlayerId != connection.PlayerId && PlayerRoles.Normalize(role) != PlayerRoles.Admin)
            return await Reply("bot_host_only", "Only the battle creator or an admin can remove bots.");
        if (_bots is null || !_bots.TryGet(battleId, out var bots)) return await Reply("no_bots", "This battle has no bots.");
        string? removed = null;
        await bots.Gate.WaitAsync(ct);
        try
        {
            if (bots.Target > 0 || bots.Seats.Count > 0)
            {
                bots.Target = Math.Max(0, bots.Target - 1);
                if (bots.Seats.Count > bots.Target)
                {
                    var newest = bots.Seats.MaxBy(seat => seat.Value.Ordinal);
                    DropSeat(newest.Key);
                    newest.Value.Connection.Dispose();
                    bots.Seats.Remove(newest.Key);
                    removed = newest.Value.Connection.Username;
                }
                else removed = "A requested bot";
            }
        }
        finally { bots.Gate.Release(); }
        if (removed is null) return await Reply("no_bots", "This battle has no bots.");
        await PublishMineEventsAsync();
        if (_battles.TryGet(battleId) is { } current) await PublishBattleUpsertedAsync(current);
        return await Reply("bot_removed", $"{removed} left the battle.");
    }

    private static BotSkill? BotSkillOf(BotOptions options)
    {
        var skill = BotSkill.Find(options.Skill);
        if (skill is not null && options.Skill.Equals("expert", StringComparison.OrdinalIgnoreCase)) skill = options.Expert.Skill();
        return skill;
    }

    /// <summary>
    /// Seats bots until the battle has as many as it wants (<see cref="BotBattle.Target"/>): the ones <c>/addbot</c> asked
    /// for, and after a worker restart the ones the previous worker had. Each requester hears how its request ended.
    /// Runs under the battle's gate, inside a tick, so a seated bot always has a running worker.
    /// </summary>
    private async Task ReconcileBotSeatsAsync(BotBattle bots, bool finished, CancellationToken ct)
    {
        if (bots.FillTarget is { } target)
        {
            await ReconcileFillAsync(bots, target, finished);
            return;
        }
        while (bots.Seats.Count < bots.Target && !finished)
        {
            var (code, text) = await SeatOneBotAsync(bots);
            if (bots.Requesters.TryDequeue(out var requester)) AnswerBotRequest(requester, bots.BattleId, code, text);
            if (code != "bot_added")
            {
                // That request cannot be met: it is dropped rather than retried every frame.
                bots.Target = Math.Max(bots.Seats.Count, bots.Target - 1);
                return;
            }
        }
    }

    /// <summary>
    /// Keeps a permanent battle at its target (<see cref="BotFillPolicy"/>): bots over the plan leave at once (the leave
    /// order of <see cref="ChooseBotToRemove"/>), missing ones join — all at once while nobody is inside, one per
    /// <c>Bots:FillAddIntervalMs</c> while humans are. Nobody joins during a round's finish window.
    /// </summary>
    private async Task ReconcileFillAsync(BotBattle bots, int target, bool finished)
    {
        var battle = _battles.TryGet(bots.BattleId);
        if (battle is null || !_battles.TryGetHeadcount(bots.BattleId, out var count)) return;
        var plan = BotFillPolicy.Plan(battle.Mode, battle.MaxPlayers, target, count.HumansRed, count.HumansBlue);
        var removed = false;
        for (var excess = count.BotsRed - plan.Red; excess > 0; excess--) removed |= RemoveBotSeat(bots, ChooseBotToRemove(bots, Team.Red));
        for (var excess = count.BotsBlue - plan.Blue; excess > 0; excess--) removed |= RemoveBotSeat(bots, ChooseBotToRemove(bots, Team.Blue));
        var now = Environment.TickCount64;
        // Bot ranks follow the humans inside (owner decision of 2026-10-01): one bot outside their band makes way, between
        // lives, at the pace bots join, for one the fill below seats with a rank that fits.
        if (!finished && count.Humans > 0 && now >= bots.NextFillAddMs) removed |= RemoveBotSeat(bots, OutOfBandBot(bots));
        if (removed)
        {
            await PublishMineEventsAsync();
            if (_battles.TryGet(bots.BattleId) is { } changed) await PublishBattleUpsertedAsync(changed);
            if (!_battles.TryGetHeadcount(bots.BattleId, out count)) return;
        }
        if (finished) return;
        var missingRed = plan.Red - count.BotsRed;
        var missingBlue = plan.Blue - count.BotsBlue;
        while (missingRed > 0 || missingBlue > 0)
        {
            if (count.Humans > 0 && now < bots.NextFillAddMs) return;
            if (_battles.TryGet(bots.BattleId) is not { } current) return;
            // The smaller side first: an auto-balanced battle refuses a join to the larger one.
            var team = missingBlue > 0 && (missingRed <= 0 || current.Blue.Count < current.Red.Count) ? Team.Blue : Team.Red;
            var (code, _) = await SeatOneBotAsync(bots, team);
            if (code != "bot_added") return;
            if (team == Team.Red) missingRed--;
            else missingBlue--;
            bots.NextFillAddMs = now + Math.Max(0, _bots!.Options.FillAddIntervalMs);
            if (count.Humans > 0) return;
        }
    }

    /// <summary>
    /// A seated bot whose rank is outside the band of the humans inside now (<see cref="BotRankPolicy.Band"/>) and that is
    /// between lives (<see cref="CombatService.IsBetweenLives"/>: joining, or dead with its explosion and wreck shown out —
    /// never on the field, a half-transparent newcome included, and never in the first
    /// <see cref="CombatService.DeathPresentationMs"/> of its death), carrying no
    /// flag, so it can make way unseen; null when there is none.
    /// </summary>
    private string? OutOfBandBot(BotBattle bots)
    {
        if (_battles.TryGet(bots.BattleId) is not { } battle) return null;
        var roster = battle.Red.Concat(battle.Blue).ToArray();
        var humanRanks = roster.Where(p => !BotRuntime.IsBotId(p.Id) && p.Rank is not null).Select(p => p.Rank!.Value).ToArray();
        if (humanRanks.Length == 0) return null;
        var options = _bots!.Options;
        var (low, high) = BotRankPolicy.Band(humanRanks, battle.MinRank, battle.MaxRank, options.IdleRankMin, options.IdleRankMax);
        var flags = _objectives.Snapshot(battle)?.Flags;
        foreach (var player in roster)
        {
            if (!bots.Seats.ContainsKey(player.Id) || player.Rank is not { } rank || (rank >= low && rank <= high)) continue;
            if (!_combat.IsBetweenLives(battle.Id, player.Id) || flags?.Any(f => f.CarrierId == player.Id) == true) continue;
            return player.Id;
        }
        return null;
    }

    /// <summary>
    /// The bot of <paramref name="team"/> that gives up its seat first (in Deathmatch: of the battle): one between lives
    /// (<see cref="CombatService.IsBetweenLives"/>: joining, or dead with its death shown out), then one still dying (its
    /// explosion or wreck on the players' screens: the client lets a corpse that leaves the roster finish, battle.gd
    /// _sync_remote_tanks), then one on the field (newcome or active); among those one that carries no flag, then the lowest
    /// score, then the newest. Null when the side has no bot.
    /// </summary>
    private string? ChooseBotToRemove(BotBattle bots, Team team)
    {
        var battle = _battles.TryGet(bots.BattleId);
        if (battle is null) return null;
        var anyTeam = !BattleService.IsTeamMode(battle.Mode);
        var flags = _objectives.Snapshot(battle)?.Flags;
        string? chosen = null;
        (int Presence, int Carrier, int Score, int Newness) best = default;
        foreach (var (id, seat) in bots.Seats)
        {
            if (!anyTeam && (!_battles.TryGetTeam(bots.BattleId, id, out var side) || side != team)) continue;
            var carrier = false;
            if (flags is not null)
                foreach (var flag in flags)
                    if (flag.CarrierId == id) carrier = true;
            var presence = _combat.IsBetweenLives(bots.BattleId, id) ? 0
                : _combat.LifeStateOf(bots.BattleId, id) == TankLifeState.Dead ? 1 : 2;
            var key = (presence, carrier ? 1 : 0, _combat.GetCounters(id, bots.BattleId).Score, -seat.Ordinal);
            if (chosen is null || key.CompareTo(best) < 0)
            {
                chosen = id;
                best = key;
            }
        }
        return chosen;
    }

    /// <summary>Takes one bot out of the battle (its seat, combat state, mines, objectives). Caller holds the gate and publishes.</summary>
    private bool RemoveBotSeat(BotBattle bots, string? id)
    {
        if (id is null || !bots.Seats.Remove(id, out var seat)) return false;
        DropSeat(id);
        seat.Connection.Dispose();
        bots.Faults.Forget(id);
        return true;
    }

    /// <summary>
    /// A human who meets a full side of a battle with bots takes a bot's seat (the leave order of
    /// <see cref="ChooseBotToRemove"/>) at once — a dying bot's too, rather than one on the field: every client lets the corpse
    /// of a tank that left the roster play its death out. In an <c>/addbot</c> battle that bot is not seated again. False
    /// when there is no bot to move, or the bots' gate is not free within a second.
    /// </summary>
    private async Task<bool> MakeRoomForHumanAsync(string battleId, Team team, CancellationToken ct)
    {
        if (_bots is null || !_bots.TryGet(battleId, out var bots) || !await bots.Gate.WaitAsync(TimeSpan.FromSeconds(1), ct)) return false;
        bool removed;
        try
        {
            removed = RemoveBotSeat(bots, ChooseBotToRemove(bots, team));
            if (removed && !bots.Pinned) bots.Target = Math.Max(0, bots.Target - 1);
        }
        finally { bots.Gate.Release(); }
        if (removed) await PublishMineEventsAsync();
        return removed;
    }

    /// <summary>The whole reply to a sleeping permanent battle's worker.</summary>
    private static readonly object PausedBotReply = new { pause = true };

    private async Task<(string Code, string Text)> SeatOneBotAsync(BotBattle bots, Team? team = null)
    {
        var battle = _battles.TryGet(bots.BattleId);
        if (battle is null) return ("not_in_battle", "The battle is no longer available.");
        if (battle.Format != BattleFormat.NONE) return ("bot_format", "Bots currently support battles with no equipment restriction.");
        if (!bots.Pinned && bots.Seats.Count >= Math.Clamp(_bots!.Options.MaxBotsPerBattle, 1, 16))
            return ("bot_limit", "This battle has reached its bot limit.");
        if (battle.Red.Count + battle.Blue.Count + 1 >= battle.MaxPlayers)
            return ("bot_seat_reserved", "A bot never takes the last free seat: it stays open for players.");
        var options = _bots!.Options;
        if (BotSkillOf(options) is null) return ("bots_unavailable", "The server's bot settings are incomplete.");
        // Identity (owner decisions of 2026-10-01): a rank that follows the humans inside, a rank-legal loadout at the
        // highest modification the rank allows, a paint nobody here wears, a marked name, a skill that grows with the rank.
        var roster = battle.Red.Concat(battle.Blue).ToArray();
        var humanRanks = roster.Where(p => !BotRuntime.IsBotId(p.Id) && p.Rank is not null).Select(p => p.Rank!.Value).ToArray();
        var rank = BotRankPolicy.Choose(humanRanks, battle.MinRank, battle.MaxRank, options.IdleRankMin, options.IdleRankMax, bots.Rng);
        var worn = roster.Select(p => p.Loadout?.PaintId).OfType<string>().ToHashSet(StringComparer.Ordinal);
        var choice = BotLoadoutPolicy.Choose(_bots.Garage, rank, worn, options.Turrets, bots.Rng);
        var name = BotNames.Pick(options.NamePrefix, roster.Select(p => p.Username).ToHashSet(StringComparer.Ordinal), bots.Rng);
        var ordinal = bots.NextOrdinal++;
        var id = "bot:" + Guid.NewGuid().ToString("N");
        // The record's defaults for the rest (docs/GARAGE_2017_2019_SPEC.md §6.7.5; the policy of docs/BOTS.md): no
        // no skin — a bot fights with the stock items whatever its rank would unlock.
        var loadout = new CombatLoadout(choice.TurretId, choice.TurretModification, choice.HullId, choice.HullModification,
            choice.MaxHealth, choice.PaintId);
        var side = team ?? (!BattleService.IsTeamMode(battle.Mode) || battle.Red.Count < battle.Blue.Count ? Team.Red : Team.Blue);
        var joined = _battles.Join(new PlayerRefDto(id, name, Rank: rank, Loadout: loadout.ToWire()), bots.BattleId, side, rank);
        if (!joined.IsSuccess) return (joined.ErrorCode ?? "bot_failed", "No available seat for the bot.");
        var botConnection = new PlayerConnection(new BotReplySink(), id, name, DateTime.MaxValue);
        var skill = BotRankProfile.SkillFor(rank, options.SkillScale, options.Expert);
        var brain = new BotBrain(ordinal, skill, options.Expert, _bots.Knowledge);
        var hullBox = HullGeometry.Of(choice.HullId);
        brain.Equip(_bots.Knowledge.Turret(choice.TurretId, choice.TurretModification),
            Math.Sqrt((hullBox.Length * hullBox.Length) + (hullBox.Width * hullBox.Width)) / 2,
            _bots.Knowledge.Hull(choice.HullId, choice.HullModification).Weight);
        bots.Seats.Add(id, new(botConnection, brain, ordinal));
        _combat.SeedCombatant(bots.BattleId, id, loadout);
        _combat.AwaitFirstSpawn(bots.BattleId, id);
        _combat.MarkReady(bots.BattleId, id);
        await PublishBattleUpsertedAsync(_battles.TryGet(bots.BattleId)!);
        return ("bot_added", $"{name} joined {side.ToWire()}. Bots use normal tank stats and physics.");
    }

    /// <summary>
    /// A bot uses a supply: the <c>battle.supply.use</c> a human's client sends, through the same handler, so the same checks,
    /// cooldowns, effects and broadcasts apply; the only difference, an unlimited count, is the supply service's
    /// (<see cref="BattleSupplyService.UseAsync"/>). Returns what happened, for the bot's own bookkeeping. Under the battle's gate.
    /// </summary>
    internal Task<SupplyUseOutcome?> UseBotSupplyAsync(BotSeat seat, string itemId, CancellationToken ct)
        => HandleBattleSupplyUseAsync(seat.Connection,
            JsonSerializer.SerializeToElement(new { itemId, seq = seat.State.NextSupplySeq() }, _json), ct);

    public async Task<object?> TickBotsAsync(BotBattle bots, BotFrame frame, CancellationToken ct)
    {
        // The worker's frames are a clock like the others: what a handler broadcasts from here on is queued on each peer,
        // never awaited, so the slowest peer of the battle cannot hold the battle's gate and the worker's reply for 10 s.
        BeginClockPass();
        await bots.Gate.WaitAsync(ct);
        try
        {
            // The worker's tactical map comes once, with its first frame (bot plan phase 14).
            if (frame.Annotations is { Count: > 0 } annotations) bots.Annotations = annotations;
            var battle = _battles.TryGet(bots.BattleId);
            if (battle is null || !_battles.TryGetHeadcount(bots.BattleId, out var headcount)) return null;
            var finished = _rounds.IsFinished(battle.Id);
            if (headcount.Humans == 0)
            {
                // An /addbot battle's bots go with its last human. A permanent one keeps its bots, and while nobody watches
                // either its worker sleeps: no simulation, no decisions, just its heartbeat.
                if (!bots.Pinned) return null;
                if (headcount.Spectators == 0)
                {
                    await ReconcileBotSeatsAsync(bots, finished, ct);
                    return PausedBotReply;
                }
            }
            await ReconcileBotSeatsAsync(bots, finished, ct);
            if (!bots.Pinned && bots.Target == 0 && bots.Seats.Count == 0 && bots.Requesters.Count == 0)
            {
                // Every bot of this /addbot battle is gone and none is wanted: its worker ends after Bots:IdleWorkerSeconds.
                var nowMs = Environment.TickCount64;
                if (bots.IdleSinceMs == 0) bots.IdleSinceMs = nowMs;
                else if (nowMs - bots.IdleSinceMs >= Math.Max(0, _bots!.Options.IdleWorkerSeconds) * 1000L) return null;
            }
            else bots.IdleSinceMs = 0;
            battle = _battles.TryGet(bots.BattleId) ?? battle;
            // Every report, observation and decision below is one bot's own: a fault there costs that bot this tick and is
            // logged (rate-limited), never the battle's whole bot simulation.
            foreach (var report in (frame.Reports ?? []).Take(256))
            {
                try
                {
                    if (!bots.Seats.TryGetValue(report.Id, out var bot)) continue;
                    if (finished && IsBotReportDroppedInFinishWindow(report.Type)) continue;
                    switch (report.Type)
                    {
                        // An old worker's "activate" report is ignored: the server activates every phantom itself (WC-8).
                        case "pose": await HandleBattleTankStateAsync(bot.Connection, report.Payload, ct); break;
                        case "shot": await HandleBattleShotAsync(bot.Connection, report.Payload, ct); break;
                        case "hit": await HandleBattleHitAsync(bot.Connection, report.Payload, ct); break;
                        case "charge": await HandleBattleChargeAsync(bot.Connection, report.Payload, ct); break;
                        case "stop": await HandleBattleShotStopAsync(bot.Connection, report.Payload, ct); break;
                        case "heat": await HandleBattleHeatAsync(bot.Connection, report.Payload, ct); break;
                        case "pickup": await HandleBattleBonusTakeAsync(bot.Connection, report.Payload, ct); break;
                        case "self_destruct": await HandleBattleSelfDestructAsync(bot.Connection, ct); break;
                    }
                }
                catch (Exception ex) when (!ct.IsCancellationRequested)
                {
                    LogBotFault(bots, report?.Id ?? "report", ex);
                }
            }
            var objectives = _objectives.Snapshot(battle);
            var mapGoals = _objectives.Map(battle.MapId);
            var commands = new List<BotControl>();
            var now = (double)Stopwatch.GetTimestamp() / Stopwatch.Frequency;
            // The damage lines since the last tick: each bot learns what it dealt, and nobody keeps what it dealt the dead.
            while (bots.Dealt.TryDequeue(out var dealt))
                if (dealt.SourcePlayerId is { } source && bots.Seats.TryGetValue(source, out var dealer))
                {
                    dealer.Brain.RecordDamage(dealt.PlayerId, dealt.Damage, now);
                    // A bot hurt by a bot: it answers its attacker as it answers a player (Impacts carry the players' hits).
                    if (bots.Seats.TryGetValue(dealt.PlayerId, out var victimSeat)) victimSeat.Brain.RecordHurtBy(source, now);
                }
            while (bots.Deaths.TryDequeue(out var victim))
                foreach (var seat in bots.Seats.Values) seat.Brain.ForgetTarget(victim);
            var policyStart = Stopwatch.GetTimestamp();
            var allocated = GC.GetAllocatedBytesForCurrentThread();
            var membersForAi = new List<BotTeamMember>();
            foreach (var observed in (frame.Observations ?? []).Take(16))
            {
                try
                {
                    if (!bots.Seats.TryGetValue(observed.Id, out var observer)) continue;
                    _battles.TryGetTeam(battle.Id, observed.Id, out var observedTeam);
                    membersForAi.Add(new(observedTeam.ToWire(), observer.State.WithSearchPoints(observed) with { Active = !finished && observed.Active && _combat.IsActive(battle.Id, observed.Id) }));
                }
                catch (Exception ex) when (!ct.IsCancellationRequested)
                {
                    LogBotFault(bots, observed?.Id ?? "observation", ex);
                }
            }
            IReadOnlyDictionary<string, BotAssignment> assignments;
            try { assignments = bots.Coordinator.Update(membersForAi, objectives, now, _bots!.Options.Expert, battle.Mode.ToString(), bots.Annotations); }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                LogBotFault(bots, "coordinator", ex);
                assignments = new Dictionary<string, BotAssignment>();
            }
            // The gold box (bot plan phase 13): its collectors (never one carrying or returning a flag), the drop zone's truce.
            var gold = _gold.Snapshot(battle.Id);
            // Containers (owner request of 2026-10-14) are for the players: a bot has no garage, so its gold coordinator is never shown
            // one, announced or out (it would gather round the region as for a gold box).
            var goldPending = (gold?.Pending ?? []).Where(p => p.Kind != BonusKinds.Container).ToArray();
            try
            {
                var candidates = new List<BotGoldCandidate>(membersForAi.Count);
                foreach (var member in membersForAi)
                {
                    var id = member.View.Id;
                    var busy = assignments.GetValueOrDefault(id)?.Role is "carry" or "return" ||
                        (objectives?.Flags.Any(f => f.CarrierId == id) ?? false);
                    BotPickup? crate = null;
                    foreach (var pickup in member.View.Pickups ?? []) if (pickup.Kind == BonusKinds.Gold) { crate = pickup; break; }
                    candidates.Add(new(id, member.View.Position, !busy, member.View.Active, crate));
                }
                bots.Gold.Update(goldPending, gold?.Bonuses ?? [], candidates, now, _bots!.Options.Expert, bots.Rng);
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                LogBotFault(bots, "gold", ex);
            }
            // The players' hits on bots since the last frame: the worker plays their impact, and during a truce each is a grudge.
            var impacts = new List<BattleDamagedPayload>();
            while (bots.Impacts.TryDequeue(out var impact))
            {
                impacts.Add(impact);
                // A teammate's push with friendly fire off (damage 0, WC-3) is played, but it is no hurt: no grudge.
                if (impact.Damage <= 0 || impact.SourcePlayerId is not { } attacker) continue;
                bots.Gold.Hurt(impact.PlayerId, attacker);
                if (bots.Seats.TryGetValue(impact.PlayerId, out var hurt)) hurt.Brain.RecordHurtBy(attacker, now);
            }
            // The mines that went off under a bot since the last frame: the worker throws its body (a player's client does its own).
            var mineBlasts = new List<BotMineBlast>();
            while (bots.MineBlasts.TryDequeue(out var blast)) mineBlasts.Add(blast);
            // The mines on the field, each bot seeing those a player in its place would (BotMineSight).
            var mineField = _mines.Snapshot(battle.Id)?.Mines;
            var teamBattle = BattleService.IsTeamMode(battle.Mode);
            foreach (var member in membersForAi)
            {
                var view = member.View;
                if (!bots.Seats.TryGetValue(view.Id, out var bot)) continue;
                try
                {
                    _battles.TryGetTeam(battle.Id, view.Id, out var team);
                    if (mineField is not null)
                        view = view with { Mines = BotMineSight.Visible(mineField, view.Id, teamBattle ? team : null, teamBattle, view.Position,
                            owner => _battles.TryGetTeam(battle.Id, owner, out var side) ? side : null) };
                    var assignment = assignments.GetValueOrDefault(view.Id);
                    if (bots.Gold.OrderFor(view.Id) is { } order) assignment = GoldJob(order);
                    if (bots.Gold.Truce is { } zone) view = view with { Truce = zone, Aggressors = bots.Gold.AggressorsOf(view.Id) };
                    var control = bot.Brain.Decide(view, member.Team, objectives, now,
                        battle.Mode == BattleMode.TDM ? (team == Team.Red ? mapGoals?.BlueBase : mapGoals?.RedBase) : null,
                        assignment);
                    commands.Add(control);
                    // Off the field, a bot whose gun fits the enemies it has seen badly takes another for its next life.
                    if (!finished) await ReconsiderBotLoadoutAsync(bots, battle, bot, view.Id, now);
                    // The supply it chose goes through the human handler (bot plan phase 12); a mine only where the server
                    // would lay it, so a bot does not ask in vain.
                    if (bot.Brain.Supply is { } supply && !finished)
                    {
                        var outcome = supply == SupplyRules.MineId && _supplies?.CheckMinePlacement(battle, view.Id) is { } refusal
                            ? SupplyUseOutcome.Fail(refusal, battle.Id, supply)
                            : await UseBotSupplyAsync(bot, supply, ct);
                        bot.Brain.RecordSupply(supply, outcome, now);
                    }
                }
                catch (Exception ex) when (!ct.IsCancellationRequested)
                {
                    LogBotFault(bots, view.Id, ex);
                    commands.Add(new BotControl(view.Id, 0, 0, 0, false, null, "Fault"));
                }
            }
            bots.Metrics.Add(policyStart, allocated);
            if (_bots!.Options.Diagnostics && bots.Metrics.Poll(now, membersForAi.Count) is { } metrics)
                _logger.LogInformation("BOT_POLICY {Metrics}", JsonSerializer.Serialize(metrics, _json));
            if (!finished) await SendBotTouchesAsync(bots, battle, objectives, ct);
            var members = _battles.MemberIds(battle.Id);
            var lives = _combat.SnapshotBattle(battle.Id, members).ToDictionary(p => p.PlayerId);
            var spawn = _combat.SpawnOccupants(battle.Id).ToDictionary(p => p.PlayerId);
            // deathAgeMs (CombatService.DeathAgeMs) tells a kill — the worker plays the real death, the hop of
            // TankDeathGraphicEffect.as:87-88 included, and streams the wreck a player's client would — from a "dead" with
            // nothing to show (a round restart: null) and from a join ("joining").
            var actors = battle.Red.Concat(battle.Blue).Where(p => lives.ContainsKey(p.Id)).Select(p => new
            {
                id = p.Id, bot = bots.Seats.ContainsKey(p.Id),
                team = battle.Red.Any(r => r.Id == p.Id) ? "red" : "blue",
                loadout = p.Loadout, life = lives[p.Id], pose = _tankStates.Latest(battle.Id, p.Id),
                spawn = spawn.GetValueOrDefault(p.Id)?.Point, deathAgeMs = _combat.DeathAgeMs(battle.Id, p.Id)
            }).ToArray();
            // Every crate the players see, the gold box included (its collectors take it as a player's tank would touch it).
            // Containers (owner request of 2026-10-14) are for the players: a bot has no garage, so the worker is never shown one.
            var bonuses = (gold?.Bonuses ?? []).Where(b => b.Kind != BonusKinds.Container).ToArray();
            var truce = bots.Gold.Truce;
            var effects = _combat.SnapshotEffects(battle.Id, members, "bot:physics")?.Effects ?? [];
            // Players' shots and charges since the last frame, for the worker's threat sensor (bot plan phase 11).
            var shots = new List<BattleShotFiredPayload>();
            while (bots.Shots.TryDequeue(out var shot)) shots.Add(shot);
            var charges = new List<BattleChargeStartedPayload>();
            while (bots.Charges.TryDequeue(out var charge)) charges.Add(charge);
            // With friendly fire off a splash beside a teammate hurts nobody: the worker's bridge need not hold it back.
            var friendlyFire = _battles.SettingsOf(battle.Id)?.FriendlyFire ?? false;
            return new { actors, commands, impacts, mineBlasts, bonuses, effects, shots, charges, truce, friendlyFire, mode = battle.Mode.ToString(), finished };
        }
        finally { bots.Gate.Release(); }
    }

    /// <summary>
    /// Equipment change between lives (bot plan phase 16, review gap G9): a bot off the field whose gun fits the enemies it
    /// has seen badly (<see cref="BotLoadoutPolicy.Reconsider"/>) takes another its rank allows — through the change a
    /// player's garage makes (<see cref="CombatService.ChangeLoadout"/>, announced to the battle) — only when the battle
    /// allows equipment change, and at most once per <see cref="LoadoutChangeSeconds"/>.
    /// </summary>
    private async Task ReconsiderBotLoadoutAsync(BotBattle bots, BattleDto battle, BotSeat bot, string botId, double now)
    {
        // Dead only: a tank on the field (spawning as much as fighting) would be taken off it again (review finding 2). And
        // dead with its death shown out (CombatService.IsBetweenLives): every client re-creates a re-equipped tank 500 ms
        // after the change, off the field, which would cut its wreck short.
        if (now < bot.State.LoadoutChangeAt || _combat.LifeStateOf(battle.Id, botId) != TankLifeState.Dead
            || !_combat.IsBetweenLives(battle.Id, botId)
            || _battles.SettingsOf(battle.Id)?.EquipmentChange != true
            || _combat.TryGetLoadout(botId, battle.Id) is not { } current) return;
        var rank = battle.Red.Concat(battle.Blue).FirstOrDefault(p => p.Id == botId)?.Rank ?? 1;
        if (BotLoadoutPolicy.Reconsider(_bots!.Garage, _bots.Knowledge, rank, current.TurretId, [.. bot.Brain.SeenEnemyTurrets],
                _bots.Options.Turrets, bots.Rng) is not { } pick) return;
        bot.State.LoadoutChangeAt = now + LoadoutChangeSeconds;
        if (_combat.ChangeLoadout(battle.Id, botId, current with { TurretId = pick.TurretId, TurretModification = pick.Modification }) is not { } change)
            return;
        await PublishEquipmentChangeAsync(change);
        var hullBox = HullGeometry.Of(current.HullId);
        bot.Brain.Equip(_bots.Knowledge.Turret(pick.TurretId, pick.Modification),
            Math.Sqrt((hullBox.Length * hullBox.Length) + (hullBox.Width * hullBox.Width)) / 2,
            _bots.Knowledge.Hull(current.HullId, current.HullModification).Weight);
    }

    /// <summary>A bot changes its loadout between lives at most this often (bot plan phase 16).</summary>
    private const double LoadoutChangeSeconds = 60;

    /// <summary>A gold order as the bot's job for this tick: a collector goes straight in (urgent), a waiting or leaving bot does not.</summary>
    private static BotAssignment GoldJob(BotGoldOrder order)
        => new(order.Role, order.Goal, $"gold box: {order.Role}", Urgent: order.Collect, Key: $"gold:{order.Role}:{order.BonusId}");

    /// <summary>
    /// The touches a human's client sends for its own tank, sent for each active bot from its stored pose: an armed enemy mine
    /// whose 1 m trigger sphere meets the bot's hull (mine_field.gd) and, in CTF, a flag whose trigger box meets it — the enemy
    /// flag unless it is carried, the own flag at its base while the bot carries the enemy's, the own flag when dropped
    /// (objective_field.gd). Each goes through the human handler; a lasting contact is sent again once per
    /// <see cref="BotSeatState.TouchRearmMs"/>. Not called in the finish window, where both messages are dropped.
    /// </summary>
    private async Task SendBotTouchesAsync(BotBattle bots, BattleDto battle, BattleObjectivesPayload? objectives, CancellationToken ct)
    {
        const string mineChannel = "mine";
        var nowMs = Environment.TickCount64;
        var teamMode = BattleService.IsTeamMode(battle.Mode);
        foreach (var (id, seat) in bots.Seats)
        {
            try
            {
                var pose = _combat.IsActive(battle.Id, id) ? _tankStates.LatestWithAge(battle.Id, id) : null;
                var fresh = pose is { } stored && stored.Age <= MineService.PoseMaxAge;
                var hull = HullGeometry.Of(_combat.TryGetLoadout(id, battle.Id)?.HullId);
                var position = pose?.State.Position;
                var rotation = pose?.State.Rotation;
                Team? team = _battles.TryGetTeam(battle.Id, id, out var side) ? side : null;
                var mine = fresh ? _mines.FindTriggered(battle.Id, id, team, teamMode,
                    anchor => HullGeometry.SphereTouchesHull(position!, rotation, hull, anchor, MineService.TriggerRadiusMetres)) : null;
                if (seat.State.ShouldTouch(mineChannel, mine, nowMs))
                    await HandleBattleMineTouchAsync(seat.Connection, JsonSerializer.SerializeToElement(new { mineId = mine }, _json), ct);
                if (battle.Mode != BattleMode.CTF || objectives is null) continue;
                var own = team?.ToWire();
                var ownFlag = objectives.Flags.FirstOrDefault(f => f.Team == own);
                foreach (var flag in objectives.Flags)
                {
                    var tested = flag.Team != own
                        ? flag.State != "carried"
                        : flag.State == "dropped"
                            || (flag.State == "base" && objectives.Flags.Any(f => f.Team != own && f.CarrierId == id));
                    var touching = fresh && ownFlag is not null && tested && HullGeometry.HullTouchesBox(position!, rotation, hull,
                        new Vector3Dto(flag.Position.X, flag.Position.Y + (ObjectiveService.FlagBoxHeight / 2), flag.Position.Z),
                        ObjectiveService.FlagBoxHalfWidth, ObjectiveService.FlagBoxHeight / 2, ObjectiveService.FlagBoxHalfWidth);
                    if (seat.State.ShouldTouch("flag:" + flag.Team, touching ? flag.Team : null, nowMs))
                        await HandleBattleFlagTouchAsync(seat.Connection, JsonSerializer.SerializeToElement(new { team = flag.Team }, _json), ct);
                }
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                LogBotFault(bots, id, ex);
            }
        }
    }

    /// <summary>
    /// A worker report in the finish window is dropped exactly when the message a human's client sends for the same act would
    /// be (<see cref="IsDroppedInFinishWindow"/>): one rule for every sender.
    /// </summary>
    internal static bool IsBotReportDroppedInFinishWindow(string report)
        => BotReportMessageType(report) is { } type && IsDroppedInFinishWindow(type);

    /// <summary>The client message a worker report stands for (the handler it is replayed through).</summary>
    private static string? BotReportMessageType(string report) => report switch
    {
        "pose" => MessageTypes.BattleTankState,
        "shot" => MessageTypes.BattleShot,
        "hit" => MessageTypes.BattleHit,
        "charge" => MessageTypes.BattleCharge,
        "stop" => MessageTypes.BattleShotStop,
        "heat" => MessageTypes.BattleHeat,
        "pickup" => MessageTypes.BattleBonusTake,
        "self_destruct" => MessageTypes.BattleSelfDestruct,
        _ => null,
    };

    private void LogBotFault(BotBattle bots, string key, Exception ex)
    {
        if (bots.Faults.Record(key, Environment.TickCount64) is not { } suppressed) return;
        if (suppressed == 0) _logger.LogWarning(ex, "Bot fault ({Key}) in {Battle}", key, bots.BattleId);
        else _logger.LogWarning("Bot fault ({Key}) in {Battle} again, {Count} more since the last report: {Message}",
            key, bots.BattleId, suppressed, ex.Message);
    }

    /// <summary>
    /// The battle's bots leave it (their worker is gone, or the battle's bot simulation stops). Their roster change goes out
    /// queued (a clock pass), so a stalled peer cannot hold the supervisor; the gate is waited for 5 s at most — every
    /// holder of it is short, and no tick runs once the worker is gone.
    /// </summary>
    public async Task DropBotSeatsAsync(BotBattle bots)
    {
        BeginClockPass();
        var entered = await bots.Gate.WaitAsync(TimeSpan.FromSeconds(5));
        if (!entered) _logger.LogWarning("Dropping the bots of {Battle} without their gate", bots.BattleId);
        try
        {
            if (bots.Seats.Count == 0) return;
            foreach (var (id, seat) in bots.Seats)
            {
                DropSeat(id);
                seat.Connection.Dispose();
                bots.Faults.Forget(id);
            }
            bots.Seats.Clear();
            await PublishMineEventsAsync();
            if (_battles.TryGet(bots.BattleId) is { } battle) await PublishBattleUpsertedAsync(battle);
        }
        finally { if (entered) bots.Gate.Release(); }
    }

    /// <summary>
    /// The battle's supervisor has decided to stop: from now on <c>/addbot</c> hands its request to a new supervisor
    /// (<see cref="BotBattle.Closing"/>), and every request still waiting here hears <paramref name="code"/>.
    /// </summary>
    public async Task CloseBotsAsync(BotBattle bots, string code, string text)
    {
        await bots.Gate.WaitAsync();
        try
        {
            bots.Closing = true;
            while (bots.Requesters.TryDequeue(out var requester)) AnswerBotRequest(requester, bots.BattleId, code, text);
            bots.Target = bots.Seats.Count;
        }
        finally { bots.Gate.Release(); }
    }
}
