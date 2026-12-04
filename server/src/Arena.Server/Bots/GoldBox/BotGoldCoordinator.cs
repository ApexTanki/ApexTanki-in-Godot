using Arena.Contracts.Realtime;
using Arena.Server.Battles;

namespace Arena.Server.Bots;

/// <summary>
/// A bot the gold box may call on: where it is, whether its job lets it go (no flag carried or returned), alive, and the
/// gold crate its worker shows it (<paramref name="Gold"/>: the floor the crate lands on, as a player's client drops it).
/// </summary>
public sealed record BotGoldCandidate(string Id, Vector3Dto Position, bool Free, bool Active, BotPickup? Gold = null);

/// <summary>
/// A gold job for one bot: drive to <paramref name="Goal"/> as <paramref name="Role"/> — <c>stage</c> (wait outside the
/// footprint), <c>collect</c> (<paramref name="Collect"/>: go in and take the box) or <c>leave</c> (out of the old zone).
/// </summary>
public sealed record BotGoldOrder(string Role, Vector3Dto Goal, bool Collect, string BonusId);

/// <summary>
/// The gold box for one battle's bots (bot plan phase 13, review gap G1; owner decisions of 2026-10-01: the truce in the drop
/// zone only, a bot's take consumed with no credit). From the announcement it picks <see cref="BotTuning.GoldCollectors"/>
/// bots (two at most) by distance to the footprint with a ±20 % seeded jitter — never one carrying or returning a flag —
/// and parks them at staging spots outside the footprint, <see cref="SlotSpacingMetres"/> apart. Once the box has dropped
/// the first drives in; the second only when the first is gone (dead, or off on a flag) or the box is still there
/// <see cref="BotTuning.GoldLateSeconds"/> after it came within reach. A box still there
/// <see cref="BotTuning.GoldGiveUpSeconds"/> after that is given up (a roof, a hole), but its truce lasts until it is gone;
/// then every bot inside the zone drives out of it for <see cref="BotTuning.LeaveZoneSeconds"/>. Every other bot keeps
/// its own job. One box at a time: a second box announced meanwhile waits for the first to go (ASSUMPTION; only a player's
/// Gold Box supply can make two).
/// </summary>
public sealed class BotGoldCoordinator
{
    /// <summary>
    /// ASSUMPTION (AI tuning): staging spots on a ring this far outside the footprint; this far apart (plan phase 13); a
    /// leaving bot heads this far beyond the zone; the collectors' distance jitter (plan phase 13: ±20 %).
    /// </summary>
    private const double StagingMarginMetres = 4, SlotSpacingMetres = 6, LeaveMarginMetres = 10, JitterShare = .2;

    private readonly List<string> _collectors = [];
    private readonly Dictionary<string, BotGoldOrder> _orders = new(StringComparer.Ordinal);
    private readonly Dictionary<string, HashSet<string>> _aggressors = new(StringComparer.Ordinal);
    private readonly Dictionary<string, (double Until, Vector3Dto Goal)> _leaving = new(StringComparer.Ordinal);
    private string? _bonusId;
    private double? _droppedAt, _collectSince;
    private bool _gaveUp;

    /// <summary>The bots sent for the current box, the first one first.</summary>
    public IReadOnlyList<string> Collectors => _collectors;

    /// <summary>The current box's truce, or null with no box announced or falling.</summary>
    public BotTruceZone? Truce { get; private set; }

    /// <summary><paramref name="botId"/>'s gold job this tick, or null (it keeps its own).</summary>
    public BotGoldOrder? OrderFor(string botId) => _orders.GetValueOrDefault(botId);

    /// <summary>The players who hurt <paramref name="botId"/> since the current box was announced: the truce does not spare them.</summary>
    public IReadOnlyList<string> AggressorsOf(string botId) => _aggressors.TryGetValue(botId, out var set) ? [.. set] : [];

    /// <summary><paramref name="attackerId"/> (a player, never a bot) hurt <paramref name="botId"/>: a grudge only while a truce holds.</summary>
    public void Hurt(string botId, string attackerId)
    {
        if (Truce is null) return;
        if (!_aggressors.TryGetValue(botId, out var set)) _aggressors[botId] = set = new(StringComparer.Ordinal);
        set.Add(attackerId);
    }

    /// <summary>
    /// One tick: the battle's announced (<paramref name="pending"/>) and released (<paramref name="bonuses"/>, every kind) boxes
    /// and its bots; <paramref name="rng"/> is the battle's, so a seed repeats the same choice.
    /// </summary>
    public void Update(IReadOnlyList<GoldAnnouncedPayload> pending, IReadOnlyList<BonusSpawnedPayload> bonuses,
        IReadOnlyList<BotGoldCandidate> bots, double now, BotTuning tuning, Random rng)
    {
        _orders.Clear();
        var box = Find(pending, bonuses, _bonusId) ?? Find(pending, bonuses, null);
        if (_bonusId is not null && box?.Id != _bonusId) End(bots, now, tuning);
        foreach (var (id, leave) in _leaving.ToArray())
        {
            if (now >= leave.Until) _leaving.Remove(id);
            else _orders[id] = new("leave", leave.Goal, false, "");
        }
        if (box is null) return;
        if (_bonusId is null)
        {
            _bonusId = box.Id;
            Truce = new(box.Centre, Math.Clamp(tuning.TruceRadiusMetres, 0, 200));
        }
        if (_gaveUp) return;
        if (box.AgeSeconds is { } age) _droppedAt ??= now - age;
        if (_droppedAt is not null) _collectSince ??= now;
        // Where the crate lands, as the workers see it (the regions float: their bottom is no floor); within reach once it has
        // landed there (the server's own fall: GoldBoxService), and the collectors drive to it.
        var landing = box.Centre;
        foreach (var bot in bots) if (bot.Gold is { } seen && seen.Id == box.Id) { landing = seen.Position; break; }
        var reachableAt = _droppedAt + Math.Max(0, (box.Release.Y - GoldBoxService.CrateHalfSizeMetres - landing.Y)
            / GoldBoxService.FallSpeedMetresPerSecond);
        var goingIn = reachableAt is { } reach ? Math.Max(reach, _collectSince!.Value) : (double?)null;
        if (now >= goingIn + Math.Clamp(tuning.GoldGiveUpSeconds, 5, 300))
        {
            _gaveUp = true;
            _collectors.Clear();
            return;
        }
        Pick(bots, box, Math.Clamp(tuning.GoldCollectors, 0, 2), rng);
        var spots = Staging(bots, box);
        for (var i = 0; i < _collectors.Count; i++)
        {
            var collect = goingIn is not null && (i == 0 || now >= goingIn + Math.Clamp(tuning.GoldLateSeconds, 0, 30));
            _orders[_collectors[i]] = collect ? new("collect", landing, true, box.Id) : new("stage", spots[i], false, box.Id);
        }
    }

    /// <summary>Keeps the collectors that may still go and tops them up to <paramref name="wanted"/>, nearest first (jittered).</summary>
    private void Pick(IReadOnlyList<BotGoldCandidate> bots, Box box, int wanted, Random rng)
    {
        _collectors.RemoveAll(id => !bots.Any(b => b.Id == id && b.Free && b.Active));
        if (_collectors.Count >= wanted) return;
        var choices = new List<(double Score, string Id)>();
        foreach (var bot in bots)
            if (bot.Free && bot.Active && !_collectors.Contains(bot.Id))
                choices.Add((Flat(bot.Position, box.Centre) * (1 + (((rng.NextDouble() * 2) - 1) * JitterShare)), bot.Id));
        choices.Sort((a, b) => a.Score != b.Score ? a.Score.CompareTo(b.Score) : string.CompareOrdinal(a.Id, b.Id));
        foreach (var (_, id) in choices.Take(wanted - _collectors.Count)) _collectors.Add(id);
    }

    /// <summary>
    /// Each collector's staging spot: on a ring outside the footprint, on its own side of the box, the second turned round the
    /// ring until it stands <see cref="SlotSpacingMetres"/> from the first.
    /// </summary>
    private List<Vector3Dto> Staging(IReadOnlyList<BotGoldCandidate> bots, Box box)
    {
        var radius = Math.Max(box.HalfX, box.HalfZ) + StagingMarginMetres;
        var gap = 2 * Math.Asin(Math.Min(1, SlotSpacingMetres / (2 * radius))) * 1.05;
        var spots = new List<Vector3Dto>();
        double? first = null;
        foreach (var id in _collectors)
        {
            var at = bots.First(b => b.Id == id).Position;
            var angle = Math.Atan2(at.X - box.Centre.X, at.Z - box.Centre.Z);
            if (first is { } other)
            {
                var apart = Math.Atan2(Math.Sin(angle - other), Math.Cos(angle - other));
                if (Math.Abs(apart) < gap) angle = other + (apart >= 0 ? gap : -gap);
            }
            first ??= angle;
            spots.Add(new(box.Centre.X + (Math.Sin(angle) * radius), box.Centre.Y, box.Centre.Z + (Math.Cos(angle) * radius)));
        }
        return spots;
    }

    /// <summary>The box is gone: the truce ends, and every bot inside the zone heads out of it for a moment.</summary>
    private void End(IReadOnlyList<BotGoldCandidate> bots, double now, BotTuning tuning)
    {
        if (Truce is { } zone)
            foreach (var bot in bots)
            {
                if (!bot.Active || !zone.Holds(bot.Position)) continue;
                var (dx, dz) = (bot.Position.X - zone.Centre.X, bot.Position.Z - zone.Centre.Z);
                var length = Math.Sqrt((dx * dx) + (dz * dz));
                (dx, dz) = length > .01 ? (dx / length, dz / length) : (1, 0);
                var reach = zone.Radius + LeaveMarginMetres;
                _leaving[bot.Id] = (now + Math.Clamp(tuning.LeaveZoneSeconds, 0, 30),
                    new(zone.Centre.X + (dx * reach), bot.Position.Y, zone.Centre.Z + (dz * reach)));
            }
        (_bonusId, Truce, _droppedAt, _collectSince, _gaveUp) = (null, null, null, null, false);
        _collectors.Clear();
        _aggressors.Clear();
    }

    private static Box? Find(IReadOnlyList<GoldAnnouncedPayload> pending, IReadOnlyList<BonusSpawnedPayload> bonuses, string? id)
    {
        foreach (var bonus in bonuses)
            if (bonus.Kind == BonusKinds.Gold && (id is null || bonus.BonusId == id))
                return new(bonus.BonusId, bonus.RegionMin, bonus.RegionMax, bonus.Position, bonus.AgeMs / 1000.0);
        foreach (var gold in pending)
            if (id is null || gold.BonusId == id) return new(gold.BonusId, gold.RegionMin, gold.RegionMax, gold.Position, null);
        return null;
    }

    private static double Flat(Vector3Dto a, Vector3Dto b) => Math.Sqrt(((a.X - b.X) * (a.X - b.X)) + ((a.Z - b.Z) * (a.Z - b.Z)));

    /// <summary>A box: its region, release point and, once released, its age (null while only announced).</summary>
    private sealed record Box(string Id, Vector3Dto Min, Vector3Dto Max, Vector3Dto Release, double? AgeSeconds)
    {
        /// <summary>The middle of the region's footprint, on the region's floor.</summary>
        public Vector3Dto Centre { get; } = new((Min.X + Max.X) / 2, Math.Min(Min.Y, Max.Y), (Min.Z + Max.Z) / 2);
        public double HalfX => Math.Abs(Max.X - Min.X) / 2;
        public double HalfZ => Math.Abs(Max.Z - Min.Z) / 2;
    }
}
