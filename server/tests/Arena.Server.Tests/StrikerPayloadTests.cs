using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The striker's wire fields (docs/PROTOCOL.md; docs/STRIKER_SPEC.md section 6): the optional <c>rocketId</c>,
/// <c>targetId</c> and <c>salvoIndex</c> of <c>battle.shot</c> / <c>battle.shot.fired</c>, <c>rocketId</c> of
/// <c>battle.hit</c>, and the <c>battle.lock</c> pair — decoded and encoded with the one shared <see cref="ArenaJson.Options"/>.
/// Every one of them is optional and absent for the other eleven turrets, so a client that never heard of the striker is
/// not changed by them.
/// </summary>
public sealed class StrikerPayloadTests
{
    private static readonly JsonSerializerOptions Json = ArenaJson.Options;

    [Fact]
    public void BattleShot_DecodesARocketsFields_AndTheIntegralFloatsGodotSends()
    {
        const string frame = """
        {"turretId":"striker","modification":1.0,"muzzle":2.0,
         "origin":{"x":0,"y":1,"z":0},"direction":{"x":0,"y":0,"z":-1},"clientTimeMs":10.0,
         "rocketId":17.0,"targetId":"p-9","salvoIndex":3.0}
        """;

        var request = JsonSerializer.Deserialize<BattleShotRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal((17, "p-9", 3), (request.RocketId, request.TargetId, request.SalvoIndex));
    }

    [Fact]
    public void BattleShot_OfAnotherTurret_CarriesNoRocketFields()
    {
        var request = JsonSerializer.Deserialize<BattleShotRequest>(
            """{"turretId":"smoky","modification":0,"muzzle":0,"origin":{"x":0,"y":0,"z":0},"direction":{"x":0,"y":0,"z":1}}""", Json);

        Assert.NotNull(request);
        Assert.Null(request.RocketId);
        Assert.Null(request.TargetId);
        Assert.Null(request.SalvoIndex);
    }

    [Fact]
    public void BattleShot_WithAFractionalRocketId_FailsToDecode()
        => Assert.Throws<JsonException>(() => JsonSerializer.Deserialize<BattleShotRequest>(
            """{"turretId":"striker","modification":0,"rocketId":1.5}""", Json));

    [Fact]
    public void BattleHit_DecodesItsRocketId()
    {
        const string frame = """
        {"turretId":"striker","modification":0,"rocketId":12.0,
         "targets":[{"playerId":"p-1","point":{"x":1,"y":0,"z":0},"distance":3.0,"pierceIndex":0}]}
        """;

        var request = JsonSerializer.Deserialize<BattleHitRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal(12, request.RocketId);
    }

    [Theory]
    [InlineData("""{"turretId":"striker","modification":0,"targetId":"p-2"}""", "p-2")]
    [InlineData("""{"turretId":"striker","modification":0,"targetId":null}""", null)]
    [InlineData("""{"turretId":"striker","modification":0}""", null)]
    public void BattleLock_DecodesATargetOrItsAbsence(string frame, string? expected)
    {
        var request = JsonSerializer.Deserialize<BattleLockRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal("striker", request.TurretId);
        Assert.Equal(0, request.Modification);
        Assert.Equal(expected, request.TargetId);
    }

    [Fact]
    public void BattleShotFired_RelaysARocketsFields_AndLeavesThemOutOtherwise()
    {
        var origin = new Vector3Dto(0, 1, 0);
        var direction = new Vector3Dto(0, 0, -1);

        using var rocket = JsonDocument.Parse(JsonSerializer.Serialize(
            new BattleShotFiredPayload("p-1", "striker", 0, 1, origin, direction, null, 5, "p-2", 1), Json));
        using var plain = JsonDocument.Parse(JsonSerializer.Serialize(
            new BattleShotFiredPayload("p-1", "smoky", 0, 0, origin, direction), Json));

        Assert.Equal(5, rocket.RootElement.GetProperty("rocketId").GetInt32());
        Assert.Equal("p-2", rocket.RootElement.GetProperty("targetId").GetString());
        Assert.Equal(1, rocket.RootElement.GetProperty("salvoIndex").GetInt32());
        Assert.False(plain.RootElement.TryGetProperty("rocketId", out _));
        Assert.False(plain.RootElement.TryGetProperty("targetId", out _));
        Assert.False(plain.RootElement.TryGetProperty("salvoIndex", out _));
    }

    [Fact]
    public void BattleLockChanged_IsThePlayerTheTurretAndTheTarget()
    {
        using var held = JsonDocument.Parse(JsonSerializer.Serialize(new BattleLockChangedPayload("p-1", "striker", "p-2"), Json));
        using var lost = JsonDocument.Parse(JsonSerializer.Serialize(new BattleLockChangedPayload("p-1", "striker", null), Json));

        Assert.Equal(["playerId", "targetId", "turretId"], held.RootElement.EnumerateObject().Select(p => p.Name).Order());
        Assert.Equal("p-2", held.RootElement.GetProperty("targetId").GetString());
        // A lost target is the key absent or null: a receiver reads both as "no target".
        Assert.True(!lost.RootElement.TryGetProperty("targetId", out var target) || target.ValueKind == JsonValueKind.Null);
    }

    [Fact]
    public void TheMessageTypes_AreTheDocumentedStrings()
    {
        Assert.Equal("battle.lock", MessageTypes.BattleLock);
        Assert.Equal("battle.lock.changed", MessageTypes.BattleLockChanged);
    }
}
