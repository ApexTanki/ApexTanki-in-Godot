using System.Text.Json.Serialization;
using Arena.Contracts.Players;

namespace Arena.Contracts.Realtime;

// ── garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle"; docs/PROTOCOL.md; owner request of
// 2026-09-24: TankiVerse parity, DECISIONS G1-G5) ─────────────────────────────────────────────────────────────────────

/// <summary>
/// <c>battle.garage.close</c>: the in-battle garage was closed (the reference's <c>battle;request_suicide</c>,
/// client-main PanelModel.as:382-386). <c>Seq</c> is the client's own counter of its closes, echoed back in
/// <see cref="BattleGarageClosedPayload"/> so an answer to an earlier close is recognised and ignored — ASSUMPTION: the
/// reference has no such number. It tolerates an integral JSON float, as every Godot-sent counter does; a missing or
/// negative one is <c>invalid_payload</c>.
/// </summary>
public sealed record BattleGarageCloseRequest(
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Seq);

/// <summary>
/// <c>battle.equipment.apply</c>: the garage countdown ran out (or the tank was not controllable), so the change is
/// applied now — <c>battle;before_garage_change</c> + <c>battle;suicide1</c> (TankModel.as:1408-1416, :1620-1628).
/// <c>Seq</c> is the close it follows, echoed when the apply changes nothing.
/// </summary>
public sealed record BattleEquipmentApplyRequest(
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Seq);

/// <summary>
/// <c>battle.garage.closed</c>, to the closing player only: <c>close_garage</c> and — when <paramref name="Changed"/> —
/// <c>init_suicide_garage</c> (server-main BattlefieldPlayerController.java:128, :145). <paramref name="Changed"/> is true
/// only when the garage's mounted turret, hull or paint (modifications included — the reference compares
/// <c>&lt;id&gt;_m&lt;mod&gt;</c>, :128-144) differ from the tank's combat loadout AND the battle allows equipment
/// change (server-enforced, DECISIONS G3; the reference checks the flag on the client only, GarageModel.as:404-419).
/// </summary>
public sealed record BattleGarageClosedPayload(string BattleId, int Seq, bool Changed);

/// <summary>
/// <c>battle.equipment.changed</c>, to every member of the battle: <paramref name="PlayerId"/>'s tank took the garage's
/// equipment — the reference's <c>kill_tank1 &lt;id&gt; suicide</c>, <c>res_user</c> and <c>res1_user</c>
/// (BattlefieldModel.java:202-204, :283-296, :328-346) in one message.
/// <para>
/// <paramref name="Destroyed"/> is true when the tank was on the field (newcome or active) and has just been taken off
/// it: every client plays the explosion (<c>TankModel.kill1</c>, client-main TankModel.as:834-860) and, 500 ms later
/// (the gap between <c>before_garage_change</c> and <c>suicide1</c>, TankModel.as:1411-1414), removes the tank and
/// rebuilds it from <paramref name="Loadout"/>, still off the field. No death and no kill are counted
/// (<c>kPlayer</c> calls no <c>addDeaths</c>). False for a tank that was already dead or still joining: it keeps the
/// respawn it had (<c>rPlayer</c> schedules none for a dead tank, :342-345) and only its look changes.
/// </para>
/// <para>
/// The rest is the tank's new combat state, the same fields as <see cref="BattleCombatStatePayload"/>:
/// <paramref name="State"/> is <c>dead</c> (or <c>joining</c>), <paramref name="Incarnation"/> the next life's, and
/// <paramref name="RespawnInMs"/> how long until it is back — 7 000 ms for a destroyed tank (the ordinary respawn, RSC's
/// 3 000 + 4 000 ms since owner decision r11; the reference's <c>spawnPlayerAfterGarage</c> :365-369), 0 when the round is over.
/// </para>
/// </summary>
public sealed record BattleEquipmentChangedPayload(
    string PlayerId,
    TankLoadoutDto Loadout,
    bool Destroyed,
    double Health,
    double MaxHealth,
    bool Alive,
    string State,
    int Incarnation,
    int RespawnInMs);
