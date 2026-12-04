using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// WEAPONS_SPEC.md §5.3 / §5.4 — the wire shape of the four combat requests and the six combat answers, decoded and
/// encoded with the one shared <see cref="ArenaJson.Options"/>. Vectors are three named double fields; nothing here
/// needs a converter.
/// </summary>
public sealed class CombatPayloadTests
{
    private static readonly JsonSerializerOptions Json = ArenaJson.Options;

    // ── client → server ──────────────────────────────────────────────────────────

    [Fact]
    public void BattleShot_DecodesTheDocumentedPayload()
    {
        const string frame = """
        {"turretId":"smoky","modification":2,"muzzle":0,
         "origin":{"x":1.5,"y":2.25,"z":-3.0},"direction":{"x":0.0,"y":0.0,"z":-1.0},
         "clientTimeMs":123456}
        """;

        var request = JsonSerializer.Deserialize<BattleShotRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal("smoky", request.TurretId);
        Assert.Equal(2, request.Modification);
        Assert.Equal(0, request.Muzzle);
        Assert.Equal(new Vector3Dto(1.5, 2.25, -3.0), request.Origin);
        Assert.Equal(new Vector3Dto(0.0, 0.0, -1.0), request.Direction);
        Assert.Equal(123456, request.ClientTimeMs);
    }

    [Fact]
    public void BattleShot_AcceptsTheIntegralFloatsGodotSends()
    {
        // Godot stores every JSON number as a float, so "2.0" has to read as the integer 2 (LenientInt32JsonConverter).
        const string frame = """
        {"turretId":"twins","modification":2.0,"muzzle":1.0,
         "origin":{"x":0,"y":0,"z":0},"direction":{"x":0,"y":1,"z":0},"clientTimeMs":9000.0}
        """;

        var request = JsonSerializer.Deserialize<BattleShotRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal(2, request.Modification);
        Assert.Equal(1, request.Muzzle);
        Assert.Equal(9000, request.ClientTimeMs);
    }

    [Fact]
    public void BattleShot_WithAFractionalModification_FailsToDecode()
        => Assert.Throws<JsonException>(() => JsonSerializer.Deserialize<BattleShotRequest>(
            """{"turretId":"smoky","modification":1.5}""", Json));

    [Theory]
    [InlineData("""{"turretId":"railgun","modification":3}""")]
    [InlineData("""{"turretId":"railgun","modification":3.0}""")] // the integral float Godot sends
    public void BattleCharge_DecodesTheDocumentedPayload(string frame)
    {
        var request = JsonSerializer.Deserialize<BattleChargeRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal("railgun", request.TurretId);
        Assert.Equal(3, request.Modification);
    }

    [Theory]
    [InlineData("""{"turretId":"smoky","modification":0,"muzzle":0,"origin":{"x":1,"y":2},"direction":{"x":0,"y":0,"z":-1}}""")]
    [InlineData("""{"turretId":"smoky","modification":0,"muzzle":0,"origin":{"x":1,"y":2,"z":3},"direction":{"y":0,"z":-1}}""")]
    [InlineData("""{"turretId":"smoky","modification":0,"targets":[{"playerId":"p-1","point":{},"distance":1,"pierceIndex":0}]}""")]
    public void AVectorMissingAComponent_FailsToDecode_InsteadOfReadingZero(string frame)
    {
        // A missing component used to decode as 0.0 and put a shot, a hit point or a tank on the ground plane with no
        // error anywhere; every component is [JsonRequired] now, so the message is invalid_payload like any other gap.
        var type = frame.Contains("\"targets\"", StringComparison.Ordinal) ? typeof(BattleHitRequest) : typeof(BattleShotRequest);

        Assert.Throws<JsonException>(() => JsonSerializer.Deserialize(frame, type, Json));
    }

    [Fact]
    public void AQuaternionMissingAComponent_FailsToDecode()
    {
        Assert.Throws<JsonException>(() => JsonSerializer.Deserialize<QuaternionDto>("""{"x":0,"y":0,"z":0}""", Json));
        Assert.Equal(new QuaternionDto(0, 0, 0, 1), JsonSerializer.Deserialize<QuaternionDto>("""{"x":0,"y":0,"z":0,"w":1}""", Json));
    }

    [Fact]
    public void BattleShotStop_DecodesTheDocumentedPayload()
    {
        var request = JsonSerializer.Deserialize<BattleShotStopRequest>("""{"turretId":"firebird"}""", Json);

        Assert.NotNull(request);
        Assert.Equal("firebird", request.TurretId);
    }

    [Fact]
    public void BattleHit_DecodesTheWholePierceLine()
    {
        const string frame = """
        {"turretId":"railgun","modification":3,
         "targets":[
           {"playerId":"p-1","point":{"x":1,"y":0,"z":0},"distance":12.5,"pierceIndex":0},
           {"playerId":"p-2","point":{"x":4,"y":0,"z":0},"distance":18.0,"pierceIndex":1}],
         "staticPoint":{"x":40,"y":0,"z":0},"tickPeriod":null}
        """;

        var request = JsonSerializer.Deserialize<BattleHitRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal("railgun", request.TurretId);
        Assert.Equal(3, request.Modification);
        Assert.NotNull(request.Targets);
        Assert.Equal(2, request.Targets.Count);
        Assert.Equal("p-2", request.Targets[1].PlayerId);
        Assert.Equal(1, request.Targets[1].PierceIndex);
        Assert.Equal(18.0, request.Targets[1].Distance);
        Assert.Equal(new Vector3Dto(40, 0, 0), request.StaticPoint);
        Assert.Null(request.TickPeriod);
    }

    [Fact]
    public void BattleHit_OfAStreamWeapon_CarriesItsTickPeriod()
    {
        const string frame = """
        {"turretId":"firebird","modification":0,
         "targets":[{"playerId":"p-1","point":{"x":0,"y":0,"z":0},"distance":4.0,"pierceIndex":0}],
         "staticPoint":null,"tickPeriod":500}
        """;

        var request = JsonSerializer.Deserialize<BattleHitRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.Equal(500, request.TickPeriod);
        Assert.Null(request.StaticPoint);
    }

    [Fact]
    public void BattleAim_DecodesTheDocumentedPayload()
    {
        var request = JsonSerializer.Deserialize<BattleAimRequest>(
            """{"turretId":"shaft","aiming":true,"energy":0.42}""", Json);

        Assert.NotNull(request);
        Assert.Equal("shaft", request.TurretId);
        Assert.True(request.Aiming);
        Assert.Equal(0.42, request.Energy);
    }

    // ── server → client ──────────────────────────────────────────────────────────

    [Fact]
    public void BattleShotFired_RoundTripsInCamelCaseWithNamedVectorFields()
    {
        var payload = new BattleShotFiredPayload("p-1", "thunder", 1, 0, new Vector3Dto(1, 2, 3), new Vector3Dto(0, 0, -1));

        var json = JsonSerializer.Serialize(payload, Json);

        Assert.Contains("\"playerId\":\"p-1\"", json, StringComparison.Ordinal);
        Assert.Contains("\"turretId\":\"thunder\"", json, StringComparison.Ordinal);
        Assert.Contains("\"origin\":{\"x\":1,\"y\":2,\"z\":3}", json, StringComparison.Ordinal);
        Assert.Contains("\"direction\":{\"x\":0,\"y\":0,\"z\":-1}", json, StringComparison.Ordinal);
        Assert.Equal(payload, JsonSerializer.Deserialize<BattleShotFiredPayload>(json, Json));
    }

    [Fact]
    public void BattleDamaged_RoundTrips()
    {
        var payload = new BattleDamagedPayload("p-2", 180.0, 400.0, "p-1", 220.0, 0.8, new Vector3Dto(1, 1, 1), new Vector3Dto(0, 0, -1));

        var json = JsonSerializer.Serialize(payload, Json);

        Assert.Contains("\"maxHealth\":400", json, StringComparison.Ordinal);
        Assert.Contains("\"sourcePlayerId\":\"p-1\"", json, StringComparison.Ordinal);
        Assert.Contains("\"impulse\":0.8", json, StringComparison.Ordinal);
        Assert.DoesNotContain("critical", json, StringComparison.Ordinal); // RSC port: absent unless smoky critted
        Assert.Equal(payload, JsonSerializer.Deserialize<BattleDamagedPayload>(json, Json));
    }

    [Fact]
    public void BattleDamaged_CarriesSmokysCritical()
    {
        // docs/RSC_PORT_SPEC.md §4.2: battle.damaged.critical, the shooter's yellow number; the other clients draw the crit from
        // battle.critical (WC-6).
        var payload = new BattleDamagedPayload("p-2", 180.0, 400.0, "p-1", 495.0, 2887.5, new Vector3Dto(1, 1, 1),
            new Vector3Dto(0, 0, -1), Critical: true);

        var json = JsonSerializer.Serialize(payload, Json);

        Assert.Contains("\"critical\":true", json, StringComparison.Ordinal);
        Assert.Equal(payload, JsonSerializer.Deserialize<BattleDamagedPayload>(json, Json));
    }

    [Fact]
    public void BattleCritical_SerialisesItsTwoIds()
    {
        // WC-6: smoky's critical, to every audience member but the shooter, who draw it at the victim (RSC remote smoky
        // AS/alternativa/tanks/models/weapon/smoky/Tujepeku.as:83-86).
        var payload = new BattleCriticalPayload("b", "a");

        var json = JsonSerializer.Serialize(payload, Json);

        Assert.Equal("""{"playerId":"b","sourcePlayerId":"a"}""", json);
        Assert.Equal(payload, JsonSerializer.Deserialize<BattleCriticalPayload>(json, Json));
        Assert.Equal("battle.critical", MessageTypes.BattleCritical);
    }

    [Fact]
    public void BattleDamaged_CarriesLocalPointAndAtCentre_OnlyWhenSet()
    {
        // WC-1 / WC-2: the push point in the victim's own frame (a direct hit of the nine RSC turrets) and atCentre (a thunder
        // splash victim) ride battle.damaged only when set; battle.hit's targets carry the shooter's localPoint.
        var plain = new BattleDamagedPayload("p-2", 180.0, 400.0, "p-1", 220.0, 0.8, new Vector3Dto(1, 1, 1), new Vector3Dto(0, 0, -1));
        var direct = plain with { LocalPoint = new Vector3Dto(0.4, 0.9, -1.2) };
        var splash = plain with { AtCentre = true };
        const string frame = """
        {"turretId":"smoky","modification":0,
         "targets":[{"playerId":"p-2","point":{"x":4,"y":5,"z":6},"distance":5.0,"pierceIndex":0,
                     "localPoint":{"x":1,"y":2,"z":3}}],
         "staticPoint":null,"tickPeriod":null}
        """;

        var plainJson = JsonSerializer.Serialize(plain, Json);
        var directJson = JsonSerializer.Serialize(direct, Json);
        var splashJson = JsonSerializer.Serialize(splash, Json);
        var request = JsonSerializer.Deserialize<BattleHitRequest>(frame, Json);

        Assert.DoesNotContain("localPoint", plainJson, StringComparison.Ordinal);
        Assert.DoesNotContain("atCentre", plainJson, StringComparison.Ordinal);
        Assert.Contains("\"localPoint\":{\"x\":0.4,\"y\":0.9,\"z\":-1.2}", directJson, StringComparison.Ordinal);
        Assert.DoesNotContain("atCentre", directJson, StringComparison.Ordinal);
        Assert.Contains("\"atCentre\":true", splashJson, StringComparison.Ordinal);
        Assert.DoesNotContain("localPoint", splashJson, StringComparison.Ordinal);
        Assert.Equal(direct, JsonSerializer.Deserialize<BattleDamagedPayload>(directJson, Json));
        Assert.Equal(splash, JsonSerializer.Deserialize<BattleDamagedPayload>(splashJson, Json));
        Assert.Equal(new Vector3Dto(1, 2, 3), Assert.Single(request!.Targets!).LocalPoint);
    }

    [Fact]
    public void BattleShot_DecodesTheDummyWord_AndTheFiredRelayCarriesItOnlyWhenTrue()
    {
        // RSC port (docs/RSC_PORT_SPEC.md §4.10): fire_dummy rides battle.shot as `dummy` and battle.shot.fired relays it.
        const string frame = """
        {"turretId":"twins","modification":0,"muzzle":1,"origin":{"x":0,"y":1,"z":0},"direction":{"x":0,"y":0,"z":-1},
         "clientTimeMs":5,"dummy":true}
        """;

        var request = JsonSerializer.Deserialize<BattleShotRequest>(frame, Json);
        var plain = JsonSerializer.Serialize(new BattleShotFiredPayload("p-1", "twins", 0, 1, new(0, 1, 0), new(0, 0, -1)), Json);
        var dummy = JsonSerializer.Serialize(new BattleShotFiredPayload("p-1", "twins", 0, 1, new(0, 1, 0), new(0, 0, -1), true), Json);

        Assert.True(request!.Dummy);
        Assert.DoesNotContain("dummy", plain, StringComparison.Ordinal);
        Assert.Contains("\"dummy\":true", dummy, StringComparison.Ordinal);
    }

    [Fact]
    public void BattleHit_DecodesShaftsAimedWordAndATargetsShellDirection()
    {
        // docs/RSC_PORT_SPEC.md §4.10: the optional `aimed` (shaft, §4.9) and per-target `direction` (ricochet, §4.1.4).
        const string frame = """
        {"turretId":"ricochet","modification":0,"aimed":false,
         "targets":[{"playerId":"p-2","point":{"x":1,"y":2,"z":3},"distance":40.5,"pierceIndex":0,
                     "direction":{"x":1.0,"y":0.0,"z":0.0}}],
         "staticPoint":null,"tickPeriod":null}
        """;

        var request = JsonSerializer.Deserialize<BattleHitRequest>(frame, Json);

        Assert.NotNull(request);
        Assert.False(request.Aimed);
        Assert.Equal(new Vector3Dto(1.0, 0.0, 0.0), Assert.Single(request.Targets!).Direction);
    }

    [Fact]
    public void BattleShot_DecodesShaftsAimedWord_AndAShotWithoutItLeavesItNull()
    {
        // docs/RSC_PORT_SPEC.md §4.9: battle.shot's optional `aimed` — false is a quick shot whatever the aim clock says.
        const string quick = """
        {"turretId":"shaft","modification":0,"muzzle":0,"origin":{"x":0,"y":1,"z":0},"direction":{"x":0,"y":0,"z":-1},
         "clientTimeMs":5,"aimed":false}
        """;
        const string plain = """
        {"turretId":"smoky","modification":0,"muzzle":0,"origin":{"x":0,"y":1,"z":0},"direction":{"x":0,"y":0,"z":-1},
         "clientTimeMs":5}
        """;

        Assert.False(JsonSerializer.Deserialize<BattleShotRequest>(quick, Json)!.Aimed);
        Assert.Null(JsonSerializer.Deserialize<BattleShotRequest>(plain, Json)!.Aimed);
    }

    [Fact]
    public void BattleHealedAndStopped_RoundTrip()
    {
        var healed = new BattleHealedPayload("p-2", 300.0, 400.0, "p-1", 125.0);
        var stopped = new BattleShotStoppedPayload("p-1", "isida");

        Assert.Equal(healed, JsonSerializer.Deserialize<BattleHealedPayload>(JsonSerializer.Serialize(healed, Json), Json));
        Assert.Equal(stopped, JsonSerializer.Deserialize<BattleShotStoppedPayload>(JsonSerializer.Serialize(stopped, Json), Json));
    }

    [Fact]
    public void BattleKilled_OmitsAnAbsentKiller()
    {
        // The striker's own burst names no killer (WC-7; an RSC turret's self-kill names the victim itself).
        var suicide = JsonSerializer.Serialize(new BattleKilledPayload("p-1", null, "striker", 7000), Json);
        var kill = JsonSerializer.Serialize(new BattleKilledPayload("p-2", "p-1", "smoky", 7000), Json);

        // DefaultIgnoreCondition = WhenWritingNull: absent, never null — the same rule pingMs follows.
        Assert.DoesNotContain("killerId", suicide, StringComparison.Ordinal);
        Assert.Contains("\"respawnInMs\":7000", suicide, StringComparison.Ordinal);
        Assert.Contains("\"killerId\":\"p-1\"", kill, StringComparison.Ordinal);
    }

    [Fact]
    public void BattleChargeStarted_IsTheDocumentedShape_AndRoundTrips()
    {
        var payload = new BattleChargeStartedPayload("p-1", "railgun", 2);

        var json = JsonSerializer.Serialize(payload, Json);

        Assert.Equal("""{"playerId":"p-1","turretId":"railgun","modification":2}""", json);
        Assert.Equal(payload, JsonSerializer.Deserialize<BattleChargeStartedPayload>(json, Json));
    }

    [Fact]
    public void BattleAimChanged_IsThePlayerAndTheEdgeOnly()
    {
        // RSC relays no aim direction (no laser pointer: D/shots-data.json:57-58 have no reader; owner decision r8, O-R8):
        // the record has no other member to carry one, and the request none to read one from.
        var payload = new BattleAimChangedPayload("p-1", true);
        var json = JsonSerializer.Serialize(payload, Json);

        Assert.Equal("""{"playerId":"p-1","aiming":true}""", json);
        Assert.Equal(payload, JsonSerializer.Deserialize<BattleAimChangedPayload>(json, Json));
        Assert.Equal(new[] { "Aiming", "PlayerId" }, typeof(BattleAimChangedPayload).GetProperties()
            .Select(p => p.Name).Where(n => n != "EqualityContract").Order(StringComparer.Ordinal));
        Assert.Equal(new[] { "Aiming", "Energy", "TurretId" }, typeof(BattleAimRequest).GetProperties()
            .Select(p => p.Name).Where(n => n != "EqualityContract").Order(StringComparer.Ordinal));
    }

    // ── PlayerRef (WEAPONS_SPEC.md §5.4) ─────────────────────────────────────────

    [Fact]
    public void PlayerRef_AlwaysPublishesKillsDeathsAndScore()
    {
        var json = JsonSerializer.Serialize(new PlayerRefDto("p-1", "Nika"), Json);

        Assert.Contains("\"kills\":0", json, StringComparison.Ordinal);
        Assert.Contains("\"deaths\":0", json, StringComparison.Ordinal);
        Assert.Contains("\"score\":0", json, StringComparison.Ordinal);
        Assert.DoesNotContain("pingMs", json, StringComparison.Ordinal);
    }

    [Fact]
    public void PlayerRef_RoundTripsItsCounters()
    {
        var player = new PlayerRefDto("p-1", "Nika", 42, Kills: 3, Deaths: 1, Score: 30);

        var json = JsonSerializer.Serialize(player, Json);

        Assert.Contains("\"pingMs\":42", json, StringComparison.Ordinal);
        Assert.Equal(player, JsonSerializer.Deserialize<PlayerRefDto>(json, Json));
    }
}
