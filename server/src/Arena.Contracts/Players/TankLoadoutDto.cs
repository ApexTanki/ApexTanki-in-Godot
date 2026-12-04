using System.Text.Json.Serialization;

namespace Arena.Contracts.Players;

/// <summary>
/// What a remote client needs to build another player's tank: the five values that decide how it looks. Everything else
/// (paint colours, hull geometry, turret numbers) the receiving client derives from its own catalog, so this is all a
/// <see cref="PlayerRefDto"/> carries of the garage — roughly 90 bytes of JSON.
/// <para>
/// Two more values ride with them since the garage holds skins (docs/GARAGE_2017_2019_SPEC.md §6.2):
/// <c>TurretSkinId</c> / <c>HullSkinId</c>, the mounted skins. Each is OMITTED when null, so a stock tank's loadout stays
/// those 90 bytes.
/// </para>
/// <para>
/// The ids are the garage's own (<c>GarageRepository</c> / <c>garage_equipped</c>), the modifications are the owned
/// levels 0..4 of the same read. It is read when the player joins a battle and is the same snapshot <c>CombatService</c>
/// keeps for its <c>wrong_turret</c> check, so what other players see and what the server accepts cannot disagree. A
/// garage edit made during a battle changes neither by itself: only an equipment change from the in-battle garage —
/// <c>battle.equipment.apply</c>, which takes the tank off the field and respawns it (docs/BATTLE_LIFECYCLE.md "Garage in
/// battle"; owner request of 2026-09-24: TankiVerse parity) — replaces both at once and re-publishes the roster.
/// </para>
/// </summary>
public sealed record TankLoadoutDto(
    string HullId,
    int HullModification,
    string TurretId,
    int TurretModification,
    string PaintId,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? TurretSkinId = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? HullSkinId = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? ShotEffectId = null,
    // Protection modules (protection modules design notes): "module_fox:2,module_dolphin:4", the
    // slotted modules at their levels in slot order, for the nameplates; omitted when the tank wears none or the battle's
    // Protection setting is off. A string, not a list, so the record keeps value equality.
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Resistances = null);
