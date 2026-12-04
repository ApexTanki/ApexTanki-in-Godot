using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

/// <summary>
/// A fighting bot's footwork (bot plan phase 11, review gap G4 — it used to stand still while it fought): a gun with reach
/// strafes between the worker's firing lanes on alternating sides of the line to its target; a melee gun circles its
/// target at its reach. Each leg lasts a random while (Bots:Expert StrafeMinSeconds..StrafeMaxSeconds), so the reversals
/// never fall into a rhythm a player could time, and a leg ends early once its goal is reached, so the bot never parks.
/// A lane or an orbit point never lies on top of a friend (Bots:Expert SeparationMetres). One per bot; seeded.
/// </summary>
public sealed class BotStrafe(int seed)
{
    /// <summary>A leg ends once the bot is this close to its goal (the brain holds still within 2.2 m of a goal).</summary>
    private const double ArrivedMetres = 3;

    /// <summary>ASSUMPTION (AI tuning): how far to the side a lane lies when the worker offered none on that side.</summary>
    private const double SideStepMetres = 8;

    /// <summary>ASSUMPTION (AI tuning): a melee orbit steps a sixth of the circle per leg and turns back on three legs in ten.</summary>
    private const double OrbitStep = Math.PI / 3;
    private const double OrbitReverseChance = .3;

    private readonly Random _random = new(seed);
    private int _side = 1;
    private double _until;
    private string? _orbitTarget;
    private double _orbitAngle;
    private int _orbitTurn = 1;

    /// <summary>The next firing lane against <paramref name="enemy"/>: fire-clear, in the weapon's range, on this leg's side.</summary>
    public Vector3Dto Lane(BotObservation view, BotVisible enemy, BotWeapon weapon, double now, Vector3Dto? goal, BotTuning tuning)
    {
        if (now >= _until || Arrived(view, goal))
        {
            _side = -_side;
            _until = now + Leg(tuning);
        }

        var at = BotVec.From(view.Position);
        var toward = BotVec.From(enemy.Position) - at;
        var right = new BotVec(-toward.Z, 0, toward.X) * (1 / Math.Max(1e-6, Math.Sqrt((toward.X * toward.X) + (toward.Z * toward.Z))));
        for (var attempt = 0; attempt < 2; attempt++)
        {
            if (Best(view, enemy, weapon, at, right, tuning) is { } lane) return lane;
            var step = (at + (right * (_side * SideStepMetres))).ToDto();
            if (ClearOfFriends(view, step, tuning)) return step;
            _side = -_side; // no room on this side: the other one
        }

        return (at + (right * (_side * SideStepMetres))).ToDto();
    }

    /// <summary>The next point of a circle round <paramref name="enemy"/> at the melee gun's reach.</summary>
    public Vector3Dto Orbit(BotObservation view, BotVisible enemy, BotWeapon weapon, double now, Vector3Dto? goal, BotTuning tuning)
    {
        var centre = BotVec.From(enemy.Position);
        if (_orbitTarget != enemy.Id)
        {
            var from = BotVec.From(view.Position) - centre;
            (_orbitTarget, _orbitAngle, _until) = (enemy.Id, Math.Atan2(from.X, from.Z), 0);
        }

        if (now >= _until || Arrived(view, goal))
        {
            _orbitAngle += _orbitTurn * OrbitStep;
            if (_random.NextDouble() < OrbitReverseChance) _orbitTurn = -_orbitTurn;
            _until = now + Leg(tuning);
        }

        var radius = Math.Max(weapon.MinimumRange + 1, weapon.PreferredRange * .8);
        var point = centre + (new BotVec(Math.Sin(_orbitAngle), 0, Math.Cos(_orbitAngle)) * radius);
        return new Vector3Dto(point.X, view.Position.Y, point.Z);
    }

    private Vector3Dto? Best(BotObservation view, BotVisible enemy, BotWeapon weapon, BotVec at, BotVec right, BotTuning tuning)
    {
        var preferred = Math.Max(weapon.PreferredRange, 10);
        Vector3Dto? best = null;
        var bestScore = double.NegativeInfinity;
        foreach (var candidate in view.Positions ?? [])
        {
            if (!candidate.FireClear) continue;
            var lateral = (BotVec.From(candidate.Position) - at).Dot(right);
            if (Math.Sign(lateral) != _side || Math.Abs(lateral) < ArrivedMetres) continue;
            var range = BotBrain.Distance(candidate.Position, enemy.Position);
            if (range < weapon.MinimumRange || range > weapon.PreferredRange * 1.55) continue;
            if (!ClearOfFriends(view, candidate.Position, tuning)) continue;
            var score = -(candidate.Travel / 30) - (candidate.Exposure * .4) - (Math.Abs(range - weapon.PreferredRange) / preferred * .3);
            if (score > bestScore) (best, bestScore) = (candidate.Position, score);
        }

        return best;
    }

    private static bool ClearOfFriends(BotObservation view, Vector3Dto point, BotTuning tuning)
    {
        var room = Math.Clamp(tuning.SeparationMetres, 0, 20);
        foreach (var friend in view.Allies ?? [])
            if (BotBrain.Distance(friend.Position, point) < room) return false;
        return true;
    }

    private static bool Arrived(BotObservation view, Vector3Dto? goal) => goal is not null && BotBrain.Distance(view.Position, goal) < ArrivedMetres;

    private double Leg(BotTuning tuning)
    {
        var shortest = Math.Clamp(tuning.StrafeMinSeconds, .2, 10);
        var longest = Math.Clamp(tuning.StrafeMaxSeconds, shortest, 10);
        return shortest + (_random.NextDouble() * (longest - shortest));
    }
}
