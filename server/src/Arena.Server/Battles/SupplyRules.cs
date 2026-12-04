using System.Collections.Immutable;
using Arena.Contracts.Realtime;

namespace Arena.Server.Battles;

/// <summary>One cooldown rule of <see cref="SupplyRules"/>: <paramref name="ItemId"/>'s slot is locked for <paramref name="Ms"/>.</summary>
public readonly record struct SupplyCooldownRule(string ItemId, int Ms);

/// <summary>
/// The static rules of the in-battle inventory (docs/SUPPLIES_SPEC.md §1.2-§1.4; owner request of 2026-09-24: "rebuild entire
/// supplies system", TankiVerse parity). Every number is the reference's; the file:line is next to it. Paths:
/// <c>SM</c> = server-main/src/main/java/gtanks, <c>CM</c> = client-main/src.
/// <para>
/// The cooldowns are the reference CLIENT's table (<c>CM/logic/server/models/inventory/ServerInventoryModel.as:85-118</c>),
/// which the port enforces on the server (design D21). The reference SERVER's own lock table
/// (<c>SM/battles/inventory/InventoryController.java:36-41, :107-120</c>) is not used: it has no repair or mine row and its
/// <c>put</c> lets a shorter lock overwrite a longer one, so a repair kit clears every lock (a defect, P3).
/// </para>
/// </summary>
public static class SupplyRules
{
    // ── ids (the garage's supply ids = the reference inventory.json order, which is the HUD slot order) ──────────────────

    /// <summary>Slot 1 — the reference's <c>health</c> (server-main/inventory.json:10).</summary>
    public const string RepairKitId = EffectIds.RepairKit;

    /// <summary>Slot 2 — the reference's <c>armor</c> (inventory.json:22).</summary>
    public const string DoubleArmorId = EffectIds.DoubleArmor;

    /// <summary>Slot 3 — <c>double_damage</c> (inventory.json:34).</summary>
    public const string DoubleDamageId = EffectIds.DoubleDamage;

    /// <summary>Slot 4 — the reference's <c>n2o</c> (inventory.json:46).</summary>
    public const string NitroId = EffectIds.Nitro;

    /// <summary>Slot 5 — <c>mine</c> (inventory.json:58).</summary>
    public const string MineId = "mine";

    /// <summary>Slot 6 — <c>gold</c> (inventory.json:75).</summary>
    public const string GoldId = "gold";

    /// <summary>The six supplies in slot order (1-based slot = index + 1 = the reference's <c>InventoryItemType</c>).</summary>
    public static readonly ImmutableArray<string> SlotOrder = [RepairKitId, DoubleArmorId, DoubleDamageId, NitroId, MineId, GoldId];

    // ── effect durations (SM/battles/effects/impl/*.java) ─────────────────────────────────────────────────────────────────

    /// <summary>
    /// The repair kit heals for 2.5 s (owner request of 2026-11-05: "restores 200 HP per second for 2.5 sec"; the reference's
    /// <c>HealthEffect</c> was 2 000 ms, HealthEffect.java:53-71). The same for the inventory and a crate (design D25: the
    /// reference's crate broadcast said 10 000, a defect not copied).
    /// </summary>
    public const int RepairEffectMs = 2_500;

    /// <summary>
    /// Double armour, double damage and nitro last 45 s from the inventory and from a crate (owner request of 2026-11-05; the
    /// reference's <c>ArmorEffect</c> / <c>DamageEffect</c> / <c>NitroEffect</c> ran 60 000 ms).
    /// </summary>
    public const int TimedEffectMs = 45_000;

    /// <summary>
    /// How long a timed supply stays locked AFTER its effect ran out (owner request of 2026-11-05: "after 45 seconds of expire
    /// players should wait 15 seconds of next activation"). Its own lock therefore starts with the effect and lasts
    /// <see cref="TimedEffectMs"/> + this.
    /// </summary>
    public const int TimedCooldownAfterEffectMs = 15_000;

    /// <summary>The mine's local slot effect: <c>enable_effect</c> with item index 5 is shown for 2 000 ms (ServerInventoryModel.as:137-142).</summary>
    public const int MineSlotEffectMs = 2_000;

    /// <summary>The mine's local slot effect in a PARKOUR battle: 100 ms (ServerInventoryModel.as:138-139).</summary>
    public const int MineSlotEffectParkourMs = 100;

    // ── repair kit (HealthEffect.java:24-46, TankKillModel.java:185-218, WeaponUtils.java:9-12) ─────────────────────────────

    /// <summary>The heal loop's sleep: 100 ms (HealthEffect.java:39).</summary>
    public const int RepairTickMs = 100;

    /// <summary>
    /// 200 hull-HP per SECOND (owner request of 2026-11-05), healed in ticks of <see cref="RepairTickMs"/>: 20 HP a tick. The
    /// reference healed 200 a tick, 4 000 in all (HealthEffect.java:31).
    /// </summary>
    public const int RepairHpPerTick = 200 * RepairTickMs / 1_000;

    /// <summary>The loop ends with the effect: 2.5 s of <see cref="RepairTickMs"/> ticks, 25 of them, 500 HP in all.</summary>
    public const int RepairMaxTicks = RepairEffectMs / RepairTickMs;

    // ── effects on the damage formula (SM/battles/TankKillModel.java:112-120) ──────────────────────────────────────────

    /// <summary><c>if (victim.isUsedEffect(ARMOR)) damage /= 2</c> (TankKillModel.java:112-115).</summary>
    public const double ArmourDamageDivisor = 2.0;

    /// <summary><c>if (damager.isUsedEffect(DAMAGE) &amp;&amp; considerDD) damage *= 2</c> (TankKillModel.java:117-120); <c>considerDD</c> is false for mines only.</summary>
    public const double DoubleDamageFactor = 2.0;

    /// <summary>
    /// Nitro raises the top speed by 50 % (owner request of 2026-11-05; the reference's <c>speed + speed / 100 · 30</c> was 30 %,
    /// NitroEffect.java:23-24). Documentation only: the owning client applies it (battle.gd <c>SUPPLY_SPEED_FACTOR</c>), the
    /// server holds no speed (ASSUMPTION A4: <c>change_spec_tank</c> is folded into <c>battle.effect.started</c> / <c>ended</c>).
    /// </summary>
    public const double NitroSpeedFactor = 1.5;

    // ── cooldown timing (CM/alternativa/tanks/models/battle/gui/inventory/cooldown/InventoryCooldownItem.as:10-14) ────────

    /// <summary>
    /// <c>TOLERANCE_EFFECT_TIME</c> 300 ms: a dependent cooldown only replaces a running one when it ends more than this later
    /// (CooldownController.as:195-235).
    /// </summary>
    public const int DependentToleranceMs = 300;

    /// <summary>
    /// ASSUMPTION: how early a use may come before its lock ends and still be accepted — the HUD's 100 ms fill phase
    /// (<c>FILL_TIME</c>, InventoryCooldownItem.as:10-14) plus <see cref="CombatService.ClockToleranceMs"/> (50), so a press the
    /// HUD allows is never refused for the delay between the two clocks. The same slack applies to the end of a running
    /// effect of the used type (fix pass, supplies_fix_srv: <see cref="CombatService.ReserveSupply"/>), which is the real gate
    /// of armour, damage and nitro.
    /// </summary>
    public const int AcceptSlackMs = 150;

    /// <summary>The own cooldown of every supply (ServerInventoryModel.as:88, :95, :100, :106, :111, :116).</summary>
    private static readonly ImmutableDictionary<string, int> OwnCooldowns = new Dictionary<string, int>(StringComparer.Ordinal)
    {
        [RepairKitId] = 30_000,     // activateCooldown(0, 30000)   :88
        // The three timed supplies: the effect, then 15 s more (owner request of 2026-11-05). The reference's own lock was 15 s from the use
        // (ServerInventoryModel.as:95, :100, :106), shorter than its 60 s effect.
        [DoubleArmorId] = TimedEffectMs + TimedCooldownAfterEffectMs,
        [DoubleDamageId] = TimedEffectMs + TimedCooldownAfterEffectMs,
        [NitroId] = TimedEffectMs + TimedCooldownAfterEffectMs,
        [MineId] = 30_000,          // activateCooldown(4, 30000)   :111
        [GoldId] = 1_000,           // activateCooldown(5, 1000)    :116
    }.ToImmutableDictionary(StringComparer.Ordinal);

    /// <summary>
    /// The dependent cooldowns every supply starts on other slots (<c>activateDependedCooldown</c>, ServerInventoryModel.as:85-118).
    /// The mine's case falls through into gold's (no <c>break</c>, :110-117), so the reference also starts the gold slot's 1 s
    /// cooldown after a mine — a defect not copied (P3): the mine starts no gold cooldown.
    /// </summary>
    private static readonly ImmutableDictionary<string, ImmutableArray<SupplyCooldownRule>> DependentCooldowns =
        new Dictionary<string, ImmutableArray<SupplyCooldownRule>>(StringComparer.Ordinal)
        {
            // :89-91 — slots 4 (mine), 1 (armour), 2 (damage)
            [RepairKitId] = [new(MineId, 15_000), new(DoubleArmorId, 15_000), new(DoubleDamageId, 15_000)],
            // :96-97 — slots 2 (damage), 3 (nitro)
            [DoubleArmorId] = [new(DoubleDamageId, 30_000), new(NitroId, 15_000)],
            // :101-102 — slots 1 (armour), 3 (nitro)
            [DoubleDamageId] = [new(DoubleArmorId, 30_000), new(NitroId, 15_000)],
            // :107-108 — slots 1 (armour), 2 (damage)
            [NitroId] = [new(DoubleArmorId, 15_000), new(DoubleDamageId, 15_000)],
            // :112-114 — slots 1 (armour), 2 (damage), 0 (repair); NOT gold (the fall-through, P3)
            [MineId] = [new(DoubleArmorId, 15_000), new(DoubleDamageId, 15_000), new(RepairKitId, 15_000)],
            // :115-117 — none
            [GoldId] = [],
        }.ToImmutableDictionary(StringComparer.Ordinal);

    /// <summary>True for the six supply ids (<see cref="SlotOrder"/>).</summary>
    public static bool IsSupply(string? itemId) => itemId is not null && OwnCooldowns.ContainsKey(itemId);

    /// <summary>True for the four supplies that start an effect (repair, armour, damage, nitro); the mine and gold start none.</summary>
    public static bool StartsEffect(string? itemId)
        => itemId is RepairKitId or DoubleArmorId or DoubleDamageId or NitroId;

    /// <summary>The duration of <paramref name="effectId"/>'s effect, from the inventory or a crate (<see cref="RepairEffectMs"/> / <see cref="TimedEffectMs"/>).</summary>
    public static int EffectDurationMs(string effectId) => effectId == RepairKitId ? RepairEffectMs : TimedEffectMs;

    /// <summary>
    /// The effect time the user's own slot shows after a use (<c>changeEffectTime(itemIndex - 1, time)</c>,
    /// ServerInventoryModel.as:128-148): the <c>enable_effect</c> duration, except repair → 2 000 and mine → 2 000 (PARKOUR
    /// 100). Gold sends no <c>enable_effect</c> (InventoryController.java:86-94), so 0.
    /// </summary>
    public static int SlotEffectMs(string itemId, bool parkour) => itemId switch
    {
        RepairKitId => RepairEffectMs,
        DoubleArmorId or DoubleDamageId or NitroId => TimedEffectMs,
        MineId => parkour ? MineSlotEffectParkourMs : MineSlotEffectMs,
        _ => 0,
    };

    /// <summary>The own cooldown of <paramref name="itemId"/> in ms (0 for an unknown id).</summary>
    public static int OwnCooldownMs(string itemId) => OwnCooldowns.GetValueOrDefault(itemId);

    /// <summary>The dependent cooldowns <paramref name="itemId"/> starts, in the reference's call order (empty for an unknown id).</summary>
    public static ImmutableArray<SupplyCooldownRule> Dependents(string itemId)
        => DependentCooldowns.TryGetValue(itemId, out var rules) ? rules : [];

    /// <summary>
    /// A PARKOUR battle (<c>battleFormat</c> 4) starts no cooldowns at all: the client returns before its table
    /// (ServerInventoryModel.as:82-84) and the server's <c>canActivate</c> always allows (InventoryController.java:109-111).
    /// </summary>
    public static bool IsParkour(Arena.Contracts.Battles.BattleFormat? format) => format == Arena.Contracts.Battles.BattleFormat.PARKOUR;
}
