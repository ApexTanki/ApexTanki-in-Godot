using Arena.Contracts.Realtime;

namespace Arena.Server.Tests.Support;

/// <summary>
/// Ready-made <c>battle.tank.state</c> values for the tests. Every sample is a plausible pose, so a test that needs a
/// bad one changes exactly the member it is about.
/// </summary>
internal static class TankStateTestData
{
    public static readonly Vector3Dto SamplePosition = new(12.5, 0.75, -40.0);
    public static readonly QuaternionDto SampleRotation = new(0.0, 0.7071068, 0.0, 0.7071068);
    public static readonly Vector3Dto SampleLinearVelocity = new(1.5, 0.0, -8.0);
    public static readonly Vector3Dto SampleAngularVelocity = new(0.0, 0.5, 0.0);

    /// <summary>
    /// A rider's <c>carrier</c> (docs/RSC_PORT_SPEC.md §6.2 R6): standing on <paramref name="playerId"/>'s roof, 1.485 m
    /// over that tank's origin and a little off its centre, turned a few degrees on it, creeping across it.
    /// </summary>
    public static TankCarrierDto Carrier(string playerId = "p-carrier")
        => new(
            playerId,
            new Vector3Dto(0.25, 1.485, -0.5),
            new QuaternionDto(0.0, 0.0871557, 0.0, 0.9961947),
            new Vector3Dto(0.0, 0.0, -0.125),
            new Vector3Dto(0.0, 0.03125, 0.0));

    /// <summary>A valid request the way a client sends it.</summary>
    public static BattleTankStateRequest Request(int seq = 1, int incarnation = 0, bool snap = false, int sentMs = 1_000)
        => new(
            seq, incarnation, snap, sentMs,
            SamplePosition, SampleRotation, SampleLinearVelocity, SampleAngularVelocity,
            TurretYaw: 0.25, TurretRate: -0.1, Throttle: 1, Steer: -1);

    /// <summary>The state the server stores and relays for <see cref="Request"/>.</summary>
    public static BattleTankStatePayload Payload(string playerId = "p-1", int seq = 1, int incarnation = 0, bool snap = false, int sentMs = 1_000)
        => new(
            playerId, seq, incarnation, snap, sentMs,
            SamplePosition, SampleRotation, SampleLinearVelocity, SampleAngularVelocity,
            TurretYaw: 0.25, TurretRate: -0.1, Throttle: 1, Steer: -1);

    /// <summary>
    /// The request as a mutable wire object, keys in the exact camelCase names of the contract, so a socket test can drop
    /// or replace one member before it sends.
    /// </summary>
    public static Dictionary<string, object?> Wire(int seq = 1, int incarnation = 0, bool snap = false, int sentMs = 1_000)
        => new()
        {
            ["seq"] = seq,
            ["incarnation"] = incarnation,
            ["snap"] = snap,
            ["sentMs"] = sentMs,
            ["position"] = SamplePosition,
            ["rotation"] = SampleRotation,
            ["linearVelocity"] = SampleLinearVelocity,
            ["angularVelocity"] = SampleAngularVelocity,
            ["turretYaw"] = 0.25,
            ["turretRate"] = -0.1,
            ["throttle"] = 1,
            ["steer"] = -1,
        };
}
