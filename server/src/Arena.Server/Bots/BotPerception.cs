using System.Text.Json.Serialization;
using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

// Sensors and own state only. Unrestricted physics actor replication is a separate channel.
public sealed record BotVisible(string Id, Vector3Dto Position, double Distance, double AimError,
    bool FireClear, double AimYaw = 0, double HealUrgency = 0, string? TurretId = null, int TurretModification = 0,
    string? HullId = null, int HullModification = 0, IReadOnlyList<string>? Effects = null, double? GunYaw = null, double Exposure = 1,
    // The hull's body centre: its motion is tracked by it, while Position is the part of it in sight (aimed at).
    Vector3Dto? Centre = null);
public sealed record BotAlly(string Id, Vector3Dto Position, double Health = 1);
public sealed record BotPickup(string Id, string Kind, Vector3Dto Position);
/// <summary>A mine the bot sees (<see cref="BotMineSight"/>): where it lies and whether it is armed.</summary>
public sealed record BotMine(string Id, Vector3Dto Position, bool Armed);
/// <summary>
/// Something coming at the bot (bot plan phase 11, bot_threats.gd): a <c>shell</c> in flight or a railgun <c>charge</c>
/// pointed at it, from <paramref name="From"/>; it arrives in <paramref name="Time"/> seconds and passes <paramref name="Miss"/>
/// metres from the hull's centre, at a point <paramref name="Ahead"/> metres along the bot's forward axis and
/// <paramref name="Side"/> along its right.
/// </summary>
public sealed record BotThreat(string From, string Kind, double Time, double Miss, double Ahead, double Side);
public sealed record BotPosition(Vector3Dto Position, double Travel, double Exposure, bool FireClear);
public sealed record BotWeapon(string Id = "smoky", string Family = "hitscan", double Range = 80,
    double PreferredRange = 35, double MinimumRange = 13, double ProjectileSpeed = 0,
    double ChargeSeconds = 0, double Energy = 1, bool Charging = false, double ChargeTotal = 0, double ConeHalfAngle = 0,
    double SplashRadius = 0);
public sealed record BotObservation(string Id, Vector3Dto Position, double PathAngle, double WaypointDistance,
    bool HasPath, bool Blocked, bool Active, bool CanFire, double HealthRatio,
    IReadOnlyList<BotVisible> Visible, IReadOnlyList<Vector3Dto> SearchPoints, Vector3Dto? Cover,
    double SampleTime = 0, int Incarnation = 0, double Speed = 0, double TurnAhead = 0,
    double Avoidance = 0, bool Yield = false, bool RearClear = true,
    BotWeapon? Weapon = null, IReadOnlyList<BotAlly>? Allies = null,
    IReadOnlyList<BotPosition>? Positions = null, Vector3Dto? Muzzle = null, double? GunYaw = null,
    IReadOnlyList<BotPickup>? Pickups = null, IReadOnlyList<string>? Effects = null,
    IReadOnlyList<BotVisible>? Support = null, Vector3Dto? Velocity = null, double ObservedAt = 0,
    IReadOnlyList<BotMine>? Mines = null, IReadOnlyList<BotThreat>? Incoming = null,
    // The gold box's truce and the players it does not spare (BotGoldCoordinator; attached by the hub, like the mines).
    BotTruceZone? Truce = null, IReadOnlyList<string>? Aggressors = null,
    // The hull's heading (the game's yaw) and whether there is floor 4 m ahead: the fighting motor drives by them (BotMotor).
    double? HullYaw = null, bool FrontFloor = true);
public sealed record BotControl(string Id, double Throttle, double Steer, double Turret, bool Fire,
    // Written even when null: a missing key would leave the worker driving to its previous goal.
    [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)] Vector3Dto? Goal,
    string Intent, double? AimYaw = null, string? Target = null,
    Vector3Dto? AimPoint = null, string Role = "roam", string Reason = "", int Recovery = 0,
    bool Replan = false, IReadOnlyList<Vector3Dto>? Avoid = null, bool KeepSpun = false, Vector3Dto? SplashAt = null,
    // While a truce holds: whom the worker's weapon bridge may still hit in or across the zone.
    IReadOnlyList<string>? Aggressors = null,
    // Diagnostics (BOT_STATS): the first gate that held the shot at the target, or null.
    string? FireHold = null,
    // How fast the aim yaw turns (rad/s): the worker carries the turret along it between commands, as a mouse would.
    double? AimYawRate = null);

public sealed class BotMemory
{
    public sealed record Track(Vector3Dto Position, Vector3Dto Velocity, double SeenAt, int Samples)
    {
        public double Confidence(double now, double duration) => Math.Clamp(1 - (now - SeenAt) / duration, 0, 1);
    }
    private readonly Dictionary<string, Track> _tracks = new(StringComparer.Ordinal);
    private readonly List<string> _expired = [];
    private double _sample = double.NegativeInfinity;
    public Track? Get(string? id) => id is null ? null : _tracks.GetValueOrDefault(id);
    public void Clear() { _tracks.Clear(); _sample = double.NegativeInfinity; }
    public bool Observe(BotObservation view, double now, double duration)
    {
        var sample = view.SampleTime > 0 ? view.SampleTime : now;
        if (sample <= _sample) return false;
        var dt = sample - _sample;
        _sample = sample;
        foreach (var enemy in view.Visible)
        {
            // Tracked by its body centre: the part of it in sight hops along the hull as cover changes, which is no motion.
            var at = enemy.Centre ?? enemy.Position;
            var velocity = new Vector3Dto(0, 0, 0);
            var count = 1;
            if (_tracks.TryGetValue(enemy.Id, out var previous) && dt is > .03 and < .7 && now - previous.SeenAt < .7)
            {
                var measured = Scale(Subtract(at, previous.Position), 1 / dt);
                if (Length(measured) < 40)
                {
                    velocity = Add(Scale(previous.Velocity, .35), Scale(measured, .65));
                    count = previous.Samples + 1;
                }
            }
            _tracks[enemy.Id] = new(at, velocity, now, count);
        }
        _expired.Clear();
        foreach (var (id, track) in _tracks) if (now - track.SeenAt > duration) _expired.Add(id);
        foreach (var id in _expired) _tracks.Remove(id);
        return true;
    }
    // Actual projectile families have no gravity. Bound prediction and ignore hidden live velocity.
    public static Vector3Dto Intercept(Vector3Dto origin, Vector3Dto target, Vector3Dto velocity,
        double speed, double horizon, double delay = 0)
    {
        var relative = Subtract(target, origin);
        var a = Dot(velocity, velocity) - speed * speed;
        var b = 2 * Dot(relative, velocity);
        var c = Dot(relative, relative);
        double time = 0;
        if (speed > 0)
        {
            var discriminant = b * b - 4 * a * c;
            if (Math.Abs(a) < .0001) time = b < 0 ? -c / b : 0;
            else if (discriminant >= 0)
            {
                var root = Math.Sqrt(discriminant);
                var t1 = (-b - root) / (2 * a);
                var t2 = (-b + root) / (2 * a);
                time = t1 > 0 && t2 > 0 ? Math.Min(t1, t2) : Math.Max(t1, t2);
            }
        }
        return Add(target, Scale(velocity, Math.Clamp(time + delay, 0, horizon)));
    }
    public static Vector3Dto Add(Vector3Dto a, Vector3Dto b) => new(a.X + b.X, a.Y + b.Y, a.Z + b.Z);
    public static Vector3Dto Subtract(Vector3Dto a, Vector3Dto b) => new(a.X - b.X, a.Y - b.Y, a.Z - b.Z);
    public static Vector3Dto Scale(Vector3Dto a, double scale) => new(a.X * scale, a.Y * scale, a.Z * scale);
    public static double Dot(Vector3Dto a, Vector3Dto b) => a.X * b.X + a.Y * b.Y + a.Z * b.Z;
    public static double Length(Vector3Dto a) => Math.Sqrt(Dot(a, a));
}
