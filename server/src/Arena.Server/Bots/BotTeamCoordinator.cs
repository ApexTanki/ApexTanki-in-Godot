using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

/// <summary>What a bot is to do: a role, a goal, why.</summary>
public sealed record BotAssignment(string Role, Vector3Dto? Goal, string Reason, string? Focus = null,
    bool Urgent = false, string Key = "", IReadOnlyList<Vector3Dto>? Avoid = null);
public sealed record BotTeamMember(string Team, BotObservation View);

// Bot teammates may report their own state and sightings. Human allies contribute only where
// observed. Enemy health, live poses behind walls and unrestricted actor snapshots never enter here.
public sealed class BotTeamCoordinator
{
    private sealed record Job(string Key, string Role, Vector3Dto Goal, double Value, bool Urgent = false,
        string? Focus = null, string? Only = null, IReadOnlyList<Vector3Dto>? Avoid = null);
    private readonly Dictionary<string, BotAssignment> _assignments = new(StringComparer.Ordinal);
    private readonly Dictionary<string, double> _assignedAt = new(StringComparer.Ordinal);
    private readonly Dictionary<string, BotMemory> _memories = new(StringComparer.Ordinal);
    private string _signature = "";
    private double _next;
    private int _round = -1;
    private readonly Dictionary<string, (string Team, int Incarnation)> _lives = new(StringComparer.Ordinal);

    public IReadOnlyDictionary<string, BotAssignment> Update(IReadOnlyList<BotTeamMember> members,
        BattleObjectivesPayload? state, double now, BotTuning tuning, string? mode = null, IReadOnlyList<BotAnnotation>? annotations = null)
    {
        // TDM and DM have no objective snapshot: the battle's mode comes with the call (review G6: TDM was never coordinated).
        var playing = state?.Mode ?? mode;
        var huntPoints = (annotations ?? []).Where(a => a.Kind is "route" or "high").ToArray();
        if (playing is null || playing == "DM" && huntPoints.Length == 0) { _assignments.Clear(); return _assignments; }
        var round = state?.Round ?? 0;
        if (_round != round)
        { _round = round; _assignments.Clear(); _assignedAt.Clear(); _memories.Clear(); _lives.Clear(); _pushes.Clear(); _signature = ""; }
        foreach (var member in members)
        {
            var life = (member.Team, member.View.Incarnation);
            if (!_lives.TryGetValue(member.View.Id, out var oldLife) || oldLife != life || !member.View.Active)
            { _memories.Remove(member.View.Id); _assignments.Remove(member.View.Id); _assignedAt.Remove(member.View.Id); }
            _lives[member.View.Id] = life;
            if (!member.View.Active) continue;
            if (!_memories.TryGetValue(member.View.Id, out var memory)) _memories[member.View.Id] = memory = new();
            memory.Observe(member.View, now, 7);
        }
        var flags = state?.Flags ?? [];
        var signature = $"{playing}:{round}:{state?.RedScore}:{state?.BlueScore}:" + string.Join(';', flags.Select(f => $"{f.Team}:{f.State}:{f.CarrierId}")) +
            string.Join(';', (state?.Points ?? []).Select(p => $"{p.Id}:{p.Owner}:{p.Contested}")) +
            string.Join(';', members.Select(m => $"{m.Team}:{m.View.Id}:{m.View.Active}:{m.View.Incarnation}"));
        if (signature == _signature && now < _next) return _assignments;
        _next = now + 1;
        _signature = signature;
        var liveIds = members.Where(m => m.View.Active).Select(m => m.View.Id).ToHashSet(StringComparer.Ordinal);
        foreach (var id in _assignments.Keys.Where(id => !liveIds.Contains(id)).ToArray())
        { _assignments.Remove(id); _assignedAt.Remove(id); _memories.Remove(id); }
        foreach (var group in members.Where(m => m.View.Active).GroupBy(m => m.Team))
        {
            var team = group.Key;
            var squad = group.Select(m => m.View).OrderBy(v => v.Id, StringComparer.Ordinal).ToList();
            foreach (var view in squad)
            {
                if (!_memories.TryGetValue(view.Id, out var memory)) _memories[view.Id] = memory = new();
                memory.Observe(view, now, 7);
            }
            var humanAllies = squad.SelectMany(v => v.Allies ?? []).Where(a => !liveIds.Contains(a.Id))
                .DistinctBy(a => a.Id).ToArray();
            var seen = squad.SelectMany(v => v.Visible).GroupBy(v => v.Id)
                .Select(g => g.OrderBy(v => v.Distance).First()).ToArray();
            var jobs = new List<Job>();
            if (playing == "CP" && state is not null)
            {
                foreach (var point in state.Points)
                {
                    var pressure = seen.Count(e => BotBrain.Distance(e.Position, point.Position) < 28);
                    var humans = humanAllies.Count(a => BotBrain.Distance(a.Position, point.Position) < point.Radius);
                    var slots = Math.Max(0, (point.Contested ? 2 : 1) - humans);
                    for (var i = 0; i < slots; i++)
                    {
                        var value = point.Contested ? 3.3 : point.Owner != team ? 2.7 : 1.1;
                        jobs.Add(new($"cp:{point.Id}:{i}", point.Owner == team ? "defend" : "capture",
                            point.Position, value + Math.Min(pressure, 2) * .2 - i * .7, point.Contested));
                    }
                }
            }
            else if (playing == "CTF" && state is not null)
            {
                var own = state.Flags.FirstOrDefault(f => f.Team == team);
                var other = state.Flags.FirstOrDefault(f => f.Team != team);
                if (own is not null && other is not null)
                {
                    if (other.CarrierId is not null && liveIds.Contains(other.CarrierId))
                    {
                        // Off the busiest ways, where the other team comes through, unless they lead into its own base.
                        var detour = (annotations ?? []).Where(a => a.Kind == "route" && Flat(a.Position, own.BasePosition) > CarrierHomeMetres)
                            .OrderByDescending(a => a.Score).Take(CarrierAvoidPoints).Select(a => a.Position).ToArray();
                        jobs.Add(new("carry", "carry", own.BasePosition, 10, true, Only: other.CarrierId, Avoid: detour));
                    }
                    if (own.State == "dropped") jobs.Add(new("return", "return", own.Position, 8, true));
                    else if (own.State == "carried")
                    {
                        var intercept = own.Position; // Flag position is public match information.
                        foreach (var view in squad)
                        {
                            var track = _memories[view.Id].Get(own.CarrierId);
                            if (track is null || track.Confidence(now, 3) < .6) continue;
                            var seconds = Math.Clamp(BotBrain.Distance(view.Position, own.Position) / 9, 0, 1.5);
                            intercept = BotMemory.Add(own.Position, BotMemory.Scale(track.Velocity, seconds));
                            break;
                        }
                        jobs.Add(new("intercept", "intercept", intercept, 7, true, own.CarrierId));
                        if (squad.Count > 2) jobs.Add(new("cutoff", "intercept", other.BasePosition, 4.5, true, own.CarrierId));
                    }
                    if (other.CarrierId is not null)
                    {
                        // Screen ahead on the way home, offset from the carrier instead of ramming it, and off the stand it must reach.
                        jobs.Add(new("escort", "escort", EscortSpot(other.Position, own.BasePosition, 0), 5, false));
                    }
                    // The clock and the score decide who stays home (BotMatchState): nobody when behind at the end, two when
                    // ahead; a defender holds the choke before the base (the way attackers come in, where its mines go).
                    var aggression = BotMatchState.Aggression(state, team);
                    var posts = (annotations ?? []).Where(a => a.Kind == "choke" && Flat(a.Position, own.BasePosition) <= BaseChokeMetres)
                        .OrderBy(a => Flat(a.Position, own.BasePosition)).Select(a => a.Position).ToList();
                    posts.Add(own.BasePosition);
                    var defenders = aggression >= BotMatchState.AllIn ? 0 : aggression <= BotMatchState.Protect ? 2 : 1;
                    var defending = squad.Count > 1 && !humanAllies.Any(a => BotBrain.Distance(a.Position, own.BasePosition) < 15);
                    if (defending)
                        for (var post = 0; post < defenders; post++)
                            jobs.Add(new(post == 0 ? "defend" : $"defend:{post}", "defend", posts[Math.Min(post, posts.Count - 1)],
                                (own.State == "base" ? 2.8 : 1.2) - (post * .1)));
                    // Attackers go in together (AttackGoal), counted as the squad less its defenders.
                    var attackGoal = other.CarrierId is null
                        ? AttackGoal(team, squad, humanAllies, own, other, squad.Count - (defending ? defenders : 0), now) : other.Position;
                    if (other.CarrierId is null) jobs.Add(new("attack", "attack", attackGoal, 3.6));
                    for (var i = 0; i < squad.Count; i++)
                        jobs.Add(new($"support:{i}", other.CarrierId is null ? "attack" : "escort",
                            other.CarrierId is null ? attackGoal : EscortSpot(other.Position, own.BasePosition, i + 1), 2 - (i * .2)));
                }
            }
            else if (playing == "TDM" && seen.Length > 0)
            {
                var focus = seen.OrderByDescending(e => squad.Count(v => v.Visible.Any(s => s.Id == e.Id)))
                    .ThenBy(e => e.Distance).First();
                for (var i = 0; i < squad.Count; i++)
                {
                    // Use reachable geometry and spread approach positions around a shared observed fight.
                    var positions = squad[i].SearchPoints.OrderBy(p => Math.Abs(BotBrain.Distance(p, focus.Position) - 25)).Take(5).ToArray();
                    if (positions.Length > 0) jobs.Add(new($"support:{i}", "support", positions[i % positions.Length], 2.2, Focus: focus.Id));
                }
            }
            // Nothing in sight: hunt along the map's busy ways and high ground (phase 14), each bot its own point, a new one
            // every HuntSeconds — in DM by what it sees itself, in TDM only while the whole squad sees nobody.
            if (huntPoints.Length > 0 && playing is "DM" or "TDM")
                foreach (var view in squad)
                    if (view.Visible.Count == 0 && (playing == "DM" || seen.Length == 0))
                        jobs.Add(new($"hunt:{view.Id}", "hunt", HuntPoint(view, huntPoints, now), .5, Only: view.Id));
            var remaining = new List<BotObservation>(squad);
            foreach (var job in jobs.OrderByDescending(j => j.Value))
            {
                BotObservation? winner = null;
                var best = double.NegativeInfinity;
                foreach (var view in remaining)
                {
                    if (job.Only is not null && job.Only != view.Id) continue;
                    if (job.Role != "carry" && flags.Any(f => f.CarrierId == view.Id)) continue;
                    var distance = BotBrain.Distance(view.Position, job.Goal);
                    var score = job.Value * Math.Clamp(tuning.ObjectiveWeight, .5, 4) - distance / 25 + view.HealthRatio * .4;
                    if (job.Role is "defend" or "support" && view.Weapon?.Family == "beam") score += .35;
                    if (_assignments.TryGetValue(view.Id, out var previous) && previous.Key == job.Key)
                        score += now - _assignedAt.GetValueOrDefault(view.Id) < Math.Clamp(tuning.RoleCommitmentSeconds, 1, 10) ? 2 : .5;
                    if (score > best) { best = score; winner = view; }
                }
                if (winner is null) continue;
                var goal = job.Goal;
                if (job.Role == "carry" && flags.Any(f => f.Team == team && f.State != "base"))
                    goal = winner.Cover ?? goal; // Capture is impossible until own flag returns.
                if (!_assignments.TryGetValue(winner.Id, out var old) || old.Key != job.Key) _assignedAt[winner.Id] = now;
                _assignments[winner.Id] = new(job.Role, goal, $"{job.Key}; travel, coverage and observed support", job.Focus, job.Urgent, job.Key, job.Avoid);
                remaining.Remove(winner);
            }
            // DM shares nothing: a bot with no hunt keeps its own judgement, with no reserve role.
            foreach (var view in remaining)
                if (playing == "DM") _assignments.Remove(view.Id);
                else _assignments[view.Id] = new("roam", null, "objectives already covered", Key: "reserve");
        }
        return _assignments;
    }

    /// <summary>
    /// ASSUMPTION (AI tuning): a base's defenders hold a choke within this of its flag; a carrier avoids this many busy route
    /// points, none within this of its own base; a hunting bot takes a new point this often, and passes over one it is at.
    /// </summary>
    private const double BaseChokeMetres = 45, CarrierHomeMetres = 20, HuntSeconds = 20, HuntArrivedMetres = 12;
    private const int CarrierAvoidPoints = 2;

    /// <summary>
    /// ASSUMPTION (AI tuning; the Tanki wiki's CTF advice to go in with several tanks, docs/BOT_TACTICS_RESEARCH.md "move in
    /// groups of 2-3"; live CTF of 2026-10-02 — attackers arriving one at a time each died alone): attackers gather this far
    /// short of the enemy stand (at most half-way), at the nearest place they can reach within StagingSnapMetres of it; they
    /// go in once PushGroup are within the gathering radius, when the first has waited MaxGatherSeconds, or when the staging
    /// has lasted MaxStagingSeconds whoever arrived; a push lasts PushSeconds and as long as any of them is past the staging
    /// line. Stands nearer than StagingFromMetres are attacked straight.
    /// </summary>
    private const double StagingMetres = 80, GatherMetres = 20, StagingSnapMetres = 30, MaxGatherSeconds = 15, MaxStagingSeconds = 45,
        PushSeconds = 30, StagingFromMetres = 60;
    private const int PushGroup = 2;
    /// <summary>Each team's attack: when its staging began, when its first attacker reached the staging point, and until when
    /// its push lasts (0: no push).</summary>
    private readonly Dictionary<string, (double StagedAt, double Since, double PushUntil)> _pushes = new(StringComparer.Ordinal);

    /// <summary>
    /// Where <paramref name="team"/>'s attackers make for: the enemy flag when it is off its stand, when there are fewer
    /// attackers than <see cref="PushGroup"/> or while a push is on; otherwise the staging point before the enemy base until
    /// the push starts (see <see cref="StagingMetres"/>).
    /// </summary>
    private Vector3Dto AttackGoal(string team, List<BotObservation> squad, BotAlly[] humans, FlagStateDto own, FlagStateDto other,
        int attackers, double now)
    {
        var apart = Flat(own.BasePosition, other.BasePosition);
        if (other.State != "base" || attackers < PushGroup || apart < StagingFromMetres) return other.Position;
        var reach = Math.Min(StagingMetres, apart / 2);
        var push = _pushes.GetValueOrDefault(team);
        if (push.PushUntil > 0)
        {
            // A push that has reached the enemy base is never called back: it goes on while any of them is past the staging line.
            if (now < push.PushUntil || squad.Any(v => Flat(v.Position, other.BasePosition) < reach - GatherMetres)) return other.Position;
            push = default;
        }
        var line = new Vector3Dto(other.BasePosition.X + ((own.BasePosition.X - other.BasePosition.X) * reach / apart), other.BasePosition.Y,
            other.BasePosition.Z + ((own.BasePosition.Z - other.BasePosition.Z) * reach / apart));
        var stage = squad.SelectMany(v => v.SearchPoints).Where(p => Flat(p, line) <= StagingSnapMetres)
            .OrderBy(p => Flat(p, line)).FirstOrDefault() ?? line;
        var stagedAt = push.StagedAt > 0 ? push.StagedAt : now;
        var gathered = squad.Count(v => Flat(v.Position, stage) <= GatherMetres) + humans.Count(a => Flat(a.Position, stage) <= GatherMetres);
        var since = gathered == 0 ? 0 : push.Since > 0 ? push.Since : now;
        if (gathered >= PushGroup || (since > 0 && now - since >= MaxGatherSeconds) || now - stagedAt >= MaxStagingSeconds)
        {
            _pushes[team] = (0, 0, now + PushSeconds);
            return other.Position;
        }
        _pushes[team] = (stagedAt, since, 0);
        return stage;
    }

    /// <summary>
    /// ASSUMPTION (AI tuning, live CTF of 2026-10-02 — escorts parked on their own stand blocked the capture): an escort rides
    /// this far from the carrier and never nearer than this to its own stand; the n-th takes the n-th of these bearings from the
    /// carrier's way home (ahead, beside it on either hand, behind it against chasers, then the diagonals).
    /// </summary>
    private const double EscortMetres = 8, StandClearMetres = 10;
    private static readonly double[] EscortBearings = [0, 90, -90, 180, 135, -135, 45, -45];

    /// <summary>Where escort <paramref name="index"/> rides with a carrier at <paramref name="carrier"/> heading for <paramref name="stand"/>.</summary>
    private static Vector3Dto EscortSpot(Vector3Dto carrier, Vector3Dto stand, int index)
    {
        var way = BotMemory.Subtract(stand, carrier);
        var length = Math.Sqrt((way.X * way.X) + (way.Z * way.Z));
        var heading = length < .5 ? 0 : Math.Atan2(way.Z, way.X);
        var bearing = heading + (EscortBearings[index % EscortBearings.Length] * Math.PI / 180);
        var spot = new Vector3Dto(carrier.X + (EscortMetres * Math.Cos(bearing)), carrier.Y, carrier.Z + (EscortMetres * Math.Sin(bearing)));
        var off = Flat(spot, stand);
        if (off >= StandClearMetres) return spot;
        var outward = off < .01 ? bearing : Math.Atan2(spot.Z - stand.Z, spot.X - stand.X);
        return new(stand.X + (StandClearMetres * Math.Cos(outward)), spot.Y, stand.Z + (StandClearMetres * Math.Sin(outward)));
    }

    /// <summary><paramref name="view"/>'s hunting point now: one of the map's busy ways or heights, its own, changing every <see cref="HuntSeconds"/>.</summary>
    private static Vector3Dto HuntPoint(BotObservation view, BotAnnotation[] points, double now)
    {
        var away = points.Where(p => Flat(p.Position, view.Position) > HuntArrivedMetres).ToArray();
        var choices = away.Length > 0 ? away : points;
        var seed = 17u;
        foreach (var c in view.Id) seed = (seed * 31) + c;
        return choices[(int)((seed + (uint)Math.Max(0, Math.Floor(now / HuntSeconds))) % (uint)choices.Length)].Position;
    }

    private static double Flat(Vector3Dto a, Vector3Dto b) => Math.Sqrt(((a.X - b.X) * (a.X - b.X)) + ((a.Z - b.Z) * (a.Z - b.Z)));
}
