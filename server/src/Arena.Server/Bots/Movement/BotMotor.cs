using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

/// <summary>
/// What the fighting motor drives by: the bot's place, hull heading (the game's yaw) and speed, its target, its weapon's
/// preferred and minimum range, its hull's weight class, and whether a wall or a drop lies ahead or behind.
/// </summary>
public readonly record struct BotFight(Vector3Dto Position, double HullYaw, double Speed, Vector3Dto Target,
    double PreferredRange, double MinimumRange, BotHullWeight Weight, bool Blocked, bool RearClear, bool FrontFloor,
    IReadOnlyList<Vector3Dto>? Friends = null, double GunError = 0);

/// <summary>A tank's two controls: throttle (−1 full reverse … 1 full ahead) and steer (positive turns the yaw up).</summary>
/// <param name="Boxed">Blocked both ways: the motor cannot fight from here and the bot should take another position.</param>
public readonly record struct BotDrive(double Throttle, double Steer, bool Boxed = false);

/// <summary>
/// A bot's footwork in a fight, as a tank's (owner report of 2026-10-02: bots moved erratically and turned in place;
/// docs/BOT_TACTICS_RESEARCH.md — strong players never stand still, circle their target, reverse the circling when the
/// enemy's turret catches up, keep their weapon's range, and turn hull and turret together). A light or medium hull drives
/// along the tangent to its target, bent toward or away from it to hold its weapon's range, and changes direction by
/// reversing — never by turning round, so its turret only has the target's own motion to follow — at irregular intervals
/// (Bots:Expert StrafeMinSeconds..StrafeMaxSeconds), and at once when a wall, a drop or a stall stops it. A heavy hull
/// faces its enemy and rocks back and forth along the line to it (TW/PT: Titan and Mammoth hold their ground and keep their
/// front to the enemy). One per bot; seeded. The hull's own speed and turn rate are the physics', from the catalog.
/// </summary>
public sealed class BotMotor(int seed)
{
    /// <summary>
    /// ASSUMPTION (AI tuning): the tangent bends by this much per range's worth of distance off the preferred range, at
    /// most <see cref="MaxBend"/> radians; the steer is this many times the heading error; a hull more than
    /// <see cref="TurnFirstRadians"/> off its heading turns before it drives; under <see cref="StallSpeed"/> m/s for
    /// <see cref="StallSeconds"/> with the throttle on is a stall; a heavy hull's rocking legs are this share of a strafe leg;
    /// the forward/reverse choice keeps its side until the turn it needs is this far past a right angle.
    /// </summary>
    private const double RangeBend = 1.2, MaxBend = .7, SteerGain = 2, TurnFirstRadians = 1.2, StallSpeed = .5,
        StallSeconds = .8, HeavyLegShare = .5, ChoiceHysteresis = .35;

    /// <summary>ASSUMPTION (AI tuning): a friend this near, within this angle of the way the bot is driving, shuts that way.</summary>
    private const double FriendGapMetres = 8, FriendConeRadians = Math.PI / 4;

    /// <summary>ASSUMPTION (AI tuning): a gun more than this far off its target turns the hull with it.</summary>
    private const double HullAssistRadians = .5;

    /// <summary>ASSUMPTION (AI tuning): a gun within this of its target is on it; the drive may then steer either way.</summary>
    private const double GunOnRadians = .1;

    private readonly Random _random = new(seed);
    private int _side;
    private double _legUntil = double.NegativeInfinity;
    private double _stalledSince = double.NaN;
    private bool _reversing;

    public BotDrive Fight(BotFight fight, double now, BotTuning tuning)
    {
        if (_side == 0) _side = _random.Next(2) == 0 ? -1 : 1;
        if (now >= _legUntil) Flip(now, tuning, fight.Weight);
        var drive = Drive(fight);
        // A wall or a drop the way it is going: the other way, at once; both ways shut: it cannot fight from here.
        if (Shut(fight, drive.Throttle))
        {
            Flip(now, tuning, fight.Weight);
            drive = Drive(fight);
            if (Shut(fight, drive.Throttle)) return new(0, drive.Steer, Boxed: true);
        }
        if (Math.Abs(drive.Throttle) > .3 && fight.Speed < StallSpeed)
        {
            if (double.IsNaN(_stalledSince)) _stalledSince = now;
            else if (now - _stalledSince > StallSeconds)
            {
                _stalledSince = double.NaN;
                Flip(now, tuning, fight.Weight);
                drive = Drive(fight);
            }
        }
        else _stalledSince = double.NaN;
        // Hull and turret turn together: a gun far off its target is helped round by the hull's own turn.
        if (Math.Abs(fight.GunError) > HullAssistRadians) drive = drive with { Steer = Math.Sign(fight.GunError) };
        // ... and while the gun is still off, the hull never turns against it (it would drag the gun off again).
        else if (Math.Abs(fight.GunError) > GunOnRadians && Math.Sign(drive.Steer) == -Math.Sign(fight.GunError)) drive = drive with { Steer = 0 };
        return drive;
    }

    private BotDrive Drive(BotFight fight)
    {
        var to = BotVec.From(fight.Target) - BotVec.From(fight.Position);
        to = new BotVec(to.X, 0, to.Z);
        var distance = to.Length;
        var bearing = to.Yaw;
        var preferred = Math.Max(fight.PreferredRange, 1);
        double heading;
        int direction;
        if (fight.Weight == BotHullWeight.Heavy)
        {
            // Front to the enemy; out of its range it only closes in or backs off.
            heading = bearing;
            direction = distance > preferred * 1.3 ? 1 : distance < fight.MinimumRange ? -1 : _side;
        }
        else
        {
            var bend = Math.Clamp((distance - preferred) / preferred * RangeBend, -MaxBend, MaxBend);
            var motion = bearing + (_side * ((Math.PI / 2) - bend));
            // Ahead or astern, whichever turns the hull less — kept until the other is clearly better.
            var turn = Math.Abs(BotVec.WrapAngle(motion - fight.HullYaw));
            _reversing = _reversing ? turn > (Math.PI / 2) - ChoiceHysteresis : turn > (Math.PI / 2) + ChoiceHysteresis;
            heading = _reversing ? motion + Math.PI : motion;
            direction = _reversing ? -1 : 1;
        }
        var error = BotVec.WrapAngle(heading - fight.HullYaw);
        return new(direction * Math.Clamp(1 - (Math.Abs(error) / TurnFirstRadians), 0, 1), Math.Clamp(error * SteerGain, -1, 1));
    }

    /// <summary>
    /// Whether the way the bot is driving is shut: a wall or a drop, or a friend within <see cref="FriendGapMetres"/> down it
    /// (within <see cref="FriendConeRadians"/> of the line — TW/PT: avoid collisions; the owner's video showed bots pressed together).
    /// </summary>
    private static bool Shut(BotFight fight, double throttle)
        => throttle > 0 ? fight.Blocked || !fight.FrontFloor || FriendDown(fight, fight.HullYaw)
            : throttle < 0 && (!fight.RearClear || FriendDown(fight, fight.HullYaw + Math.PI));

    private static bool FriendDown(BotFight fight, double travelYaw)
    {
        foreach (var friend in fight.Friends ?? [])
        {
            var to = BotVec.From(friend) - BotVec.From(fight.Position);
            to = new BotVec(to.X, 0, to.Z);
            if (to.Length < FriendGapMetres && Math.Abs(BotVec.WrapAngle(to.Yaw - travelYaw)) < FriendConeRadians) return true;
        }
        return false;
    }

    private void Flip(double now, BotTuning tuning, BotHullWeight weight)
    {
        _side = -_side;
        var min = Math.Clamp(tuning.StrafeMinSeconds, .3, 10);
        var leg = min + (_random.NextDouble() * Math.Max(0, Math.Clamp(tuning.StrafeMaxSeconds, min, 20) - min));
        _legUntil = now + (weight == BotHullWeight.Heavy ? leg * HeavyLegShare : leg);
    }
}
