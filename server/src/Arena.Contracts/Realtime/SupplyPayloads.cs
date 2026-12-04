using System.Text.Json.Serialization;

namespace Arena.Contracts.Realtime;

// ── supplies: the in-battle inventory and its effects (docs/SUPPLIES_SPEC.md §2, docs/PROTOCOL.md "Supplies"; owner
// request of 2026-09-24: "rebuild entire supplies system", TankiVerse parity). Times are integer milliseconds, ids are
// the garage's supply ids (repair_kit, double_armor, double_damage, nitro, mine, gold). ─────────────────────────────

/// <summary>
/// The four supply effects a tank can carry, as the wire spells them (<see cref="BattleEffectStartedPayload.Effect"/>). Each
/// is the garage id of the supply that starts it; the reference numbers them 1..4 (<c>getID()</c>: HealthEffect 1, ArmorEffect
/// 2, DamageEffect 3, NitroEffect 4 — server-main/.../battles/effects/impl/*.java). The mine (id 5) has no effect on the wire.
/// </summary>
public static class EffectIds
{
    /// <summary><c>HealthEffect</c>: 200 hull HP every 100 ms for 2 000 ms (HealthEffect.java:11-46).</summary>
    public const string RepairKit = "repair_kit";

    /// <summary><c>ArmorEffect</c>: incoming damage halved for 60 000 ms (ArmorEffect.java, TankKillModel.java:112-115).</summary>
    public const string DoubleArmor = "double_armor";

    /// <summary><c>DamageEffect</c>: outgoing weapon damage doubled for 60 000 ms (DamageEffect.java, TankKillModel.java:117-120).</summary>
    public const string DoubleDamage = "double_damage";

    /// <summary><c>NitroEffect</c>: +30 % speed for 60 000 ms (NitroEffect.java:15-27).</summary>
    public const string Nitro = "nitro";

    /// <summary>Every effect id, in the reference's slot order.</summary>
    public static readonly IReadOnlyList<string> All = [RepairKit, DoubleArmor, DoubleDamage, Nitro];
}

/// <summary>Where an effect came from (<see cref="BattleEffectStartedPayload.Source"/>).</summary>
public static class EffectSources
{
    /// <summary>The player used the supply (<c>activate(player, fromInventory = true, …)</c>, InventoryController.java:78-80).</summary>
    public const string Supply = "supply";

    /// <summary>The player took a supply crate (<c>activateDrop</c> → <c>activate(player, false, …)</c>, BonusTakeModel.java:78-86).</summary>
    public const string Bonus = "bonus";
}

/// <summary>Why an effect ended (<see cref="BattleEffectEndedPayload.Reason"/>).</summary>
public static class EffectEndReasons
{
    /// <summary>Its time ran out, or the repair kit's heal stopped (full health, 20 ticks) — the effect's own <c>deactivate()</c> (Effect.java:44-49).</summary>
    public const string Expired = "expired";

    /// <summary>
    /// <c>clearEffects()</c> (BattlefieldPlayerController.java:351-358): the tank died, the round restarted, the tank took the
    /// garage's equipment, or it went back to joining.
    /// </summary>
    public const string Cleared = "cleared";
}

/// <summary>
/// <c>battle.supply.use</c> (client → server): the slot the player pressed. <paramref name="ItemId"/> is a garage supply id and
/// <paramref name="Seq"/> the client's own counter, echoed by the answer; both are required (a missing one is
/// <c>invalid_payload</c>). <paramref name="Seq"/> tolerates an integral JSON float, because Godot sends every number as one.
/// </summary>
public sealed record BattleSupplyUseRequest(
    string? ItemId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Seq);

/// <summary>
/// One cooldown a used supply starts (<see cref="BattleSupplyUsedPayload.Cooldowns"/>): <paramref name="ItemId"/>'s slot is
/// locked for <paramref name="DurationMs"/>. <paramref name="Depended"/> false is the used slot's own cooldown
/// (<c>activateCooldown</c>), true a dependent one (<c>activateDependedCooldown</c>) — ServerInventoryModel.as:85-118.
/// </summary>
public sealed record SupplyCooldownDto(string ItemId, int DurationMs, bool Depended);

/// <summary>
/// <c>battle.supply.used</c> (server → the sender): the use of <paramref name="ItemId"/> was accepted. <paramref name="Count"/>
/// is what the player holds of it after the spend, <paramref name="EffectMs"/> the effect time the slot shows (repair 2 000,
/// armour / damage / nitro 60 000, mine 2 000 or 100 in PARKOUR, gold 0 — ServerInventoryModel.as:128-148), and
/// <paramref name="Cooldowns"/> the cooldowns to start, the own one first, dependents already filtered by the server (only on
/// slots the player holds, none in PARKOUR).
/// </summary>
public sealed record BattleSupplyUsedPayload(
    string BattleId,
    string ItemId,
    int Seq,
    int Count,
    int EffectMs,
    IReadOnlyList<SupplyCooldownDto> Cooldowns);

/// <summary><c>battle.supply.refused</c> (server → the sender): the use of <paramref name="ItemId"/> was refused with <paramref name="Code"/>.</summary>
public sealed record BattleSupplyRefusedPayload(string BattleId, string ItemId, int Seq, string Code);

/// <summary>
/// <c>battle.effect.started</c>: <paramref name="Effect"/> (an <see cref="EffectIds"/> value) runs on <paramref name="PlayerId"/>'s
/// tank for <paramref name="DurationMs"/> from now; <paramref name="Source"/> is an <see cref="EffectSources"/> value. A second
/// one for a running effect restarts its clock (the reference replaces the effect, Effect.java:19-42).
/// </summary>
public sealed record BattleEffectStartedPayload(string BattleId, string PlayerId, string Effect, int DurationMs, string Source);

/// <summary><c>battle.effect.ended</c>: <paramref name="Effect"/> ended on <paramref name="PlayerId"/>'s tank; <paramref name="Reason"/> is an <see cref="EffectEndReasons"/> value.</summary>
public sealed record BattleEffectEndedPayload(string BattleId, string PlayerId, string Effect, string Reason);

/// <summary>One running effect in a joiner's <see cref="BattleEffectStatePayload"/>: <paramref name="RemainingMs"/> of <paramref name="DurationMs"/> left.</summary>
public sealed record EffectStateEntryDto(string PlayerId, string Effect, int RemainingMs, int DurationMs, string Source);

/// <summary>One of the joiner's own running supply cooldowns: <paramref name="ItemId"/>'s slot is locked <paramref name="RemainingMs"/> more.</summary>
public sealed record SupplyCooldownStateDto(string ItemId, int RemainingMs);

/// <summary>
/// <c>battle.effect.state</c> (server → a joiner): every running effect of the battle's members, the joiner's own included, with
/// the time left (the reference's <c>init_effects</c> sends a fixed 60 000, EffectsVisualizationModel.java:25-43 — not copied),
/// and the joiner's own running cooldowns (normally none: a joiner has had no life yet).
/// </summary>
public sealed record BattleEffectStatePayload(
    string BattleId,
    IReadOnlyList<EffectStateEntryDto> Effects,
    IReadOnlyList<SupplyCooldownStateDto> Cooldowns);
