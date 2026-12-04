namespace Arena.Contracts.Realtime;

// ── mines (docs/SUPPLIES_SPEC.md §1.7 / §2, docs/MINES_SPEC.md; owner request of 2026-09-24: TankiVerse parity) ─────────────
// Positions are Godot metres like every battle payload. A mine's position is its ANCHOR: the owner's body centre when it was
// laid (the reference's tank.state.pos, TankModel.as:1001-1011), from the server's stored pose; every client drops it onto the
// floor under that point itself (BattleMinesModel.as:435-456).

/// <summary>Why an owner's mines were removed (<see cref="BattleMineRemovedPayload.Reason"/>).</summary>
public static class MineRemovedReasons
{
    /// <summary>The owner's tank was destroyed — <c>respawnPlayer</c> → <c>playerDied</c> (BattlefieldModel.java:298-325).</summary>
    public const string Death = "death";

    /// <summary>The owner left the battle or disconnected — <c>removeUser</c> (BattlefieldModel.java:382-386).</summary>
    public const string Leave = "leave";

    /// <summary>The owner's tank took the garage's equipment — <c>kPlayer</c> (BattlefieldModel.java:283-296).</summary>
    public const string Equipment = "equipment";

    /// <summary>The owner switched teams inside the battle. ASSUMPTION: the reference has no in-battle team switch (it is a leave and a rejoin).</summary>
    public const string Team = "team";

    /// <summary>
    /// Final fix pass: the owner laid a mine past <c>MineService.MaxMinesPerOwner</c>, and their oldest mine went. ASSUMPTION: the
    /// reference has no limit (BattleMinesModel.java:68-82); without one a PARKOUR battle (no cooldown) let one player lay
    /// thousands, and the joiner's single <c>battle.mine.state</c> outgrew the client's 1 MB inbound buffer.
    /// </summary>
    public const string Limit = "limit";
}

/// <summary><c>battle.mine.touch</c> (client → server): the mine the local tank touched. A missing id is <c>invalid_payload</c>.</summary>
public sealed record BattleMineTouchRequest(string? MineId);

/// <summary>
/// One mine of a joiner's <see cref="BattleMineStatePayload"/>: <paramref name="Armed"/> and, while unarmed, the
/// <paramref name="ArmInMs"/> left (the reference's <c>init_mines</c> marks every mine armed, ServerBattleMinesModel.as:42 — not copied).
/// </summary>
public sealed record MineDto(string MineId, string OwnerId, Vector3Dto Position, bool Armed, int ArmInMs);

/// <summary><c>battle.mine.placed</c>: <paramref name="OwnerId"/> laid <paramref name="MineId"/> at <paramref name="Position"/>; it arms in <paramref name="ArmInMs"/> (2 000 when fresh).</summary>
public sealed record BattleMinePlacedPayload(string BattleId, string MineId, string OwnerId, Vector3Dto Position, int ArmInMs);

/// <summary><c>battle.mine.armed</c>: the mine is live.</summary>
public sealed record BattleMineArmedPayload(string BattleId, string MineId);

/// <summary>
/// <c>battle.mine.exploded</c>: <paramref name="OwnerId"/>'s mine blew up under <paramref name="PlayerId"/>. <paramref name="Position"/>
/// is the mine's anchor and <paramref name="Impulse"/> the knockback in newton-seconds (12 × 1 500 N·s per point = 18 000; the
/// reference's mine.cfg <c>impactForce</c> is 1.5, BattleMinesModel.as:277, raised for the mine physics, docs/MINES_SPEC.md), which
/// the victim's own client throws its tank with at the mine (<c>PlayerTank.apply_mine_blast</c>: impulse / mass, up to 7 m/s) and the
/// bot worker throws a bot's.
/// </summary>
public sealed record BattleMineExplodedPayload(
    string BattleId,
    string MineId,
    string OwnerId,
    string PlayerId,
    Vector3Dto Position,
    double Impulse);

/// <summary><c>battle.mine.removed</c>: every mine of <paramref name="OwnerId"/> listed in <paramref name="MineIds"/> is gone; <paramref name="Reason"/> is a <see cref="MineRemovedReasons"/> value.</summary>
public sealed record BattleMineRemovedPayload(string BattleId, string OwnerId, IReadOnlyList<string> MineIds, string Reason);

/// <summary><c>battle.mine.refused</c> (server → the sender): the touch of <paramref name="MineId"/> was refused with <paramref name="Code"/>.</summary>
public sealed record BattleMineRefusedPayload(string BattleId, string MineId, string Code);

/// <summary><c>battle.mine.state</c> (server → a joiner): every mine of the battle.</summary>
public sealed record BattleMineStatePayload(string BattleId, IReadOnlyList<MineDto> Mines);
