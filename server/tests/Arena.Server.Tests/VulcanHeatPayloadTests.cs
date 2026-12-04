using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// docs/PROTOCOL.md → <c>battle.heat</c> / <c>battle.heat.changed</c> — the wire shape of the vulcan's burn, decoded and
/// encoded with the one shared <see cref="ArenaJson.Options"/>.
/// </summary>
public sealed class VulcanHeatPayloadTests
{
    private static readonly JsonSerializerOptions Json = ArenaJson.Options;

    [Fact]
    public void BattleHeat_DecodesTheDocumentedPayload()
    {
        var request = JsonSerializer.Deserialize<BattleHeatRequest>("""{"turretId":"vulcan","burning":true}""", Json);

        Assert.NotNull(request);
        Assert.Equal("vulcan", request.TurretId);
        Assert.True(request.Burning);
    }

    [Fact]
    public void BattleHeat_WithoutTheFlagDecodesToNull_SoTheHubAnswersInvalidPayload()
    {
        var request = JsonSerializer.Deserialize<BattleHeatRequest>("""{"turretId":"vulcan"}""", Json);

        Assert.NotNull(request);
        Assert.Null(request.Burning);
    }

    [Fact]
    public void BattleHeatChanged_RoundTripsAndNamesItsFields()
    {
        var payload = new BattleHeatChangedPayload("p-1", true);

        var text = JsonSerializer.Serialize(payload, Json);

        Assert.Contains("\"playerId\":\"p-1\"", text, StringComparison.Ordinal);
        Assert.Contains("\"burning\":true", text, StringComparison.Ordinal);
        Assert.Equal(payload, JsonSerializer.Deserialize<BattleHeatChangedPayload>(text, Json));
    }

    [Fact]
    public void TheTwoMessageTypesAreTheDocumentedNames()
    {
        Assert.Equal("battle.heat", MessageTypes.BattleHeat);
        Assert.Equal("battle.heat.changed", MessageTypes.BattleHeatChanged);
    }
}
