using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

public sealed class BotBrain(int ordinal, BotSkill? skill = null, BotTuning? tuning = null, BotKnowledge? knowledge = null)
{
    private readonly BotSkill _skill = skill ?? BotSkill.Find("normal")!;
    private readonly BotTuning _tuning = tuning ?? new();
    private readonly BotMemory _memory = new();
    private string? _target, _lastTarget, _assignmentKey;
    private double _reactionUntil, _commitUntil, _nextDecision, _nextSearch;
    private Vector3Dto? _goal, _progressAt, _failedGoal;
    private double _progressSince, _reverseUntil, _failedUntil, _planUntil;
    private int _searchIndex, _recovery, _incarnation = -1;
    private string _intent = "Search", _reason = "reachable patrol", _role = "roam";
    private bool _hold, _savingEnergy;
    private double _lastDecision = double.NegativeInfinity;

    /// <summary>
    /// A gap between two decisions longer than this (the battle slept, or its worker was replaced) is no headway lost: the
    /// stuck clock starts again instead of counting the sleep.
    /// </summary>
    private const double DecisionGapSeconds = 1.0;

    /// <summary>The command's way to the turret: one worker frame (bot_world.gd sends one every 0.05 s).</summary>
    private const double CommandLatencySeconds = .05;

    private readonly BotAimNoise _noise = new((ordinal * 7919) + (tuning ?? new()).Seed);
    private BotWeaponModel? _model;
    private string? _clearTarget, _engaged;
    private double _clearSince, _lastFire = double.NegativeInfinity;
    public string? Target => _target;

    /// <summary>
    /// The bot's turret as the catalog knows it — its turn speed and acceleration lead the aim over the slew — and its hull's
    /// horizontal half-diagonal (how near a shell must pass to hit it; how wide it looks down an enemy's gun).
    /// </summary>
    public void Equip(BotWeaponModel model, double hullReach = DefaultHullReach, BotHullWeight weight = BotHullWeight.Medium)
    {
        _model = model;
        _hullReach = hullReach > 0 ? hullReach : DefaultHullReach;
        _weight = weight;
    }

    /// <summary>The hull's weight class: a heavy hull fights facing its enemy, a lighter one circles it (BotMotor).</summary>
    private BotHullWeight _weight = BotHullWeight.Medium;
    private readonly BotMotor _motor = new((ordinal * 53) + (tuning ?? new()).Seed);

    /// <summary>Whether this decision fights by the motor (no route goal); until when a boxed-in motor yields to a position.</summary>
    private bool _fighting;
    private double _boxedUntil, _lineAt = double.NegativeInfinity;

    /// <summary>ASSUMPTION (AI tuning): a fight goes on this long after the line of fire to the target was lost.</summary>
    private const double LineGraceSeconds = .8;

    /// <summary>ASSUMPTION (AI tuning): a motor shut in both ways leaves the fight to a firing position for this long.</summary>
    private const double BoxedSeconds = 2;

    /// <summary>
    /// ASSUMPTION (AI tuning): a route is backed down when it starts more than <see cref="ReverseEnterRadians"/> off the
    /// nose (about 110°), until it is under <see cref="ReverseLeaveRadians"/>, for a goal this near or with an enemy in sight.
    /// </summary>
    private const double ReverseEnterRadians = 1.9, ReverseLeaveRadians = 1.2, ReverseRouteMetres = 25, ReverseDrivingRadians = .7;

    /// <summary>ASSUMPTION (AI tuning): how long the gun stays on a target that went out of sight (within the bot's memory).</summary>
    private const double PreAimSeconds = 3;

    /// <summary>ASSUMPTION (AI tuning): a hunting bot is at its point this near; it then searches round it.</summary>
    private const double HuntArrivedMetres = 8;

    /// <summary>
    /// The travel rule's numbers: the next waypoint's distance counts WaypointGain times, a turn ahead slows by TurnGain per radian, and
    /// the target speed never falls below SpeedFloor.
    /// </summary>
    private const double WaypointGain = 1.6, TurnGain = 2.5, SpeedFloor = 2;

    /// <summary>ASSUMPTION (AI tuning): an enemy seen within this long is no new sighting: no reaction to switch back to it.</summary>
    private const double ReacquireSeconds = 2;
    private readonly Dictionary<string, double> _lastSeen = new(StringComparer.Ordinal), _firstSeen = new(StringComparer.Ordinal);

    /// <summary>The turret each enemy it has seen carries (its model shows it): what it weighs a change of gun against, phase 16.</summary>
    private readonly Dictionary<string, string> _seenTurrets = new(StringComparer.Ordinal);
    public IReadOnlyCollection<string> SeenEnemyTurrets => _seenTurrets.Values;
    private bool _routeReverse;

    /// <summary>The aim yaw last sent, when and at whom, and its smoothed turn rate.</summary>
    private string? _rateTarget;
    private double _rateYaw, _rateAt, _aimRate;

    private readonly Dictionary<string, double> _hurtBy = new(StringComparer.Ordinal);

    /// <summary><paramref name="attackerId"/> hurt the bot (the battle's damage line): it is worth answering for a while.</summary>
    public void RecordHurtBy(string attackerId, double now)
    {
        if (_hurtBy.Count > 16)
            foreach (var stale in _hurtBy.Where(e => now - e.Value > _tuning.ThreatMemorySeconds).Select(e => e.Key).ToArray()) _hurtBy.Remove(stale);
        _hurtBy[attackerId] = now;
    }

    /// <summary>ASSUMPTION: a brain never told its hull treats it as about a hunter's (half-diagonal 3.1 m).</summary>
    private const double DefaultHullReach = 3;
    private double _hullReach = DefaultHullReach;
    private readonly BotStrafe _strafe = new((ordinal * 31) + (tuning ?? new()).Seed);
    private Vector3Dto? _turnFrom;
    private double _turnSince;

    /// <summary>The turret model last <see cref="Equip"/>ped, or null.</summary>
    public BotWeaponModel? Weapon => _model;

    private readonly BotSupplyClock _supplies = new();
    private double _lastHealth = 1, _hurtAt = double.NegativeInfinity;

    /// <summary>ASSUMPTION (AI tuning): hurt within this long is "under fire"; an enemy this close behind a running bot chases it.</summary>
    private const double UnderFireSeconds = 2, ChasedMetres = 25, CarrierChaseMetres = 20;

    /// <summary>The supply this decision asks the hub to use (bot plan phase 12, <see cref="BotSupplyPolicy"/>), or null.</summary>
    public string? Supply { get; private set; }

    /// <summary>The server's answer to the bot's use of <paramref name="itemId"/>, for its cooldown mirror.</summary>
    public void RecordSupply(string itemId, Battles.SupplyUseOutcome? outcome, double now) => _supplies.Record(itemId, outcome, now);

    private readonly Dictionary<string, (double Dealt, double At)> _dealt = new(StringComparer.Ordinal);

    /// <summary>The bot's own hit took <paramref name="amount"/> from <paramref name="targetId"/> (the battle's damage line).</summary>
    public void RecordDamage(string targetId, double amount, double now)
    {
        if (_dealt.Count > 32)
            foreach (var stale in _dealt.Where(e => now - e.Value.At > _skill.MemorySeconds).Select(e => e.Key).ToArray()) _dealt.Remove(stale);
        _dealt[targetId] = (DamageDealt(targetId, now) + Math.Max(0, amount), now);
    }

    /// <summary><paramref name="targetId"/> died: what the bot dealt to it no longer counts.</summary>
    public void ForgetTarget(string targetId) => _dealt.Remove(targetId);

    /// <summary>
    /// What the bot has dealt to <paramref name="targetId"/> since it last died — the only measure of an enemy's state a bot
    /// has (no player sees an enemy's health). With <paramref name="now"/>: nothing once the bot has not hurt it for its memory.
    /// </summary>
    public double DamageDealt(string targetId, double? now = null)
        => _dealt.TryGetValue(targetId, out var entry) && (now is not { } at || at - entry.At <= _skill.MemorySeconds) ? entry.Dealt : 0;

    /// <summary>How hurt the bot believes <paramref name="enemy"/> is, 0..1: what it dealt over the armour of the hull it sees.</summary>
    private double Hurt(BotVisible enemy, double now)
    {
        if (knowledge is null || string.IsNullOrEmpty(enemy.HullId)) return 0;
        var armor = knowledge.Hull(enemy.HullId, enemy.HullModification).Armor;
        return armor > 0 ? Math.Clamp(DamageDealt(enemy.Id, now) / armor, 0, 1) : 0;
    }

    public BotControl Decide(BotObservation view, string team, BattleObjectivesPayload? objectives, double now,
        Vector3Dto? rally = null, BotAssignment? assignment = null)
    {
        if (!view.Active || _incarnation != view.Incarnation)
        {
            _incarnation = view.Incarnation;
            _target = _lastTarget = null;
            _goal = _progressAt = _failedGoal = null;
            _memory.Clear();
            _nextDecision = _reverseUntil = _failedUntil = _planUntil = _commitUntil = 0;
            _progressSince = now;
            _recovery = 0;
            _savingEnergy = false;
            _clearTarget = _engaged = null;
            // A new life: the server cleared the supply locks at the death, and the bot is whole again.
            _supplies.Clear();
            // Nothing seen, nobody hurt it yet in this life.
            _lastSeen.Clear();
            _firstSeen.Clear();
            _hurtBy.Clear();
            (_lastHealth, _hurtAt, Supply) = (1, double.NegativeInfinity, null);
            _lastFire = double.NegativeInfinity;
            if (!view.Active) return new(view.Id, 0, 0, 0, false, null, "Spawning");
        }
        if (now - _lastDecision > DecisionGapSeconds)
        {
            _progressAt = view.Position;
            _progressSince = now;
            _reverseUntil = 0;
        }
        _lastDecision = now;
        var weapon = view.Weapon ?? new();
        var contacts = weapon.Family == "heal" && view.Support is { Count: > 0 }
            ? view.Visible.Concat(view.Support).ToArray() : view.Visible;
        _memory.Observe(ReferenceEquals(contacts, view.Visible) ? view : view with { Visible = contacts }, now, _skill.MemorySeconds);
        foreach (var seen in view.Visible) if (seen.TurretId is { Length: > 0 } turret) _seenTurrets[seen.Id] = turret;
        // When each contact came into sight: a new sighting after ReacquireSeconds out of it starts again.
        foreach (var seen in contacts)
        {
            if (!_lastSeen.TryGetValue(seen.Id, out var last) || now - last > ReacquireSeconds) _firstSeen[seen.Id] = now;
            _lastSeen[seen.Id] = now;
        }
        if (_lastSeen.Count > 32)
            foreach (var stale in _lastSeen.Where(e => now - e.Value > ReacquireSeconds).Select(e => e.Key).ToArray())
            {
                _lastSeen.Remove(stale);
                _firstSeen.Remove(stale);
            }
        if (weapon.Family is "stream" or "spinup" or "heal")
        {
            if (weapon.Energy < .15) _savingEnergy = true;
            else if (weapon.Energy > .55) _savingEnergy = false;
        }
        BotVisible? enemy = null;
        foreach (var seen in contacts) if (seen.Id == _target && !Spared(view, seen)) { enemy = seen; break; }
        if (now >= _nextDecision || _target is not null && enemy is null || assignment?.Key != _assignmentKey)
        {
            _assignmentKey = assignment?.Key;
            _nextDecision = now + Math.Clamp(_tuning.DecisionSeconds, .1, 1);
            var best = enemy;
            var bestScore = enemy is null ? double.NegativeInfinity : Score(enemy, weapon, objectives, assignment, view.Position, now);
            foreach (var seen in contacts)
            {
                // The gold box's truce: no fight into or out of its drop zone, but with a player who broke it.
                if (Spared(view, seen)) continue;
                var score = Score(seen, weapon, objectives, assignment, view.Position, now);
                if (score > bestScore + (best is null ? 0 : Math.Clamp(_tuning.SwitchMargin, .05, 2)) &&
                    (now >= _commitUntil || enemy is null || IsCarrier(seen.Id, objectives)))
                { best = seen; bestScore = score; }
            }
            enemy = best;
            if (enemy?.Id != _target)
            {
                _target = enemy?.Id;
                // A new enemy takes the bot's reaction from the moment it first came into sight (between two decisions too); one
                // seen within ReacquireSeconds (back from cover, or the other enemy it watched) keeps that first sighting.
                _reactionUntil = enemy is not null
                    ? Math.Max(now, _firstSeen.GetValueOrDefault(enemy.Id, now) + _skill.ReactionSeconds) : now + _skill.ReactionSeconds;
                _commitUntil = now + Math.Clamp(_tuning.CommitmentSeconds, .2, 5);
                _planUntil = 0;
            }
            if (enemy is not null) _lastTarget = enemy.Id;
            Plan(view, enemy, weapon, team, objectives, assignment, rally, now);
        }
        Vector3Dto? aim = null;
        double? yaw = null;
        double error = 0;
        var fire = false;
        string? fireHold = null;
        double? aimRate = null;
        Vector3Dto? splashAt = null;
        var delivery = DeliveryOf(weapon);
        var noise = _noise.At(now, _skill.AimErrorRadians);
        // The worker senses every PerceptionSeconds: what it saw is this old by the frame that carries it.
        var age = view.ObservedAt > 0 && view.SampleTime > 0 ? Math.Clamp(view.ObservedAt - view.SampleTime, 0, 1) : 0;
        if (enemy is not null && enemy.FireClear)
        {
            if (_clearTarget != enemy.Id) (_clearTarget, _clearSince) = (enemy.Id, now);
        }
        else _clearTarget = null;
        if (enemy is not null)
        {
            // Reacted to: a hidden target it was fighting is still the bot's to blast without reacting anew.
            if (now >= _reactionUntil) _engaged = enemy.Id;
            var track = _memory.Get(enemy.Id);
            var solution = Solve(view, weapon, delivery, enemy.Position, track?.Samples >= 2 ? track.Velocity : null, age);
            if (view.Muzzle is not null && view.GunYaw is { } gunYaw)
            {
                yaw = solution.Yaw + noise;
                error = Angle(yaw.Value - gunYaw);
            }
            else
            {
                // No gun direction from the worker: correct its own aim error by the lead's turn off the straight line.
                var correction = Angle(solution.Yaw - (BotVec.From(enemy.Position) - BotVec.From(view.Muzzle ?? view.Position)).Yaw);
                yaw = enemy.AimYaw + correction + noise;
                error = enemy.AimError + correction + noise;
            }
            // The bridge fires once the gun points at the aim point: the point the turret is turned to, aim error and all
            // (owner report 2026-10-02: an error wider than a hull kept a bot from ever firing).
            aim = Onto(solution.Point, BotVec.From(view.Muzzle ?? view.Position), solution.Yaw + noise);
            // How fast the aim turns, smoothed over the frames on one target (the worker leads the turret by it).
            if (_rateTarget == enemy.Id && now - _rateAt is > 0 and < .5)
                _aimRate = (.5 * _aimRate) + (.5 * Angle(yaw.Value - _rateYaw) / (now - _rateAt));
            else _aimRate = 0;
            (_rateTarget, _rateYaw, _rateAt) = (enemy.Id, yaw.Value, now);
            aimRate = Math.Clamp(_aimRate, -(_model?.TurnSpeedRadians ?? 3), _model?.TurnSpeedRadians ?? 3);
            // A railgun's charge, once started, fires whatever happens: it starts only on a sight line that has held.
            var steady = delivery != BotDelivery.ChargedBeam || weapon.Charging ||
                (_clearTarget == enemy.Id && now - _clearSince >= Math.Clamp(_tuning.StableSightSeconds, 0, 2));
            var line = BotFireControl.HasLine(delivery, enemy.FireClear || weapon.ProjectileSpeed > 0, null);
            if (!line && delivery == BotDelivery.Splash && SplashSpot(view, weapon, enemy.Position) is { } spot)
                (line, splashAt) = (true, spot);
            // The first gate that holds the shot, for BOT_STATS (owner report 2026-10-02: bots stopped firing).
            fireHold = now < _reactionUntil ? "reaction"
                : Math.Abs(error) >= BotFireControl.Tolerance(delivery, enemy.Distance, weapon.ConeHalfAngle) ? "aim"
                : enemy.Distance > weapon.Range ? "range"
                : enemy.Distance < weapon.MinimumRange * .55 ? "close"
                : !line ? "line"
                : !steady ? "steady"
                : !(view.CanFire || weapon.Charging || weapon.Family is "stream" or "spinup" or "heal") ? "reload"
                : _savingEnergy || !(weapon.Energy > .12 || weapon.Charging) ? "energy"
                : null;
            fire = fireHold is null;
        }
        else if (delivery == BotDelivery.Splash && _engaged is not null && _engaged == _lastTarget && view.CanFire && _memory.Get(_lastTarget) is { } seen &&
            !BotTruce.Spares(view.Truce, view.Position, _lastTarget, seen.Position, view.Aggressors) &&
            now - seen.SeenAt <= Math.Clamp(_tuning.SplashMemorySeconds, 0, 5) && SplashSpot(view, weapon, seen.Position) is { } spot)
        {
            // The target slipped behind cover: blast the spot it was last seen, as a player does.
            var solution = Solve(view, weapon, delivery, spot, null, 0);
            yaw = solution.Yaw + noise;
            aim = Onto(solution.Point, BotVec.From(view.Muzzle ?? view.Position), yaw.Value);
            error = view.GunYaw is { } gunYaw ? Angle(yaw.Value - gunYaw) : 0;
            fire = Math.Abs(error) < BotFireControl.Tolerance(delivery, Distance(view.Muzzle ?? view.Position, spot), 0);
            splashAt = spot;
        }
        else if (_memory.Get(_lastTarget) is { } last && now - last.SeenAt <= Math.Min(_skill.MemorySeconds, PreAimSeconds))
        {
            // Out of sight for a moment: the gun stays where the target went (strong players hold their aim on the corner),
            // so it does not swing back from wherever the hull carried it when the target shows again. Nothing is fired.
            var went = BotMemory.Add(last.Position, BotMemory.Scale(last.Velocity, Math.Min(.6, now - last.SeenAt)));
            yaw = (BotVec.From(went) - BotVec.From(view.Muzzle ?? view.Position)).Yaw;
            if (view.GunYaw is { } gunYaw) error = Angle(yaw.Value - gunYaw);
        }
        // A Vulcan that lets go spins down: through a short loss of sight it keeps its barrels turning (the worker still
        // checks the line for friends).
        var keepSpun = !fire && delivery == BotDelivery.Spinup && !_savingEnergy && !(view.Truce?.Holds(view.Position) ?? false) &&
            now - _lastFire <= Math.Clamp(_tuning.KeepSpunSeconds, 0, 3);
        if (fire) _lastFire = now;
        var goalDistance = _goal is null ? 0 : Distance(view.Position, _goal);
        double throttle, steer;
        var intent = _intent;
        var replan = false;
        if (_fighting && enemy is not null && view.HullYaw is { } hullYaw)
        {
            // The fight is driven, not routed (BotMotor): the tangent to the target, reversals, the weapon's range.
            var drive = _motor.Fight(new BotFight(view.Position, hullYaw, view.Speed, enemy.Position,
                weapon.PreferredRange * Math.Clamp(_tuning.PreferredRangeScale, .6, 1.5), weapon.MinimumRange, _weight,
                view.Blocked, view.RearClear, view.FrontFloor, view.Allies?.Select(a => a.Position).ToArray(), error), now, _tuning);
            (throttle, steer) = (drive.Throttle, drive.Steer);
            // Shut in both ways: fight from another position for a while.
            if (drive.Boxed) (_boxedUntil, _nextDecision) = (now + BoxedSeconds, now);
            (_progressAt, _progressSince, _turnFrom, _reverseUntil) = (view.Position, now, null, 0);
        }
        else
        {
            // A gold collector drives right under the crate: its trigger is a 1.5 m cube (BonusBox).
            var hold = _hold || goalDistance < _role switch { "capture" => 4, "collect" => 1.2, _ => 2.2 };
            var turn = Math.Abs(view.PathAngle);
            throttle = hold ? 0 : Math.Clamp(1 - turn / 1.3, 0, .9);
            steer = hold ? 0 : Math.Clamp(view.PathAngle * 1.8 + view.Avoidance, -1, 1);
            // Zero throttle invokes the normal tank brake; no velocity writes or extra grip.
            var targetSpeed = Math.Clamp(Math.Min(goalDistance * 1.2, view.WaypointDistance * WaypointGain) /
                (1 + Math.Abs(view.TurnAhead) * TurnGain), SpeedFloor, 9);
            if (view.Speed > targetSpeed) throttle = 0;
            if (!view.HasPath || view.Blocked || view.Yield) throttle = 0;
            if (enemy is not null && enemy.Distance < weapon.MinimumRange && _role == "roam" && view.RearClear)
                throttle = -.45;
            // A route that starts behind the bot: a short way, or with an enemy in sight, a tank backs down it — front and gun
            // kept toward the fight, no turn in place to spoil the turret's aim (docs/BOT_TACTICS_RESEARCH.md) — a long trip
            // with nobody about turns round first.
            _routeReverse = !hold && !view.Yield && view.HasPath && view.RearClear &&
                (goalDistance <= ReverseRouteMetres || view.Visible.Count > 0) &&
                turn > (_routeReverse ? ReverseLeaveRadians : ReverseEnterRadians);
            if (_routeReverse)
            {
                var rear = Angle(view.PathAngle - Math.PI);
                turn = Math.Abs(rear);
                throttle = view.Speed > targetSpeed ? 0 : -Math.Clamp(1 - turn / 1.3, 0, .9);
                steer = Math.Clamp(rear * 1.8, -1, 1);
            }
            // Backing with a large turn still to make is mostly turning: the slower turn-in-place rule judges it.
            var wantsProgress = !hold && !view.Yield && (_routeReverse ? turn < ReverseDrivingRadians : turn < 1.3 || view.Blocked);
            if (wantsProgress)
            {
                if (_progressAt is null) { _progressAt = view.Position; _progressSince = now; }
                if (Distance(_progressAt, view.Position) > 1.5)
                { _progressAt = view.Position; _progressSince = now; _recovery = 0; }
                else if (now - _progressSince > Math.Clamp(_tuning.StuckSeconds, 1, 5))
                {
                    _progressSince = now;
                    replan = true;
                    Recover(view, now);
                }
            }
            else { _progressAt = view.Position; _progressSince = now; }
            // Turning in place toward a route it never starts down (review S7) is being stuck too, only slower to tell.
            if (!hold && !view.Yield && !wantsProgress)
            {
                if (_turnFrom is null || Distance(_turnFrom, view.Position) > 1.5) (_turnFrom, _turnSince) = (view.Position, now);
                else if (now - _turnSince > Math.Clamp(_tuning.TurnStuckSeconds, 1, 10))
                {
                    _turnSince = now;
                    replan = true;
                    Recover(view, now);
                }
            }
            else _turnFrom = null;
            if (now < _reverseUntil && !hold)
            {
                throttle = view.RearClear ? -.55 : 0;
                steer = (ordinal + _recovery) % 2 == 0 ? .75 : -.75;
                intent = "Unstick";
            }
        }
        // A shell or a railgun line coming at the bot that it can still react to (bot plan phase 11): out of its way.
        if (BotEvasion.Dodge(view.Incoming ?? [], _skill.ReactionSeconds, _hullReach) is { } dodge && (dodge.Throttle > 0 || view.RearClear))
        {
            throttle = dodge.Throttle;
            if (dodge.Steer != 0) steer = dodge.Steer;
            intent = "Dodge";
        }
        // Routes go round the enemy mines it sees and, while it carries a flag, round the enemies it sees.
        List<Vector3Dto>? avoid = null;
        foreach (var mine in view.Mines ?? []) (avoid ??= []).Add(mine.Position);
        if (_role == "carry") foreach (var seen in view.Visible.Take(4)) (avoid ??= []).Add(seen.Position);
        // The ways its coordinator told it to keep off (a carrier: the busiest routes, where the other team comes through).
        foreach (var point in assignment?.Avoid ?? []) (avoid ??= []).Add(point);
        // A supply, if this moment calls for one (bot plan phase 12); the hub uses it as a player's client would.
        if (view.HealthRatio < _lastHealth - .005) _hurtAt = now;
        _lastHealth = view.HealthRatio;
        var gunsOnMe = view.Visible.Count(v => AimedAtMe(v, view.Position));
        Supply = BotSupplyPolicy.Choose(new BotSupplyContext(
            view.HealthRatio,
            now - _hurtAt < UnderFireSeconds || (view.Incoming?.Count ?? 0) > 0 || gunsOnMe > 0,
            gunsOnMe,
            enemy is not null && enemy.FireClear && enemy.Distance <= weapon.Range,
            enemy is null ? 0 : Hurt(enemy, now),
            enemy is not null && enemy.Id == assignment?.Focus,
            _role == "carry",
            enemy is not null && IsCarrier(enemy.Id, objectives) && enemy.Distance > CarrierChaseMetres,
            _intent == "Take cover",
            goalDistance,
            view.Visible.Count > 0,
            (_role == "carry" || _intent == "Take cover") && view.Visible.Any(v => v.Distance < ChasedMetres),
            _role == "defend" && _goal is not null && goalDistance < 6,
            view.Effects ?? []), _tuning, id => _supplies.Ready(id, now));
        return new(view.Id, throttle, steer, Math.Clamp(error * 1.5, -1, 1), fire,
            _goal, intent, yaw, enemy?.Id, aim, _role, _reason, _recovery, replan, avoid, keepSpun, splashAt,
            view.Truce is null ? null : view.Aggressors ?? [], fireHold, aimRate);
    }

    /// <summary>The aim at <paramref name="target"/> (moving at <paramref name="velocity"/>, sighted <paramref name="age"/> s ago).</summary>
    private BotAimSolution Solve(BotObservation view, BotWeapon weapon, BotDelivery delivery, Vector3Dto target, Vector3Dto? velocity, double age)
    {
        var muzzle = BotVec.From(view.Muzzle ?? view.Position);
        // An unknown gun direction (a worker that does not say) reads as already on the target: no slew.
        var gunYaw = view.GunYaw ?? (BotVec.From(target) - muzzle).Yaw;
        return BotAim.Solve(new BotAimInput(delivery, muzzle, BotVec.From(view.Velocity), gunYaw, BotVec.From(target),
            BotVec.From(velocity), age, weapon.ProjectileSpeed, _model?.TurnSpeedRadians ?? 1e6, _model?.TurnAccelerationRadians ?? 1e9,
            weapon.Charging, weapon.ChargeSeconds, weapon.ChargeTotal, CommandLatencySeconds, Math.Clamp(_tuning.PredictionSeconds, 0, 2)));
    }

    /// <summary>
    /// <paramref name="spot"/> as a splash gun's target point: in reach and clear of the bot itself and its allies
    /// (<see cref="BotFireControl.SplashPointAllowed"/>); null when the gun has no splash or the spot is not safe.
    /// </summary>
    private static Vector3Dto? SplashSpot(BotObservation view, BotWeapon weapon, Vector3Dto spot)
    {
        if (weapon.SplashRadius <= 0 || Distance(view.Muzzle ?? view.Position, spot) > weapon.Range) return null;
        var allies = (view.Allies ?? []).Select(a => BotVec.From(a.Position));
        return BotFireControl.SplashPointAllowed(BotVec.From(spot), weapon.SplashRadius, BotVec.From(view.Position), allies) ? spot : null;
    }

    /// <summary>How the worker's weapon delivers its damage (its family; Shaft is the one beam that is not charged).</summary>
    private static BotDelivery DeliveryOf(BotWeapon weapon) => weapon.Family switch
    {
        "projectile" => BotDelivery.Projectile,
        "splash" => BotDelivery.Splash,
        "beam" => weapon.Id == "shaft" ? BotDelivery.Scope : BotDelivery.ChargedBeam,
        "stream" => BotDelivery.Stream,
        "spinup" => BotDelivery.Spinup,
        "heal" => BotDelivery.Lock,
        _ => BotDelivery.Hitscan,
    };

    private void Plan(BotObservation view, BotVisible? enemy, BotWeapon weapon, string team,
        BattleObjectivesPayload? objectives, BotAssignment? assignment, Vector3Dto? rally, double now)
    {
        _hold = false;
        _fighting = false;
        _role = assignment?.Role ?? "roam";
        // A hunt is a search target, not an objective: the bot fights whatever it meets on the way.
        // A hunt or a supporting spot is where to come from, not an objective: the bot fights what it meets on the way.
        var objective = assignment is null || assignment.Role is "hunt" or "support" ? LegacyObjective(view, team, objectives) : assignment.Goal;
        var urgent = assignment?.Urgent == true || objectives?.Flags.Any(f => f.CarrierId == view.Id) == true;
        var ownThreats = view.Visible.Count(v => v.Distance < 40);
        var support = 1 + (view.Allies?.Count(a => Distance(a.Position, view.Position) < 35) ?? 0);
        // Two or more enemy guns pointing at it (what a player sees of their turrets) is focus fire: time for cover.
        var aimedAt = view.Visible.Count(v => AimedAtMe(v, view.Position));
        var threatened = view.HealthRatio < Math.Clamp(_tuning.RetreatHealth, .1, .65) ||
            ownThreats > support * Math.Clamp(_tuning.AcceptableThreatRatio, 1, 4) || aimedAt >= 2;
        if (!urgent && enemy?.HealUrgency > 0 && weapon.Family == "heal")
        {
            _goal = enemy.Position; _hold = enemy.Distance < weapon.Range * .85;
            _intent = "Heal teammate"; _role = "medic"; _reason = "visible teammate requested repair from own health telemetry";
            return;
        }
        if (!urgent)
        {
            // The gold box is no detour: only the collectors BotGoldCoordinator sends go for it.
            var pickup = view.Pickups?.Where(p => p.Kind != BonusKinds.Gold && !Failed(p.Position, now) &&
                Distance(view.Position, p.Position) < (p.Kind == "health" && view.HealthRatio < .55 ? 28 : 10) &&
                (p.Kind != "health" || view.HealthRatio < .7) &&
                !(view.Effects?.Contains(p.Kind == "health" ? "repair_kit" : p.Kind) ?? false))
                .OrderBy(p => Distance(view.Position, p.Position) - (p.Kind == "health" && threatened ? 20 : 0)).FirstOrDefault();
            if (pickup is not null && (!threatened || pickup.Kind == "health"))
            { _goal = pickup.Position; _intent = "Resupply"; _reason = "visible beneficial crate on a short detour"; return; }
        }
        if (enemy is not null && !urgent && view.Cover is not null &&
            (threatened || _savingEnergy || !view.CanFire && !weapon.Charging && weapon.Family is not ("stream" or "spinup" or "heal") &&
             // Peek, shoot, hide is a slow gun's way (Railgun, Thunder, Shaft): a quick one fights on through its reload.
             (_model?.ReloadSeconds ?? 0) >= _tuning.CoverReloadSeconds))
        {
            _goal = view.Cover; _intent = threatened ? "Take cover" : "Reload in cover";
            _reason = threatened ? "health, numbers or guns on it" : "weapon vulnerable";
            _planUntil = now + .8;
            return;
        }
        if (_intent is "Take cover" or "Reload in cover" or "Flank" or "Alternate route" &&
            now < _planUntil && !urgent && _goal is not null && Distance(view.Position, _goal) > 3) return;
        if (objective is not null && !Failed(objective, now))
        {
            _goal = objective; _intent = assignment?.Role ?? "Objective";
            _reason = assignment?.Reason ?? "public objective state";
            return;
        }
        if (enemy is not null)
        {
            var preferred = weapon.PreferredRange * Math.Clamp(_tuning.PreferredRangeScale, .6, 1.5);
            var goodRange = enemy.Distance > weapon.MinimumRange && enemy.Distance < preferred * 1.55;
            if (enemy.FireClear) _lineAt = now;
            // Fighting as a tank does (owner report 2026-10-02): the motor drives the fight itself — no route to a lane —
            // and a fight goes on through a short loss of the line, so the plan does not flip between engaging and flanking.
            if (view.HullYaw is not null && now >= _boxedUntil &&
                (goodRange && enemy.FireClear || _intent == "Engage" && enemy.Distance < preferred * 1.9 && now - _lineAt < LineGraceSeconds))
            {
                _goal = null;
                _fighting = true;
                _intent = "Engage";
                _reason = _weight == BotHullWeight.Heavy ? "face the enemy, rock back and forth" : "drive the tangent, reverse at random";
                return;
            }
            if (goodRange && enemy.FireClear)
            {
                // Fighting on the move (review G4): a melee gun circles its target, any other strafes between lanes.
                var melee = weapon.Family is "stream" or "heal";
                _goal = melee ? _strafe.Orbit(view, enemy, weapon, now, _goal, _tuning) : _strafe.Lane(view, enemy, weapon, now, _goal, _tuning);
                _intent = "Engage";
                _reason = melee ? "circle the target at the gun's reach" : "strafe between firing lanes";
                return;
            }
            // A supporter not yet in range of its target makes for the spread spot its squad gave it (TDM).
            if (MakeForSupportSpot(view, assignment, now)) return;
            BotPosition? position = null;
            var best = double.NegativeInfinity;
            foreach (var candidate in view.Positions ?? [])
            {
                if (Failed(candidate.Position, now)) continue;
                var range = Distance(candidate.Position, enemy.Position);
                if (range < weapon.MinimumRange) continue;
                var score = (candidate.FireClear ? 2 : 0) - Math.Abs(range - preferred) / Math.Max(8, preferred)
                    - candidate.Travel / 30 - candidate.Exposure * (threatened ? 1.5 : .4);
                if (score > best) { best = score; position = candidate; }
            }
            _goal = position?.Position ?? enemy.Position;
            _intent = position is not null ? "Flank" : "Reposition";
            _reason = "seek reachable firing lane and weapon range";
            _planUntil = now + 2;
            return;
        }
        if (MakeForSupportSpot(view, assignment, now)) return;
        var memory = _memory.Get(_lastTarget);
        if (memory is not null && memory.Confidence(now, _skill.MemorySeconds) > Math.Clamp(_tuning.MinimumMemoryConfidence, .05, .9) && !Failed(memory.Position, now))
        {
            _goal = BotMemory.Add(memory.Position, BotMemory.Scale(memory.Velocity, Math.Min(.6, now - memory.SeenAt)));
            _intent = "Investigate"; _reason = "decaying last-seen evidence; never fire through concealment"; return;
        }
        // Nothing in sight: hunt where the map's traffic runs (the coordinator's point, phase 14 annotations).
        if (assignment?.Role == "hunt" && assignment.Goal is { } hunt && Distance(view.Position, hunt) > HuntArrivedMetres && !Failed(hunt, now))
        { _goal = hunt; _intent = "Hunt"; _reason = "the map's busy ways and high ground"; return; }
        if (rally is not null && Distance(view.Position, rally) > 12 && view.SearchPoints.Count > 0)
        {
            var choices = view.SearchPoints.Where(p => !Failed(p, now)).OrderBy(p => Distance(p, rally)).Take(3).ToArray();
            if (choices.Length > 0) { _goal = choices[ordinal % choices.Length]; _intent = "Advance"; _reason = "public map rally"; return; }
        }
        if (_goal is null || Distance(view.Position, _goal) < 5 || now > _nextSearch || Failed(_goal, now))
        { _goal = Escape(view, now) ?? Wander(view, now); _nextSearch = now + 14; }
        _intent = "Search"; _reason = "reachable patrol; no current observation";
    }

    /// <summary>A supporter (TDM) not fighting yet drives to the spread spot its squad gave it; false when it has none to go to.</summary>
    private bool MakeForSupportSpot(BotObservation view, BotAssignment? assignment, double now)
    {
        if (assignment?.Role != "support" || assignment.Goal is not { } spot || Distance(view.Position, spot) <= HuntArrivedMetres || Failed(spot, now))
            return false;
        (_goal, _intent, _reason) = (spot, "Support", "the squad's spread approach to its focus target");
        return true;
    }

    /// <summary>Gets a stuck bot moving: a few reversals first, then another destination away from the one it failed.</summary>
    private void Recover(BotObservation view, double now)
    {
        _recovery++;
        if (_recovery <= Math.Clamp(_tuning.RecoveryAttempts, 1, 4)) { _reverseUntil = now + .65 + .12 * _recovery; return; }
        _failedGoal = _goal; _failedUntil = now + 10;
        _goal = Escape(view, now) ?? Wander(view, now); _planUntil = now + 4;
        _intent = "Alternate route"; _reason = "recovery budget exhausted; avoid failed destination";
        _recovery = 0; _reverseUntil = 0;
    }

    /// <summary>
    /// Somewhere to drive when the worker offered no search point (review S7: a bot never idles): a firing position, else
    /// a point 15 m off in a direction that turns with time. ASSUMPTION (AI tuning): the 15 m and the turn rate.
    /// </summary>
    private Vector3Dto Wander(BotObservation view, double now)
    {
        foreach (var lane in view.Positions ?? [])
            if (!Failed(lane.Position, now) && Distance(lane.Position, view.Position) > 6) return lane.Position;
        var angle = (ordinal * 2.399) + (now * .1);
        return new Vector3Dto(view.Position.X + (Math.Sin(angle) * 15), view.Position.Y, view.Position.Z + (Math.Cos(angle) * 15));
    }

    /// <summary>Whether <paramref name="enemy"/>'s gun points at the bot: within twice its hull's half-reach as seen from there.</summary>
    private bool AimedAtMe(BotVisible enemy, Vector3Dto me)
    {
        if (enemy.GunYaw is not { } gunYaw) return false;
        var toMe = BotVec.From(me) - BotVec.From(enemy.Position);
        return Math.Abs(BotVec.WrapAngle(gunYaw - toMe.Yaw)) <= Math.Atan2(2 * _hullReach, Math.Max(1, toMe.Length));
    }
    private Vector3Dto? Escape(BotObservation view, double now)
    {
        for (var i = 0; i < view.SearchPoints.Count; i++)
        {
            var candidate = view.SearchPoints[(ordinal * 7 + _searchIndex++ * 11 + i) % view.SearchPoints.Count];
            if (!Failed(candidate, now) && Distance(candidate, view.Position) > 6) return candidate;
        }
        return null;
    }
    private bool Failed(Vector3Dto point, double now) => now < _failedUntil && _failedGoal is not null && Distance(point, _failedGoal) < 12;
    /// <summary>
    /// What fighting <paramref name="enemy"/> is worth: the weakest first (the bot's own damage on it), a clear line of fire,
    /// nearness, the flag carrier and the team's focus, the range and turret turn it needs — and, as strong players do, the
    /// one hurting the bot or pointing its gun at it (docs/BOT_TACTICS_RESEARCH.md).
    /// </summary>
    private double Score(BotVisible enemy, BotWeapon weapon, BattleObjectivesPayload? objectives, BotAssignment? assignment,
        Vector3Dto me, double now) =>
        (_hurtBy.TryGetValue(enemy.Id, out var hurtAt) && now - hurtAt <= Math.Clamp(_tuning.ThreatMemorySeconds, 0, 15)
            ? Math.Clamp(_tuning.HurtByWeight, 0, 3) : 0) +
        (AimedAtMe(enemy, me) ? Math.Clamp(_tuning.AimedAtWeight, 0, 3) : 0) +
        Math.Clamp(_tuning.FinishWeight, 0, 3) * Hurt(enemy, now) +
        (enemy.FireClear ? .75 : 0) + enemy.HealUrgency * 2.5 + 1 / (1 + enemy.Distance / 25) +
        (IsCarrier(enemy.Id, objectives) ? Math.Clamp(_tuning.ObjectiveWeight, .5, 4) : 0) +
        (enemy.Id == assignment?.Focus ? .35 : 0) -
        Math.Abs(enemy.Distance - weapon.PreferredRange) / Math.Max(weapon.PreferredRange, 10) * .2 - Math.Abs(enemy.AimError) * .15;
    private static bool IsCarrier(string id, BattleObjectivesPayload? objectives) => objectives?.Flags.Any(f => f.CarrierId == id) == true;

    /// <summary>Whether the gold box's truce keeps the bot from fighting <paramref name="contact"/> (a teammate it heals, never).</summary>
    private static bool Spared(BotObservation view, BotVisible contact)
    {
        if (view.Truce is null) return false;
        foreach (var friend in view.Support ?? []) if (friend.Id == contact.Id) return false;
        return BotTruce.Spares(view.Truce, view.Position, contact.Id, contact.Position, view.Aggressors);
    }
    private Vector3Dto? LegacyObjective(BotObservation view, string team, BattleObjectivesPayload? state)
    {
        if (state?.Mode == "CP" && state.Points.Count > 0)
        {
            var points = state.Points.Where(p => p.Owner != team || p.Contested).OrderBy(p => p.Id, StringComparer.Ordinal).ToArray();
            if (points.Length == 0) points = state.Points.ToArray();
            return points[ordinal % points.Length].Position;
        }
        if (state?.Mode != "CTF") return null;
        var own = state.Flags.FirstOrDefault(f => f.Team == team);
        var other = state.Flags.FirstOrDefault(f => f.Team != team);
        if (own is null || other is null) return null;
        if (other.CarrierId == view.Id) return own.BasePosition;
        if (own.State == "dropped") return own.Position;
        return other.CarrierId is null ? other.Position : own.BasePosition;
    }
    public static double Distance(Vector3Dto a, Vector3Dto b) => BotMemory.Length(BotMemory.Subtract(a, b));

    /// <summary><paramref name="point"/> turned round <paramref name="muzzle"/>'s upright onto <paramref name="yaw"/>: where a turret turned there points.</summary>
    private static Vector3Dto Onto(BotVec point, BotVec muzzle, double yaw)
    {
        var reach = point - muzzle;
        var (sin, cos) = Math.SinCos(BotVec.WrapAngle(yaw - reach.Yaw));
        return new(muzzle.X + (reach.X * cos) + (reach.Z * sin), point.Y, muzzle.Z - (reach.X * sin) + (reach.Z * cos));
    }
    private static double Angle(double a) => Math.Atan2(Math.Sin(a), Math.Cos(a));
}
