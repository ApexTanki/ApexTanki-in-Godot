using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies rebuild (docs/SUPPLIES_SPEC.md §1.2-§1.4): <see cref="SupplyRules"/> is the reference's table — the cooldowns of
/// client-main ServerInventoryModel.as:85-118, the slot effect times of ServerInventoryModel.as:128-148, the damage factors of
/// TankKillModel.java:112-120 — with the owner's numbers of 2026-11-05 where they differ: repair 200 HP/s for 2.5 s, double armour /
/// damage and nitro 45 s with a 15 s wait after the effect, nitro +50 %.
/// </summary>
public sealed class SupplyRulesTests
{
    [Fact]
    public void SlotOrder_IsTheReferenceInventoryOrder()
    {
        Assert.Equal(["repair_kit", "double_armor", "double_damage", "nitro", "mine", "gold"], SupplyRules.SlotOrder.ToArray());
        Assert.All(SupplyRules.SlotOrder, id => Assert.True(SupplyRules.IsSupply(id)));
        Assert.False(SupplyRules.IsSupply("smoky"));
        Assert.False(SupplyRules.IsSupply(null));
    }

    /// <summary>
    /// The own cooldown of every slot (activateCooldown, ServerInventoryModel.as:88, :111, :116). The three timed supplies are
    /// locked for their 45 s effect and 15 s after it (owner request of 2026-11-05).
    /// </summary>
    [Theory]
    [InlineData("repair_kit", 30_000)]
    [InlineData("double_armor", 60_000)]
    [InlineData("double_damage", 60_000)]
    [InlineData("nitro", 60_000)]
    [InlineData("mine", 30_000)]
    [InlineData("gold", 1_000)]
    public void OwnCooldown_IsTheReferenceClientTable(string itemId, int ms)
        => Assert.Equal(ms, SupplyRules.OwnCooldownMs(itemId));

    /// <summary>
    /// The dependent cooldowns (activateDependedCooldown), in the reference's call order — and the mine's fall-through into
    /// the gold case (no break, :110-117) is NOT copied (P3): the mine starts no gold cooldown.
    /// </summary>
    [Fact]
    public void Dependents_AreTheReferenceClientTable_WithoutTheMinesFallThroughIntoGold()
    {
        Assert.Equal([("mine", 15_000), ("double_armor", 15_000), ("double_damage", 15_000)], Pairs("repair_kit"));
        Assert.Equal([("double_damage", 30_000), ("nitro", 15_000)], Pairs("double_armor"));
        Assert.Equal([("double_armor", 30_000), ("nitro", 15_000)], Pairs("double_damage"));
        Assert.Equal([("double_armor", 15_000), ("double_damage", 15_000)], Pairs("nitro"));
        Assert.Equal([("double_armor", 15_000), ("double_damage", 15_000), ("repair_kit", 15_000)], Pairs("mine"));
        Assert.Empty(Pairs("gold"));
        Assert.DoesNotContain(Pairs("mine"), p => p.Item1 == "gold");
    }

    [Fact]
    public void EffectDurations_AreTheEffectClasses_AndOnlyFourSuppliesStartOne()
    {
        Assert.Equal(2_500, SupplyRules.EffectDurationMs(EffectIds.RepairKit));      // owner 2026-11-05 (reference 2 000)
        Assert.Equal(45_000, SupplyRules.EffectDurationMs(EffectIds.DoubleArmor));   // owner 2026-11-05 (reference 60 000)
        Assert.Equal(45_000, SupplyRules.EffectDurationMs(EffectIds.DoubleDamage));  // owner 2026-11-05
        Assert.Equal(45_000, SupplyRules.EffectDurationMs(EffectIds.Nitro));         // owner 2026-11-05
        Assert.Equal(15_000, SupplyRules.TimedCooldownAfterEffectMs);
        Assert.True(SupplyRules.StartsEffect("repair_kit"));
        Assert.True(SupplyRules.StartsEffect("nitro"));
        Assert.False(SupplyRules.StartsEffect("mine"));
        Assert.False(SupplyRules.StartsEffect("gold"));
    }

    /// <summary>The slot's own effect time (changeEffectTime, ServerInventoryModel.as:128-148): the effect's, mine 2 000 (PARKOUR 100), gold none.</summary>
    [Theory]
    [InlineData("repair_kit", false, 2_500)]
    [InlineData("double_armor", false, 45_000)]
    [InlineData("double_damage", false, 45_000)]
    [InlineData("nitro", false, 45_000)]
    [InlineData("mine", false, 2_000)]
    [InlineData("mine", true, 100)]
    [InlineData("gold", false, 0)]
    public void SlotEffectMs_IsTheReferenceClientsValue(string itemId, bool parkour, int ms)
        => Assert.Equal(ms, SupplyRules.SlotEffectMs(itemId, parkour));

    [Fact]
    public void RepairAndDamageConstants_AreTheReferences()
    {
        Assert.Equal(100, SupplyRules.RepairTickMs);        // HealthEffect.java:12
        Assert.Equal(20, SupplyRules.RepairHpPerTick);      // 200 HP per second, owner 2026-11-05
        Assert.Equal(25, SupplyRules.RepairMaxTicks);       // 2.5 s of ticks = 500 HP
        Assert.Equal(2.0, SupplyRules.ArmourDamageDivisor); // TankKillModel.java:112-115
        Assert.Equal(2.0, SupplyRules.DoubleDamageFactor);  // :117-120
        Assert.Equal(1.5, SupplyRules.NitroSpeedFactor);    // +50 %, owner 2026-11-05 (reference +30 %)
        Assert.Equal(300, SupplyRules.DependentToleranceMs); // InventoryCooldownItem.as:10-14
        Assert.Equal(150, SupplyRules.AcceptSlackMs);       // ASSUMPTION: FILL 100 + clock tolerance 50
        Assert.True(SupplyRules.IsParkour(BattleFormat.PARKOUR));
        Assert.False(SupplyRules.IsParkour(BattleFormat.NONE));
    }

    private static (string, int)[] Pairs(string itemId) => [.. SupplyRules.Dependents(itemId).Select(r => (r.ItemId, r.Ms))];
}
