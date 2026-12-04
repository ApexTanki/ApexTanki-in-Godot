using System.Collections.Immutable;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Bots;
using Arena.Server.Garage;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// When bots use their supplies (bot plan phase 12, review gap G3; owner decision of 2026-10-01: unlimited supplies under
/// the normal cooldowns, no overdrive): a repair kit when badly hurt or hurt under fire, double armour going
/// into a fight, under focus fire or with the flag, double damage on a weakened or focus target, nitro to carry, to chase
/// a carrier or to get away, a mine behind it when chased — never while the effect still runs or the cooldown the server
/// last answered still holds (the mirror keeps it from asking in vain).
/// </summary>
public sealed class BotSupplyTests
{
    private static readonly Vector3Dto Zero = new(0, 0, 0);
    private static readonly BotKnowledge Knowledge = BotKnowledge.Load(new GarageCatalog());
    private static readonly BotWeapon Smoky = new("smoky", "hitscan", 80, 35, 10);

    private static BotObservation View(double health = 1, IReadOnlyList<BotVisible>? visible = null, IReadOnlyList<string>? effects = null) =>
        new("bot:supply", Zero, 0, 10, true, false, true, true, health, visible ?? [], [new(30, 0, 0)], null,
            Weapon: Smoky, Effects: effects ?? []);

    private static BotVisible Enemy(string id = "enemy", double gunYaw = 0, double x = 0) =>
        new(id, new(x, 1, -30), 30, 0, true, HullId: "hunter", GunYaw: gunYaw);

    private static BotBrain Brain() => new(0, BotSkill.Find("expert"), knowledge: Knowledge);

    [Fact]
    public void ABadlyHurtBot_UsesItsRepairKit()
    {
        var brain = Brain();

        brain.Decide(View(health: .3), "red", null, 1);

        Assert.Equal(SupplyRules.RepairKitId, brain.Supply);
    }

    [Fact]
    public void NoRepair_WhileOneIsStillWorking_OrAtFullHealthOutOfAFight()
    {
        var running = Brain();
        running.Decide(View(health: .3, effects: [SupplyRules.RepairKitId]), "red", null, 1);
        Assert.NotEqual(SupplyRules.RepairKitId, running.Supply);

        var calm = Brain();
        calm.Decide(View(), "red", null, 1);
        Assert.Null(calm.Supply);
    }

    [Fact]
    public void NoAttempt_WhileTheCooldownTheServerAnsweredHolds_AndOneAfterItEnds()
    {
        var brain = Brain();
        brain.Decide(View(health: .3), "red", null, 1);
        brain.RecordSupply(SupplyRules.RepairKitId, Used(SupplyRules.RepairKitId, 30_000), 1);

        brain.Decide(View(health: .3), "red", null, 20);
        Assert.NotEqual(SupplyRules.RepairKitId, brain.Supply);

        brain.Decide(View(health: .3), "red", null, 31.1);
        Assert.Equal(SupplyRules.RepairKitId, brain.Supply);
    }

    [Fact]
    public void ARefusal_HoldsOffTheNextAttempt()
    {
        var brain = Brain();
        brain.Decide(View(health: .3), "red", null, 1);
        brain.RecordSupply(SupplyRules.RepairKitId, SupplyUseOutcome.Fail(ErrorCodes.TooSoon), 1);

        brain.Decide(View(health: .3), "red", null, 1.3);

        Assert.NotEqual(SupplyRules.RepairKitId, brain.Supply);
    }

    [Fact]
    public void TwoGunsOnTheBot_BringOutItsDoubleArmour()
    {
        var brain = Brain();
        // Both guns point at the bot (from −Z toward the origin: the game's yaw of +Z is π).
        brain.Decide(View(visible: [Enemy(gunYaw: Math.PI, x: -2), Enemy("other", Math.PI, 2)]), "red", null, 1);

        Assert.Equal(SupplyRules.DoubleArmorId, brain.Supply);
    }

    [Fact]
    public void AWeakenedTarget_BringsOutDoubleDamage()
    {
        var brain = Brain();
        brain.Decide(View(visible: [Enemy()]), "red", null, 1);
        brain.RecordSupply(SupplyRules.DoubleArmorId, Used(SupplyRules.DoubleArmorId, 30_000), 1); // armour already spent
        brain.RecordDamage("enemy", Knowledge.Hull("hunter", 0).Armor * .6, 1.1);

        brain.Decide(View(visible: [Enemy()]), "red", null, 1.5);

        Assert.Equal(SupplyRules.DoubleDamageId, brain.Supply);
    }

    [Fact]
    public void TheFlagCarrier_UsesItsNitro()
    {
        var brain = Brain();
        var carry = new BotAssignment("carry", new Vector3Dto(80, 0, 0), "deliver", Urgent: true, Key: "carry");
        brain.Decide(View(), "red", null, 1, assignment: carry); // its first decision starts its life (and clears the mirror)
        brain.RecordSupply(SupplyRules.DoubleArmorId, Used(SupplyRules.DoubleArmorId, 30_000), 1); // armour already spent

        brain.Decide(View(), "red", null, 1.5, assignment: carry);

        Assert.Equal(SupplyRules.NitroId, brain.Supply);
    }

    [Fact]
    public void ARespawn_ClearsTheCooldownMirror_AsTheServerClearsTheLocks()
    {
        var brain = Brain();
        brain.Decide(View(health: .3), "red", null, 1);
        brain.RecordSupply(SupplyRules.RepairKitId, Used(SupplyRules.RepairKitId, 30_000), 1);

        brain.Decide(View(health: .3) with { Incarnation = 2 }, "red", null, 5);

        Assert.Equal(SupplyRules.RepairKitId, brain.Supply);
    }

    private static SupplyUseOutcome Used(string itemId, int cooldownMs) => new(null, null,
        new SupplyActivation(itemId, 0, ImmutableArray.Create(new SupplyCooldownDto(itemId, cooldownMs, false))), "battle", itemId, 99);
}
