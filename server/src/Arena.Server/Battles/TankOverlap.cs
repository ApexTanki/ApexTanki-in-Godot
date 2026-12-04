using Arena.Contracts.Realtime;

namespace Arena.Server.Battles;

/// <summary>
/// One tank's tank-versus-tank box (docs/PHYSICS_SPEC.md "Tank-versus-tank contact"; docs/RSC_PORT_SPEC.md §6.2 R5): the
/// oriented box itself — its centre and its three unit axes in RSC's order (right, forward, up) with their half extents —
/// which <see cref="TankOverlap.Penetration"/> tests, and the same box laid flat on the ground plane (Godot X / Z) with the
/// height band it occupies, kept for the tools and the tests. Built by <see cref="TankOverlap.Footprint"/>.
/// </summary>
public readonly record struct TankFootprint(
    double CentreX,
    double CentreZ,
    double ForwardX,
    double ForwardZ,
    double RightX,
    double RightZ,
    double HalfForward,
    double HalfRight,
    double MinY,
    double MaxY)
{
    /// <summary>The box's centre, world metres.</summary>
    public (double X, double Y, double Z) BoxCentre { get; init; }

    /// <summary>The box's right axis (RSC's local X).</summary>
    public (double X, double Y, double Z) Axis0 { get; init; } = (1.0, 0.0, 0.0);

    /// <summary>The box's forward axis, Godot −Z (RSC's local Y).</summary>
    public (double X, double Y, double Z) Axis1 { get; init; } = (0.0, 0.0, -1.0);

    /// <summary>The box's up axis (RSC's local Z).</summary>
    public (double X, double Y, double Z) Axis2 { get; init; } = (0.0, 1.0, 0.0);

    /// <summary>Half extents along <see cref="Axis0"/>, <see cref="Axis1"/> and <see cref="Axis2"/>: width / 2, length / 2, height / 2.</summary>
    public (double X, double Y, double Z) HalfExtents { get; init; }

    /// <summary>The footprint's half diagonal.</summary>
    public double Radius => Math.Sqrt((HalfForward * HalfForward) + (HalfRight * HalfRight));

    /// <summary>The box's bounding-sphere radius: the broad phase of <see cref="TankOverlap.Penetration"/>.</summary>
    public double SphereRadius => Math.Sqrt((HalfExtents.X * HalfExtents.X) + (HalfExtents.Y * HalfExtents.Y) + (HalfExtents.Z * HalfExtents.Z));

    /// <summary>Half extent of the footprint along the unit ground-plane axis (<paramref name="x"/>, <paramref name="z"/>).</summary>
    public double ExtentAlong(double x, double z)
        => (Math.Abs((ForwardX * x) + (ForwardZ * z)) * HalfForward) + (Math.Abs((RightX * x) + (RightZ * z)) * HalfRight);

    /// <summary>
    /// Half the box's projection on the unit <paramref name="axis"/> — the first half of RSC's
    /// <c>BoxBoxCollider.getOverlapOnAxis</c> (<c>AS/alternativa/physics/collision/colliders/BoxBoxCollider.as:193-213</c>).
    /// </summary>
    public double ProjectedHalf((double X, double Y, double Z) axis)
        => (Math.Abs(TankOverlap.Dot(Axis0, axis)) * HalfExtents.X)
           + (Math.Abs(TankOverlap.Dot(Axis1, axis)) * HalfExtents.Y)
           + (Math.Abs(TankOverlap.Dot(Axis2, axis)) * HalfExtents.Z);
}

/// <summary>
/// What <see cref="TankOverlap.Penetration"/> found: how deep, and the unit normal from the second box toward the first —
/// fully 3D (<paramref name="NormalY"/> is its vertical part: a tank lying on another is separated along the vertical).
/// </summary>
public readonly record struct TankPenetration(double Depth, double NormalX, double NormalZ, double NormalY = 0.0);

/// <summary>
/// The server's mirror of the client's tank-versus-tank test (client/game/scenes/battle/tank_contact.gd, <c>TankContact</c>):
/// the same box, the same 3D separating-axis test, the same normal — so the overlap monitor (<see cref="TankOverlapMonitor"/>)
/// judges two stored poses exactly as the owners' own contact passes judge them. Both are asserted against the same fixtures
/// (tools/tank_contact_check.gd "math", TankOverlapTests).
/// <para>
/// The box is RSC's separate tank box (<c>Cuqubyci.byhory</c>, <c>AS/alternativa/tanks/battle/objects/tank/Cuqubyci.as:90-98</c>):
/// the hull's full width and length, as tall as the mesh less <see cref="TrackClearanceMetres"/>, standing on the pose origin —
/// which is the hull's bottom as the physics sees it (docs/PHYSICS_SPEC.md §3). The dimensions are <see cref="HullGeometry"/>'s
/// measured boxes. The test is RSC's <c>BoxBoxCollider.haveCollision</c> (<c>BoxBoxCollider.as:59-148</c>, docs/RSC_PORT_SPEC.md
/// §6.1 item 6, §6.2 R4-R5): the fifteen axes in RSC's order, an axis registered only when it overlaps by at least
/// <see cref="Epsilon"/> and replacing the least one only when smaller by more than it, the normal turned toward the first box
/// (<c>findContacts</c>, <c>:249-254</c>). (Before the RSC port this was a ground-plane test plus a height band, which read a
/// rider whose box dipped into its carrier's band as a deep sideways overlap.) One departure, shared with the client: the
/// stack gate (<see cref="StackAxisMinUp"/>) — a near-vertical axis is the normal only while the two boxes are stacked along
/// it, so two tanks stored at the same level deep inside each other are still a sideways overlap.
/// </para>
/// </summary>
public static class TankOverlap
{
    /// <summary>
    /// <c>meshHeight − (25 − 10)</c> source units (<c>AS/alternativa/tanks/battle/objects/tank/Tank.as:502-507</c>), metres: the
    /// mesh height the tank box leaves out — the client's <c>PlayerTank.TRACK_CLEARANCE</c>.
    /// </summary>
    public const double TrackClearanceMetres = 0.15;

    /// <summary>The box is never flatter than this (the client's <c>TankContact.MIN_BOX_HEIGHT</c>).</summary>
    public const double MinBoxHeightMetres = 0.2;

    /// <summary><c>new BoxBoxCollider(0.000001)</c> (<c>AS/obfuscation/kyre/TanksCollisionDetector.as:53-54</c>): the client's <c>TankContact.SAT_EPSILON</c>.</summary>
    public const double Epsilon = 0.000001;

    /// <summary><c>BoxBoxCollider.as:165</c>: an edge cross product shorter than this (squared) is skipped (the client's <c>EDGE_AXIS_MIN_LENGTH_SQUARED</c>).</summary>
    public const double EdgeAxisMinLengthSquared = 1e-10;

    /// <summary>The least overlap before any axis is tested (the client's <c>TankContact.SAT_START_OVERLAP</c>).</summary>
    public const double StartOverlap = 1e8;

    /// <summary>
    /// The stack gate (the client's <c>TankContact.STACK_AXIS_MIN_UP</c>, ASSUMPTION A-23): an axis with at least this much of
    /// world up in it is "vertical", cos 60°. Not RSC: there two tanks are bodies of one simulation and never overlap sideways
    /// by more than they are tall; here a pose a latency old can, and such a pair must still be read — and hinted — as a
    /// sideways overlap, not as a stack.
    /// </summary>
    public const double StackAxisMinUp = 0.5;

    /// <summary>The height of <paramref name="hull"/>'s tank box, metres.</summary>
    public static double BoxHeight(HullGeometry.HullBox hull) => Math.Max(hull.Height - TrackClearanceMetres, MinBoxHeightMetres);

    /// <summary>
    /// The box of a tank of <paramref name="hull"/> whose pose origin is <paramref name="position"/>, turned by
    /// <paramref name="rotation"/> (Godot axes: forward −Z, right +X, up +Y). A null or degenerate rotation reads as upright.
    /// </summary>
    public static TankFootprint Footprint(Vector3Dto position, QuaternionDto? rotation, HullGeometry.HullBox hull)
    {
        ArgumentNullException.ThrowIfNull(position);
        var (right, up, back) = Axes(rotation);
        var forwardX = back.X;
        var forwardZ = back.Z;
        var flat = Math.Sqrt((forwardX * forwardX) + (forwardZ * forwardZ));
        if (flat < 0.001)
        {
            // A hull standing on its nose: its right axis still lies in the ground plane.
            forwardX = -right.Z;
            forwardZ = right.X;
            flat = Math.Sqrt((forwardX * forwardX) + (forwardZ * forwardZ));
        }

        forwardX /= flat;
        forwardZ /= flat;
        var rightX = forwardZ;
        var rightZ = -forwardX;
        var height = BoxHeight(hull);
        double minF = double.PositiveInfinity, maxF = double.NegativeInfinity;
        double minR = double.PositiveInfinity, maxR = double.NegativeInfinity;
        double minY = double.PositiveInfinity, maxY = double.NegativeInfinity;
        for (var corner = 0; corner < 8; corner++)
        {
            var sx = (corner & 1) != 0 ? 0.5 : -0.5;
            var sz = (corner & 2) != 0 ? 0.5 : -0.5;
            var rise = (corner & 4) != 0 ? height : 0.0;
            var x = position.X + (right.X * hull.Width * sx) + (back.X * hull.Length * sz) + (up.X * rise);
            var y = position.Y + (right.Y * hull.Width * sx) + (back.Y * hull.Length * sz) + (up.Y * rise);
            var z = position.Z + (right.Z * hull.Width * sx) + (back.Z * hull.Length * sz) + (up.Z * rise);
            var alongF = (x * forwardX) + (z * forwardZ);
            var alongR = (x * rightX) + (z * rightZ);
            minF = Math.Min(minF, alongF);
            maxF = Math.Max(maxF, alongF);
            minR = Math.Min(minR, alongR);
            maxR = Math.Max(maxR, alongR);
            minY = Math.Min(minY, y);
            maxY = Math.Max(maxY, y);
        }

        var centreF = (maxF + minF) * 0.5;
        var centreR = (maxR + minR) * 0.5;
        var halfHeight = height * 0.5;
        return new TankFootprint(
            (forwardX * centreF) + (rightX * centreR),
            (forwardZ * centreF) + (rightZ * centreR),
            forwardX, forwardZ, rightX, rightZ,
            (maxF - minF) * 0.5, (maxR - minR) * 0.5, minY, maxY)
        {
            BoxCentre = (position.X + (up.X * halfHeight), position.Y + (up.Y * halfHeight), position.Z + (up.Z * halfHeight)),
            Axis0 = right,
            Axis1 = (-back.X, -back.Y, -back.Z),
            Axis2 = up,
            HalfExtents = (hull.Width * 0.5, hull.Length * 0.5, halfHeight),
        };
    }

    /// <summary>
    /// The overlap of <paramref name="a"/> and <paramref name="b"/> along their least-overlapping axis of RSC's 3D
    /// separating-axis test (<c>BoxBoxCollider.haveCollision</c>, <c>AS/alternativa/physics/collision/colliders/BoxBoxCollider.as:59-191</c>):
    /// A's right, forward and up, B's, then the nine cross products <c>a_i × b_j</c>, each by <c>getOverlapOnAxis</c>
    /// (<c>:193-239</c>) — with the unit normal from <paramref name="b"/> toward <paramref name="a"/> (<c>findContacts</c>,
    /// <c>:249-254</c>), or null when they do not overlap — the client's <c>TankContact.penetration</c> without the manifold. On a
    /// tie the earlier axis wins, so swapping the two reverses the normal and keeps the depth.
    /// </summary>
    public static TankPenetration? Penetration(in TankFootprint a, in TankFootprint b)
    {
        (double X, double Y, double Z) offset = (a.BoxCentre.X - b.BoxCentre.X, a.BoxCentre.Y - b.BoxCentre.Y, a.BoxCentre.Z - b.BoxCentre.Z);
        var reach = a.SphereRadius + b.SphereRadius;
        if (Dot(offset, offset) >= reach * reach)
        {
            return null;
        }

        var least = StartOverlap;
        (double X, double Y, double Z) leastAxis = (0.0, 1.0, 0.0);
        // RSC's own minimum over every axis: the answer when the stack gate leaves no axis at all (two hulls on their sides).
        var plain = StartOverlap;
        (double X, double Y, double Z) plainAxis = (0.0, 1.0, 0.0);
        for (var index = 0; index < 6; index++)
        {
            var axis = index switch
            {
                0 => a.Axis0,
                1 => a.Axis1,
                2 => a.Axis2,
                3 => b.Axis0,
                4 => b.Axis1,
                _ => b.Axis2,
            };
            if (!Register(a, b, axis, offset, ref least, ref leastAxis, ref plain, ref plainAxis))
            {
                return null;
            }
        }

        for (var i = 0; i < 3; i++)
        {
            var axisA = i switch { 0 => a.Axis0, 1 => a.Axis1, _ => a.Axis2 };
            for (var j = 0; j < 3; j++)
            {
                var axisB = j switch { 0 => b.Axis0, 1 => b.Axis1, _ => b.Axis2 };
                var cross = (
                    (axisA.Y * axisB.Z) - (axisA.Z * axisB.Y),
                    (axisA.Z * axisB.X) - (axisA.X * axisB.Z),
                    (axisA.X * axisB.Y) - (axisA.Y * axisB.X));
                var lengthSquared = Dot(cross, cross);
                if (lengthSquared < EdgeAxisMinLengthSquared)
                {
                    continue;
                }

                var length = Math.Sqrt(lengthSquared);
                if (!Register(a, b, (cross.Item1 / length, cross.Item2 / length, cross.Item3 / length), offset, ref least, ref leastAxis, ref plain, ref plainAxis))
                {
                    return null;
                }
            }
        }

        if (least >= StartOverlap)
        {
            least = plain;
            leastAxis = plainAxis;
        }

        if (Dot(leastAxis, offset) < 0.0)
        {
            leastAxis = (-leastAxis.X, -leastAxis.Y, -leastAxis.Z);
        }

        return new TankPenetration(least, leastAxis.X, leastAxis.Z, leastAxis.Y);
    }

    /// <summary>The dot product of two 3-vectors.</summary>
    internal static double Dot((double X, double Y, double Z) a, (double X, double Y, double Z) b)
        => (a.X * b.X) + (a.Y * b.Y) + (a.Z * b.Z);

    /// <summary>
    /// <c>getOverlapOnAxis</c> and <c>registerOverlap</c> (<c>BoxBoxCollider.as:177-239</c>): false when the boxes are apart
    /// along <paramref name="axis"/> (overlap below <see cref="Epsilon"/>); otherwise the least overlap so far is replaced when
    /// this one is smaller by more than <see cref="Epsilon"/> — and passes the stack gate (the client's
    /// <c>TankContact._axis_admitted</c>, ASSUMPTION A-23): an axis closer to vertical than to horizontal
    /// (<c>|axis.y|</c> at least <see cref="StackAxisMinUp"/>) is the normal only while the boxes are stacked along it, their
    /// overlap on it less than half of the smaller box's extent on it. <paramref name="plain"/> keeps RSC's ungated minimum.
    /// </summary>
    private static bool Register(
        in TankFootprint a,
        in TankFootprint b,
        (double X, double Y, double Z) axis,
        (double X, double Y, double Z) offset,
        ref double least,
        ref (double X, double Y, double Z) leastAxis,
        ref double plain,
        ref (double X, double Y, double Z) plainAxis)
    {
        var halfA = a.ProjectedHalf(axis);
        var halfB = b.ProjectedHalf(axis);
        var overlap = halfA + halfB - Math.Abs(Dot(offset, axis));
        if (overlap < Epsilon)
        {
            return false;
        }

        if (overlap + Epsilon < plain)
        {
            plain = overlap;
            plainAxis = axis;
        }

        var admitted = Math.Abs(axis.Y) < StackAxisMinUp || overlap < Math.Min(halfA, halfB);
        if (admitted && overlap + Epsilon < least)
        {
            least = overlap;
            leastAxis = axis;
        }

        return true;
    }

    /// <summary>
    /// The three axes of <paramref name="q"/> — right (+X), up (+Y) and back (+Z; forward is its opposite) — the columns of
    /// the rotation matrix, as Godot's <c>Basis(Quaternion)</c> builds them; the identity for a missing or degenerate one.
    /// </summary>
    private static ((double X, double Y, double Z) Right, (double X, double Y, double Z) Up, (double X, double Y, double Z) Back) Axes(QuaternionDto? q)
    {
        if (q is null)
        {
            return ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0));
        }

        var lengthSquared = (q.X * q.X) + (q.Y * q.Y) + (q.Z * q.Z) + (q.W * q.W);
        if (!double.IsFinite(lengthSquared) || lengthSquared < 1e-6)
        {
            return ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0));
        }

        var s = 2.0 / lengthSquared;
        double xx = q.X * q.X * s, yy = q.Y * q.Y * s, zz = q.Z * q.Z * s;
        double xy = q.X * q.Y * s, xz = q.X * q.Z * s, yz = q.Y * q.Z * s;
        double wx = q.W * q.X * s, wy = q.W * q.Y * s, wz = q.W * q.Z * s;
        return (
            (1.0 - (yy + zz), xy + wz, xz - wy),
            (xy - wz, 1.0 - (xx + zz), yz + wx),
            (xz + wy, yz - wx, 1.0 - (xx + yy)));
    }
}
