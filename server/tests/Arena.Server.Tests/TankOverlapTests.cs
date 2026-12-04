using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The tank-versus-tank box and its test (<see cref="TankOverlap"/>) on the fixtures the client's own contact test is
/// asserted against (client/game/tools/tank_contact_check.gd, scenario "math"), so the server's overlap monitor judges two stored
/// poses exactly as the owners' contact passes do (docs/PHYSICS_SPEC.md "Tank-versus-tank contact"; RSC's 3D box test,
/// docs/RSC_PORT_SPEC.md §6.2 R4-R5).
/// </summary>
public sealed class TankOverlapTests
{
    private const double Tolerance = 0.0005;

    private static readonly HullGeometry.HullBox Hunter = HullGeometry.Of("hunter");
    private static readonly HullGeometry.HullBox Wasp = HullGeometry.Of("wasp");
    private static readonly HullGeometry.HullBox Mammoth = HullGeometry.Of("mammoth");

    [Fact]
    public void TheBox_IsTheHullLessTheTrackClearance_WithTheClientsFloor()
    {
        // RSC Tank.as:502-507: h = meshZ − (25 − 10) = mesh height − 15 cm.
        Assert.Equal(1.335, TankOverlap.BoxHeight(Hunter), 6);
        Assert.Equal(TankOverlap.MinBoxHeightMetres, TankOverlap.BoxHeight(new HullGeometry.HullBox(5.0, 3.0, 0.3)), 6);
    }

    [Fact]
    public void SideBySide_ThreeMetresApart_OverlapByThirtyCentimetres_PushedMinusX()
    {
        var a = Tank(Hunter, 0.0, 0.0, 0.0, 0.0);
        var b = Tank(Hunter, 3.0, 0.0, 0.0, 0.0);

        var hit = Assert.NotNull(TankOverlap.Penetration(a, b));

        Assert.Equal(0.30, hit.Depth, Tolerance);
        Assert.Equal(-1.0, hit.NormalX, Tolerance);
        Assert.Equal(0.0, hit.NormalZ, Tolerance);
    }

    [Fact]
    public void Swapped_ReversesTheNormal_AndKeepsTheDepth()
    {
        var a = Tank(Hunter, 0.0, 0.0, 0.0, 0.0);
        var b = Tank(Hunter, 3.0, 0.0, 0.0, 0.0);

        var forward = Assert.NotNull(TankOverlap.Penetration(a, b));
        var back = Assert.NotNull(TankOverlap.Penetration(b, a));

        Assert.Equal(forward.Depth, back.Depth, 9);
        Assert.Equal(-forward.NormalX, back.NormalX, 9);
        Assert.Equal(-forward.NormalZ, back.NormalZ, 9);
    }

    [Fact]
    public void YawedNinetyDegrees_AtFourMetres_OverlapsByTwentySevenCentimetres()
    {
        // 1.65 (A's half width) + 2.62 (B's half length, now along X) − 4.0.
        var hit = Assert.NotNull(TankOverlap.Penetration(Tank(Hunter, 0.0, 0.0, 0.0, 0.0), Tank(Hunter, 4.0, 0.0, 0.0, 90.0)));

        Assert.Equal(0.27, hit.Depth, Tolerance);
        Assert.Equal(-1.0, hit.NormalX, Tolerance);
    }

    [Fact]
    public void TwoMetresHigher_DoesNotTouchABoxOneMetreThirtyThreeTall()
    {
        Assert.Null(TankOverlap.Penetration(Tank(Hunter, 0.0, 0.0, 0.0, 0.0), Tank(Hunter, 3.0, 2.0, 0.0, 0.0)));
    }

    [Fact]
    public void AWaspWithAMammothFiveMetresAhead_OverlapsByFortyTwoCentimetres_PushedBack()
    {
        // 2.31 + 3.11 − 5.0; forward is −Z, so the wasp is pushed toward +Z.
        var hit = Assert.NotNull(TankOverlap.Penetration(Tank(Wasp, 0.0, 0.0, 0.0, 0.0), Tank(Mammoth, 0.0, 0.0, -5.0, 0.0)));

        Assert.Equal(0.42, hit.Depth, Tolerance);
        Assert.Equal(0.0, hit.NormalX, Tolerance);
        Assert.Equal(1.0, hit.NormalZ, Tolerance);
    }

    [Fact]
    public void AnObliquePair_AgreesWithTheClientsFixture()
    {
        // tools/tank_contact_check.gd "math 6": hunter yawed 30° at the origin, hunter yawed −20° at (3.6, 0, 1.0) — 0.99 m
        // on the ground, less than the 1.335 m box is tall, so the least overlap is still sideways (B's right axis).
        var hit = Assert.NotNull(TankOverlap.Penetration(Tank(Hunter, 0.0, 0.0, 0.0, 30.0), Tank(Hunter, 3.6, 0.0, 1.0, -20.0)));

        Assert.Equal(0.9927, hit.Depth, Tolerance);
        Assert.Equal(-0.9397, hit.NormalX, Tolerance);
        Assert.Equal(-0.3420, hit.NormalZ, Tolerance);
        Assert.Equal(0.0, hit.NormalY, Tolerance);
    }

    [Fact]
    public void ADeeperObliquePair_AtTheSameLevel_IsStillASidewaysOverlap_TheStackGate()
    {
        // "math 6b": the same pair at (2.5, 0, 1.0) overlaps 2.03 m on the ground — more than the 1.335 m box is tall — so
        // RSC's plain minimum (BoxBoxCollider.as:59-191) would be the up axis. The two stand at the same level, though: their
        // overlap along up is the whole box, not a stack's, and the stack gate (TankOverlap.StackAxisMinUp, ASSUMPTION A-23)
        // keeps the least sideways axis — what a pose a latency old can put two tanks into, and what must be parted sideways.
        var hit = Assert.NotNull(TankOverlap.Penetration(Tank(Hunter, 0.0, 0.0, 0.0, 30.0), Tank(Hunter, 2.5, 0.0, 1.0, -20.0)));

        Assert.Equal(2.0264, hit.Depth, Tolerance);
        Assert.Equal(-0.9397, hit.NormalX, Tolerance);
        Assert.Equal(-0.3420, hit.NormalZ, Tolerance);
        Assert.Equal(0.0, hit.NormalY, Tolerance);
    }

    [Fact]
    public void ABoxSunkPastTheMiddleOfAnother_IsNoLongerAStack()
    {
        // The gate's edge: A's box 0.60 m into the top of B's is still stacked (under half the 1.335 m box) and is separated
        // along the vertical; 0.70 m in, it is not, and the answer is the least sideways axis — here the width, 3.30 m.
        var top = TankOverlap.BoxHeight(Hunter);
        var stacked = Assert.NotNull(TankOverlap.Penetration(Tank(Hunter, 0.0, top - 0.60, 0.0, 0.0), Tank(Hunter, 0.0, 0.0, 0.0, 0.0)));
        var sunk = Assert.NotNull(TankOverlap.Penetration(Tank(Hunter, 0.0, top - 0.70, 0.0, 0.0), Tank(Hunter, 0.0, 0.0, 0.0, 0.0)));

        Assert.Equal(0.60, stacked.Depth, Tolerance);
        Assert.Equal(1.0, stacked.NormalY, Tolerance);
        Assert.Equal(3.30, sunk.Depth, Tolerance);
        Assert.Equal(0.0, sunk.NormalY, Tolerance);
    }

    [Fact]
    public void ABoxSunkIntoTheTopOfAnother_HasAVerticalNormal_FromTheLowerBoxUp()
    {
        // "math 8": A's box 0.10 m into the top of B's (docs/RSC_PORT_SPEC.md §6.1 item 6) — a stack, not a sideways overlap.
        var top = TankOverlap.BoxHeight(Hunter);
        var hit = Assert.NotNull(TankOverlap.Penetration(Tank(Hunter, 0.0, top - 0.10, 0.0, 0.0), Tank(Hunter, 0.0, 0.0, 0.0, 0.0)));

        Assert.Equal(0.10, hit.Depth, Tolerance);
        Assert.Equal(1.0, hit.NormalY, Tolerance);
        Assert.Equal(0.0, hit.NormalX, Tolerance);
        Assert.Equal(0.0, hit.NormalZ, Tolerance);
    }

    [Fact]
    public void ARiderAtItsRidingHeight_DoesNotOverlapItsCarrier()
    {
        // "math 8b": a rider's box rests 0.15 m over its carrier's top (§6.1 item 7), whatever its place and heading on the roof.
        var top = TankOverlap.BoxHeight(Hunter);

        Assert.Null(TankOverlap.Penetration(Tank(Hunter, 0.3, top + 0.15, -0.4, 10.0), Tank(Hunter, 0.0, 0.0, 0.0, 0.0)));
    }

    [Fact]
    public void APitchedPair_TakesItsNormalFromTheTiltedBox()
    {
        // B pitched 10° nose-up, its front face against A's back: the least overlap is along one of the two hulls' tilted
        // forward axes (RSC's test has no ground plane), so the normal leans out of the horizontal but stays far from vertical.
        var pitch = 10.0 * Math.PI / 180.0;
        var a = TankOverlap.Footprint(new Vector3Dto(0.0, 0.0, 0.0), null, Hunter);
        var b = TankOverlap.Footprint(new Vector3Dto(0.0, 0.0, -5.0), new QuaternionDto(Math.Sin(pitch / 2.0), 0.0, 0.0, Math.Cos(pitch / 2.0)), Hunter);

        var hit = Assert.NotNull(TankOverlap.Penetration(a, b));

        Assert.True(hit.NormalZ > 0.9, $"normal ({hit.NormalX}, {hit.NormalY}, {hit.NormalZ}) points from B back toward A");
        Assert.True(Math.Abs(hit.NormalY) < 0.5);
        Assert.Equal(1.0, Math.Sqrt((hit.NormalX * hit.NormalX) + (hit.NormalY * hit.NormalY) + (hit.NormalZ * hit.NormalZ)), 9);
    }

    [Fact]
    public void APitchedHull_TakesItsFootprintFromTheTiltedCorners()
    {
        // tools/tank_contact_check.gd "math 7": pitched 20° nose-up, the ground spans 0.5·(L·cos 20° + H·sin 20°).
        var pitch = 20.0 * Math.PI / 180.0;
        var rotation = new QuaternionDto(Math.Sin(pitch / 2.0), 0.0, 0.0, Math.Cos(pitch / 2.0));

        var footprint = TankOverlap.Footprint(new Vector3Dto(0.0, 0.0, 0.0), rotation, Hunter);

        Assert.Equal(0.5 * ((5.24 * Math.Cos(pitch)) + (1.335 * Math.Sin(pitch))), footprint.HalfForward, Tolerance);
        Assert.Equal(1.65, footprint.HalfRight, Tolerance);
    }

    [Fact]
    public void AMissingOrDegenerateRotation_ReadsAsUpright()
    {
        var upright = TankOverlap.Footprint(new Vector3Dto(1.0, 0.0, 2.0), new QuaternionDto(0.0, 0.0, 0.0, 1.0), Hunter);

        Assert.Equal(upright, TankOverlap.Footprint(new Vector3Dto(1.0, 0.0, 2.0), null, Hunter));
        Assert.Equal(upright, TankOverlap.Footprint(new Vector3Dto(1.0, 0.0, 2.0), new QuaternionDto(0.0, 0.0, 0.0, 0.0), Hunter));
        Assert.Equal(2.62, upright.HalfForward, Tolerance);
        Assert.Equal(0.0, upright.MinY, Tolerance);
        Assert.Equal(1.335, upright.MaxY, Tolerance);
    }

    [Fact]
    public void FarApart_OrJustClear_IsNoOverlap()
    {
        Assert.Null(TankOverlap.Penetration(Tank(Hunter, 0.0, 0.0, 0.0, 0.0), Tank(Hunter, 30.0, 0.0, 0.0, 0.0)));
        Assert.Null(TankOverlap.Penetration(Tank(Hunter, 0.0, 0.0, 0.0, 0.0), Tank(Hunter, 3.31, 0.0, 0.0, 0.0)));
    }

    /// <summary>A tank of <paramref name="hull"/> whose pose origin is (x, y, z), yawed <paramref name="yawDegrees"/> about +Y.</summary>
    internal static TankFootprint Tank(HullGeometry.HullBox hull, double x, double y, double z, double yawDegrees)
    {
        var yaw = yawDegrees * Math.PI / 180.0;
        return TankOverlap.Footprint(new Vector3Dto(x, y, z), new QuaternionDto(0.0, Math.Sin(yaw / 2.0), 0.0, Math.Cos(yaw / 2.0)), hull);
    }
}
