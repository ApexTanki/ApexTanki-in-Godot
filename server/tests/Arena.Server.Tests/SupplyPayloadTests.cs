using System.Text.Json;
using System.Text.Json.Nodes;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild (docs/SUPPLIES_SPEC.md §2, docs/PROTOCOL.md "Supplies" / "Mines"): the wire names and shapes of the supply,
/// effect and mine messages with the one shared <see cref="ArenaJson.Options"/> — camelCase, the integers Godot sends as
/// integral floats read leniently, a missing member left null (the hub's <c>invalid_payload</c>), and nulls omitted.
/// </summary>
public sealed class SupplyPayloadTests
{
    private static readonly JsonSerializerOptions Json = ArenaJson.Options;

    [Fact]
    public void TheMessageTypes_AreTheDocumentedNames()
    {
        Assert.Equal("battle.supply.use", MessageTypes.BattleSupplyUse);
        Assert.Equal("battle.supply.used", MessageTypes.BattleSupplyUsed);
        Assert.Equal("battle.supply.refused", MessageTypes.BattleSupplyRefused);
        Assert.Equal("battle.effect.started", MessageTypes.BattleEffectStarted);
        Assert.Equal("battle.effect.ended", MessageTypes.BattleEffectEnded);
        Assert.Equal("battle.effect.state", MessageTypes.BattleEffectState);
        Assert.Equal("battle.mine.touch", MessageTypes.BattleMineTouch);
        Assert.Equal("battle.mine.placed", MessageTypes.BattleMinePlaced);
        Assert.Equal("battle.mine.armed", MessageTypes.BattleMineArmed);
        Assert.Equal("battle.mine.exploded", MessageTypes.BattleMineExploded);
        Assert.Equal("battle.mine.removed", MessageTypes.BattleMineRemoved);
        Assert.Equal("battle.mine.refused", MessageTypes.BattleMineRefused);
        Assert.Equal("battle.mine.state", MessageTypes.BattleMineState);
    }

    [Fact]
    public void TheVocabularies_AreTheDocumentedValues()
    {
        Assert.Equal(["repair_kit", "double_armor", "double_damage", "nitro"], EffectIds.All);
        Assert.Equal(("supply", "bonus"), (EffectSources.Supply, EffectSources.Bonus));
        Assert.Equal(("expired", "cleared"), (EffectEndReasons.Expired, EffectEndReasons.Cleared));
        Assert.Equal(("death", "leave", "equipment", "team"),
            (MineRemovedReasons.Death, MineRemovedReasons.Leave, MineRemovedReasons.Equipment, MineRemovedReasons.Team));
        Assert.Equal(("health", "double_armor", "double_damage", "nitro"),
            (BonusKinds.Health, BonusKinds.DoubleArmor, BonusKinds.DoubleDamage, BonusKinds.Nitro));
        Assert.Equal(("mine_near_base", "mine_not_found"), (ErrorCodes.MineNearBase, ErrorCodes.MineNotFound));
        Assert.Equal("A mine cannot be placed this close to a base.", ErrorCodes.DefaultMessage(ErrorCodes.MineNearBase));
        Assert.Equal("That mine is gone.", ErrorCodes.DefaultMessage(ErrorCodes.MineNotFound));
    }

    [Fact]
    public void SupplyUse_DecodesTheIntegralFloatGodotSends_AndAMissingMemberStaysNull()
    {
        var request = JsonSerializer.Deserialize<BattleSupplyUseRequest>("""{"itemId":"nitro","seq":17.0}""", Json)!;
        Assert.Equal(("nitro", 17), (request.ItemId, request.Seq));

        Assert.Null(JsonSerializer.Deserialize<BattleSupplyUseRequest>("""{"itemId":"nitro"}""", Json)!.Seq);
        Assert.Null(JsonSerializer.Deserialize<BattleSupplyUseRequest>("""{"seq":3}""", Json)!.ItemId);
        Assert.Throws<JsonException>(() => JsonSerializer.Deserialize<BattleSupplyUseRequest>("""{"itemId":"nitro","seq":1.5}""", Json));
    }

    [Fact]
    public void SupplyUsed_IsCamelCase_WithItsCooldownList()
    {
        var node = JsonNode.Parse(JsonSerializer.Serialize(new BattleSupplyUsedPayload("b", "double_armor", 4, 2, 60_000,
            [new SupplyCooldownDto("double_armor", 15_000, false), new SupplyCooldownDto("nitro", 15_000, true)]), Json))!.AsObject();

        Assert.Equal(["battleId", "itemId", "seq", "count", "effectMs", "cooldowns"], node.Select(p => p.Key).ToArray());
        Assert.Equal(60_000, node["effectMs"]!.GetValue<int>());
        var cooldown = node["cooldowns"]![1]!.AsObject();
        Assert.Equal(["itemId", "durationMs", "depended"], cooldown.Select(p => p.Key).ToArray());
        Assert.True(cooldown["depended"]!.GetValue<bool>());
    }

    [Fact]
    public void TheEffectPayloads_AreCamelCase()
    {
        Assert.Equal("""{"battleId":"b","playerId":"p","effect":"nitro","durationMs":60000,"source":"bonus"}""",
            JsonSerializer.Serialize(new BattleEffectStartedPayload("b", "p", "nitro", 60_000, "bonus"), Json));
        Assert.Equal("""{"battleId":"b","playerId":"p","effect":"nitro","reason":"cleared"}""",
            JsonSerializer.Serialize(new BattleEffectEndedPayload("b", "p", "nitro", "cleared"), Json));
        Assert.Equal("""{"battleId":"b","itemId":"mine","seq":9,"code":"stale_pose"}""",
            JsonSerializer.Serialize(new BattleSupplyRefusedPayload("b", "mine", 9, "stale_pose"), Json));
        var state = JsonNode.Parse(JsonSerializer.Serialize(new BattleEffectStatePayload("b",
            [new EffectStateEntryDto("p", "double_damage", 1_234, 60_000, "supply")], [new SupplyCooldownStateDto("nitro", 500)]), Json))!;
        Assert.Equal(1_234, state["effects"]![0]!["remainingMs"]!.GetValue<int>());
        Assert.Equal(500, state["cooldowns"]![0]!["remainingMs"]!.GetValue<int>());
    }

    [Fact]
    public void TheMinePayloads_AreCamelCase_WithGodotVectors()
    {
        var anchor = new Vector3Dto(1.5, 2.0, -3.0);
        Assert.Null(JsonSerializer.Deserialize<BattleMineTouchRequest>("{}", Json)!.MineId);
        Assert.Equal("mine_3", JsonSerializer.Deserialize<BattleMineTouchRequest>("""{"mineId":"mine_3"}""", Json)!.MineId);
        Assert.Equal("""{"battleId":"b","mineId":"mine_0","ownerId":"o","position":{"x":1.5,"y":2,"z":-3},"armInMs":2000}""",
            JsonSerializer.Serialize(new BattleMinePlacedPayload("b", "mine_0", "o", anchor, 2_000), Json));
        Assert.Equal("""{"battleId":"b","mineId":"mine_0","ownerId":"o","playerId":"v","position":{"x":1.5,"y":2,"z":-3},"impulse":2250}""",
            JsonSerializer.Serialize(new BattleMineExplodedPayload("b", "mine_0", "o", "v", anchor, 2_250), Json));
        Assert.Equal("""{"battleId":"b","ownerId":"o","mineIds":["mine_0","mine_2"],"reason":"death"}""",
            JsonSerializer.Serialize(new BattleMineRemovedPayload("b", "o", ["mine_0", "mine_2"], "death"), Json));
        Assert.Equal("""{"battleId":"b","mines":[{"mineId":"mine_0","ownerId":"o","position":{"x":1.5,"y":2,"z":-3},"armed":false,"armInMs":800}]}""",
            JsonSerializer.Serialize(new BattleMineStatePayload("b", [new MineDto("mine_0", "o", anchor, false, 800)]), Json));
    }
}
