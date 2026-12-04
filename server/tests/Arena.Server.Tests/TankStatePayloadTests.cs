using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The wire shape of <c>battle.tank.state</c>, <c>battle.tank.states</c> and the <c>loadout</c> on a <c>PlayerRef</c>
/// (PROTOCOL.md), decoded and encoded with the one shared <see cref="ArenaJson.Options"/> exactly as
/// <see cref="CombatPayloadTests"/> does for the combat messages: camelCase names, the integers a Godot client sends as
/// integral floats read leniently, and a null omitted instead of written.
/// </summary>
public sealed class TankStatePayloadTests
{
    private static readonly JsonSerializerOptions Json = ArenaJson.Options;

    private const string FullFrame = """
    {"seq":42,"incarnation":3,"snap":true,"sentMs":123456,
     "position":{"x":12.5,"y":0.75,"z":-40.0},
     "rotation":{"x":0.0,"y":0.7071068,"z":0.0,"w":0.7071068},
     "linearVelocity":{"x":1.5,"y":0.0,"z":-8.0},
     "angularVelocity":{"x":0.0,"y":0.5,"z":0.0},
     "turretYaw":0.25,"turretRate":-0.1,"throttle":1,"steer":-1}
    """;

    // ── client → server ──────────────────────────────────────────────────────────

    [Fact]
    public void BattleTankState_DecodesTheDocumentedPayload()
    {
        var request = JsonSerializer.Deserialize<BattleTankStateRequest>(FullFrame, Json);

        Assert.NotNull(request);
        Assert.Equal(42, request.Seq);
        Assert.Equal(3, request.Incarnation);
        Assert.True(request.Snap);
        Assert.Equal(123456, request.SentMs);
        Assert.Equal(new Vector3Dto(12.5, 0.75, -40.0), request.Position);
        Assert.Equal(new QuaternionDto(0.0, 0.7071068, 0.0, 0.7071068), request.Rotation);
        Assert.Equal(new Vector3Dto(1.5, 0.0, -8.0), request.LinearVelocity);
        Assert.Equal(new Vector3Dto(0.0, 0.5, 0.0), request.AngularVelocity);
        Assert.Equal(0.25, request.TurretYaw);
        Assert.Equal(-0.1, request.TurretRate);
        Assert.Equal(1, request.Throttle);
        Assert.Equal(-1, request.Steer);
    }

    [Fact]
    public void BattleTankState_AcceptsTheIntegralFloatsGodotSends()
    {
        // Godot stores every JSON number as a float, so "7.0" has to read as the integer 7 (LenientInt32JsonConverter) —
        // for the two counters, the clock and both control bits.
        const string frame = """
        {"seq":7.0,"incarnation":2.0,"snap":false,"sentMs":9000.0,
         "position":{"x":0,"y":0,"z":0},"rotation":{"x":0,"y":0,"z":0,"w":1},
         "linearVelocity":{"x":0,"y":0,"z":0},"angularVelocity":{"x":0,"y":0,"z":0},
         "turretYaw":0,"turretRate":0,"throttle":-1.0,"steer":1.0}
        """;

        var request = JsonSerializer.Deserialize<BattleTankStateRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal(7, request.Seq);
        Assert.Equal(2, request.Incarnation);
        Assert.Equal(9000, request.SentMs);
        Assert.Equal(-1, request.Throttle);
        Assert.Equal(1, request.Steer);
    }

    [Theory]
    [InlineData("seq", "1.5")]
    [InlineData("incarnation", "0.25")]
    [InlineData("sentMs", "10.5")]
    [InlineData("throttle", "0.5")]
    [InlineData("steer", "-0.5")]
    [InlineData("seq", "3000000000")] // past Int32
    public void BattleTankState_WithAFractionalOrOutOfRangeInteger_FailsToDecode(string member, string value)
        => Assert.Throws<JsonException>(() => JsonSerializer.Deserialize<BattleTankStateRequest>(
            "{\"" + member + "\":" + value + "}", Json));

    [Fact]
    public void BattleTankState_WithANumberBeyondDouble_DecodesAsInfinity_SoTheFiniteCheckRefusesIt()
    {
        // JSON has no way to write a non-finite number, but a literal past double's range parses to ±∞ rather than
        // failing — which is exactly why the contract's "non-finite → invalid_payload" check has to exist.
        var request = JsonSerializer.Deserialize<BattleTankStateRequest>(
            FullFrame.Replace("\"turretYaw\":0.25", "\"turretYaw\":1e999", StringComparison.Ordinal), Json);

        Assert.NotNull(request);
        Assert.True(double.IsPositiveInfinity(request.TurretYaw!.Value));
        Assert.False(TankStateService.TryCreate("p-1", request, out _));
    }

    [Fact]
    public void BattleTankState_WithAStringWhereANumberBelongs_FailsToDecode()
        => Assert.Throws<JsonException>(() => JsonSerializer.Deserialize<BattleTankStateRequest>(
            """{"turretRate":"fast"}""", Json));

    [Fact]
    public void BattleTankState_WithAMissingMember_DecodesItAsNull_SoValidationCanRefuseIt()
    {
        var request = JsonSerializer.Deserialize<BattleTankStateRequest>("""{"seq":1}""", Json);

        Assert.NotNull(request);
        Assert.Null(request.Position);
        Assert.Null(request.Rotation);
        Assert.Null(request.Snap);
        Assert.Null(request.Throttle);
        Assert.False(TankStateService.TryCreate("p-1", request, out _));
    }

    // ── the optional carrier (docs/RSC_PORT_SPEC.md §6.2 R6) ─────────────────────

    private const string CarrierObject = """
    {"playerId":"p-2","position":{"x":0.25,"y":1.485,"z":-0.5},"rotation":{"x":0.0,"y":0.0871557,"z":0.0,"w":0.9961947},
     "linearVelocity":{"x":0.0,"y":0.0,"z":-0.125},"angularVelocity":{"x":0.0,"y":0.03125,"z":0.0}}
    """;

    private static string FrameWithCarrier(string carrier = CarrierObject)
        => FullFrame.TrimEnd().TrimEnd('}') + ",\"carrier\":" + carrier + "}";

    [Fact]
    public void BattleTankState_WithoutACarrier_DecodesItAsNull_AndIsStillAccepted()
    {
        var request = JsonSerializer.Deserialize<BattleTankStateRequest>(FullFrame, Json);

        Assert.NotNull(request);
        Assert.Null(request.Carrier);
        Assert.True(TankStateService.TryCreate("p-1", request, out var state));
        Assert.Null(state.Carrier);
    }

    [Fact]
    public void BattleTankState_DecodesTheOptionalCarrier()
    {
        var request = JsonSerializer.Deserialize<BattleTankStateRequest>(FrameWithCarrier(), Json);

        Assert.NotNull(request);
        Assert.Equal(new TankCarrierDto(
            "p-2",
            new Vector3Dto(0.25, 1.485, -0.5),
            new QuaternionDto(0.0, 0.0871557, 0.0, 0.9961947),
            new Vector3Dto(0.0, 0.0, -0.125),
            new Vector3Dto(0.0, 0.03125, 0.0)), request.Carrier);
        // The absolute pose beside it is read exactly as before.
        Assert.Equal(new Vector3Dto(12.5, 0.75, -40.0), request.Position);
    }

    [Theory]
    [InlineData("playerId")]
    [InlineData("position")]
    [InlineData("rotation")]
    [InlineData("linearVelocity")]
    [InlineData("angularVelocity")]
    public void BattleTankState_WithACarrierThatLacksAMember_FailsToDecode(string member)
    {
        var carrier = System.Text.Json.Nodes.JsonNode.Parse(CarrierObject)!.AsObject();
        Assert.True(carrier.Remove(member));

        Assert.Throws<JsonException>(() => JsonSerializer.Deserialize<BattleTankStateRequest>(FrameWithCarrier(carrier.ToJsonString()), Json));
    }

    [Fact]
    public void BattleTankState_WithACarrierVectorThatLacksAComponent_FailsToDecode()
        => Assert.Throws<JsonException>(() => JsonSerializer.Deserialize<BattleTankStateRequest>(
            FrameWithCarrier(CarrierObject.Replace("\"y\":1.485,", string.Empty, StringComparison.Ordinal)), Json));

    [Fact]
    public void BattleTankState_WithANullCarrier_DecodesAsNoCarrier()
    {
        var request = JsonSerializer.Deserialize<BattleTankStateRequest>(FrameWithCarrier("null"), Json);

        Assert.NotNull(request);
        Assert.Null(request.Carrier);
        Assert.True(TankStateService.TryCreate("p-1", request, out _));
    }

    [Fact]
    public void BattleTankStatePayload_WithACarrier_WritesItAsANestedCamelCaseObject_AndRoundTrips()
    {
        var payload = TankStateTestData.Payload("p-7") with { Carrier = TankStateTestData.Carrier("p-2") };

        var json = JsonSerializer.Serialize(payload, Json);
        using var document = JsonDocument.Parse(json);
        var root = document.RootElement;
        var carrier = root.GetProperty("carrier");

        Assert.Equal("p-2", carrier.GetProperty("playerId").GetString());
        Assert.Equal(1.485, carrier.GetProperty("position").GetProperty("y").GetDouble());
        Assert.Equal(0.9961947, carrier.GetProperty("rotation").GetProperty("w").GetDouble());
        Assert.Equal(-0.125, carrier.GetProperty("linearVelocity").GetProperty("z").GetDouble());
        Assert.Equal(0.03125, carrier.GetProperty("angularVelocity").GetProperty("y").GetDouble());
        Assert.Equal(5, carrier.EnumerateObject().Count());
        // The thirteen members of every state, plus the one optional object.
        Assert.Equal(14, root.EnumerateObject().Count());
        Assert.Equal(payload, JsonSerializer.Deserialize<BattleTankStatePayload>(json, Json));
    }

    [Fact]
    public void BattleTankStatePayload_RelaysTheCarrierUntouched()
    {
        var request = JsonSerializer.Deserialize<BattleTankStateRequest>(FrameWithCarrier(), Json);
        Assert.NotNull(request);
        Assert.True(TankStateService.TryCreate("p-9", request, out var state));

        var relayed = JsonSerializer.Deserialize<BattleTankStatePayload>(JsonSerializer.Serialize(state, Json), Json);

        Assert.NotNull(relayed);
        Assert.Equal(request.Carrier, relayed.Carrier);
        Assert.Equal(request.Position, relayed.Position); // and the absolute pose with it
    }

    // ── server → client ──────────────────────────────────────────────────────────

    [Fact]
    public void BattleTankStatePayload_SerializesEveryMemberInCamelCase()
    {
        var json = JsonSerializer.Serialize(TankStateTestData.Payload("p-7", seq: 5, incarnation: 2, snap: true, sentMs: 777), Json);
        using var document = JsonDocument.Parse(json);
        var root = document.RootElement;

        Assert.Equal("p-7", root.GetProperty("playerId").GetString());
        Assert.Equal(5, root.GetProperty("seq").GetInt32());
        Assert.Equal(2, root.GetProperty("incarnation").GetInt32());
        Assert.True(root.GetProperty("snap").GetBoolean());
        Assert.Equal(777, root.GetProperty("sentMs").GetInt32());
        Assert.Equal(12.5, root.GetProperty("position").GetProperty("x").GetDouble());
        Assert.Equal(0.7071068, root.GetProperty("rotation").GetProperty("w").GetDouble());
        Assert.Equal(-8.0, root.GetProperty("linearVelocity").GetProperty("z").GetDouble());
        Assert.Equal(0.5, root.GetProperty("angularVelocity").GetProperty("y").GetDouble());
        Assert.Equal(0.25, root.GetProperty("turretYaw").GetDouble());
        Assert.Equal(-0.1, root.GetProperty("turretRate").GetDouble());
        Assert.Equal(1, root.GetProperty("throttle").GetInt32());
        Assert.Equal(-1, root.GetProperty("steer").GetInt32());

        // The contract is "exactly the request's members plus playerId": nothing else rides along.
        Assert.Equal(13, root.EnumerateObject().Count());
    }

    [Fact]
    public void BattleTankStatePayload_RoundTrips()
    {
        var payload = TankStateTestData.Payload("p-7", seq: 5, incarnation: 2, snap: true, sentMs: 777);

        Assert.Equal(payload, JsonSerializer.Deserialize<BattleTankStatePayload>(JsonSerializer.Serialize(payload, Json), Json));
    }

    [Fact]
    public void BattleTankStatePayload_RelaysTheRequestValuesUntouched()
    {
        var request = JsonSerializer.Deserialize<BattleTankStateRequest>(FullFrame, Json);
        Assert.NotNull(request);
        Assert.True(TankStateService.TryCreate("p-9", request, out var state));

        // Nothing is re-quantised, clamped or rewritten (sentMs included): each member is the very value that came in.
        var relayed = JsonSerializer.Deserialize<BattleTankStatePayload>(JsonSerializer.Serialize(state, Json), Json);
        Assert.NotNull(relayed);
        Assert.Equal("p-9", relayed.PlayerId);
        Assert.Equal(request.Seq, relayed.Seq);
        Assert.Equal(request.Incarnation, relayed.Incarnation);
        Assert.Equal(request.Snap, relayed.Snap);
        Assert.Equal(request.SentMs, relayed.SentMs);
        Assert.Equal(request.Position, relayed.Position);
        Assert.Equal(request.Rotation, relayed.Rotation);
        Assert.Equal(request.LinearVelocity, relayed.LinearVelocity);
        Assert.Equal(request.AngularVelocity, relayed.AngularVelocity);
        Assert.Equal(request.TurretYaw, relayed.TurretYaw);
        Assert.Equal(request.TurretRate, relayed.TurretRate);
        Assert.Equal(request.Throttle, relayed.Throttle);
        Assert.Equal(request.Steer, relayed.Steer);
    }

    [Fact]
    public void BattleTankStatesPayload_CarriesAStatesArray()
    {
        var payload = new BattleTankStatesPayload([TankStateTestData.Payload("p-1"), TankStateTestData.Payload("p-2", seq: 9)]);

        var json = JsonSerializer.Serialize(payload, Json);
        using var document = JsonDocument.Parse(json);
        var states = document.RootElement.GetProperty("states");

        Assert.Equal(JsonValueKind.Array, states.ValueKind);
        Assert.Equal(2, states.GetArrayLength());
        Assert.Equal("p-1", states[0].GetProperty("playerId").GetString());
        Assert.Equal(9, states[1].GetProperty("seq").GetInt32());
    }

    [Fact]
    public void MessageTypes_UseTheContractNames()
    {
        Assert.Equal("battle.tank.state", MessageTypes.BattleTankState);
        Assert.Equal("battle.tank.states", MessageTypes.BattleTankStates);
    }

    // ── PlayerRef.loadout ────────────────────────────────────────────────────────

    [Fact]
    public void PlayerRef_OmitsTheLoadoutWhenItIsNull()
    {
        var json = JsonSerializer.Serialize(new PlayerRefDto("p-1", "Nika"), Json);

        // Absent, never null: the same rule pingMs follows, and the client's cue to fall back to its defaults.
        Assert.DoesNotContain("loadout", json, StringComparison.Ordinal);
    }

    [Fact]
    public void PlayerRef_PublishesTheLoadoutAsANestedCamelCaseObject()
    {
        var player = new PlayerRefDto("p-1", "Nika", Loadout: new TankLoadoutDto("viking", 2, "railgun", 1, "cobalt"));

        var json = JsonSerializer.Serialize(player, Json);
        using var document = JsonDocument.Parse(json);
        var loadout = document.RootElement.GetProperty("loadout");

        Assert.Equal("viking", loadout.GetProperty("hullId").GetString());
        Assert.Equal(2, loadout.GetProperty("hullModification").GetInt32());
        Assert.Equal("railgun", loadout.GetProperty("turretId").GetString());
        Assert.Equal(1, loadout.GetProperty("turretModification").GetInt32());
        Assert.Equal("cobalt", loadout.GetProperty("paintId").GetString());
        // The five look values only: the two skins are omitted while null (docs/GARAGE_2017_2019_SPEC.md §6.2), so a stock
        // tank's loadout stays about 90 bytes.
        Assert.Equal(5, loadout.EnumerateObject().Count());
        Assert.Equal(player, JsonSerializer.Deserialize<PlayerRefDto>(json, Json));
    }

    [Fact]
    public void PlayerRef_Loadout_WritesTheSkins_WhenSet()
    {
        // docs/GARAGE_2017_2019_SPEC.md §6.2 / §7: turretSkinId, hullSkinId.
        var player = new PlayerRefDto("p-1", "Nika", Loadout: new TankLoadoutDto("viking", 2, "railgun", 1, "cobalt",
            TurretSkinId: "railgun_xt", HullSkinId: "viking_lc"));

        var json = JsonSerializer.Serialize(player, Json);
        using var document = JsonDocument.Parse(json);
        var loadout = document.RootElement.GetProperty("loadout");

        Assert.Equal("railgun_xt", loadout.GetProperty("turretSkinId").GetString());
        Assert.Equal("viking_lc", loadout.GetProperty("hullSkinId").GetString());
        Assert.Equal(7, loadout.EnumerateObject().Count());
        Assert.Equal(player, JsonSerializer.Deserialize<PlayerRefDto>(json, Json));
    }

    [Fact]
    public void PlayerRef_ConstructedTheOldWay_StillCompilesAndCarriesNoLoadout()
    {
        // The three existing hand-built call shapes: (id, name), (id, name, ping) and named counters.
        Assert.Null(new PlayerRefDto("p-1", "Nika").Loadout);
        Assert.Null(new PlayerRefDto("p-1", "Nika", 42).Loadout);
        Assert.Null(new PlayerRefDto("p-1", "Nika", 42, Kills: 3, Deaths: 1, Score: 30).Loadout);
    }

}
