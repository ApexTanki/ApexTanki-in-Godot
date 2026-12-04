using System.Collections.Immutable;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;

namespace Arena.Server.Battles;

/// <summary>One broadcast owed to <paramref name="BattleId"/> after a mine changed (<see cref="MineService.TakeEvents"/>).</summary>
public sealed record MineEvent(string BattleId, string MessageType, object Payload)
{
    /// <summary>
    /// Fix pass (review finding 4): a WebSocket use's <c>battle.mine.placed</c> is held for that player's use handler
    /// (<see cref="MineService.TakeEvents"/> with them), so the sender reads its <c>battle.supply.used</c> first
    /// (docs/SUPPLIES_SPEC.md §2.4 rule 1); any drain releases it once <see cref="CombatService.HeldForAnswerMaxMs"/> old.
    /// </summary>
    public string? HeldForAnswerOf { get; init; }

    /// <summary>When it was queued, on the mines' clock.</summary>
    public DateTimeOffset QueuedAt { get; init; }
}

/// <summary>
/// What the hub knows about a player who reported touching a mine: whether the tank is an ACTIVE one of the battle, its team
/// (null in deathmatch), the body centre of its latest stored pose (null without one) and how old that pose is, its hull's
/// bounding radius, and whether the battle has teams. <paramref name="OwnerOnField"/> (fix pass, review finding 3) answers
/// whether a mine's owner still has an active tank in the battle; null = always (a hand-built context).
/// </summary>
public sealed record MineTouchContext(bool Active, Team? Team, Vector3Dto? BodyCentre, TimeSpan? PoseAge, double BoundingRadius, bool TeamMode,
    Func<string, bool>? OwnerOnField = null);

/// <summary>
/// The answer to <see cref="MineService.Touch"/>: <paramref name="Refusal"/> set, or null with the exploded mine's owner and
/// anchor (the mine is gone and its <c>battle.mine.exploded</c> is queued).
/// </summary>
public sealed record MineTouchVerdict(string? Refusal, string? OwnerId = null, Vector3Dto? Anchor = null)
{
    public bool Exploded => Refusal is null;
}

/// <summary>
/// The server-authoritative mines of every battle (docs/SUPPLIES_SPEC.md §1.7, §3.4; owner request of 2026-09-24: TankiVerse
/// parity). A port of server-main/.../battles/mines/model/BattleMinesModel.java, MinesActivatorService.java and
/// MineActivator.java, with the config of server-main/configurations/runner/mine.cfg.
/// <para>
/// The reference trusts its client with everything (the mine's position, the hit, the base distance) and validates nothing on
/// a hit (BattleMinesModel.java:92-108). Here (DECISIONS P5): the anchor is the owner's stored pose; a placement near a flag
/// base or a point is refused (<see cref="CheckPlacement"/>); a touch is checked against the mine's arming on the server's
/// clock, the teams, the victim's life and its stored pose, and exactly one touch of a mine wins under the lock
/// (<see cref="Touch"/>). The cooldown is the supply cooldown table's (mine 30 000 ms, CombatEffects.cs), not a clock here.
/// </para>
/// <para>
/// Deviations from reference defects (P3): a joiner learns each mine's arming state (<c>init_mines</c> marks every mine armed,
/// ServerBattleMinesModel.as:42); <c>remove_mines</c> is sent only when a mine went (BattleMinesModel.java:84-90 sends it for an
/// empty list); the round's finish clears the mines silently (the reference keeps them on the server through the finish window
/// while its clients drop them, BattlefieldModel.java:206-234 vs BattleMinesModel.as:298-301); an unknown mine is refused, not
/// broadcast.
/// </para>
/// One lock; events are queued in the order they happen and drained by the hub (<see cref="TakeEvents"/>).
/// </summary>
public sealed class MineService
{
    /// <summary><c>activationTimeMsec</c> 2000 (mine.cfg:4-8; MinesActivatorService.java:22, :34): laid → armed.</summary>
    public const int ArmingDelayMs = 2_000;

    /// <summary>
    /// Final fix pass: the most mines one owner may have in a battle; laying one more takes their oldest off the field
    /// (<see cref="MineRemovedReasons.Limit"/>). <b>ASSUMPTION</b> — the reference has no limit (<c>tryPutMine</c>,
    /// BattleMinesModel.java:68-82). 100 is 50 minutes of laying at the 30 s cooldown without dying, so an ordinary battle never
    /// meets it; a PARKOUR battle (no cooldown, SupplyRules.IsParkour) could lay thousands, and the late joiner's one
    /// <c>battle.mine.state</c> frame (≈170 B a mine) outgrew the client's 1 MB inbound buffer (net_client.gd INBOUND_BUFFER_BYTES).
    /// </summary>
    public const int MaxMinesPerOwner = 100;

    /// <summary><c>radius</c> 100 cm (mine.cfg:29-33): the mine's trigger sphere (ProximityMine.as:38, :179-183).</summary>
    public const double TriggerRadiusMetres = 1.0;

    /// <summary><c>minDistanceFromBase</c> 600 cm (mine.cfg:24-28): the mine slot is locked this close to a flag base or a point (BattleMinesModel.as:126, :332-343).</summary>
    public const double MinDistanceFromBaseMetres = 6.0;

    /// <summary><c>minDamage</c> 800 (mine.cfg:34-38; BattleMinesModel.java:35-39).</summary>
    public const double DamageMin = 800.0;

    /// <summary><c>maxDamage</c> 1800 (mine.cfg:39-43).</summary>
    public const double DamageMax = 1_800.0;

    /// <summary>
    /// The mine's impact in coefficient points: <b>3.9</b> = the original game's 3.0 + 30 % (owner request of 2026-10-16,
    /// "add 30% of mine physic"). The client's explosion is
    /// <c>tank.applyWeaponHit(mine.position, mine.groundNormal, BASE_IMPACT_FORCE × impactForce)</c> (decompiled client
    /// BattleMinesModel.as:322-327; TankiVerse client-main BattleMinesModel.as:274-279), the one force of one physics step
    /// every weapon's knockback is, and the value the server hands it is data: the client data of the real game gives the mine
    /// <c>impactForce 300</c> on the scale where a Smoky M0's shell is 175 (ProTLVK <c>data/weapons.json</c>, type "mine"),
    /// i.e. 3.0 points, 1.7 smoky shells; TankiVerse's own <c>mine.cfg</c> has 1.5. Owner request of 2026-10-14, "use original
    /// tanki online matching physics of mine explosion": it replaces 12.0 (2026-10-05), whose launch was the port's invention
    /// (a capped 7 m/s throw written into the velocity). What 3.0 did (the original's physics) and 3.9 does, docs/MINES_SPEC.md "Mine
    /// physics": a hop of about half a metre for a 1.5 t hull and a tilt from the lever arm of the mine's point.
    /// </summary>
    public const double ImpactCoeff = 3.9;

    /// <summary>The knockback of <c>battle.mine.exploded</c>, newton-seconds: <see cref="ImpactCoeff"/> × <see cref="CombatService.RscImpulseNewtonSecondsPerCoeff"/> (1 650: <c>BASE_IMPACT_FORCE</c> 5 000 000 × the 33 ms step, in metres) = 6 435 (4 950 until 2026-10-16).</summary>
    public const double Impulse = ImpactCoeff * CombatService.RscImpulseNewtonSecondsPerCoeff;

    /// <summary><c>nearVisibilityRadius</c> 500 cm (mine.cfg:14-18): an enemy armed mine is fully visible inside it. Documentation and tests only (the client draws).</summary>
    public const double NearVisibilityMetres = 5.0;

    /// <summary><c>farVisibilityRadius</c> 1500 cm (mine.cfg:9-13): an enemy armed mine is invisible beyond it. Documentation and tests only.</summary>
    public const double FarVisibilityMetres = 15.0;

    /// <summary>The <c>turretId</c> of a mine kill: <c>kill_tank;&lt;victim&gt;;mine;&lt;owner&gt;</c> (TankKillModel.java:241-243).</summary>
    public const string KillTurretId = "mine";

    // ── validation tolerances (DECISIONS P5: the reference checks nothing; every number here is an ASSUMPTION) ────────────

    /// <summary>ASSUMPTION: the placement check allows a body centre this much nearer a base than 6 m (the pose stream's lag).</summary>
    public const double BaseSlackMetres = 1.5;

    /// <summary>ASSUMPTION: slack on the touch distance — the CTF flag touch's (<see cref="ObjectiveService.FlagTouchToleranceMetres"/>).</summary>
    public const double ReachToleranceMetres = ObjectiveService.FlagTouchToleranceMetres;

    /// <summary>ASSUMPTION: how early before its arming a touch is still accepted — <see cref="CombatService.ClockToleranceMs"/>.</summary>
    public const int ArmingToleranceMs = CombatService.ClockToleranceMs;

    /// <summary>ASSUMPTION: the oldest stored pose a placement or a touch is checked against — the gold box's (<see cref="GoldBoxService.PoseMaxAge"/>).</summary>
    public static readonly TimeSpan PoseMaxAge = GoldBoxService.PoseMaxAge;

    private readonly object _gate = new();
    private readonly TimeProvider _time;
    private readonly Dictionary<string, BattleMines> _battles = new(StringComparer.Ordinal);
    private readonly Queue<MineEvent> _events = new();

    /// <summary>How many mines of every battle are still unarmed (the clock's fast path). Under the lock.</summary>
    private int _unarmed;

    public MineService(TimeProvider time)
    {
        ArgumentNullException.ThrowIfNull(time);
        _time = time;
    }

    /// <summary>
    /// Whether a mine may be laid at <paramref name="anchor"/> (the owner's body centre) in <paramref name="battle"/>: null, or
    /// <see cref="ErrorCodes.MineNearBase"/> when the anchor is within <see cref="MinDistanceFromBaseMetres"/> −
    /// <see cref="BaseSlackMetres"/> (3-D) of a CTF flag base or of any CP point of <paramref name="map"/> — the reference
    /// client's FORCED lock (<c>isPositionInFlagProximity</c> on both flag BASES, CTFModel.as:496-508;
    /// <c>isPositionInPointProximity</c> on every point, DOMModel.as:276-289; BattleMinesModel.as:332-343), enforced here too.
    /// DM and TDM have no base.
    /// </summary>
    public static string? CheckPlacement(BattleDto battle, Vector3Dto anchor, ObjectiveMapDefinition? map)
    {
        ArgumentNullException.ThrowIfNull(battle);
        ArgumentNullException.ThrowIfNull(anchor);
        if (map is null) return null;
        var limit = MinDistanceFromBaseMetres - BaseSlackMetres;
        var limitSquared = limit * limit;
        switch (battle.Mode)
        {
            case BattleMode.CTF:
                if ((map.RedBase is { } red && DistanceSquared(red, anchor) < limitSquared)
                    || (map.BlueBase is { } blue && DistanceSquared(blue, anchor) < limitSquared))
                {
                    return ErrorCodes.MineNearBase;
                }

                return null;
            case BattleMode.CP:
                foreach (var point in map.Points)
                {
                    if (DistanceSquared(point.Position, anchor) < limitSquared) return ErrorCodes.MineNearBase;
                }

                return null;
            default:
                return null;
        }
    }

    /// <summary>
    /// Lays a mine of <paramref name="ownerId"/> (on <paramref name="ownerTeam"/>, null in deathmatch) at
    /// <paramref name="anchor"/> — <c>tryPutMine</c> (BattleMinesModel.java:68-82): no limit on how many a player has, an id
    /// <c>mine_&lt;n&gt;</c> from the battle's own counter (ASSUMPTION; the reference's is <c>&lt;tankId&gt;_&lt;n&gt;</c>),
    /// <c>battle.mine.placed</c> queued now and <c>battle.mine.armed</c> due <see cref="ArmingDelayMs"/> later
    /// (<see cref="Tick"/>). Returns the mine's id.
    /// </summary>
    public string CommitPlacement(string battleId, string ownerId, Team? ownerTeam, Vector3Dto anchor)
        => TryCommitPlacement(battleId, ownerId, ownerTeam, anchor, ownerOnField: null, holdForAnswer: false)!;

    /// <summary>
    /// <see cref="CommitPlacement"/> for a supply use (fix pass, review findings 3 and 5): <paramref name="ownerOnField"/> is
    /// asked under this service's lock — so no <see cref="RemoveOwner"/> or <see cref="ClearBattle"/> can pass between the
    /// answer and the mine — and a false answer (the owner's tank died or left the field, or the round finished, since the
    /// commit; <see cref="CombatService.IsOnFieldInLife"/>) lays nothing and returns null: otherwise the mine would be laid
    /// after its owner's death removed the others, or after the finish cleared the battle, and live until the next round.
    /// Lock order: this service's lock, then the combat service's, never the reverse. With <paramref name="holdForAnswer"/>
    /// (the WebSocket use) the <c>battle.mine.placed</c> waits for the owner's use handler (<see cref="MineEvent.HeldForAnswerOf"/>).
    /// </summary>
    public string? TryCommitPlacement(string battleId, string ownerId, Team? ownerTeam, Vector3Dto anchor, Func<bool>? ownerOnField,
        bool holdForAnswer)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        ArgumentException.ThrowIfNullOrWhiteSpace(ownerId);
        ArgumentNullException.ThrowIfNull(anchor);
        lock (_gate)
        {
            if (ownerOnField is not null && !ownerOnField())
            {
                return null;
            }

            if (!_battles.TryGetValue(battleId, out var battle))
            {
                battle = new BattleMines();
                _battles.Add(battleId, battle);
            }

            // Final fix pass: at most MaxMinesPerOwner each — the owner's oldest goes first ("limit"; ASSUMPTION, see there).
            Mine? oldest = null;
            var owned = 0;
            foreach (var existing in battle.Mines.Values)
            {
                if (!string.Equals(existing.OwnerId, ownerId, StringComparison.Ordinal)) continue;
                owned++;
                if (oldest is null || existing.Seq < oldest.Seq) oldest = existing;
            }

            if (owned >= MaxMinesPerOwner && oldest is not null && battle.Mines.Remove(oldest.Id))
            {
                if (!oldest.Armed) _unarmed--;
                _events.Enqueue(new MineEvent(battleId, MessageTypes.BattleMineRemoved,
                    new BattleMineRemovedPayload(battleId, ownerId, [oldest.Id], MineRemovedReasons.Limit)));
            }

            var now = _time.GetUtcNow();
            var mine = new Mine("mine_" + battle.Next, battle.Next, battleId, ownerId, ownerTeam, anchor, now.AddMilliseconds(ArmingDelayMs));
            battle.Next++;
            battle.Mines.Add(mine.Id, mine);
            _unarmed++;
            _events.Enqueue(new MineEvent(battleId, MessageTypes.BattleMinePlaced,
                new BattleMinePlacedPayload(battleId, mine.Id, ownerId, anchor, ArmingDelayMs))
            {
                HeldForAnswerOf = holdForAnswer ? ownerId : null,
                QueuedAt = now,
            });
            return mine.Id;
        }
    }

    /// <summary>
    /// The mine of <paramref name="battleId"/> a tank of <paramref name="victimId"/> sets off now, or null: an armed mine that is
    /// not its own nor, in a team battle, a teammate's (<c>ProximityMine.can_explode</c>, the human client's rule) and whose
    /// anchor <paramref name="touches"/> says its trigger sphere meets the tank — the earliest laid when several do. Only reads:
    /// the explosion itself is the human path's <see cref="Touch"/>. For the bots, whose touches the server sends for them.
    /// </summary>
    public string? FindTriggered(string battleId, string victimId, Team? victimTeam, bool teamMode, Func<Vector3Dto, bool> touches)
    {
        ArgumentNullException.ThrowIfNull(touches);
        lock (_gate)
        {
            if (battleId is null || !_battles.TryGetValue(battleId, out var battle)) return null;
            Mine? found = null;
            foreach (var mine in battle.Mines.Values)
            {
                if (!mine.Armed || string.Equals(mine.OwnerId, victimId, StringComparison.Ordinal)
                    || (teamMode && victimTeam is { } team && mine.OwnerTeam == team)) continue;
                if ((found is null || mine.Seq < found.Seq) && touches(mine.Anchor)) found = mine;
            }

            return found?.Id;
        }
    }

    /// <summary>
    /// One pass of the arming clock (<c>MineActivator</c>'s <c>activate_mine</c> after 2 000 ms, MineActivator.java:28-35): every
    /// mine whose time is up arms and queues <c>battle.mine.armed</c>. Allocation-free when no mine is unarmed.
    /// </summary>
    public void Tick()
    {
        lock (_gate)
        {
            if (_unarmed == 0) return;
            var now = _time.GetUtcNow();
            foreach (var battle in _battles.Values)
            {
                foreach (var mine in battle.Mines.Values)
                {
                    if (mine.Armed || now < mine.ArmAt) continue;
                    mine.Armed = true;
                    _unarmed--;
                    _events.Enqueue(new MineEvent(mine.BattleId, MessageTypes.BattleMineArmed, new BattleMineArmedPayload(mine.BattleId, mine.Id)));
                }
            }
        }
    }

    /// <summary>
    /// <c>battle.mine.touch</c>: <paramref name="victimId"/> of <paramref name="battleId"/> says its tank touched
    /// <paramref name="mineId"/> (<c>mine_hit</c>, BattleMinesModel.as:302-348). In order: an unknown mine, or one whose owner
    /// is no longer an active tank (<see cref="MineTouchContext.OwnerOnField"/>; fix pass, review finding 3: the reference
    /// removes a dead owner's mines at the death itself, <c>killTank → respawnPlayer → playerDied</c>,
    /// BattleMinesModel.java:84-90, while here the removal and its <c>battle.mine.removed</c> follow the kill line) →
    /// <see cref="ErrorCodes.MineNotFound"/>, the mine left for that removal; before its arming (give or take <see cref="ArmingToleranceMs"/>) →
    /// <see cref="ErrorCodes.TooSoon"/>; the owner's own mine, or a teammate's in a team battle (the reference client only
    /// triggers enemy mines, ProximityMine.as:114-121) → <see cref="ErrorCodes.UnknownTarget"/>; a tank that is not an active
    /// one (a phantom triggers nothing — the reference's does, ProximityMine.as:120, P3) → <see cref="ErrorCodes.NotAlive"/>;
    /// no pose at most <see cref="PoseMaxAge"/> old → <see cref="ErrorCodes.StalePose"/>; a body centre farther horizontally
    /// from the anchor than <see cref="TriggerRadiusMetres"/> + the hull's bounding radius + <see cref="ReachToleranceMetres"/>,
    /// or higher above it than the same reach → <see cref="ErrorCodes.TooFar"/> (ASSUMPTION: no lower bound, the server knows
    /// no floor). A valid touch removes the mine — so exactly one touch wins — and queues <c>battle.mine.exploded</c>.
    /// </summary>
    public MineTouchVerdict Touch(string battleId, string victimId, string mineId, MineTouchContext context)
    {
        ArgumentNullException.ThrowIfNull(context);
        lock (_gate)
        {
            if (battleId is null || mineId is null || !_battles.TryGetValue(battleId, out var battle)
                || !battle.Mines.TryGetValue(mineId, out var mine)
                || (context.OwnerOnField is { } ownerOnField && !ownerOnField(mine.OwnerId)))
            {
                return new MineTouchVerdict(ErrorCodes.MineNotFound);
            }

            var now = _time.GetUtcNow();
            if (!mine.Armed && (mine.ArmAt - now).TotalMilliseconds > ArmingToleranceMs)
            {
                return new MineTouchVerdict(ErrorCodes.TooSoon);
            }

            if (string.Equals(mine.OwnerId, victimId, StringComparison.Ordinal)
                || (context.TeamMode && context.Team is { } team && mine.OwnerTeam == team))
            {
                return new MineTouchVerdict(ErrorCodes.UnknownTarget);
            }

            if (!context.Active) return new MineTouchVerdict(ErrorCodes.NotAlive);
            if (context.BodyCentre is not { } centre || context.PoseAge is not { } age || age > PoseMaxAge)
            {
                return new MineTouchVerdict(ErrorCodes.StalePose);
            }

            var reach = TriggerRadiusMetres + Math.Max(0.0, context.BoundingRadius) + ReachToleranceMetres;
            var dx = centre.X - mine.Anchor.X;
            var dz = centre.Z - mine.Anchor.Z;
            if ((dx * dx) + (dz * dz) > reach * reach || centre.Y > mine.Anchor.Y + reach)
            {
                return new MineTouchVerdict(ErrorCodes.TooFar);
            }

            battle.Mines.Remove(mineId);
            if (!mine.Armed) _unarmed--;
            _events.Enqueue(new MineEvent(battleId, MessageTypes.BattleMineExploded,
                new BattleMineExplodedPayload(battleId, mine.Id, mine.OwnerId, victimId, mine.Anchor, Impulse)));
            return new MineTouchVerdict(null, mine.OwnerId, mine.Anchor);
        }
    }

    /// <summary>
    /// Every mine of <paramref name="ownerId"/> in <paramref name="battleId"/> goes — <c>playerDied</c> (BattleMinesModel.java:84-90)
    /// at the owner's death, leave or equipment change (and, ASSUMPTION, a team switch) — with one <c>battle.mine.removed</c>
    /// of <paramref name="reason"/> queued when at least one went. Returns the removed ids, in the order they were laid.
    /// </summary>
    public ImmutableArray<string> RemoveOwner(string? battleId, string ownerId, string reason)
    {
        lock (_gate)
        {
            if (battleId is null || ownerId is null || !_battles.TryGetValue(battleId, out var battle)) return [];
            ImmutableArray<string>.Builder? removed = null;
            foreach (var mine in battle.Mines.Values.OrderBy(m => m.Seq))
            {
                if (!string.Equals(mine.OwnerId, ownerId, StringComparison.Ordinal)) continue;
                (removed ??= ImmutableArray.CreateBuilder<string>()).Add(mine.Id);
            }

            if (removed is null) return [];
            foreach (var id in removed)
            {
                if (battle.Mines.Remove(id, out var mine) && !mine.Armed) _unarmed--;
            }

            var ids = removed.ToImmutable();
            _events.Enqueue(new MineEvent(battleId, MessageTypes.BattleMineRemoved, new BattleMineRemovedPayload(battleId, ownerId, ids, reason)));
            return ids;
        }
    }

    /// <summary>
    /// The round of <paramref name="battleId"/> finished: every mine goes WITHOUT a message (the clients drop theirs at
    /// <c>battle.finished</c>, BattleMinesModel.as:298-301; P3 fix D7), and the battle's events not yet published with them.
    /// Called after the combat state was finished (fix pass, review finding 5: <c>WebSocketHub.FinishBattleRound</c>), so a
    /// supply use committing in the same moment either lays its mine before this clear or is refused by
    /// <see cref="TryCommitPlacement"/>'s guard after it — never a mine laid into the finish window.
    /// </summary>
    public void ClearBattle(string battleId) => Drop(battleId);

    /// <summary>Drops everything of a battle that no longer exists (the sweeper). Nothing is announced: nobody is left in it.</summary>
    public void ForgetBattle(string battleId) => Drop(battleId);

    /// <summary>
    /// The joiner's <c>battle.mine.state</c> (<c>init_mines</c>, BattleMinesModel.java:46-48): every mine of the battle in the order
    /// it was laid, with its arming state. Null when there is none.
    /// </summary>
    public BattleMineStatePayload? Snapshot(string battleId)
    {
        lock (_gate)
        {
            if (battleId is null || !_battles.TryGetValue(battleId, out var battle) || battle.Mines.Count == 0) return null;
            var now = _time.GetUtcNow();
            var mines = battle.Mines.Values.OrderBy(m => m.Seq).Select(m => new MineDto(m.Id, m.OwnerId, m.Anchor, m.Armed,
                m.Armed ? 0 : (int)Math.Clamp(Math.Ceiling((m.ArmAt - now).TotalMilliseconds), 0, ArmingDelayMs))).ToArray();
            return new BattleMineStatePayload(battleId, mines);
        }
    }

    /// <summary>
    /// Every event since the last call, in the order it happened, each exactly once — except a WebSocket use's held
    /// <c>battle.mine.placed</c> (<see cref="MineEvent.HeldForAnswerOf"/>), which only its owner's use handler
    /// (<paramref name="answeredPlayerId"/>) takes, or any drain once it is <see cref="CombatService.HeldForAnswerMaxMs"/>
    /// old; every later event of that battle stays queued behind it, in order (fix pass, review finding 4).
    /// </summary>
    public MineEvent[] TakeEvents(string? answeredPlayerId = null)
    {
        lock (_gate)
        {
            if (_events.Count == 0) return [];
            var now = _time.GetUtcNow();
            List<MineEvent>? taken = null;
            List<MineEvent>? kept = null;
            HashSet<string>? blocked = null;
            foreach (var mineEvent in _events)
            {
                var held = mineEvent.HeldForAnswerOf is { } owner
                    && !string.Equals(owner, answeredPlayerId, StringComparison.Ordinal)
                    && (now - mineEvent.QueuedAt).TotalMilliseconds < CombatService.HeldForAnswerMaxMs;
                if (held || (blocked is not null && blocked.Contains(mineEvent.BattleId)))
                {
                    (kept ??= []).Add(mineEvent);
                    (blocked ??= new HashSet<string>(StringComparer.Ordinal)).Add(mineEvent.BattleId);
                }
                else
                {
                    (taken ??= []).Add(mineEvent);
                }
            }

            _events.Clear();
            if (kept is not null)
            {
                foreach (var mineEvent in kept) _events.Enqueue(mineEvent);
            }

            return taken is null ? [] : [.. taken];
        }
    }

    /// <summary>Whether any event waits for <see cref="TakeEvents"/> (the idle clock skips its publish step).</summary>
    public bool HasEvents
    {
        get
        {
            lock (_gate)
            {
                return _events.Count > 0;
            }
        }
    }

    /// <summary>Whether any battle has a mine.</summary>
    public bool HasMines
    {
        get
        {
            lock (_gate)
            {
                foreach (var battle in _battles.Values)
                {
                    if (battle.Mines.Count > 0) return true;
                }

                return false;
            }
        }
    }

    /// <summary>How many mines <paramref name="battleId"/> has (tests).</summary>
    public int CountOf(string battleId)
    {
        lock (_gate)
        {
            return battleId is not null && _battles.TryGetValue(battleId, out var battle) ? battle.Mines.Count : 0;
        }
    }

    private void Drop(string battleId)
    {
        lock (_gate)
        {
            if (battleId is null) return;
            if (_battles.Remove(battleId, out var battle))
            {
                foreach (var mine in battle.Mines.Values)
                {
                    if (!mine.Armed) _unarmed--;
                }
            }

            if (_events.Count == 0) return;
            var kept = _events.Where(e => !string.Equals(e.BattleId, battleId, StringComparison.Ordinal)).ToArray();
            _events.Clear();
            foreach (var mineEvent in kept) _events.Enqueue(mineEvent);
        }
    }

    private static double DistanceSquared(Vector3Dto a, Vector3Dto b)
    {
        var dx = a.X - b.X;
        var dy = a.Y - b.Y;
        var dz = a.Z - b.Z;
        return (dx * dx) + (dy * dy) + (dz * dz);
    }

    /// <summary>One mine (<c>ServerMine</c> {id, position, owner}, plus the owner's team, the arming and the order it was laid in).</summary>
    private sealed class Mine(string id, int seq, string battleId, string ownerId, Team? ownerTeam, Vector3Dto anchor, DateTimeOffset armAt)
    {
        public string Id { get; } = id;
        public int Seq { get; } = seq;
        public string BattleId { get; } = battleId;
        public string OwnerId { get; } = ownerId;
        public Team? OwnerTeam { get; } = ownerTeam;
        public Vector3Dto Anchor { get; } = anchor;
        public DateTimeOffset ArmAt { get; } = armAt;
        public bool Armed { get; set; }
    }

    /// <summary>One battle's mines and its id counter.</summary>
    private sealed class BattleMines
    {
        public readonly Dictionary<string, Mine> Mines = new(StringComparer.Ordinal);
        public int Next;
    }
}
