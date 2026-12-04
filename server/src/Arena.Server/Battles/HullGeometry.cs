using Arena.Contracts.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// The collision box of every hull of the catalog, in metres, for the two server checks that need a tank's volume
/// rather than its pose origin (objectives port, owner request of 2026-09-24: TankiVerse parity; docs/OBJECTIVE_MODES.md):
/// <list type="bullet">
/// <item>the CP presence sphere is tested against the tank's BODY CENTRE — the reference's <c>tank.state.pos</c> is the
/// hull's mid height (docs/PHYSICS_SPEC.md "the source's body origin is the hull's mid height and this project's is the
/// hull's bottom"), while a stored pose (<c>battle.tank.state.position</c>) is the hull's bottom;</item>
/// <item>a client-reported flag touch is validated by the distance from that centre to the flag's trigger box, against
/// the hull's bounding-sphere radius (<see cref="HullBox.BoundingRadius"/>).</item>
/// </list>
/// The numbers are MEASURED, not chosen: they are the length × width × height <c>TankModel.build</c>
/// (client/game/scenes/garage/tank_model.gd) derives from the reference hull models for M0..M3 — the same box the client's
/// collision shapes are built from. Every modification of a hull measures the same except dictator M3, whose length
/// (6.578 m) is kept because it is the largest and the box is only ever used as an upper bound.
/// </summary>
public static class HullGeometry
{
    /// <summary>One hull's collision box.</summary>
    public readonly record struct HullBox(double Length, double Width, double Height)
    {
        /// <summary>Metres from the hull's bottom (the pose origin) to its body centre.</summary>
        public double HalfHeight => Height * 0.5;

        /// <summary>Radius of the sphere around the body centre that contains the whole box.</summary>
        public double BoundingRadius => Math.Sqrt((Length * Length) + (Width * Width) + (Height * Height)) * 0.5;
    }

    private static readonly Dictionary<string, HullBox> Boxes = new(StringComparer.OrdinalIgnoreCase)
    {
        ["wasp"] = new(4.620, 2.640, 1.485),
        ["hornet"] = new(5.121, 2.772, 1.346),
        ["hunter"] = new(5.240, 3.300, 1.485),
        ["dictator"] = new(6.578, 3.630, 1.980),
        ["viking"] = new(5.406, 3.428, 1.250),
        ["titan"] = new(6.105, 3.300, 1.650),
        ["mammoth"] = new(6.220, 3.698, 1.629),
    };

    /// <summary>
    /// The box used when the hull is unknown (no combat loadout yet, or an id the catalog does not have): hunter's, the
    /// same fallback <c>TankModel.build</c> uses for a model it cannot load (tank_model.gd: "falls back to hunter M0").
    /// </summary>
    public static HullBox Fallback => Boxes["hunter"];

    /// <summary>The box of <paramref name="hullId"/>, or <see cref="Fallback"/>.</summary>
    public static HullBox Of(string? hullId)
        => hullId is not null && Boxes.TryGetValue(hullId.Trim(), out var box) ? box : Fallback;

    /// <summary>
    /// The body centre of a tank whose pose origin (hull bottom) is <paramref name="position"/>: half the hull's height
    /// along the hull's own up axis, which <paramref name="rotation"/> turns (a tank on a slope leans its centre with it).
    /// A null or degenerate rotation reads as upright.
    /// </summary>
    public static Vector3Dto Centre(Vector3Dto position, QuaternionDto? rotation, HullBox hull)
    {
        var (upX, upY, upZ) = Up(rotation);
        var h = hull.HalfHeight;
        return new Vector3Dto(position.X + (upX * h), position.Y + (upY * h), position.Z + (upZ * h));
    }

    /// <summary>
    /// Whether the sphere of <paramref name="radius"/> at <paramref name="sphere"/> meets the hull's box (width along the hull's
    /// own X, height along its Y, length along its Z, centred on <see cref="Centre"/>) of a tank whose pose origin is
    /// <paramref name="position"/> — a mine's trigger sphere against a tank (mine_field.gd tests its 1 m sphere against the
    /// tank's collision body; the measured box stands in for that body, whose chamfered corners it slightly over-covers).
    /// </summary>
    public static bool SphereTouchesHull(Vector3Dto position, QuaternionDto? rotation, HullBox hull, Vector3Dto sphere, double radius)
    {
        var centre = Centre(position, rotation, hull);
        var (ax, ay, az) = Axes(rotation);
        var d = (X: sphere.X - centre.X, Y: sphere.Y - centre.Y, Z: sphere.Z - centre.Z);
        var gapX = Math.Max(0.0, Math.Abs(Dot(d, ax)) - (hull.Width * 0.5));
        var gapY = Math.Max(0.0, Math.Abs(Dot(d, ay)) - hull.HalfHeight);
        var gapZ = Math.Max(0.0, Math.Abs(Dot(d, az)) - (hull.Length * 0.5));
        return (gapX * gapX) + (gapY * gapY) + (gapZ * gapZ) <= radius * radius;
    }

    /// <summary>
    /// Whether the hull's box (as in <see cref="SphereTouchesHull"/>) meets the world-axis box at <paramref name="boxCentre"/>
    /// with half sizes <paramref name="halfX"/>, <paramref name="halfY"/>, <paramref name="halfZ"/> — a CTF flag's trigger box
    /// against a tank (objective_field.gd tests the flag's box against the tank's collision body). Two boxes are apart exactly
    /// when some axis separates them; the candidates are the three axes of each box and the nine cross products of a pair.
    /// </summary>
    public static bool HullTouchesBox(Vector3Dto position, QuaternionDto? rotation, HullBox hull, Vector3Dto boxCentre,
        double halfX, double halfY, double halfZ)
    {
        var centre = Centre(position, rotation, hull);
        var (ax, ay, az) = Axes(rotation);
        (double X, double Y, double Z)[] hullAxes = [ax, ay, az];
        double[] a = [hull.Width * 0.5, hull.HalfHeight, hull.Length * 0.5];
        double[] b = [halfX, halfY, halfZ];
        var d = (X: boxCentre.X - centre.X, Y: boxCentre.Y - centre.Y, Z: boxCentre.Z - centre.Z);
        // r[i, j]: the hull's axis i on the world axis j; t[i]: the offset on the hull's axis i. The small epsilon keeps two
        // nearly parallel edges from producing a zero cross axis that would "separate" boxes that touch.
        var r = new double[3, 3];
        var abs = new double[3, 3];
        var t = new double[3];
        for (var i = 0; i < 3; i++)
        {
            var axis = hullAxes[i];
            (r[i, 0], r[i, 1], r[i, 2]) = axis;
            for (var j = 0; j < 3; j++) abs[i, j] = Math.Abs(r[i, j]) + 1e-9;
            t[i] = Dot(d, axis);
        }

        for (var i = 0; i < 3; i++)
        {
            if (Math.Abs(t[i]) > a[i] + (b[0] * abs[i, 0]) + (b[1] * abs[i, 1]) + (b[2] * abs[i, 2])) return false;
        }

        for (var j = 0; j < 3; j++)
        {
            var along = (t[0] * r[0, j]) + (t[1] * r[1, j]) + (t[2] * r[2, j]);
            if (Math.Abs(along) > (a[0] * abs[0, j]) + (a[1] * abs[1, j]) + (a[2] * abs[2, j]) + b[j]) return false;
        }

        for (var i = 0; i < 3; i++)
        {
            int i1 = (i + 1) % 3, i2 = (i + 2) % 3;
            for (var j = 0; j < 3; j++)
            {
                int j1 = (j + 1) % 3, j2 = (j + 2) % 3;
                var ra = (a[i1] * abs[i2, j]) + (a[i2] * abs[i1, j]);
                var rb = (b[j1] * abs[i, j2]) + (b[j2] * abs[i, j1]);
                if (Math.Abs((t[i2] * r[i1, j]) - (t[i1] * r[i2, j])) > ra + rb) return false;
            }
        }

        return true;
    }

    /// <summary>
    /// The world position of <paramref name="local"/>, a point in the frame of a tank whose pose origin is
    /// <paramref name="position"/> and whose orientation is <paramref name="rotation"/>: what a rider's carrier-relative
    /// position means in the world (<c>TankStateService.WithCheckedCarrier</c>, docs/RSC_PORT_SPEC.md §6.2 R6).
    /// </summary>
    public static Vector3Dto ToWorld(Vector3Dto position, QuaternionDto? rotation, Vector3Dto local)
    {
        var (x, y, z) = Axes(rotation);
        return new Vector3Dto(
            position.X + (x.X * local.X) + (y.X * local.Y) + (z.X * local.Z),
            position.Y + (x.Y * local.X) + (y.Y * local.Y) + (z.Y * local.Z),
            position.Z + (x.Z * local.X) + (y.Z * local.Y) + (z.Z * local.Z));
    }

    /// <summary>The hull's own X, Y and Z axes (the rotated unit axes); the world's when the rotation is missing or degenerate.</summary>
    private static ((double X, double Y, double Z) X, (double X, double Y, double Z) Y, (double X, double Y, double Z) Z) Axes(QuaternionDto? q)
    {
        var lengthSquared = q is null ? 0.0 : (q.X * q.X) + (q.Y * q.Y) + (q.Z * q.Z) + (q.W * q.W);
        if (q is null || !double.IsFinite(lengthSquared) || lengthSquared < 1e-6)
        {
            return ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0));
        }

        var s = 2.0 / lengthSquared;
        var x = (1.0 - (((q.Y * q.Y) + (q.Z * q.Z)) * s), ((q.X * q.Y) + (q.W * q.Z)) * s, ((q.X * q.Z) - (q.W * q.Y)) * s);
        var z = (((q.X * q.Z) + (q.W * q.Y)) * s, ((q.Y * q.Z) - (q.W * q.X)) * s, 1.0 - (((q.X * q.X) + (q.Y * q.Y)) * s));
        return (x, Up(q), z);
    }

    private static double Dot((double X, double Y, double Z) a, (double X, double Y, double Z) b)
        => (a.X * b.X) + (a.Y * b.Y) + (a.Z * b.Z);

    /// <summary>The hull's up axis (the rotated +Y), unit length; +Y when the rotation is missing or degenerate.</summary>
    private static (double X, double Y, double Z) Up(QuaternionDto? q)
    {
        if (q is null)
        {
            return (0.0, 1.0, 0.0);
        }

        var lengthSquared = (q.X * q.X) + (q.Y * q.Y) + (q.Z * q.Z) + (q.W * q.W);
        if (!double.IsFinite(lengthSquared) || lengthSquared < 1e-6)
        {
            return (0.0, 1.0, 0.0);
        }

        var s = 2.0 / lengthSquared;
        var x = (q.X * q.Y * s) - (q.W * q.Z * s);
        var y = 1.0 - (((q.X * q.X) + (q.Z * q.Z)) * s);
        var z = (q.Y * q.Z * s) + (q.W * q.X * s);
        return (x, y, z);
    }
}
