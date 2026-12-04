using System.Collections.Immutable;
using System.Diagnostics.CodeAnalysis;
using Arena.Contracts.Realtime;

namespace Arena.Server.Battles;

/// <summary>What <see cref="TankStateService.TryStore(string, BattleTankStatePayload)"/> did with one <c>battle.tank.state</c>.</summary>
public enum TankStateVerdict
{
    /// <summary>Stored as the player's latest state, a token spent; the caller relays it now.</summary>
    Accepted,

    /// <summary>
    /// The player's token bucket was empty, but the state is newer than the stored one (or a <c>snap</c>): stored as the
    /// player's latest all the same — so neither the late-join snapshot nor the next relay is ever older than what the
    /// sender last sent — and held back from the relay until a token is available
    /// (<see cref="TankStateService.TakeDeferred"/>). Not relayed now.
    /// </summary>
    Deferred,

    /// <summary>The player's token bucket was empty and the state was not newer than the stored one. Dropped.</summary>
    RateLimited,

    /// <summary>A token was spent, but its <c>seq</c> did not exceed the stored one (a duplicate or a reordered packet). Dropped.</summary>
    Stale,
}

/// <summary>
/// The latest pose of every tank in every battle: one <see cref="BattleTankStatePayload"/> per player, tagged with the
/// battle it was sent in, so a joiner can be handed the whole picture (<c>battle.tank.states</c>) and a stale packet can
/// be told from a fresh one.
/// <para>
/// The pose is <b>client-authoritative</b>, as in the original: the owning client says where its tank is and the server
/// relays it with no simulation and no geometry to judge it against (BattlefieldPlayerController.java:308-349 stores
/// what it is given, BattlefieldModel.java:349-352 relays it). RSC's move handler stores and relays it to everyone but the
/// sender with no rate limit and no check but one, the map's kill zones (<c>K/commands/handlers/BattleHandler.kt:58-88</c>,
/// the kill zones <c>:71-74</c>); the death zones are disabled here (owner, 2026-10-16; kept by decision 4).
/// What this service adds is only what a relay needs to stay healthy: <see cref="TryCreate"/> and
/// <see cref="IsWithinBounds"/> refuse malformed and absurd values, and <see cref="TryStore(string, BattleTankStatePayload)"/>
/// applies a per-player token bucket and a sequence rule. There is deliberately <b>no liveness gate</b>: a dead tank keeps rolling on its owner's
/// screen and the corpse must keep moving on everyone else's, and the reference does not gate either (no state check in
/// <c>parseAndMove</c>). A respawn is carried by the message's own <c>incarnation</c> and <c>snap</c>, never by this
/// server's lazy respawn clock.
/// </para>
/// <para>
/// One instance for the whole server; all state is behind a private lock and every public member returns immutable
/// values, the discipline <see cref="CombatService"/> and <see cref="BattleService"/> use. The clock is a
/// <see cref="TimeProvider"/> so a test can drive the bucket deterministically.
/// </para>
/// </summary>
public sealed class TankStateService
{
    // ── limits ───────────────────────────────────────────────────────────────────
    // ASSUMPTION, every constant in this block: none of them is in the reference. The original relays with no validation
    // and no rate limit at all (BattlefieldPlayerController.java:308-349; RSC checks only its kill zones,
    // K/commands/handlers/BattleHandler.kt:71-74), and the map geometry that would let a server
    // check a position is not on this server. They exist so one malformed or hostile client cannot flood a battle or park
    // a tank at 1e300 m; each is generous by orders of magnitude over anything a real tank produces, and each is one
    // constant to change.

    /// <summary>ASSUMPTION. Token-bucket capacity: the burst one player may send before the rate applies.</summary>
    public const int BucketCapacity = 10;

    /// <summary>ASSUMPTION. Token-bucket refill, tokens per second. The client sends about 20 Hz (protocol.md §3), so this is 2.5x that.</summary>
    public const double BucketRefillPerSecond = 50.0;

    /// <summary>ASSUMPTION. Any position component beyond this many metres is refused. The largest shipped map is a few hundred metres across.</summary>
    public const double MaxPositionMetres = 10_000.0;

    /// <summary>ASSUMPTION. Any linear or angular velocity component beyond this (m/s, rad/s) is refused. A hull tops out around 10 m/s.</summary>
    public const double MaxVelocityComponent = 1_000.0;

    /// <summary>ASSUMPTION. The turret yaw is hull-relative and wrapped to −π..π by the client; anything past two full turns is not it.</summary>
    public const double MaxTurretYawRadians = 4.0 * Math.PI;

    /// <summary>ASSUMPTION. A turret turns at a few rad/s; anything beyond this is not a turret rate.</summary>
    public const double MaxTurretRate = 1_000.0;

    /// <summary>ASSUMPTION. A quaternion the client normalised is 1 in length² up to float noise; below this it is not an orientation.</summary>
    public const double MinQuaternionLengthSquared = 0.5;

    /// <summary>ASSUMPTION. The upper bound of the same check.</summary>
    public const double MaxQuaternionLengthSquared = 2.0;

    /// <summary>
    /// ASSUMPTION. Any component of a rider's position in its carrier's frame (<see cref="TankCarrierDto.Position"/>,
    /// docs/RSC_PORT_SPEC.md §6.2 R6) beyond this many metres is refused: <b>8</b>. A rider stands on its carrier with at least
    /// half of its grounded wheels, so its origin lies within half the carrier's length plus half its own of the carrier's —
    /// 6.22 m for the longest RSC hull on itself, mammoth (<c>docs/TANK_MODELS.md</c> §3) — and this leaves a quarter on top
    /// (it was 20 m, three hull lengths, until the review of 2026-10-03).
    /// </summary>
    public const double MaxCarrierOffsetMetres = 8.0;

    /// <summary>
    /// ASSUMPTION (A-24). How far a rider's world position may lie from the one its carrier frame gives on the server's own
    /// pose of the carrier before the frame is dropped from the relay (<see cref="WithCheckedCarrier"/>), metres: the bound a
    /// receiver applies to the same pair (<c>remote_tank.gd</c> <c>CARRIER_MAX_DEVIATION_M</c>) — the pose stream's snap distance, RSC's
    /// <c>rynivitoq = 500</c> cm (<c>AS/alternativa/tanks/models/tank/Bez.as:33</c>).
    /// </summary>
    public const double CarrierAgreementMetres = 5.0;

    /// <summary>ASSUMPTION (A-24). … plus this many seconds of the carrier's speed, as on the receiver (<c>CARRIER_DEVIATION_SECONDS</c>).</summary>
    public const double CarrierAgreementSeconds = 0.5;

    /// <summary>
    /// ASSUMPTION. A carrier's player id longer than this is not one: the ids this server issues are 36 characters, a
    /// player's GUID (<c>PlayerRepository</c>) and a bot's <c>bot:</c> + 32 hex digits (<c>WebSocketHub.Bots</c>).
    /// </summary>
    public const int MaxCarrierIdLength = 64;

    // ── the pose the server's own checks read (final fix pass, pose plausibility) ───────────────────────────────────
    // The gold box and crate pickups, the mine's placement and the flag / point contact are judged against a stored pose
    // (DECISIONS P5). Stored as sent, one teleporting pose was enough to pass all of them — the +1000-crystal gold reward
    // included. So every stored pose also moves a PLAUSIBLE position, which cannot travel faster than the two constants
    // below allow; the checks read that one (Latest, LatestWithAge, FreshSnapshot), while the relay and the joiner's
    // snapshot keep the pose exactly as sent (a client-authoritative stream, as in the reference). A respawn is the one free
    // jump: its baseline is the server's own spawn point (Respawned). The reference validates nothing here
    // (BattlefieldPlayerController.java:308-349); both constants are ASSUMPTIONS.

    /// <summary>
    /// ASSUMPTION (A-22, docs/RSC_PORT_SPEC.md §5.3, §8.2). How fast the plausible position may follow the reported one, m/s:
    /// 30. Re-derived from RSC: the fastest RSC hull is wasp M3 at 13 m/s (<c>H/wasp.json:186</c>), a nitro multiplies the
    /// speed by 1.3 (<c>K/battles/effect/NitroEffect.kt:13,29</c>) — 16.9 m/s — and the RSC client caps a tank's horizontal
    /// speed at that cap in the world frame and its vertical speed at 15 m/s (<c>AS/alternativa/physics/Body.as:21,383-386,394-399</c>),
    /// so a tank driving, falling or knocked back moves at most √(16.9² + 15²) ≈ 22.6 m/s; 30 keeps a third on top of that for
    /// what the contact solve adds after the clamp within a step (<c>AS/alternativa/physics/PhysicsScene.as:84-87</c>: the contact
    /// phase runs after the velocity integration) and for the jitter of the pose stream's own timestamps.
    /// </summary>
    public const double MaxPlausibleSpeed = 30.0;

    /// <summary>
    /// ASSUMPTION. The distance the plausible position may jump at once, metres (one second at <see cref="MaxPlausibleSpeed"/>):
    /// what a physics fling, a burst of poses after a network stall, or the 2 m respawn lift needs.
    /// </summary>
    public const double MaxPlausibleBurstMetres = 30.0;

    private readonly object _gate = new();
    private readonly Dictionary<string, Slot> _byPlayer = new(StringComparer.Ordinal);
    private readonly TimeProvider _timeProvider;

    public TankStateService(TimeProvider? timeProvider = null)
    {
        _timeProvider = timeProvider ?? TimeProvider.System;
    }

    /// <summary>Number of players that have a slot (a stored state and its bucket).</summary>
    public int Count
    {
        get
        {
            lock (_gate)
            {
                return _byPlayer.Count;
            }
        }
    }

    // ── validation ───────────────────────────────────────────────────────────────

    /// <summary>
    /// Step 1 of the contract: turns a decoded request into the payload the server stores and relays, or returns false
    /// for <c>invalid_payload</c>. False when any member is missing, any number is not finite, <c>throttle</c> or
    /// <c>steer</c> is not −1, 0 or 1, or the quaternion's length² lies outside
    /// [<see cref="MinQuaternionLengthSquared"/>, <see cref="MaxQuaternionLengthSquared"/>]. Nothing is re-quantised or
    /// rewritten: the values that come out are the values that went in, and <paramref name="playerId"/> is the
    /// connection's, never something the message claimed.
    /// <para>
    /// The optional <c>carrier</c> (<see cref="TankCarrierDto"/>, docs/RSC_PORT_SPEC.md §6.2 R6) is judged by the same
    /// rule when it is present — a blank player id, a missing or null member, a non-finite number or a quaternion that is
    /// not roughly unit length is false — and passed on untouched; absent, the state is the one of every earlier client.
    /// </para>
    /// </summary>
    public static bool TryCreate(string playerId, BattleTankStateRequest? request, [NotNullWhen(true)] out BattleTankStatePayload? state)
    {
        state = null;
        if (request is not
            {
                Seq: int seq,
                Incarnation: int incarnation,
                Snap: bool snap,
                SentMs: int sentMs,
                Position: { } position,
                Rotation: { } rotation,
                LinearVelocity: { } linearVelocity,
                AngularVelocity: { } angularVelocity,
                TurretYaw: double turretYaw,
                TurretRate: double turretRate,
                Throttle: int throttle,
                Steer: int steer,
            })
        {
            return false;
        }

        if (!IsFinite(position) || !IsFinite(linearVelocity) || !IsFinite(angularVelocity)
            || !double.IsFinite(rotation.X) || !double.IsFinite(rotation.Y)
            || !double.IsFinite(rotation.Z) || !double.IsFinite(rotation.W)
            || !double.IsFinite(turretYaw) || !double.IsFinite(turretRate)
            || throttle is < -1 or > 1
            || steer is < -1 or > 1)
        {
            return false;
        }

        if (!IsRotation(rotation))
        {
            return false;
        }

        if (request.Carrier is { } carrier && !IsWellFormed(carrier))
        {
            return false;
        }

        state = new BattleTankStatePayload(
            playerId, seq, incarnation, snap, sentMs, position, rotation, linearVelocity, angularVelocity,
            turretYaw, turretRate, throttle, steer, request.Carrier);
        return true;
    }

    /// <summary>
    /// The <c>carrier</c> of a state (docs/RSC_PORT_SPEC.md §6.2 R6) as <see cref="TryCreate"/> accepts it: a player id that
    /// is not blank, and every vector and the quaternion present, finite and — the quaternion — roughly unit length. A member
    /// that is absent from the JSON never gets here (<see cref="System.Text.Json.Serialization.JsonRequiredAttribute"/>
    /// fails the decode); one that is an explicit <c>null</c> does, and is refused here.
    /// </summary>
    private static bool IsWellFormed(TankCarrierDto carrier)
        => !string.IsNullOrWhiteSpace(carrier.PlayerId)
           && carrier.Position is { } position && IsFinite(position)
           && carrier.Rotation is { } rotation
           && double.IsFinite(rotation.X) && double.IsFinite(rotation.Y) && double.IsFinite(rotation.Z) && double.IsFinite(rotation.W)
           && IsRotation(rotation)
           && carrier.LinearVelocity is { } linearVelocity && IsFinite(linearVelocity)
           && carrier.AngularVelocity is { } angularVelocity && IsFinite(angularVelocity);

    /// <summary>True when <paramref name="rotation"/>'s length² lies inside [<see cref="MinQuaternionLengthSquared"/>, <see cref="MaxQuaternionLengthSquared"/>].</summary>
    private static bool IsRotation(QuaternionDto rotation)
    {
        var lengthSquared = (rotation.X * rotation.X) + (rotation.Y * rotation.Y) + (rotation.Z * rotation.Z) + (rotation.W * rotation.W);
        return lengthSquared is >= MinQuaternionLengthSquared and <= MaxQuaternionLengthSquared;
    }

    /// <summary>
    /// Step 2 of the contract: false for a well-formed state whose values are out of range, which the hub drops
    /// <em>silently</em> — an error frame per refused sample at 20 Hz would be a toast per sample. A negative
    /// <c>seq</c> or <c>incarnation</c>, any position component beyond <see cref="MaxPositionMetres"/>, any velocity
    /// component beyond <see cref="MaxVelocityComponent"/>, a turret yaw beyond <see cref="MaxTurretYawRadians"/> or a
    /// turret rate beyond <see cref="MaxTurretRate"/>. <c>sentMs</c> is deliberately not checked: receivers use it only
    /// to align clocks and the server never trusts it. A <c>carrier</c> (docs/RSC_PORT_SPEC.md §6.2 R6), when the state
    /// has one, must name another player than the sender by an id of at most <see cref="MaxCarrierIdLength"/> characters,
    /// with every component of its position within <see cref="MaxCarrierOffsetMetres"/> and of its two velocities within
    /// <see cref="MaxVelocityComponent"/>.
    /// </summary>
    public static bool IsWithinBounds(BattleTankStatePayload state)
    {
        ArgumentNullException.ThrowIfNull(state);
        return state.Seq >= 0
               && state.Incarnation >= 0
               && Within(state.Position, MaxPositionMetres)
               && Within(state.LinearVelocity, MaxVelocityComponent)
               && Within(state.AngularVelocity, MaxVelocityComponent)
               && Math.Abs(state.TurretYaw) <= MaxTurretYawRadians
               && Math.Abs(state.TurretRate) <= MaxTurretRate
               && (state.Carrier is not { } carrier
                   || (carrier.PlayerId.Length <= MaxCarrierIdLength
                       && !string.Equals(carrier.PlayerId, state.PlayerId, StringComparison.Ordinal)
                       && Within(carrier.Position, MaxCarrierOffsetMetres)
                       && Within(carrier.LinearVelocity, MaxVelocityComponent)
                       && Within(carrier.AngularVelocity, MaxVelocityComponent)));
    }

    /// <summary>
    /// ASSUMPTION (A-24, docs/RSC_PORT_SPEC.md §6.2 R6; review of 2026-10-03). <paramref name="state"/> as it is stored and
    /// relayed: unchanged, or WITHOUT its <c>carrier</c> when the carrier frame does not agree with what the server itself holds.
    /// The frame is kept only when the named carrier has a stored pose in this battle — the one its own client sent, which is
    /// the one the receivers draw the carrier by — and the rider's position rebuilt through it — the carrier's position +
    /// its rotation × the relative position (<see cref="HullGeometry.ToWorld"/>) — lies within <see cref="CarrierAgreementMetres"/>
    /// plus <see cref="CarrierAgreementSeconds"/> of the carrier's speed of the rider's own reported position. The world pose is
    /// never touched: a receiver given no carrier draws the tank by it, which is also what every check of the server reads —
    /// so a made-up carrier (a fast tank on the other side of the map) can no longer move where the others draw a tank away
    /// from where the server takes it to be. An honest rider's frame was computed against the carrier as its own client drew
    /// it, a path latency and <c>RENDER_DELAY_MS</c> old, which is what the speed term covers.
    /// </summary>
    public BattleTankStatePayload WithCheckedCarrier(string battleId, BattleTankStatePayload state)
    {
        ArgumentNullException.ThrowIfNull(state);
        if (state.Carrier is not { } carrier)
        {
            return state;
        }

        BattleTankStatePayload? stored;
        lock (_gate)
        {
            stored = _byPlayer.TryGetValue(carrier.PlayerId, out var slot) && slot.BattleId == battleId ? slot.State : null;
        }

        if (stored is { } carrierPose)
        {
            var rebuilt = HullGeometry.ToWorld(carrierPose.Position, carrierPose.Rotation, carrier.Position);
            var dx = rebuilt.X - state.Position.X;
            var dy = rebuilt.Y - state.Position.Y;
            var dz = rebuilt.Z - state.Position.Z;
            var v = carrierPose.LinearVelocity;
            var speed = Math.Min(Math.Sqrt((v.X * v.X) + (v.Y * v.Y) + (v.Z * v.Z)), MaxPlausibleSpeed);
            var allowed = CarrierAgreementMetres + (speed * CarrierAgreementSeconds);
            if ((dx * dx) + (dy * dy) + (dz * dz) <= allowed * allowed)
            {
                return state;
            }
        }

        return state with { Carrier = null };
    }

    // ── storage ──────────────────────────────────────────────────────────────────

    /// <summary><see cref="TryStore(string, BattleTankStatePayload, out TimeSpan?)"/> for a caller that relays nothing later (the unit tests).</summary>
    public TankStateVerdict TryStore(string battleId, BattleTankStatePayload state) => TryStore(battleId, state, out _);

    /// <summary>
    /// Steps 4, 5 and 7 of the contract. A message is <em>newer</em> when nothing is stored for this player in this
    /// battle, or it is a <c>snap</c>, or its <c>seq</c> is greater than the stored one; a <c>snap</c> re-baselines the
    /// stored <c>seq</c> because it replaces the stored state, whatever its number (a respawn restarts the counter).
    /// <list type="bullet">
    /// <item>A token in the bucket: it is spent, and a newer message is stored and <see cref="TankStateVerdict.Accepted"/>
    /// (relay it now), anything else is <see cref="TankStateVerdict.Stale"/>. The bucket comes first, so a client
    /// replaying old <c>seq</c>s drains its own bucket.</item>
    /// <item>No token: a newer message is still stored as the latest and <see cref="TankStateVerdict.Deferred"/>, anything
    /// else is <see cref="TankStateVerdict.RateLimited"/>. The bucket thins the <em>relay</em>, never the store: after a
    /// network stall hands the server a pile of states at once, the newest — where the tank came to rest — is the one
    /// kept, and it goes out as soon as a token is back (<paramref name="flushAfter"/>, <see cref="TakeDeferred"/>).
    /// The sender counted it as sent and will not send it again, so dropping the newest would leave every peer and every
    /// late joiner on an older pose until the 2 s keepalive.</item>
    /// </list>
    /// A <c>snap</c> spends a token like any other message; it does <b>not</b> bypass the bucket, or one client marking
    /// every frame a teleport would buy an unlimited relay, and every snap makes each receiver drop its buffer and
    /// re-place the tank. It is never lost either: a snap is always newer, so on an empty bucket it is stored and
    /// deferred, and relayed within one refill interval unless a newer state (carrying the new <c>incarnation</c>, on
    /// which receivers snap as well) is relayed first.
    /// <para>
    /// A stored state tagged with another battle counts as nothing stored (and its bucket is replaced): a player who
    /// changed battles without <see cref="Forget"/> having run starts from a fresh baseline instead of being judged
    /// against a battle they have left.
    /// </para>
    /// </summary>
    /// <param name="flushAfter">
    /// Set only with <see cref="TankStateVerdict.Deferred"/>, and only when no flush is already pending for this player:
    /// the time until the bucket holds a token again, after which the caller calls <see cref="TakeDeferred"/>. Null means
    /// "nothing to schedule" — either nothing was deferred, or a flush already scheduled will pick this state up.
    /// </param>
    public TankStateVerdict TryStore(string battleId, BattleTankStatePayload state, out TimeSpan? flushAfter)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        ArgumentNullException.ThrowIfNull(state);
        flushAfter = null;

        lock (_gate)
        {
            var now = _timeProvider.GetTimestamp();
            if (!_byPlayer.TryGetValue(state.PlayerId, out var slot) || !string.Equals(slot.BattleId, battleId, StringComparison.Ordinal))
            {
                slot = new Slot(battleId, now);
                _byPlayer[state.PlayerId] = slot;
            }
            else
            {
                Refill(slot, now);
            }

            var newer = state.Snap || slot.State is not { } stored || state.Seq > stored.Seq;
            if (slot.Tokens < 1.0)
            {
                if (!newer)
                {
                    return TankStateVerdict.RateLimited;
                }

                slot.State = state;
                slot.ReceivedAt = now;
                Trust(slot, state, now);
                slot.HasDeferred = true;
                if (!slot.FlushScheduled)
                {
                    slot.FlushScheduled = true;
                    flushAfter = TimeUntilOneToken(slot);
                }

                return TankStateVerdict.Deferred;
            }

            slot.Tokens -= 1.0;
            if (!newer)
            {
                return TankStateVerdict.Stale;
            }

            slot.State = state;
            slot.ReceivedAt = now;
            Trust(slot, state, now);
            slot.HasDeferred = false; // this one supersedes whatever was waiting, and it is relayed now
            return TankStateVerdict.Accepted;
        }
    }

    /// <summary>
    /// The flush of a <see cref="TankStateVerdict.Deferred"/> state, which the caller runs once the delay
    /// <see cref="TryStore(string, BattleTankStatePayload, out TimeSpan?)"/> handed it has passed. Returns the player's
    /// stored latest state for the caller to relay — spending a token for it, so a flush is rate-limited like any other
    /// relay — when one is still waiting. Returns null when there is nothing to relay: a newer state was accepted and
    /// relayed meanwhile, or the player left, or moved to another battle (<paramref name="battleId"/> is the battle the
    /// flush was scheduled in). <paramref name="retryAfter"/> is set only when a state is waiting but the bucket is not
    /// yet back to a token; the caller then calls again after it.
    /// </summary>
    public BattleTankStatePayload? TakeDeferred(string battleId, string playerId, out TimeSpan? retryAfter)
    {
        retryAfter = null;
        if (battleId is null || playerId is null)
        {
            return null;
        }

        lock (_gate)
        {
            if (!_byPlayer.TryGetValue(playerId, out var slot) || !string.Equals(slot.BattleId, battleId, StringComparison.Ordinal))
            {
                return null;
            }

            if (!slot.HasDeferred || slot.State is not { } state)
            {
                slot.FlushScheduled = false;
                return null;
            }

            Refill(slot, _timeProvider.GetTimestamp());
            if (slot.Tokens < 1.0)
            {
                retryAfter = TimeUntilOneToken(slot);
                return null;
            }

            slot.Tokens -= 1.0;
            slot.HasDeferred = false;
            slot.FlushScheduled = false;
            return state;
        }
    }

    /// <summary>
    /// The latest stored state of every player in <paramref name="battleId"/> except <paramref name="exceptPlayerId"/>,
    /// ordered by player id so the answer is deterministic. What <c>battle.tank.states</c> carries to a joiner. Empty
    /// when nobody else has sent one.
    /// </summary>
    /// <param name="members">
    /// When given, only these players' states: the battle's roster at the moment of asking. A state stored by a message
    /// that was already being handled while its sender left (or was replaced by a newer connection) outlives the
    /// <see cref="Forget"/> that ran for the leaving; filtering on the roster keeps it from being handed to a joiner as a
    /// tank nobody drives.
    /// </param>
    public ImmutableArray<BattleTankStatePayload> Snapshot(string battleId, string exceptPlayerId, IEnumerable<string>? members = null)
    {
        var onRoster = members is null ? null : new HashSet<string>(members, StringComparer.Ordinal);
        lock (_gate)
        {
            var states = ImmutableArray.CreateBuilder<BattleTankStatePayload>();
            foreach (var (playerId, slot) in _byPlayer)
            {
                if (slot.State is { } state
                    && string.Equals(slot.BattleId, battleId, StringComparison.Ordinal)
                    && !string.Equals(playerId, exceptPlayerId, StringComparison.Ordinal)
                    && (onRoster is null || onRoster.Contains(playerId)))
                {
                    states.Add(state);
                }
            }

            states.Sort((left, right) => string.CompareOrdinal(left.PlayerId, right.PlayerId));
            return states.ToImmutable();
        }
    }

    /// <summary>
    /// Drops one player's stored state and bucket: they left the battle, disconnected, or joined (any) battle and so
    /// start from a fresh baseline. Returns whether there was anything to drop.
    /// </summary>
    /// <remarks>
    /// Final fix pass (pose plausibility): the latest pose with its PLAUSIBLE position (<see cref="MaxPlausibleSpeed"/>) —
    /// what the flag drop and the objectives read. Null when the player's latest pose is from before the life the server
    /// last spawned (<see cref="Respawned"/>) and no pose of that life has arrived yet.
    /// </remarks>
    public BattleTankStatePayload? Latest(string battleId, string playerId)
    {
        lock (_gate)
            return _byPlayer.TryGetValue(playerId, out var slot) && slot.BattleId == battleId
                ? PlausibleNow(slot, _timeProvider.GetTimestamp())
                : null;
    }

    /// <summary>
    /// goldbox port: the player's latest stored pose in <paramref name="battleId"/> and how long ago it arrived, or null
    /// when there is none — what a gold box pickup is checked against (<see cref="GoldBoxService.TryTake"/>). Final fix pass
    /// (pose plausibility): with its PLAUSIBLE position (<see cref="Latest"/>).
    /// </summary>
    public (BattleTankStatePayload State, TimeSpan Age)? LatestWithAge(string battleId, string playerId)
    {
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var slot) || slot.BattleId != battleId)
                return null;
            var now = _timeProvider.GetTimestamp();
            if (PlausibleNow(slot, now) is not { } plausible)
                return null;
            return (plausible, _timeProvider.GetElapsedTime(slot.ReceivedAt, now));
        }
    }

    /// <summary>
    /// Final fix pass (pose plausibility): the server has just put <paramref name="playerId"/>'s tank on the field of
    /// <paramref name="battleId"/> as life <paramref name="incarnation"/> at <paramref name="spawnPosition"/>
    /// (<c>battle.respawned</c>): the stored pose goes — a later joiner is never handed the previous life, as
    /// <see cref="Forget"/> did here before — and the spawn point becomes the plausible position, the one free jump a tank
    /// gets. Poses of an earlier life (still in flight) are relayed and stored as before but move nothing the checks read. A
    /// spawn with no point (a map the server has no spawn points for) leaves the first pose of the new life to set it
    /// (ASSUMPTION: nothing to check it against).
    /// </summary>
    public void Respawned(string battleId, string playerId, int incarnation, Vector3Dto? spawnPosition)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        ArgumentException.ThrowIfNullOrWhiteSpace(playerId);
        lock (_gate)
        {
            var now = _timeProvider.GetTimestamp();
            _byPlayer[playerId] = new Slot(battleId, now) { TrustedPosition = spawnPosition, TrustFromIncarnation = incarnation };
        }
    }

    /// <summary>
    /// Final fix pass (pose plausibility): <see cref="Forget"/> for a team switch inside <paramref name="battleId"/>, where the
    /// tank keeps its life: the stored pose and the relay's baseline go (the client restarts its <c>seq</c>), the plausible
    /// position stays — otherwise a switch would hand the next pose a free jump. Anything else is a plain <see cref="Forget"/>.
    /// </summary>
    public void ForgetKeepingPlausible(string battleId, string playerId)
    {
        lock (_gate)
        {
            if (playerId is null || !_byPlayer.TryGetValue(playerId, out var slot) || slot.BattleId != battleId)
            {
                if (playerId is not null) _byPlayer.Remove(playerId);
                return;
            }

            var now = _timeProvider.GetTimestamp();
            Advance(slot, now);
            _byPlayer[playerId] = new Slot(battleId, now)
            {
                TrustedPosition = slot.TrustedPosition,
                TrustFromIncarnation = slot.TrustFromIncarnation,
                DistanceBudget = slot.DistanceBudget,
                BudgetAt = slot.BudgetAt,
            };
        }
    }

    /// <summary>
    /// The latest stored state of each of <paramref name="members"/> in <paramref name="battleId"/> that arrived at most 5 s
    /// ago, in the order of <paramref name="members"/> — a roster, so each player once. Looks each member up (perf pass S1:
    /// it scanned every stored player of every battle, with a set and LINQ, once per CTF / CP battle every 100 ms).
    /// </summary>
    public BattleTankStatePayload[] FreshSnapshot(string battleId, IEnumerable<string> members)
    {
        List<BattleTankStatePayload>? fresh = null;
        lock (_gate)
        {
            var now = _timeProvider.GetTimestamp();
            foreach (var playerId in members)
            {
                // Final fix pass (pose plausibility): the pose with its plausible position — the flag and point checks read it.
                if (playerId is not null && _byPlayer.TryGetValue(playerId, out var slot) && slot.BattleId == battleId
                    && slot.State is not null
                    && _timeProvider.GetElapsedTime(slot.ReceivedAt, now).TotalSeconds <= 5
                    && PlausibleNow(slot, now) is { } state)
                {
                    (fresh ??= []).Add(state);
                }
            }
        }

        return fresh?.ToArray() ?? [];
    }

    public bool Forget(string playerId)
    {
        lock (_gate)
        {
            return playerId is not null && _byPlayer.Remove(playerId);
        }
    }

    /// <summary>Drops every stored state of a battle (it was swept). Returns how many players that was.</summary>
    public int ForgetBattle(string battleId)
    {
        lock (_gate)
        {
            var doomed = _byPlayer
                .Where(pair => string.Equals(pair.Value.BattleId, battleId, StringComparison.Ordinal))
                .Select(pair => pair.Key)
                .ToArray();
            foreach (var playerId in doomed)
            {
                _byPlayer.Remove(playerId);
            }

            return doomed.Length;
        }
    }

    private static bool IsFinite(Vector3Dto vector)
        => double.IsFinite(vector.X) && double.IsFinite(vector.Y) && double.IsFinite(vector.Z);

    private static bool Within(Vector3Dto vector, double limit)
        => Math.Abs(vector.X) <= limit && Math.Abs(vector.Y) <= limit && Math.Abs(vector.Z) <= limit;

    /// <summary>
    /// Final fix pass (pose plausibility): a stored <paramref name="state"/> becomes the target the slot's plausible position
    /// chases (<see cref="Advance"/>). With no baseline yet (a stay's first pose, a spawn with no point) the pose sets it. A
    /// pose of an earlier life than the one the server last spawned moves nothing (<see cref="Respawned"/>). Caller holds the
    /// gate.
    /// </summary>
    private void Trust(Slot slot, BattleTankStatePayload state, long now)
    {
        if (state.Incarnation < slot.TrustFromIncarnation)
        {
            return;
        }

        Advance(slot, now); // the time up to now counts toward the previous target
        slot.LifeState = state;
        slot.TrustedPosition ??= state.Position;
        Advance(slot, now); // then the unspent burst toward this one
    }

    /// <summary>
    /// Final fix pass (pose plausibility): moves the plausible position toward the latest pose of the life
    /// (<see cref="Slot.LifeState"/>) by what the time since the last move allows at <see cref="MaxPlausibleSpeed"/>, plus the
    /// unspent burst; what is left once it is there is kept as burst, up to <see cref="MaxPlausibleBurstMetres"/>. So a tank
    /// at rest may jump that far at once, and a tank farther away than that is read moving toward where it says it is at
    /// that speed — between its poses too (a resting tank sends one every 2 s), which is why every read advances it. A
    /// teleport thus costs its sender the time the jump would have taken at that speed; an honest tank never meets the
    /// bound. Caller holds the gate.
    /// </summary>
    private void Advance(Slot slot, long now)
    {
        var elapsed = Math.Max(0.0, _timeProvider.GetElapsedTime(slot.BudgetAt, now).TotalSeconds);
        slot.BudgetAt = now;
        var reach = slot.DistanceBudget + (elapsed * MaxPlausibleSpeed);
        if (slot.LifeState is not { } target || slot.TrustedPosition is not { } from)
        {
            slot.DistanceBudget = Math.Min(MaxPlausibleBurstMetres, reach);
            return;
        }

        var to = target.Position;
        var dx = to.X - from.X;
        var dy = to.Y - from.Y;
        var dz = to.Z - from.Z;
        var distance = Math.Sqrt((dx * dx) + (dy * dy) + (dz * dz));
        if (distance <= reach)
        {
            slot.TrustedPosition = to;
            slot.DistanceBudget = Math.Min(MaxPlausibleBurstMetres, reach - distance);
            return;
        }

        var along = reach / distance;
        slot.TrustedPosition = new Vector3Dto(from.X + (dx * along), from.Y + (dy * along), from.Z + (dz * along));
        slot.DistanceBudget = 0.0;
    }

    /// <summary>
    /// Final fix pass (pose plausibility): the latest pose of the life with its plausible position, advanced to now — what the
    /// server's checks read — or null when no pose of the life the server last spawned has arrived. Caller holds the gate.
    /// </summary>
    private BattleTankStatePayload? PlausibleNow(Slot slot, long now)
    {
        if (slot.State is null || slot.LifeState is not { } life || slot.TrustedPosition is null)
        {
            return null;
        }

        Advance(slot, now);
        var at = slot.TrustedPosition!;
        return ReferenceEquals(at, life.Position) ? life : life with { Position = at };
    }

    private void Refill(Slot slot, long now)
    {
        var elapsed = _timeProvider.GetElapsedTime(slot.RefilledAt, now).TotalSeconds;
        slot.Tokens = Math.Min(BucketCapacity, slot.Tokens + (Math.Max(0.0, elapsed) * BucketRefillPerSecond));
        slot.RefilledAt = now;
    }

    /// <summary>
    /// How long until the bucket holds one whole token again: at most one refill interval (20 ms at 50 / s), and never
    /// less than a millisecond, so a token short by a rounding error cannot make the caller's flush spin.
    /// </summary>
    private static TimeSpan TimeUntilOneToken(Slot slot)
        => TimeSpan.FromSeconds(Math.Max(0.001, (1.0 - slot.Tokens) / BucketRefillPerSecond));

    /// <summary>One player's latest state and their token bucket. Only ever touched under the gate.</summary>
    private sealed class Slot
    {
        public Slot(string battleId, long now)
        {
            BattleId = battleId;
            Tokens = BucketCapacity;
            RefilledAt = now;
            DistanceBudget = MaxPlausibleBurstMetres;
            BudgetAt = now;
        }

        public string BattleId { get; }

        public BattleTankStatePayload? State { get; set; }
        public long ReceivedAt { get; set; }

        /// <summary>
        /// Final fix pass: the latest stored pose of the life the server last spawned (<see cref="TrustFromIncarnation"/>) —
        /// the target the plausible position chases (<see cref="Advance"/>). Null until one arrives.
        /// </summary>
        public BattleTankStatePayload? LifeState { get; set; }

        /// <summary>The plausible position (<see cref="Advance"/>); null until a baseline is known.</summary>
        public Vector3Dto? TrustedPosition { get; set; }

        /// <summary>Metres the plausible position may still jump at once (at most <see cref="MaxPlausibleBurstMetres"/>).</summary>
        public double DistanceBudget { get; set; }

        /// <summary>When the plausible position was last advanced.</summary>
        public long BudgetAt { get; set; }

        /// <summary>Poses of a life before this one (the last <see cref="Respawned"/>) move nothing the checks read.</summary>
        public int TrustFromIncarnation { get; set; }

        public double Tokens { get; set; }

        public long RefilledAt { get; set; }

        /// <summary><see cref="State"/> was stored on an empty bucket and has not been relayed yet.</summary>
        public bool HasDeferred { get; set; }

        /// <summary>A caller has been told to flush (<see cref="TakeDeferred"/>) and has not come back empty-handed yet.</summary>
        public bool FlushScheduled { get; set; }
    }
}
