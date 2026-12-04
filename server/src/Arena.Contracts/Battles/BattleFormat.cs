namespace Arena.Contracts.Battles;

/// <summary>
/// The battle format of the create form's format combo (BATTLE_SPEC.md §8), serialised as its upper-case name
/// ("NONE", "XP_BP", "XP", "BP", "PARKOUR"). The numeric values are the reference's <c>battleFormat</c> integers,
/// in the reference's own order: the combo's items are type 0 "Without Format", 1 "XP/BP", 2 "XP", 3 "BP" and
/// 4 "Parkour" (client-main/src/forms/battlelist/CreateBattleForm.as:478-503), sent as the last field of every
/// <c>try_create_battle_*</c> message (alternativa/tanks/model/BattleSelectModel.as:845-908) and stored on the
/// reference server's <c>BattleInfo.battleFormat</c> (server-main/.../lobby/LobbyManager.java:606-610).
/// </summary>
/// <remarks>
/// What each format does in the port (BATTLE_SPEC.md §8.4):
/// <list type="bullet">
/// <item><see cref="XP_BP"/>, <see cref="XP"/> and <see cref="BP"/> restrict the equipment a player may JOIN with —
/// railgun on hornet or wasp, railgun on hornet, railgun on wasp (LobbyManager.java:905-932) — and force
/// <c>equipmentChange</c> off (LobbyManager.java:608-610; CreateBattleForm.as:648-673).</item>
/// <item><see cref="PARKOUR"/> keeps equipment change; its scoring rules (no score for team kills, flags or points,
/// TankKillModel.java:299/331, CTFModel.java:58/79/148) are stored with the battle but NOT enforced yet — see
/// BATTLE_SPEC.md §8.6.</item>
/// </list>
/// The reference's HR mode checkbox is dead there (every map has <c>hr:false</c>, server-main/maps/config.json, and
/// the value is never sent) and is not ported (BATTLE_SPEC.md §8.7).
/// </remarks>
public enum BattleFormat
{
    NONE = 0,
    XP_BP = 1,
    XP = 2,
    BP = 3,
    PARKOUR = 4,
}
