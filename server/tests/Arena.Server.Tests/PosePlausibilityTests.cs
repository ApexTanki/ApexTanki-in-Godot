using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Final fix pass (pose plausibility): the pose the server's own checks read — the gold box and crate pickups, the mine's
/// placement, the flag and point contact (<see cref="TankStateService.Latest"/>, <see cref="TankStateService.LatestWithAge"/>,
/// <see cref="TankStateService.FreshSnapshot"/>) — cannot travel faster than <see cref="TankStateService.MaxPlausibleSpeed"/>
/// after a burst of <see cref="TankStateService.MaxPlausibleBurstMetres"/>, while the relay keeps every pose as sent. A
/// respawn is the one free jump, to the server's own spawn point. A scratch test had one teleporting pose onto the gold box
/// win its 1000 crystals.
/// </summary>
public sealed class PosePlausibilityTests
{
    private const string Battle = "battle-pose";
    private const string Player = "p-pose";

    private readonly FakeTimeProvider _clock = new();
    private readonly TankStateService _service;
    private int _seq;

    public PosePlausibilityTests()
    {
        _service = new TankStateService(_clock);
    }

    [Fact]
    public void AnHonestDrive_IsReadWhereItWasSent()
    {
        Store(At(0, 0, 0));
        for (var step = 1; step <= 20; step++)
        {
            _clock.AdvanceMilliseconds(50);
            Store(At(step * 0.6, 0, 0)); // 12 m/s, a wasp at full speed
        }

        AssertAt(At(12, 0, 0), _service.Latest(Battle, Player)!.Position);
    }

    [Fact]
    public void ATeleport_IsReadNoFurtherThanTheBurst_AndTheRelayKeepsThePoseAsSent()
    {
        Store(At(0, 0, 0));

        var relayed = Store(At(900, 0, 0));

        Assert.Equal(At(900, 0, 0), relayed.Position); // the stream is not judged
        Assert.Equal(At(900, 0, 0), Assert.Single(_service.Snapshot(Battle, "someone-else")).Position);
        AssertAt(At(TankStateService.MaxPlausibleBurstMetres, 0, 0), _service.Latest(Battle, Player)!.Position);
        AssertAt(At(TankStateService.MaxPlausibleBurstMetres, 0, 0), _service.LatestWithAge(Battle, Player)!.Value.State.Position);
        AssertAt(At(TankStateService.MaxPlausibleBurstMetres, 0, 0), Assert.Single(_service.FreshSnapshot(Battle, [Player])).Position);
    }

    [Fact]
    public void ATeleportedTank_CatchesUpAtThePlausibleSpeed()
    {
        Store(At(0, 0, 0));
        Store(At(100, 0, 0));

        _clock.AdvanceMilliseconds(1_000);
        Store(At(100, 0, 0));

        // 30 m of burst, then 30 m for the second: 60 m along, not 100.
        AssertAt(At(60, 0, 0), _service.Latest(Battle, Player)!.Position);
    }

    [Fact]
    public void BetweenPoses_TheReadPositionKeepsCatchingUp()
    {
        // A tank set down far away then sits still: it sends a keepalive every 2 s only, and the read position still moves.
        Store(At(0, 0, 0));
        Store(At(200, 0, 0));
        AssertAt(At(30, 0, 0), _service.Latest(Battle, Player)!.Position);

        _clock.AdvanceMilliseconds(2_000);
        AssertAt(At(90, 0, 0), _service.LatestWithAge(Battle, Player)!.Value.State.Position);

        _clock.AdvanceMilliseconds(4_000);
        AssertAt(At(200, 0, 0), _service.Latest(Battle, Player)!.Position);
    }

    [Fact]
    public void ARespawn_IsTheOneFreeJump_ToTheServersSpawnPoint()
    {
        Store(At(0, 0, 0));

        _service.Respawned(Battle, Player, incarnation: 2, spawnPosition: At(500, 0, 500));
        Assert.Null(_service.Latest(Battle, Player)); // the corpse's pose is gone
        Store(At(10, 0, 10), incarnation: 1); // a pose of the old life still in flight moves nothing
        Assert.Null(_service.Latest(Battle, Player));
        Store(At(500, 2, 500), incarnation: 2, snap: true); // the new life's snap, 2 m above the point

        AssertAt(At(500, 2, 500), _service.Latest(Battle, Player)!.Position);
    }

    [Fact]
    public void ASnap_IsNoFreeJump()
    {
        Store(At(0, 0, 0));

        Store(At(900, 0, 0), snap: true);

        AssertAt(At(TankStateService.MaxPlausibleBurstMetres, 0, 0), _service.Latest(Battle, Player)!.Position);
    }

    [Fact]
    public void ATeamSwitch_KeepsThePlausiblePosition()
    {
        Store(At(0, 0, 0));

        _service.ForgetKeepingPlausible(Battle, Player);
        Assert.Null(_service.Latest(Battle, Player));
        Store(At(900, 0, 0), snap: true);

        AssertAt(At(TankStateService.MaxPlausibleBurstMetres, 0, 0), _service.Latest(Battle, Player)!.Position);
    }

    private BattleTankStatePayload Store(Vector3Dto at, int incarnation = 1, bool snap = false)
    {
        var state = TankStateTestData.Payload(Player, seq: ++_seq, incarnation: incarnation, snap: snap) with { Position = at };
        Assert.NotEqual(TankStateVerdict.Stale, _service.TryStore(Battle, state));
        return state;
    }

    private static Vector3Dto At(double x, double y, double z) => new(x, y, z);

    /// <summary>The read position, to a micrometre (a fraction of a jump is not an exact double).</summary>
    private static void AssertAt(Vector3Dto expected, Vector3Dto actual)
    {
        Assert.Equal(expected.X, actual.X, 6);
        Assert.Equal(expected.Y, actual.Y, 6);
        Assert.Equal(expected.Z, actual.Z, 6);
    }
}
