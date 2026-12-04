namespace Arena.Server.Battles;

/// <summary>
/// One member's tank as <see cref="TankOverlapMonitor.Observe"/> is handed it: its stored pose built into its box, the life
/// that pose belongs to, how old the pose is and whether the tank is ACTIVE. Only active tanks with a fresh pose are judged.
/// </summary>
public sealed record OverlapEntry(string PlayerId, int Incarnation, TankFootprint Footprint, TimeSpan PoseAge, bool Active)
{
    /// <summary>Whether <see cref="TankOverlapMonitor.Observe"/> judges this tank at all.</summary>
    public bool Judged => Active && PoseAge.TotalMilliseconds <= TankOverlapMonitor.MaxPoseAgeMs;
}

/// <summary>
/// <c>battle.tank.separate</c> for <paramref name="ReceiverId"/>: move along (<paramref name="NormalX"/>, 0,
/// <paramref name="NormalZ"/>) — from <paramref name="OtherId"/>'s tank toward the receiver's — out of an overlap of
/// <paramref name="Depth"/> metres, for the receiver's life <paramref name="ReceiverIncarnation"/>.
/// </summary>
public sealed record SeparationHint(string ReceiverId, string OtherId, double NormalX, double NormalZ, double Depth, int ReceiverIncarnation);

/// <summary>A pair whose stored poses have overlapped for <see cref="TankOverlapMonitor.LogPersistMs"/>: logged once, as a validation trace.</summary>
public sealed record PersistentOverlap(string BattleId, string FirstId, string SecondId, double Depth, TimeSpan Duration);

/// <summary>What one <see cref="TankOverlapMonitor.Observe"/> produced.</summary>
public sealed record OverlapObservation(IReadOnlyList<SeparationHint> Hints, IReadOnlyList<PersistentOverlap> Persistent)
{
    public static readonly OverlapObservation Empty = new([], []);
}

/// <summary>
/// The server's overlap monitor (docs/PROTOCOL.md "battle.tank.separate"; docs/PHYSICS_SPEC.md "Tank-versus-tank contact"):
/// it watches the stored, client-authoritative poses of every pair of ACTIVE tanks in a battle and, when two of them stay
/// embedded, asks both owners to separate. It is a HINT and nothing more: it never moves a tank, never rewrites a stored
/// pose and never refuses one — the server has no map geometry to judge a correction against, and each owner's own contact
/// pass (PlayerTank._resolve_tank_contacts) already resolves every contact it can see. What it catches is the pair the two
/// owners' views disagree about for long: an interruption, a client that stalled, a pose that arrived out of the relay late.
/// <para>
/// ASSUMPTION, all of it: the reference server stores whatever pose it is given and has no tank-versus-tank logic at all
/// (BattlefieldPlayerController.java:308-349 <c>parseAndMove</c>). Every constant below is this port's own.
/// </para>
/// <para>
/// One instance for the whole server; all state is behind a private lock. Durations are measured on the
/// <see cref="TimeProvider"/>'s monotonic clock so a test drives them deterministically.
/// </para>
/// </summary>
public sealed class TankOverlapMonitor
{
    /// <summary>
    /// ASSUMPTION. A pair shallower than this is left to the owners' own passes (5 cm is the contact's allowed overlap).
    /// The boxes are <see cref="HullGeometry"/>'s, which give every dictator M3's length (6.578 m) where the client measures
    /// M0 at 6.44 m (docs/TANK_MODELS.md §3): a dictator touching another tank nose or tail first reads up to 0.069 m
    /// deeper here per dictator end than on the clients, 0.138 m for two dictators nose to tail — still under this
    /// threshold with the clients' own settled overlap (≤ 0.10 m) on top.
    /// </summary>
    public const double HintMinDepthMetres = 0.25;

    /// <summary>
    /// A pair is hinted only while the normal of its least overlap (<see cref="TankOverlap.Penetration"/>, RSC's 3D test) is
    /// closer to horizontal than to vertical: <c>|n.y|</c> below cos 60° — the same 0.5 the client's map probe of a contact
    /// is gated on (PlayerTank._sideways; docs/RSC_PORT_SPEC.md §6.2 R4). A pair overlapping along the vertical is a stack
    /// — a tank lying on, or riding on, another — which each owner's own pass separates along the vertical, and a hint
    /// (which the client only ever carries out sideways) would shove the rider off its carrier (§6.2 R5). ASSUMPTION.
    /// </summary>
    public const double HintMaxNormalUp = 0.5;

    /// <summary>ASSUMPTION. How long a pair must stay that deep before the first hint: several round trips of the owners' passes.</summary>
    public const int PersistMs = 1000;

    /// <summary>ASSUMPTION. At most one hint per pair this often while the overlap lasts.</summary>
    public const int HintIntervalMs = 250;

    /// <summary>ASSUMPTION. A stored pose older than this is not judged — the stale-pose bound mines and supplies use (PROTOCOL.md).</summary>
    public const int MaxPoseAgeMs = 2500;

    /// <summary>ASSUMPTION. A pair embedded this long is logged once as a warning, the validation trace of a disagreement that does not heal.</summary>
    public const int LogPersistMs = 5000;

    private readonly object _gate = new();
    private readonly Dictionary<(string BattleId, string First, string Second), PairState> _pairs = new();
    private readonly List<(string BattleId, string First, string Second)> _gone = [];
    private readonly HashSet<(string BattleId, string First, string Second)> _seen = [];
    private readonly TimeProvider _time;

    public TankOverlapMonitor(TimeProvider? timeProvider = null)
    {
        _time = timeProvider ?? TimeProvider.System;
    }

    /// <summary>Number of pairs being watched (tests).</summary>
    public int Count
    {
        get
        {
            lock (_gate)
            {
                return _pairs.Count;
            }
        }
    }

    /// <summary>Number of pairs of <paramref name="battleId"/> being watched (tests).</summary>
    public int CountOf(string battleId)
    {
        lock (_gate)
        {
            var count = 0;
            foreach (var key in _pairs.Keys)
            {
                if (string.Equals(key.BattleId, battleId, StringComparison.Ordinal)) count++;
            }

            return count;
        }
    }

    /// <summary>
    /// One pass over <paramref name="battleId"/>'s tanks (<paramref name="entries"/>, of which only the ACTIVE ones with a
    /// pose at most <see cref="MaxPoseAgeMs"/> old are judged — the only tanks that collide, as on the client, and poses
    /// recent enough to mean something): every pair overlapping by at least <see cref="HintMinDepthMetres"/> is watched from
    /// the first time it is seen (again from a respawn of either tank); once it has lasted <see cref="PersistMs"/> both
    /// owners get a hint, then again every <see cref="HintIntervalMs"/>. A pair that is apart, shallower, or not judged any
    /// more (a tank died, went phantom, fell silent or left) is forgotten.
    /// </summary>
    public OverlapObservation Observe(string battleId, IReadOnlyList<OverlapEntry> entries)
    {
        ArgumentNullException.ThrowIfNull(battleId);
        ArgumentNullException.ThrowIfNull(entries);
        List<SeparationHint>? hints = null;
        List<PersistentOverlap>? persistent = null;
        lock (_gate)
        {
            var now = _time.GetTimestamp();
            _seen.Clear();
            for (var i = 0; i < entries.Count; i++)
            {
                for (var j = i + 1; j < entries.Count; j++)
                {
                    var a = entries[i];
                    var b = entries[j];
                    if (!a.Judged || !b.Judged || string.Equals(a.PlayerId, b.PlayerId, StringComparison.Ordinal))
                    {
                        continue;
                    }

                    var penetration = TankOverlap.Penetration(a.Footprint, b.Footprint);
                    if (penetration is not { } hit || hit.Depth < HintMinDepthMetres || Math.Abs(hit.NormalY) >= HintMaxNormalUp)
                    {
                        continue;
                    }

                    // The pair in a fixed order, so a and b swapping places in the list is still the same pair.
                    var aFirst = string.CompareOrdinal(a.PlayerId, b.PlayerId) < 0;
                    var first = aFirst ? a : b;
                    var second = aFirst ? b : a;
                    // From second toward first, laid flat and made unit again (the hint is a sideways move; a near-horizontal
                    // normal may still lean a little).
                    var flat = Math.Sqrt((hit.NormalX * hit.NormalX) + (hit.NormalZ * hit.NormalZ));
                    var normalX = (aFirst ? hit.NormalX : -hit.NormalX) / flat;
                    var normalZ = (aFirst ? hit.NormalZ : -hit.NormalZ) / flat;
                    var key = (battleId, first.PlayerId, second.PlayerId);
                    _seen.Add(key);
                    if (!_pairs.TryGetValue(key, out var pair)
                        || pair.FirstIncarnation != first.Incarnation || pair.SecondIncarnation != second.Incarnation)
                    {
                        _pairs[key] = new PairState(now, first.Incarnation, second.Incarnation);
                        continue;
                    }

                    var lasted = _time.GetElapsedTime(pair.Since, now);
                    if (lasted.TotalMilliseconds < PersistMs)
                    {
                        continue;
                    }

                    if (!pair.Logged && lasted.TotalMilliseconds >= LogPersistMs)
                    {
                        pair.Logged = true;
                        (persistent ??= []).Add(new PersistentOverlap(battleId, first.PlayerId, second.PlayerId, hit.Depth, lasted));
                    }

                    if (pair.LastHint is { } last && _time.GetElapsedTime(last, now).TotalMilliseconds < HintIntervalMs)
                    {
                        continue;
                    }

                    pair.LastHint = now;
                    hints ??= [];
                    hints.Add(new SeparationHint(first.PlayerId, second.PlayerId, normalX, normalZ, hit.Depth, first.Incarnation));
                    hints.Add(new SeparationHint(second.PlayerId, first.PlayerId, -normalX, -normalZ, hit.Depth, second.Incarnation));
                }
            }

            // The pairs of this battle that were not overlapping (or not both judged) this pass.
            _gone.Clear();
            foreach (var key in _pairs.Keys)
            {
                if (string.Equals(key.BattleId, battleId, StringComparison.Ordinal) && !_seen.Contains(key))
                {
                    _gone.Add(key);
                }
            }

            foreach (var key in _gone)
            {
                _pairs.Remove(key);
            }
        }

        return hints is null && persistent is null
            ? OverlapObservation.Empty
            : new OverlapObservation(hints ?? [], persistent ?? []);
    }

    /// <summary>Forgets every pair <paramref name="playerId"/> is in: they left, disconnected, respawned or joined a battle.</summary>
    public void Forget(string playerId)
    {
        if (playerId is null)
        {
            return;
        }

        lock (_gate)
        {
            _gone.Clear();
            foreach (var key in _pairs.Keys)
            {
                if (string.Equals(key.First, playerId, StringComparison.Ordinal)
                    || string.Equals(key.Second, playerId, StringComparison.Ordinal))
                {
                    _gone.Add(key);
                }
            }

            foreach (var key in _gone)
            {
                _pairs.Remove(key);
            }
        }
    }

    /// <summary>Forgets every pair of <paramref name="battleId"/> (a round restart, a battle swept).</summary>
    public void ForgetBattle(string battleId)
    {
        if (battleId is null)
        {
            return;
        }

        lock (_gate)
        {
            _gone.Clear();
            foreach (var key in _pairs.Keys)
            {
                if (string.Equals(key.BattleId, battleId, StringComparison.Ordinal))
                {
                    _gone.Add(key);
                }
            }

            foreach (var key in _gone)
            {
                _pairs.Remove(key);
            }
        }
    }

    private sealed class PairState(long since, int firstIncarnation, int secondIncarnation)
    {
        public long Since { get; } = since;

        public int FirstIncarnation { get; } = firstIncarnation;

        public int SecondIncarnation { get; } = secondIncarnation;

        public long? LastHint { get; set; }

        public bool Logged { get; set; }
    }
}
