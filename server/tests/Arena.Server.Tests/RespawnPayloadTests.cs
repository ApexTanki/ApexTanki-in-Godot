using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The wire shape of the respawn lifecycle (docs/PROTOCOL.md; docs/BATTLE_LIFECYCLE.md "Respawn"): the one request,
/// the four answers and their documented names, through the one shared <see cref="ArenaJson.Options"/>. The activation is
/// the server's own since owner decision r11 (WC-8): there is no <c>battle.activate</c> request any more.
/// </summary>
public sealed class RespawnPayloadTests
{
    private static readonly JsonSerializerOptions Json = ArenaJson.Options;

    [Fact]
    public void MessageTypes_AreTheDocumentedNames()
    {
        Assert.Equal("battle.ready", MessageTypes.BattleReady);
        Assert.Equal("battle.spawn.prepare", MessageTypes.BattleSpawnPrepare);
        Assert.Equal("battle.activated", MessageTypes.BattleActivated);
        Assert.Equal("battle.respawned", MessageTypes.BattleRespawned);
        Assert.Equal("battle.combat.states", MessageTypes.BattleCombatStates);
        Assert.Equal(["joining", "dead", "newcome", "active"],
            new[] { TankLifeStates.Joining, TankLifeStates.Dead, TankLifeStates.Newcome, TankLifeStates.Active });
    }

    [Fact]
    public void BattleRespawned_CarriesPositionYawActivationAndLoadout_InCamelCase()
    {
        var payload = new BattleRespawnedPayload("p-1", 4, 1_000, 1_000, new Vector3Dto(1.5, 0.25, -3), 0.75, 3_000,
            new TankLoadoutDto("wasp", 1, "smoky", 2, "green"));
        using var document = JsonDocument.Parse(JsonSerializer.Serialize(payload, Json));
        var root = document.RootElement;
        Assert.Equal("p-1", root.GetProperty("playerId").GetString());
        Assert.Equal(4, root.GetProperty("incarnation").GetInt32());
        Assert.Equal(1_000, root.GetProperty("health").GetDouble());
        Assert.Equal(-3, root.GetProperty("position").GetProperty("z").GetDouble());
        Assert.Equal(0.75, root.GetProperty("yaw").GetDouble());
        Assert.Equal(3_000, root.GetProperty("activationDelayMs").GetInt32());
        Assert.Equal("smoky", root.GetProperty("loadout").GetProperty("turretId").GetString());
    }

    [Fact]
    public void ASpawnWithoutAPoint_OmitsPositionAndYaw()
    {
        var prepare = JsonSerializer.Serialize(new BattleSpawnPreparePayload(1, null, null), Json);
        Assert.Equal("""{"incarnation":1}""", prepare);
        using var respawned = JsonDocument.Parse(JsonSerializer.Serialize(
            new BattleRespawnedPayload("p", 1, 200, 200, null, null, 3_000, null), Json));
        Assert.False(respawned.RootElement.TryGetProperty("position", out _));
        Assert.False(respawned.RootElement.TryGetProperty("yaw", out _));
        Assert.False(respawned.RootElement.TryGetProperty("loadout", out _));
    }

    [Fact]
    public void BattleCombatState_CarriesStateIncarnationAndBothClocks()
    {
        var json = JsonSerializer.Serialize(
            new BattleCombatStatePayload("p", 0, 200, false, TankLifeStates.Dead, 3, 7_000, 0), Json);
        Assert.Equal(
            """{"playerId":"p","health":0,"maxHealth":200,"alive":false,"state":"dead","incarnation":3,"respawnInMs":7000,"activationInMs":0,"temperature":0,"burning":false}""",
            json);
        Assert.Equal("""{"playerId":"p","incarnation":2}""",
            JsonSerializer.Serialize(new BattleActivatedPayload("p", 2), Json));
    }
}
