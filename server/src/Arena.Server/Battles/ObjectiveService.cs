using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Players;

namespace Arena.Server.Battles;

/// <summary>
/// One tank as the objective tick sees it. <paramref name="Position"/> is the stored pose (the hull's bottom);
/// <paramref name="Centre"/> the body centre (<see cref="HullGeometry.Centre"/>) the CP presence sphere is measured from —
/// null reads as <paramref name="Position"/>. <paramref name="Alive"/> false is a corpse (it leaves every point and drops a
/// carried flag); the hub leaves joining and phantom tanks out altogether (decision R6).
/// </summary>
public sealed record ObjectiveTank(string PlayerId, Team Team, Vector3Dto Position, bool Alive, int Incarnation,
    Vector3Dto? Centre = null);

/// <summary>Battle score owed to a player for an objective action, and what earned it (docs/EXPERIENCE_2015.md §4).</summary>
public sealed record ObjectiveAward(
    string BattleId,
    string PlayerId,
    int Score,
    ExperienceReason Reason = ExperienceReason.PointCapture);

/// <summary>
/// A contribution to the battle fund, BEFORE the fund's own multipliers (<see cref="BattleRoundService.AddFund"/> applies
/// <c>× 10 × 1.4 × 3.0</c> as the reference's <c>addFund</c> does).
/// </summary>
public sealed record ObjectiveFund(string BattleId, double Value);

/// <summary>
/// The sender of a <c>battle.flag.touch</c> as the hub knows it from its own state: the body centre of its latest stored
/// pose, the bounding radius of its hull (<see cref="HullGeometry"/>) and whether it is an active tank (decision R6).
/// </summary>
public sealed record ObjectiveToucher(string PlayerId, Team Team, Vector3Dto Centre, double Radius, bool Active);

/// <summary>What a <c>battle.flag.touch</c> did.</summary>
public enum FlagTouchOutcome
{
    /// <summary>Nothing to do: no such match or flag, the round is over, the flag is carried, or the tank is not active.</summary>
    Ignored,

    /// <summary>The stored pose is not within reach of the flag's trigger box: refused, logged by the hub.</summary>
    OutOfReach,

    /// <summary>The 5 s lock after the sender's own F drop is still running (client-main CTFModel.as:109, :344-348).</summary>
    Locked,

    Taken,
    Returned,
    Captured,

    /// <summary>The quick-delivery anticheat fired: the capture is refused and the flag goes home (decision O3).</summary>
    CaptureRejected,
}

/// <summary>
/// The server-owned CTF and CP state machines (objectives port, owner request of 2026-09-24: TankiVerse parity,
/// DECISIONS O2-O4; docs/OBJECTIVE_MODES.md). Ports server-main/.../battles/ctf/CTFModel.java, FlagServer.java,
/// FlagReturnTimer.java, anticheats/CaptureTheFlagAnticheatModel.java and dom/DominationModel.java, DominationPoint.java.
/// <para>
/// <b>CTF.</b> Contact is the client's, as in the reference: the owning client reports its hull touching a flag's
/// 1 × 1 × 4 m trigger box (<c>battle.flag.touch</c>, client-main CTFModel.as:595-620) and <see cref="TouchFlag"/> applies
/// <c>attemptToTakeFlag</c> (CTFModel.java:38-119) after checking the sender against the server's own stored pose (the
/// reference checks nothing, BattlefieldPlayerController.java:217-219 — hardening, decision P5). The tick only moves a
/// carried flag with its carrier and returns a dropped flag after 20 s. Awards are Tanki's 2015 ones (docs/EXPERIENCE_2015.md
/// §4; ru wiki «Захват флага» 2015), in units of the "full wipe" W = 10 × the enemy team size: taking the flag from its
/// stand 0.2 W, delivering it 0.5 W, carrying it 0.3 W split among everybody who carried it in that run (paid at the
/// delivery), returning one's own dropped flag by touch 0.5 W scaled by how close it was to being captured (ASSUMPTION,
/// <see cref="ExperienceOptions.CtfReturn"/>). The reference server's delivery 15 × min(opponents, 5), +5 assist and 0 return
/// are gone.
/// </para>
/// <para>
/// <b>CP.</b> Presence is the server's (the reference trusts the client's own sphere test, Point.as:37-74): a tank is on a
/// point while its body centre is within 10 m of the point 3 m above the keypoint (DOMModel.as:102), and it enters only
/// while also within 10 m of the keypoint itself (the server-side entry check, DominationModel.java:98-105). The score steps
/// every 100 ms exactly as <c>DominationPointHandler.update</c> (DominationModel.java:170-314): no decay of partial neutral
/// progress, a point at ±100 scores 0.02 per step whether contested or not, neutralisation pays the neutralisers and their
/// team 0.02. A capture or neutralisation pays the players on the point Tanki's 2015 n/m each (n the enemy team size, m
/// the players on the point; ru wiki «Контроль точек» 2015) — n points shared, the earlier arrivals taking a leftover point.
/// </para>
/// <para>
/// Reference defects fixed (decision O4): D3 — both flags go home at a restart (<see cref="Restart"/>); D4 — a score that
/// jumps over 0 still neutralises (<see cref="StepPoint"/>); D5 — a player is never counted twice on a point (one list).
/// </para>
/// All mutation and snapshots run under one lock.
/// </summary>
public sealed class ObjectiveService(ObjectiveMapCatalog maps, TimeProvider time, ExperienceOptions? experience = null)
{
    /// <summary>The experience ruleset (section <c>Experience</c>): the CTF and CP point values.</summary>
    private readonly ExperienceOptions _xp = experience ?? new ExperienceOptions();

    /// <summary><c>FlagReturnTimer</c> sleeps 20 000 ms before returning a dropped flag (FlagReturnTimer.java:24-27).</summary>
    public const int ReturnDelayMs = 20_000;

    /// <summary><c>FLAG_LOCK_DURATION = 5000</c>: after the player's OWN F drop they cannot take that flag again (client-main CTFModel.as:109, :344-348).</summary>
    public const int PickupLockMs = 5_000;

    /// <summary><c>MIN_TIME_DELIVERED = 4000</c>: a delivery this soon after taking the flag from its base is a cheat (CaptureTheFlagAnticheatModel.java:13, :32-40).</summary>
    public const int QuickDeliveryMs = 4_000;

    /// <summary>Delivery fund per opposing player: <c>sqrt(rank × 0.125)</c> (CTFModel.java:83-92).</summary>
    public const double DeliveryFundRankFactor = 0.125;

    /// <summary>The flag's trigger box: <c>CollisionBox(50, 50, 200)</c> half extents in cm, bottom at the flag (client-main CTFFlag.as:31-32, :79-88, :172).</summary>
    public const double FlagBoxHalfWidth = 0.5;

    /// <summary>The trigger box's height, 400 cm (CTFFlag.as:32).</summary>
    public const double FlagBoxHeight = 4.0;

    /// <summary>
    /// ASSUMPTION (decision P5; the reference checks nothing): the slack on top of the hull's bounding sphere when a touch is
    /// validated against the stored pose — a pose is up to one 50 ms send interval plus a network hop behind the hull that
    /// touched, about 1 m at a light hull's top speed; the rest covers the base flag being drawn up to 0.5 m above the
    /// catalog's base point (CTFFlag.as:57-63).
    /// </summary>
    public const double FlagTouchToleranceMetres = 1.5;

    /// <summary>The client puts the point 300 cm above its keypoint (client-main DOMModel.as:102); the sphere is centred there.</summary>
    public const double PointHeight = 3.0;

    /// <summary>The point job runs every 100 ms (DominationModel.java:51).</summary>
    public const int PointStepMs = 100;

    /// <summary>Point steps per second (1000 / <see cref="PointStepMs"/>): a step's score change × this is the published <c>progressRate</c>.</summary>
    public const double StepsPerSecond = 1000.0 / PointStepMs;

    /// <summary>A point held at ±100 adds 0.02 to its team's score per step (DominationModel.java:196, :217).</summary>
    public const double PointScorePerStep = 0.02;

    /// <summary>A point's score runs −100..100 (DominationModel.java:175-177).</summary>
    public const double MaxProgress = 100.0;

    /// <summary>Capture / neutralisation fund per player of the losing side: <c>sqrt(rank × 0.25)</c> (DominationModel.java:187-190).</summary>
    public const double PointFundRankFactor = 0.25;

    /// <summary>At most this many 100 ms steps are caught up in one tick; a longer stall is not replayed. ASSUMPTION.</summary>
    public const int MaxPointStepsPerTick = 5;

    /// <summary>The bounded event queue of a match. ASSUMPTION: 32 (it was 16) because enter/leave events are chattier.</summary>
    public const int EventQueueLength = 32;

    private readonly object _gate = new();
    private readonly Dictionary<string, Match> _matches = new(StringComparer.Ordinal);
    private readonly Queue<ObjectiveAward> _awards = new();
    private readonly Queue<ObjectiveFund> _funds = new();
    private readonly HashSet<string> _limitReached = new(StringComparer.Ordinal);

    /// <summary>The flag bases and control points of <paramref name="mapId"/>, or null for a map the catalog does not know.</summary>
    public ObjectiveMapDefinition? Map(string mapId) => maps.Find(mapId);

    public bool Supports(string mapId, BattleMode mode)
    {
        var map = maps.Find(mapId);
        return mode switch
        {
            BattleMode.CTF => map?.RedBase is not null && map.BlueBase is not null,
            BattleMode.CP => map?.Points.Count > 0,
            _ => true,
        };
    }

    /// <summary>The objectives of <paramref name="battle"/> (a CTF or CP battle on a supported map), or null.</summary>
    public BattleObjectivesPayload? Snapshot(BattleDto battle)
    {
        lock (_gate)
        {
            var match = GetOrCreate(battle);
            return match is null ? null : Wire(match);
        }
    }

    /// <summary>
    /// One 10 Hz pass: carried flags follow their carriers, dropped flags return after 20 s, corpses drop what they carry;
    /// CP presence is recomputed and the point job runs its due 100 ms steps. Nothing moves while the round is over.
    /// </summary>
    public BattleObjectivesPayload? Tick(BattleDto battle, IReadOnlyList<ObjectiveTank> tanks)
    {
        lock (_gate)
        {
            var m = AdvanceCore(battle, tanks);
            return m is null ? null : Wire(m);
        }
    }

    /// <summary>
    /// <see cref="Tick"/> without building the snapshot it returns — what the hub's 100 ms clock calls, because it publishes
    /// the <see cref="Snapshot"/> it takes after the round's finishes and restarts, and dropped this one (perf pass S1).
    /// False when the battle has no match (not CTF / CP, or an unsupported map).
    /// </summary>
    public bool Advance(BattleDto battle, IReadOnlyList<ObjectiveTank> tanks)
    {
        lock (_gate)
        {
            return AdvanceCore(battle, tanks) is not null;
        }
    }

    /// <summary>One 10 Hz pass of <paramref name="battle"/>'s match (see <see cref="Tick"/>). Caller holds <see cref="_gate"/>.</summary>
    private Match? AdvanceCore(BattleDto battle, IReadOnlyList<ObjectiveTank> tanks)
    {
        var m = GetOrCreate(battle);
        if (m is null) return null;
        var now = time.GetUtcNow();
        if (!m.Frozen)
        {
            var ordered = tanks.OrderBy(t => t.PlayerId, StringComparer.Ordinal).ToArray();
            if (m.Mode == BattleMode.CTF) TickFlags(m, ordered, now);
            else TickPoints(m, ordered, now);
        }

        m.Revision++;
        return m;
    }

    /// <summary>
    /// <c>battle.flag.touch</c>: <paramref name="toucher"/> reports its hull touching the trigger box of the flag of
    /// <paramref name="flagTeam"/>. Validated against the stored pose, then <c>attemptToTakeFlag</c> (CTFModel.java:38-119):
    /// the enemy flag is taken; the player's own dropped flag is returned; the player's own flag at its base with the enemy
    /// flag carried by this player is a delivery.
    /// </summary>
    public FlagTouchOutcome TouchFlag(BattleDto battle, ObjectiveToucher toucher, string flagTeam)
    {
        ArgumentNullException.ThrowIfNull(toucher);
        lock (_gate)
        {
            var m = GetOrCreate(battle);
            if (m is null || m.Mode != BattleMode.CTF || m.Frozen) return FlagTouchOutcome.Ignored;
            var flag = m.Flags.FirstOrDefault(f => f.Team == flagTeam);
            // `flag.owner != null` and `!taker.tank.state.equals("active")` (CTFModel.java:40-45).
            if (flag is null || flag.Carrier is not null || !toucher.Active) return FlagTouchOutcome.Ignored;
            if (!InReach(toucher, flag.Position)) return FlagTouchOutcome.OutOfReach;

            var now = time.GetUtcNow();
            if (TeamName(toucher.Team) == flagTeam)
            {
                if (flag.State == FlagStates.Dropped)
                {
                    AwardReturn(m, flag, toucher.PlayerId);
                    Return(m, flag, toucher.PlayerId);
                    m.Revision++;
                    return FlagTouchOutcome.Returned;
                }

                var enemy = m.Flags.Single(f => f.Team != flagTeam);
                if (enemy.Carrier != toucher.PlayerId) return FlagTouchOutcome.Ignored;
                // The reference's client only sends this with its own flag AT_BASE (CTFModel.as:432-437); here the flag has
                // no carrier and is not dropped, so it is at its base (reference defect D1 closes itself).
                if (m.Takes.TryGetValue(toucher.PlayerId, out var take)
                    && (now - take.At).TotalMilliseconds <= QuickDeliveryMs && take.PreviousState == FlagStates.Base)
                {
                    // `cheatDetected` kicks the player (BattlefieldModel.java:530-541). Decision O3: the capture is refused
                    // instead, with no kick. ASSUMPTION: the carried flag goes home as if it had timed out, so the refused
                    // run leaves nothing behind to pick up again.
                    m.Takes.Remove(toucher.PlayerId);
                    Return(m, enemy, null);
                    m.Revision++;
                    return FlagTouchOutcome.CaptureRejected;
                }

                Capture(m, battle, enemy, toucher);
                m.Revision++;
                return FlagTouchOutcome.Captured;
            }

            if (m.Locks.TryGetValue(toucher.PlayerId, out var lockedUntil) && now < lockedUntil) return FlagTouchOutcome.Locked;
            // onTakeFlag records the time and the flag's state before the take (CaptureTheFlagAnticheatModel.java:21-30).
            m.Takes[toucher.PlayerId] = new Take(now, flag.State);
            if (flag.State == FlagStates.Base)
            {
                AwardStandTake(m, flag, toucher, now);
            }

            flag.State = FlagStates.Carried;
            flag.Carrier = toucher.PlayerId;
            flag.PreviousOwners.Remove(toucher.PlayerId);
            if (!flag.RunCarriers.Contains(toucher.PlayerId)) flag.RunCarriers.Add(toucher.PlayerId);
            Emit(m, "flag_taken", flag.Team, toucher.PlayerId);
            m.Revision++;
            return FlagTouchOutcome.Taken;
        }
    }

    /// <summary>
    /// <c>battle.flag.drop</c> — the F key (<c>flag_drop</c>, CTFModel.java:121-130) at <paramref name="at"/> (the carrier's
    /// stored pose; null keeps the flag's last position). <paramref name="overGround"/> false is <c>suicide_flag</c>: dropped
    /// and returned at once (BattlefieldPlayerController.java:297-301). A drop over ground locks the dropper out of that flag
    /// for <see cref="PickupLockMs"/>. False when the player carries no flag or the round is over.
    /// </summary>
    public bool DropFlag(string battleId, string playerId, bool overGround = true, Vector3Dto? at = null)
    {
        lock (_gate)
        {
            if (!_matches.TryGetValue(battleId, out var m) || m.Frozen) return false;
            var flag = m.Flags.FirstOrDefault(f => f.Carrier == playerId);
            if (flag is null) return false;
            if (at is not null) flag.Position = at;
            var now = time.GetUtcNow();
            Drop(m, flag, now);
            if (overGround)
            {
                m.Locks[playerId] = now.AddMilliseconds(PickupLockMs);
            }
            else
            {
                Return(m, flag, null);
            }

            m.Revision++;
            return true;
        }
    }

    /// <summary>
    /// The player is gone from the field (the reference's <c>test()</c> on leave and equipment change,
    /// BattlefieldModel.java:412-434, and <c>killTank</c> :359-373): a carried flag drops where it is and the player leaves
    /// every point. <paramref name="deadIncarnation"/> non-null is a death, which keeps the player among a flag's earlier
    /// carriers; null is a leave, which also forgets the player's lock and anticheat record and removes them from the earlier
    /// carriers and the run's carriers (<c>previousOwnerDisconnect</c>, FlagServer.java:37-41).
    /// <para>
    /// Returns true when the player was carrying a flag at that death — dropped here, or already dropped by the 100 ms tick
    /// that saw the corpse first (<see cref="Match.DeathDrops"/>) — so the hub can pay the 2015 flag-carrier kill
    /// (docs/EXPERIENCE_2015.md §3). A leave returns false.
    /// </para>
    /// </summary>
    public bool RemovePlayer(string playerId, int? deadIncarnation = null)
    {
        lock (_gate)
        {
            var now = time.GetUtcNow();
            var carried = false;
            foreach (var m in _matches.Values)
            {
                foreach (var f in m.Flags.Where(f => f.Carrier == playerId))
                {
                    Drop(m, f, now);
                    carried = true;
                }

                if (m.DeathDrops.Remove(playerId, out var droppedIncarnation)
                    && deadIncarnation is { } incarnation && (incarnation == 0 || incarnation == droppedIncarnation))
                {
                    carried = true;
                }

                foreach (var p in m.Points) LeavePoint(m, p, playerId);
                if (deadIncarnation is null)
                {
                    m.Locks.Remove(playerId);
                    m.Takes.Remove(playerId);
                    foreach (var f in m.Flags)
                    {
                        f.PreviousOwners.Remove(playerId);
                        f.RunCarriers.Remove(playerId);
                    }
                }

                m.Revision++;
            }

            return carried && deadIncarnation is not null;
        }
    }

    /// <summary>
    /// The round is over (<c>battleFinish</c>): nothing moves until <see cref="Restart"/>. CP points go back to 0 and every
    /// occupant is dropped now, as <c>domModel.restartBattle()</c> does at the finish (TankKillModel.java:394-396,
    /// DominationModel.java:127-142). The team scores stay for the results window.
    /// </summary>
    public void Finish(string battleId)
    {
        lock (_gate)
        {
            if (!_matches.TryGetValue(battleId, out var m) || m.Frozen) return;
            m.Frozen = true;
            _limitReached.Remove(battleId);
            if (m.Mode == BattleMode.CP) ResetPoints(m);
            Emit(m, "round_finished", "");
        }
    }

    /// <summary>
    /// A new round: both flags home with no carrier, earlier carriers, locks or anticheat records (reference defect D3 fixed —
    /// the reference leaves a finished flag's state in place, BattlefieldModel.java:214-222), every point neutral, scores 0.
    /// </summary>
    public void Restart(string battleId)
    {
        lock (_gate)
        {
            if (!_matches.TryGetValue(battleId, out var m)) return;
            Reset(m, time.GetUtcNow());
            m.Revision++;
        }
    }

    /// <summary>Battle score owed to players since the last call.</summary>
    public ObjectiveAward[] TakeAwards()
    {
        lock (_gate) { var result = _awards.ToArray(); _awards.Clear(); return result; }
    }

    /// <summary>Fund contributions since the last call.</summary>
    public ObjectiveFund[] TakeFunds()
    {
        lock (_gate) { var result = _funds.ToArray(); _funds.Clear(); return result; }
    }

    /// <summary>The battles whose score limit was reached since the last call (CTF <c>numFlags == score</c>, CP <c>score ≥ numFlags</c>).</summary>
    public string[] TakeLimitReached()
    {
        lock (_gate) { var result = _limitReached.ToArray(); _limitReached.Clear(); return result; }
    }

    /// <summary>The current integer team scores of a match, or null.</summary>
    public (int Red, int Blue)? Scores(string battleId)
    {
        lock (_gate)
        {
            return _matches.TryGetValue(battleId, out var m) ? (Floor(m.RedScore), Floor(m.BlueScore)) : null;
        }
    }

    public void ForgetBattle(string id)
    {
        lock (_gate)
        {
            _matches.Remove(id);
            _limitReached.Remove(id);
        }
    }

    // ── internals ──────────────────────────────────────────────────────────────────────────────────────────────

    private Match? GetOrCreate(BattleDto battle)
    {
        if (battle.Mode is not (BattleMode.CTF or BattleMode.CP) || !Supports(battle.MapId, battle.Mode)) return null;
        if (!_matches.TryGetValue(battle.Id, out var m))
        {
            m = new Match(battle.Id, battle.Mode, maps.Find(battle.MapId)!, Math.Max(0, battle.ScoreLimit));
            _matches.Add(battle.Id, m);
            Reset(m, time.GetUtcNow());
        }

        RememberRoster(m, battle);
        return m;
    }

    // Notifications port: every roster name the match has seen, so an event names its actor even after the actor left
    // (the reference caches the carrier's TankData, client-main CTFModel.as:306-322). Added, never removed, for the life
    // of the match; ForgetBattle frees it with the match. The objectives port adds the team sizes and ranks the awards and
    // the fund read (the reference's redPeople / bluePeople and getRang()).
    private static void RememberRoster(Match m, BattleDto battle)
    {
        // Perf pass S1: the 100 ms clock hands the same roster in twice a tick (Advance and Snapshot), and it rarely
        // changes; an unchanged one (same rows, same order) is already remembered, names included.
        if (SameRows(m.Red, battle.Red) && SameRows(m.Blue, battle.Blue)) return;
        RememberNames(m, battle.Red);
        RememberNames(m, battle.Blue);
        m.Red = battle.Red.ToArray();
        m.Blue = battle.Blue.ToArray();
    }

    private static void RememberNames(Match m, IReadOnlyList<Arena.Contracts.Players.PlayerRefDto> team)
    {
        foreach (var player in team)
        {
            if (!string.IsNullOrWhiteSpace(player.Id) && !string.IsNullOrWhiteSpace(player.Username))
                m.Names[player.Id] = player.Username;
        }
    }

    private static bool SameRows(Arena.Contracts.Players.PlayerRefDto[] kept, IReadOnlyList<Arena.Contracts.Players.PlayerRefDto> team)
    {
        if (kept.Length != team.Count) return false;
        for (var i = 0; i < kept.Length; i++)
        {
            if (!Equals(kept[i], team[i])) return false;
        }

        return true;
    }

    private void Reset(Match m, DateTimeOffset now)
    {
        m.Round++;
        m.Frozen = false;
        m.RedScore = m.BlueScore = 0;
        m.NextPointStep = now.AddMilliseconds(PointStepMs);
        m.Locks.Clear();
        m.Takes.Clear();
        m.StandTakes.Clear();
        m.DeathDrops.Clear();
        m.Flags.Clear();
        m.Points.Clear();
        _limitReached.Remove(m.Id);
        if (m.Mode == BattleMode.CTF)
        {
            m.Flags.Add(new Flag(TeamNames.Red, m.Map.RedBase!));
            m.Flags.Add(new Flag(TeamNames.Blue, m.Map.BlueBase!));
        }
        else
        {
            m.Points.AddRange(m.Map.Points.Select(p => new Point(p)));
        }

        Emit(m, "round_started", "");
    }

    private void TickFlags(Match m, ObjectiveTank[] tanks, DateTimeOffset now)
    {
        foreach (var f in m.Flags)
        {
            if (f.Carrier is not null)
            {
                var carrier = tanks.FirstOrDefault(t => t.PlayerId == f.Carrier);
                // A carrier who died without the kill site reaching us, or switched teams: the flag drops where it is.
                // A carrier with no fresh pose keeps the flag — the reference has no stale-pose drop (decision O3).
                if (carrier is not null && (!carrier.Alive || TeamName(carrier.Team) == f.Team))
                {
                    // The kill site comes after this pass and must still know it killed a flag carrier (RemovePlayer).
                    if (!carrier.Alive) m.DeathDrops[carrier.PlayerId] = carrier.Incarnation;
                    Drop(m, f, now);
                }
                else if (carrier is not null) f.Position = carrier.Position;
            }

            if (f.State == FlagStates.Dropped && now >= f.ReturnAt) Return(m, f, null);
        }
    }

    private void Capture(Match m, BattleDto battle, Flag enemy, ObjectiveToucher taker)
    {
        var scoringTeam = TeamName(taker.Team);
        var opponents = taker.Team == Team.Red ? m.Blue : m.Red;
        var allies = taker.Team == Team.Red ? m.Red : m.Blue;
        Emit(m, "flag_captured", scoringTeam, taker.PlayerId);
        // 2015 ruleset (docs/EXPERIENCE_2015.md §4): 0.5 W to the deliverer, and 0.3 W shared by everybody who carried the flag
        // in this run and is still in the battle on the scoring team, in the order they first carried it.
        var carriers = enemy.RunCarriers.Where(id => allies.Any(p => p.Id == id)).ToList();
        if (!carriers.Contains(taker.PlayerId)) carriers.Add(taker.PlayerId);
        var carryShares = ExperienceRules.CtfCarryShares(opponents.Length, carriers.Count, _xp);
        Home(enemy);
        m.Takes.Remove(taker.PlayerId);
        Award(m, taker.PlayerId, ExperienceRules.CtfDeliveryPoints(opponents.Length, _xp), ExperienceReason.FlagDelivery);
        for (var i = 0; i < carriers.Count; i++)
        {
            Award(m, carriers[i], carryShares[i], ExperienceReason.FlagCarry);
        }
        // fund += Σ over the other team of sqrt(getRang() × 0.125) (CTFModel.java:83-92); getRang() is the 0-based rank.
        var fund = opponents.Sum(p => Math.Sqrt(Rang(p) * DeliveryFundRankFactor));
        if (fund > 0) _funds.Enqueue(new ObjectiveFund(m.Id, fund));
        int score;
        if (taker.Team == Team.Red) score = (int)++m.RedScore;
        else score = (int)++m.BlueScore;
        // `numFlags == score` (CTFModel.java:97-104): 0 is "no limit".
        if (m.Limit > 0 && score == m.Limit) _limitReached.Add(m.Id);
    }

    private void TickPoints(Match m, ObjectiveTank[] tanks, DateTimeOffset now)
    {
        foreach (var p in m.Points) UpdatePresence(m, p, tanks);
        var steps = 0;
        while (now >= m.NextPointStep)
        {
            m.NextPointStep = m.NextPointStep.AddMilliseconds(PointStepMs);
            if (++steps > MaxPointStepsPerTick)
            {
                m.NextPointStep = now.AddMilliseconds(PointStepMs);
                break;
            }

            foreach (var p in m.Points)
            {
                if (!StepPoint(m, p)) return;
            }
        }
    }

    /// <summary>
    /// Enter / leave from the stored poses: a live tank enters when its body centre is inside the sphere around the point
    /// (keypoint + 3 m) AND within the point's radius of the keypoint, and stays while it is inside the sphere (Point.as:45-64,
    /// DominationModel.java:98-105). The radius is the point's own <see cref="ObjectivePointDefinition.Radius"/>: the map XML
    /// names none, so every point read from a file has 10 m (the reference's <c>POINT_RADIUS</c> is 1000 cm, DominationModel.java:28; a
    /// hand-built definition may differ). A tank the tick no longer reports (left, or a joining / phantom one) leaves too.
    /// </summary>
    private void UpdatePresence(Match m, Point p, ObjectiveTank[] tanks)
    {
        var centre = new Vector3Dto(p.Definition.Position.X, p.Definition.Position.Y + PointHeight, p.Definition.Position.Z);
        foreach (var id in p.Occupants.ToArray())
        {
            var tank = tanks.FirstOrDefault(t => t.PlayerId == id);
            if (tank is null || !tank.Alive || TeamName(tank.Team) != p.TeamOf(id)
                || Distance(tank.Centre ?? tank.Position, centre) > p.Definition.Radius)
                LeavePoint(m, p, id);
        }

        foreach (var tank in tanks)
        {
            if (!tank.Alive || p.Contains(tank.PlayerId)) continue;
            var body = tank.Centre ?? tank.Position;
            if (Distance(body, centre) > p.Definition.Radius || Distance(body, p.Definition.Position) > p.Definition.Radius) continue;
            p.Enter(tank.PlayerId, TeamName(tank.Team));
            Emit(m, "point_entered", TeamName(tank.Team), tank.PlayerId, p.Definition.Id);
        }
    }

    private void LeavePoint(Match m, Point p, string playerId)
    {
        var team = p.TeamOf(playerId);
        if (team is null) return;
        p.Leave(playerId);
        Emit(m, "point_left", team, playerId, p.Definition.Id);
    }

    /// <summary>
    /// One 100 ms step of one point, in the reference's order (DominationModel.java:170-314). False when the score limit
    /// was reached, which ends the round (the hub finishes it within the same tick).
    /// </summary>
    private bool StepPoint(Match m, Point p)
    {
        // 1. `numFlags != 0 && (scoreBlue >= numFlags || scoreRed >= numFlags)` → restartBattle (:172-174).
        if (m.Limit > 0 && (m.BlueScore >= m.Limit || m.RedScore >= m.Limit))
        {
            _limitReached.Add(m.Id);
            return false;
        }

        // 2. Clamp (:175-177).
        p.Score = Math.Clamp(p.Score, -MaxProgress, MaxProgress);
        var blues = p.Blues.Count;
        var reds = p.Reds.Count;

        if (p.Score == MaxProgress)
        {
            // 3. Held by blue (:178-198): the capture pays once, the team scores every step.
            if (!p.CapturedByBlue)
            {
                AwardCapture(m, p.Blues, m.Red.Length, blues);
                FundFrom(m, m.Red, PointFundRankFactor);
                Emit(m, "point_captured", TeamNames.Blue, null, p.Definition.Id);
            }

            p.CapturedByBlue = true;
            p.CapturedByRed = false;
            m.BlueScore += PointScorePerStep;
        }
        else if (p.Score == -MaxProgress)
        {
            if (!p.CapturedByRed)
            {
                AwardCapture(m, p.Reds, m.Blue.Length, reds);
                FundFrom(m, m.Blue, PointFundRankFactor);
                Emit(m, "point_captured", TeamNames.Red, null, p.Definition.Id);
            }

            p.CapturedByRed = true;
            p.CapturedByBlue = false;
            m.RedScore += PointScorePerStep;
        }
        else if (p.Score == 0.0 || (p.CapturedByBlue && p.Score < 0.0) || (p.CapturedByRed && p.Score > 0.0))
        {
            // 4. Neutralised (:220-262). Reference defect D4 fixed (decision O4): the reference tests `== 0` only, and a
            // score that jumps over 0 (2 → −1 with three attackers) never neutralises — no "lost" line, no award, no bonus.
            // Here a point whose score has crossed to the other side of 0 is neutralised on the next step all the same.
            if (p.CapturedByBlue)
            {
                AwardCapture(m, p.Reds, m.Blue.Length, reds);
                FundFrom(m, m.Blue, PointFundRankFactor);
                m.RedScore += PointScorePerStep;
                Emit(m, "point_lost", TeamNames.Blue, null, p.Definition.Id);
            }

            if (p.CapturedByRed)
            {
                AwardCapture(m, p.Blues, m.Red.Length, blues);
                FundFrom(m, m.Red, PointFundRankFactor);
                m.BlueScore += PointScorePerStep;
                Emit(m, "point_lost", TeamNames.Red, null, p.Definition.Id);
            }

            p.CapturedByBlue = p.CapturedByRed = false;
        }

        // 6. Advance. The reference lets the stored value run one step past ±100 and clamps it on the next step; clamping
        // here keeps the published value in range and changes no branch above (the next step clamps first either way).
        p.Score = Math.Clamp(p.Score + StepAdded(p), -MaxProgress, MaxProgress);
        return true;
    }

    /// <summary>
    /// Step 5 of <see cref="StepPoint"/>, speed (DominationModel.java:263-292): the bigger side's surplus per step; with
    /// equal sides the owner recovers only when nobody is there; a partly captured neutral point does NOT decay — the
    /// reference assigns its ±1 to an unused local (:290). Taken on the state a step leaves behind it is also the NEXT
    /// step's change while nobody enters or leaves: steps 3 and 4 only flip the capture flags at 0, at ±100 or once the
    /// score has crossed 0, and this rule gives the same result on either side of those flips (<see cref="Wire"/>).
    /// </summary>
    private static double StepAdded(Point p)
    {
        var blues = p.Blues.Count;
        var reds = p.Reds.Count;
        if (blues > reds) return blues - reds;
        if (reds > blues) return -(reds - blues);
        if (p.Score == 0.0) return 0.0;
        if (p.CapturedByBlue && p.Score > 0.0) return reds == 0 && p.Score < MaxProgress ? 1.0 : 0.0;
        if (p.CapturedByRed && p.Score < 0.0) return blues == 0 && p.Score > -MaxProgress ? -1.0 : 0.0;
        return 0.0;
    }

    /// <summary>
    /// The 2015 capture / neutralisation award (rule P1): <paramref name="enemyTeamSize"/> points shared evenly by
    /// <paramref name="occupants"/> — n/m each — the earlier arrivals taking a leftover point (<see cref="ExperienceRules.CpShares"/>).
    /// </summary>
    private void AwardCapture(Match m, IReadOnlyList<string> occupants, int enemyTeamSize, int count)
    {
        if (count <= 0) return;
        var shares = ExperienceRules.CpShares(enemyTeamSize, occupants.Count);
        for (var i = 0; i < occupants.Count; i++) Award(m, occupants[i], shares[i], ExperienceReason.PointCapture);
    }

    /// <summary>
    /// Taking the enemy flag from its stand (rule C2): 0.2 W to the taker, unless the same player was paid for the same flag
    /// less than <see cref="ExperienceOptions.CtfTakeCooldownSeconds"/> ago (ASSUMPTION, anti-farming).
    /// </summary>
    private void AwardStandTake(Match m, Flag flag, ObjectiveToucher toucher, DateTimeOffset now)
    {
        var key = (toucher.PlayerId, flag.Team);
        if (m.StandTakes.TryGetValue(key, out var last) && (now - last).TotalSeconds < Math.Max(0, _xp.CtfTakeCooldownSeconds))
        {
            return;
        }

        m.StandTakes[key] = now;
        var opponents = toucher.Team == Team.Red ? m.Blue : m.Red;
        Award(m, toucher.PlayerId, ExperienceRules.CtfTakePoints(opponents.Length, _xp), ExperienceReason.FlagTake);
    }

    /// <summary>
    /// A player returned their own dropped flag by touch (rule C5): 0.5 W scaled by how close it lay to the stand the enemy
    /// carrier was heading for (ASSUMPTION, <see cref="ExperienceRules.CtfReturnPoints"/>).
    /// </summary>
    private void AwardReturn(Match m, Flag flag, string playerId)
    {
        var enemyStand = m.Flags.FirstOrDefault(f => f.Team != flag.Team)?.Base;
        if (enemyStand is null) return;
        var opponents = flag.Team == TeamNames.Red ? m.Blue : m.Red;
        var points = ExperienceRules.CtfReturnPoints(
            opponents.Length, Distance(flag.Position, enemyStand), Distance(flag.Base, enemyStand), _xp);
        Award(m, playerId, points, ExperienceReason.FlagReturn);
    }

    private void FundFrom(Match m, IReadOnlyList<Arena.Contracts.Players.PlayerRefDto> players, double factor)
    {
        var fund = players.Sum(p => Math.Sqrt(Rang(p) * factor));
        if (fund > 0) _funds.Enqueue(new ObjectiveFund(m.Id, fund));
    }

    private void ResetPoints(Match m)
    {
        foreach (var p in m.Points)
        {
            p.Score = 0.0;
            p.CapturedByBlue = p.CapturedByRed = false;
            p.Blues.Clear();
            p.Reds.Clear();
            p.Occupants.Clear();
        }

        // `disable_tanks_capturing_points` (DominationModel.java:131): every beam goes.
        Emit(m, "points_cleared", "");
    }

    private void Drop(Match m, Flag f, DateTimeOffset now)
    {
        var carrier = f.Carrier;
        f.Carrier = null;
        if (carrier is not null && !f.PreviousOwners.Contains(carrier)) f.PreviousOwners.Add(carrier);
        f.State = FlagStates.Dropped;
        f.ReturnAt = now.AddMilliseconds(ReturnDelayMs);
        Emit(m, "flag_dropped", f.Team, carrier);
    }

    /// <summary>The flag goes home (a return by touch is paid by <see cref="AwardReturn"/> first; a timer return pays nothing).</summary>
    private static void Return(Match m, Flag f, string? player)
    {
        Home(f);
        Emit(m, "flag_returned", f.Team, player);
    }

    private static void Home(Flag f)
    {
        f.State = FlagStates.Base;
        f.Carrier = null;
        f.Position = f.Base;
        f.PreviousOwners.Clear();
        f.RunCarriers.Clear();
    }

    private void Award(Match m, string playerId, int score, ExperienceReason reason)
    {
        if (score > 0) _awards.Enqueue(new(m.Id, playerId, score, reason));
    }

    private static void Emit(Match m, string kind, string team, string? player = null, string? point = null)
    {
        m.Events.Enqueue(new(++m.EventId, kind, team, player, point,
            player is null ? null : m.Names.GetValueOrDefault(player)));
        while (m.Events.Count > EventQueueLength) m.Events.Dequeue();
        m.Revision++;
    }

    /// <summary>
    /// The wire snapshot. <c>Round</c>, <c>Phase</c>, <c>Winner</c> and <c>RemainingMs</c> are this service's view; the
    /// hub stamps the battle round's own values over them before it sends (<see cref="BattleRoundService"/>).
    /// <para>
    /// A point's <c>ProgressRate</c> is the change the next step will make while nobody enters or leaves, per second
    /// (<see cref="StepAdded"/> × <see cref="StepsPerSecond"/>, clamped at ±100 like the step itself; 0 while the round
    /// is over) — the reference's <c>addedScore</c> sent with every score (DominationModel.java:313). Its
    /// <c>ProgressAgeMs</c> is how long before this snapshot the step that produced <c>Progress</c> was due: the step
    /// clock (<see cref="Match.NextPointStep"/>) runs apart from the 100 ms tick that publishes, so a snapshot may carry
    /// 0 or 2 steps; the age lets a client place the score on the step clock. Both are for drawing only.
    /// </para>
    /// </summary>
    private BattleObjectivesPayload Wire(Match m)
    {
        var now = time.GetUtcNow();
        var age = m.Frozen ? 0 : (int)Math.Clamp((now - m.NextPointStep).TotalMilliseconds + PointStepMs, 0, PointStepMs);
        return new(m.Id, m.Revision, m.Mode.ToString(), m.Round,
            m.Frozen ? BattleRoundPhases.Finished : BattleRoundPhases.Running, null, 0, m.Limit,
            Floor(m.RedScore), Floor(m.BlueScore),
            m.Flags.Select(f => new FlagStateDto(f.Team, f.State, f.Base, f.Position, f.Carrier,
                f.State == FlagStates.Dropped ? (int)Math.Max(0, Math.Ceiling((f.ReturnAt - now).TotalMilliseconds)) : 0)).ToArray(),
            m.Points.Select(p => new ControlPointStateDto(p.Definition.Id, p.Definition.Position, p.Definition.Radius,
                p.CapturedByBlue ? TeamNames.Blue : p.CapturedByRed ? TeamNames.Red : null, p.Score,
                p.Blues.Count > 0 && p.Reds.Count > 0, p.Reds.Count, p.Blues.Count, p.Occupants.ToArray(),
                m.Frozen ? 0.0 : (Math.Clamp(p.Score + StepAdded(p), -MaxProgress, MaxProgress) - p.Score) * StepsPerSecond,
                age)).ToArray(),
            m.Events.ToArray());
    }

    /// <summary>The team score as the reference shows it: <c>(int)</c> of the running total (DominationModel.java:295).</summary>
    private static int Floor(double score) => (int)Math.Floor(score + 0.000001);

    /// <summary>
    /// Whether the hull of <paramref name="toucher"/> can be touching the trigger box of a flag at <paramref name="flag"/>:
    /// the distance from its body centre to the box is at most its bounding radius plus <see cref="FlagTouchToleranceMetres"/>.
    /// A superset of the reference's primitive-versus-box test (CTFModel.as:595-615), so an honest touch is never refused.
    /// </summary>
    private static bool InReach(ObjectiveToucher toucher, Vector3Dto flag)
    {
        var c = toucher.Centre;
        var dx = Math.Max(0.0, Math.Abs(c.X - flag.X) - FlagBoxHalfWidth);
        var dz = Math.Max(0.0, Math.Abs(c.Z - flag.Z) - FlagBoxHalfWidth);
        var dy = c.Y < flag.Y ? flag.Y - c.Y : c.Y > flag.Y + FlagBoxHeight ? c.Y - (flag.Y + FlagBoxHeight) : 0.0;
        var reach = Math.Max(0.0, toucher.Radius) + FlagTouchToleranceMetres;
        return (dx * dx) + (dy * dy) + (dz * dz) <= reach * reach;
    }

    private static double Distance(Vector3Dto a, Vector3Dto b)
        => Math.Sqrt(Math.Pow(a.X - b.X, 2) + Math.Pow(a.Y - b.Y, 2) + Math.Pow(a.Z - b.Z, 2));

    /// <summary>The reference's 0-based <c>getRang()</c> of a roster row (rank index 1..31; none reads as Recruit).</summary>
    private static int Rang(Arena.Contracts.Players.PlayerRefDto player) => Math.Max(0, (player.Rank ?? 1) - 1);

    private static string TeamName(Team team) => team.ToWire();

    private static class FlagStates
    {
        public const string Base = "base";
        public const string Carried = "carried";
        public const string Dropped = "dropped";
    }

    private readonly record struct Take(DateTimeOffset At, string PreviousState);

    private sealed class Match(string id, BattleMode mode, ObjectiveMapDefinition map, int limit)
    {
        public readonly string Id = id;
        public readonly BattleMode Mode = mode;
        public readonly ObjectiveMapDefinition Map = map;
        /// <summary>The battle's own score limit (<c>BattleDto.ScoreLimit</c>), 0 = none (decision O7).</summary>
        public readonly int Limit = limit;
        public readonly List<Flag> Flags = [];
        public readonly List<Point> Points = [];
        /// <summary>Player id → username, for <see cref="ObjectiveEventDto.PlayerName"/> (see RememberRoster).</summary>
        public readonly Dictionary<string, string> Names = new(StringComparer.Ordinal);
        /// <summary>Player id → the end of their pickup lock after their own F drop.</summary>
        public readonly Dictionary<string, DateTimeOffset> Locks = new(StringComparer.Ordinal);
        /// <summary>Player id → their last take (the anticheat's <c>Data</c>).</summary>
        public readonly Dictionary<string, Take> Takes = new(StringComparer.Ordinal);
        /// <summary>(player, flag team) → when that player was last paid for taking that flag from its stand.</summary>
        public readonly Dictionary<(string PlayerId, string FlagTeam), DateTimeOffset> StandTakes = new();
        /// <summary>
        /// Carrier id → the incarnation the tick saw dead while carrying: the flag was dropped before the kill site ran
        /// (<see cref="RemovePlayer"/> reads and removes it).
        /// </summary>
        public readonly Dictionary<string, int> DeathDrops = new(StringComparer.Ordinal);
        public readonly Queue<ObjectiveEventDto> Events = new();
        public Arena.Contracts.Players.PlayerRefDto[] Red = [], Blue = [];
        public long Revision, EventId;
        public int Round;
        public bool Frozen;
        public double RedScore, BlueScore;
        public DateTimeOffset NextPointStep;
    }

    private sealed class Flag(string team, Vector3Dto position)
    {
        public readonly string Team = team;
        public readonly Vector3Dto Base = position;
        /// <summary>Earlier carriers who dropped this flag since it was last home (FlagServer.previousOwners).</summary>
        public readonly List<string> PreviousOwners = [];
        /// <summary>Everybody who carried this flag since it left its stand, in the order they first took it (2015 carry share).</summary>
        public readonly List<string> RunCarriers = [];
        public Vector3Dto Position = position;
        public string State = FlagStates.Base;
        public string? Carrier;
        public DateTimeOffset ReturnAt;
    }

    private sealed class Point(ObjectivePointDefinition definition)
    {
        public readonly ObjectivePointDefinition Definition = definition;
        public readonly List<string> Blues = [];
        public readonly List<string> Reds = [];
        /// <summary>Everybody on the point in the order they entered (<c>getUserIds</c>).</summary>
        public readonly List<string> Occupants = [];
        public double Score;
        public bool CapturedByBlue, CapturedByRed;

        public bool Contains(string id) => Occupants.Contains(id);

        public string? TeamOf(string id)
            => Blues.Contains(id) ? TeamNames.Blue : Reds.Contains(id) ? TeamNames.Red : null;

        public void Enter(string id, string team)
        {
            if (Contains(id)) return;
            (team == TeamNames.Blue ? Blues : Reds).Add(id);
            Occupants.Add(id);
        }

        public void Leave(string id)
        {
            Blues.Remove(id);
            Reds.Remove(id);
            Occupants.Remove(id);
        }
    }
}
