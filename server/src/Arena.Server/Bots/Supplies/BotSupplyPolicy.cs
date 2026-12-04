using Arena.Server.Battles;

namespace Arena.Server.Bots;

/// <summary>
/// What a bot knows when it weighs a supply: its health and whether it is being hurt, how many enemy guns point at it,
/// whether it is fighting and how hurt it believes its target is (its own damage over the target hull's armour) or the
/// team's focus, whether it carries a flag, chases an enemy carrier or runs for cover, how far its goal is and whether any
/// enemy is in sight, whether an enemy is close behind it while it runs, whether it holds a defence post — and the effects
/// already running on it.
/// </summary>
public sealed record BotSupplyContext(double Health, bool UnderFire, int GunsOnMe, bool Engaging, double TargetHurt, bool TargetIsFocus,
    bool Carrying, bool ChasingCarrier, bool Escaping, double GoalDistance, bool EnemyInSight, bool Chased, bool OnDefencePost,
    IReadOnlyCollection<string> Effects);

/// <summary>
/// When a bot uses a supply (bot plan phase 12; owner decision of 2026-10-01: unlimited supplies under the normal
/// cooldowns, and no overdrive for bots): the first that fits, in this order — a repair kit when badly hurt or
/// hurt under fire; double armour going into a fight, under two guns or carrying a flag; double damage on a weakened or
/// focus target; nitro to carry a flag, chase a carrier, run for cover or cross the map; a mine behind it when chased or
/// on a defence post. Never one whose effect still runs or that the cooldown mirror holds. The thresholds are
/// Bots:Expert's (BotTuning).
/// </summary>
public static class BotSupplyPolicy
{
    public static string? Choose(BotSupplyContext c, BotTuning tuning, Func<string, bool> ready)
    {
        ArgumentNullException.ThrowIfNull(c);
        ArgumentNullException.ThrowIfNull(tuning);
        bool Can(string id) => ready(id) && !c.Effects.Contains(id);

        if (Can(SupplyRules.RepairKitId) && (c.Health < tuning.RepairHealth || (c.UnderFire && c.Health < tuning.RepairUnderFireHealth)))
            return SupplyRules.RepairKitId;
        if (Can(SupplyRules.DoubleArmorId) && (c.Engaging || c.GunsOnMe >= 2 || c.Carrying))
            return SupplyRules.DoubleArmorId;
        if (Can(SupplyRules.DoubleDamageId) && c.Engaging && (c.TargetHurt >= tuning.FinishHurt || c.TargetIsFocus))
            return SupplyRules.DoubleDamageId;
        if (Can(SupplyRules.NitroId) && (c.Carrying || c.ChasingCarrier || c.Escaping || (c.GoalDistance > tuning.NitroDistanceMetres && !c.EnemyInSight)))
            return SupplyRules.NitroId;
        if (Can(SupplyRules.MineId) && (c.Chased || c.OnDefencePost))
            return SupplyRules.MineId;
        return null;
    }
}
