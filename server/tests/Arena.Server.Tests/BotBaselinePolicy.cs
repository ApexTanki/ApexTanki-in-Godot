using Arena.Contracts.Realtime;
using Arena.Server.Bots;
namespace Arena.Server.Tests;

// Frozen pre-expert policy, test-only replay reference. Do not use in production.
internal sealed class BotBaselinePolicy(int ordinal, BotSkill? skill = null)
{
    private readonly BotSkill _skill = skill ?? BotSkill.Find("normal")!;
    private string? _target;
    private double _reactionUntil;
    private Vector3Dto? _lastSeen;
    private double _lastSeenAt = -100;
    private Vector3Dto? _goal;
    private Vector3Dto? _progressAt;
    private double _progressSince;
    private double _reverseUntil;
    private int _searchIndex;
    private double _nextSearch;
    private double _nextDecision;
    private BotControl? _previous;

    public BotControl Decide(BotObservation view, string team, BattleObjectivesPayload? objectives, double now, Vector3Dto? rally = null)
    {
        if (!view.Active)
        {
            _target = null;
            _progressAt = null;
            _goal = null;
            _lastSeen = null;
            _nextDecision = 0;
            _reverseUntil = 0;
            return _previous = new(view.Id, 0, 0, 0, false, _goal, "Spawning");
        }
        if (now < _nextDecision && _previous is not null) return _previous with { Fire = false };
        _nextDecision = now + 0.2;
        var enemy = view.Visible.OrderBy(v => v.Distance + (v.Id == _target ? -12 : 0)).FirstOrDefault();
        if (enemy?.Id != _target)
        {
            _target = enemy?.Id;
            _reactionUntil = now + _skill.ReactionSeconds;
        }
        if (enemy is not null) { _lastSeen = enemy.Position; _lastSeenAt = now; }
        var objective = ObjectiveGoal(view, team, objectives);
        var intent = objective is null ? "Search" : "Objective";
        if (objective is not null) _goal = objective;
        else if (_lastSeen is not null && now - _lastSeenAt < _skill.MemorySeconds) { _goal = _lastSeen; intent = "Investigate"; }
        else if (rally is not null && Distance(view.Position, rally) > 12 && view.SearchPoints.Count > 0)
        {
            // Enemy spawn/base geometry is public map knowledge, unlike live enemy locations.
            var approaches = view.SearchPoints.OrderBy(p => Distance(p, rally)).Take(3).ToArray();
            _goal = approaches[ordinal % approaches.Length];
            intent = "Advance";
        }
        else if (view.SearchPoints.Count > 0 && (_goal is null || Distance(view.Position, _goal) < 5 || now > _nextSearch))
        {
            // Visit distinct navigable vantage points, retaining each destination until reached or timed out.
            _goal = view.SearchPoints[(ordinal * 7 + _searchIndex++ * 11) % view.SearchPoints.Count];
            _nextSearch = now + 18;
        }
        var error = enemy is null ? 0 : enemy.AimError + Math.Sin(now * 1.3 + ordinal) * _skill.AimErrorRadians;
        var turret = Math.Clamp(error * 1.5, -1, 1);
        var fire = enemy is not null && enemy.FireClear && Math.Abs(error) < 0.045 && now >= _reactionUntil && view.CanFire;
        var hold = false;
        if (enemy is not null)
        {
            if (view.HealthRatio < 0.3 && view.Cover is not null)
            { _goal = view.Cover; intent = "Take cover"; }
            else if (!view.CanFire && view.Cover is not null && enemy.Distance < 45)
            { _goal = view.Cover; intent = "Reload in cover"; }
            else if (objective is null)
            {
                _goal = enemy.Position;
                hold = enemy.Distance < 55 && enemy.Distance > 16;
                intent = hold ? "Engage" : "Reposition";
            }
        }
        if (objective is not null && Distance(view.Position, objective) < 3) hold = true;
        double throttle = hold ? 0 : Math.Clamp(1 - Math.Abs(view.PathAngle) / 1.3, 0, 0.9);
        double steer = hold ? 0 : Math.Clamp(view.PathAngle * 1.8, -1, 1);
        if (!view.HasPath || view.Blocked) throttle = 0;
        if (enemy is not null && enemy.Distance < 13 && objective is null) throttle = -0.5;
        if (!hold && view.HasPath && (throttle > 0.2 || view.Blocked))
        {
            _progressAt ??= view.Position;
            if (now - _progressSince > 2.2)
            {
                if (Distance(_progressAt, view.Position) < 0.65) _reverseUntil = now + 0.85;
                _progressSince = now;
                _progressAt = view.Position;
            }
            if (now < _reverseUntil) { throttle = -0.55; steer = ordinal % 2 == 0 ? 0.7 : -0.7; intent = "Unstick"; }
        }
        else { _progressSince = now; _progressAt = view.Position; }
        return _previous = new(view.Id, throttle, steer, turret, fire, _goal, intent,
            enemy is null ? null : enemy.AimYaw + Math.Sin(now * 1.3 + ordinal) * _skill.AimErrorRadians);
    }

    private Vector3Dto? ObjectiveGoal(BotObservation view, string team, BattleObjectivesPayload? state)
    {
        if (state is null) return null;
        if (state.Mode == "CP" && state.Points.Count > 0)
        {
            var candidates = state.Points.Where(p => p.Owner != team || p.Contested).ToArray();
            if (candidates.Length == 0) candidates = state.Points.ToArray();
            // Stable assignment spreads the squad over objectives instead of stacking every bot on one point.
            var assigned = candidates.OrderBy(p => p.Id, StringComparer.Ordinal).ToArray();
            return assigned[ordinal % assigned.Length].Position;
        }
        if (state.Mode == "CTF")
        {
            var own = state.Flags.FirstOrDefault(f => f.Team == team);
            var other = state.Flags.FirstOrDefault(f => f.Team != team);
            if (own is null || other is null) return null;
            if (other.CarrierId == view.Id) return own.BasePosition;
            if (own.State == "dropped") return own.Position;
            // The public flag location is a game objective; hidden enemies are never injected as combat targets.
            if (ordinal % 3 == 2 && own.State == "base") return own.BasePosition;
            return other.CarrierId is null ? other.Position : own.BasePosition;
        }
        return null;
    }
    public static double Distance(Vector3Dto a, Vector3Dto b)
        => Math.Sqrt(Math.Pow(a.X - b.X, 2) + Math.Pow(a.Y - b.Y, 2) + Math.Pow(a.Z - b.Z, 2));
}
