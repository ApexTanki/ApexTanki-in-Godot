namespace Arena.Contracts.Realtime;

/// <summary>
/// The kinds a <c>battle.notice</c> carries (docs/PROTOCOL.md → battle.notice; notifications port, owner request of
/// 2026-09-24: TankiVerse parity). Each one is a line the reference posts battle-wide; the client decides where it
/// shows (the centre messages, the top-right action feed, or both) exactly as the reference does.
/// </summary>
public static class BattleNoticeKinds
{
    /// <summary>
    /// A scheduled gold box will land in 28 000 ms — <c>battle;gold_spawn;SYSTEM</c>
    /// (server-main BonusesSpawnService.java:208-209, GoldSchedule.java:7). Centre line only, orange 0xFFA500, and the
    /// <c>gold</c> sound (client-main BattleController.as:999-1004). No player.
    /// </summary>
    public const string GoldSoon = "gold_soon";

    /// <summary>
    /// <see cref="BattleNoticePayload.PlayerId"/> picked up the gold box — <c>user_log;&lt;nick&gt;;has taken the gold
    /// box</c> (server-main BonusTakeModel.java:49-51). Centre line (orange) and action feed (StatisticsModel.as:383-388).
    /// </summary>
    public const string GoldTaken = "gold_taken";

    /// <summary>
    /// <see cref="BattleNoticePayload.PlayerId"/> used the gold-box supply — <c>user_log;&lt;nick&gt;;dropped gold box</c>
    /// (server-main InventoryController.java:86-90). No <see cref="GoldSoon"/> precedes it. Centre line (orange), action
    /// feed and the <c>gold</c> sound (StatisticsModel.as:375-381).
    /// </summary>
    public const string GoldDropped = "gold_dropped";

    /// <summary>
    /// <see cref="BattleNoticePayload.PlayerId"/> came back from the in-battle garage with new equipment —
    /// <c>logUserAction(tank_id, "has changed equipment")</c> (client-main BattleController.as:1212). Action feed only.
    /// </summary>
    public const string EquipmentChanged = "equipment_changed";

    /// <summary>
    /// A scheduled CONTAINER will land in 28 000 ms (owner request of 2026-10-14, docs/DROP_ZONES_SPEC.md §11; not in the
    /// reference): the <see cref="GoldSoon"/> of a drop the server rolled as a container — centre line "Container will be dropped
    /// soon", orange, and the same siren. No player.
    /// </summary>
    public const string ContainerSoon = "container_soon";

    /// <summary>
    /// <see cref="BattleNoticePayload.PlayerId"/> caught a container (owner request of 2026-10-14): "&lt;nick&gt; has taken the
    /// container", the gold box's line for the container.
    /// </summary>
    public const string ContainerTaken = "container_taken";

    /// <summary>Every kind above; <c>PublishBattleNoticeAsync</c> refuses any other.</summary>
    public static readonly IReadOnlySet<string> All = new HashSet<string>(StringComparer.Ordinal)
    {
        GoldSoon, GoldTaken, GoldDropped, EquipmentChanged, ContainerSoon, ContainerTaken,
    };
}

/// <summary>
/// <c>battle.notice</c>: one battle-wide notice. <paramref name="Id"/> is strictly increasing (the hub numbers every
/// notice it sends, so it also rises within each battle); a client shows each id once. <paramref name="PlayerId"/> and
/// <paramref name="PlayerName"/> name the actor and are null — absent from the JSON — for <see cref="BattleNoticeKinds.GoldSoon"/>,
/// or when the name is unknown.
/// </summary>
public sealed record BattleNoticePayload(string BattleId, long Id, string Kind, string? PlayerId, string? PlayerName);
