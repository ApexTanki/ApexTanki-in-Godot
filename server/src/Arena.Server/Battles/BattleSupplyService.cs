using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Arena.Server.Garage;
using Arena.Server.Maps;

namespace Arena.Server.Battles;

/// <summary>
/// The outcome of one supply use (<see cref="BattleSupplyService.UseAsync"/>): <paramref name="Error"/> set and nothing spent,
/// or the garage's answer <paramref name="Garage"/> (the unit is spent; null for a bot, which spends nothing) with what started (<paramref name="Activation"/>, null
/// when the tank left the field while the unit was being spent), the battle it happened in and the units left
/// (<paramref name="Count"/>).
/// </summary>
public sealed record SupplyUseOutcome(
    string? Error,
    GarageActionResult? Garage,
    SupplyActivation? Activation,
    string? BattleId,
    string? ItemId = null,
    int Count = 0)
{
    public bool IsSuccess => Error is null;

    public static SupplyUseOutcome Fail(string error, string? battleId = null, string? itemId = null)
        => new(error, null, null, battleId, itemId);
}

/// <summary>
/// The one path a supply is used by — the WebSocket <c>battle.supply.use</c> and the legacy REST
/// <c>POST /api/garage/supplies/use</c> both land here (docs/SUPPLIES_SPEC.md §3.3; owner request of 2026-09-24: "rebuild entire
/// supplies system", TankiVerse parity). The reference's <c>activateItem</c> (server-main/.../battles/inventory/InventoryController.java:64-94)
/// with the checks it lacks (DECISIONS P5), in this order:
/// <list type="number">
/// <item>a "No-supplies" (PRO) battle → <c>supplies_disabled</c> (the reference sends it an empty inventory, :48-59);</item>
/// <item>no battle → <c>not_in_battle</c> (the reference activates items only in a battle);</item>
/// <item>the round is over → <c>not_alive</c> (every slot is PLAYER_INACTIVE at the finish, InventoryModel.as:75-77);</item>
/// <item>not a supply of the catalog → <c>item_not_found</c>;</item>
/// <item>the combat checks and the one open reservation (<see cref="CombatService.ReserveSupply"/>: <c>not_alive</c>,
/// <c>too_soon</c>, <c>health_full</c>);</item>
/// <item>the mine's placement (a pose at most 2 500 ms old → else <c>stale_pose</c>; not near a base → else
/// <c>mine_near_base</c>) or the gold box's free region (<c>no_gold_region</c>), held before the unit is spent;</item>
/// <item>the unit is spent in one database transaction (<c>no_supplies</c> at 0);</item>
/// <item>the cooldowns and the effect start (<see cref="CombatService.CommitSupply"/>), the mine is laid
/// (<see cref="MineService.CommitPlacement"/>) or the gold box announced (<see cref="GoldBoxService.CommitSupplyDrop"/>).</item>
/// </list>
/// Any failure after a hold releases every hold, so nothing is spent on a refusal. The broadcasts (effects, mines, gold) are
/// queued by the services and published by the hub.
/// </summary>
/// <param name="rounds">The round clock (finish window). Optional so a hand-built service (a test) needs none.</param>
/// <param name="gold">The server-driven gold box the Gold Box supply drops. Without it the supply finds no gold region.</param>
/// <param name="mines">The mines the Mine supply lays. Without it the mine is not a usable supply (<c>item_not_found</c>).</param>
/// <param name="poses">The stored poses the mine's anchor comes from. Without them a mine is <c>stale_pose</c>.</param>
/// <param name="objectiveMaps">The flag bases and points the mine keeps its distance from. Without them nothing is near a base.</param>
public sealed class BattleSupplyService(
    GarageService garage,
    BattleService battles,
    CombatService combat,
    BattleRoundService? rounds = null,
    GoldBoxService? gold = null,
    MineService? mines = null,
    TankStateService? poses = null,
    ObjectiveMapCatalog? objectiveMaps = null)
{
    /// <summary>The Gold Box supply's id — <c>"id": "gold"</c> (server-main/inventory.json:75).</summary>
    public const string GoldSupplyId = SupplyRules.GoldId;

    /// <summary>The Mine supply's id — <c>"id": "mine"</c> (server-main/inventory.json:58).</summary>
    public const string MineSupplyId = SupplyRules.MineId;

    /// <summary>
    /// A bot's supplies after any use: every slot but the Gold Box always holds units, so a use starts each dependent cooldown
    /// a human who still held that supply would get (<see cref="CombatService.CommitSupply"/>).
    /// </summary>
    private static readonly IReadOnlyDictionary<string, int> BotSupplies =
        SupplyRules.SlotOrder.Where(slot => slot != GoldSupplyId).ToDictionary(slot => slot, _ => int.MaxValue, StringComparer.Ordinal);

    /// <summary>
    /// Uses one unit of <paramref name="itemId"/> for <paramref name="playerId"/> (the steps above).
    /// <paramref name="holdBroadcastsForAnswer"/> (fix pass, review finding 4; the WebSocket use): the effect's
    /// <c>battle.effect.started</c> and the mine's <c>battle.mine.placed</c> are held until the caller has answered the
    /// sender and drains them with that player's id (<see cref="CombatService.TakeEffectEvents"/>, <see cref="MineService.TakeEvents"/>),
    /// so the answer comes first (docs/SUPPLIES_SPEC.md §2.4 rule 1). The legacy REST use holds nothing.
    /// </summary>
    public async Task<SupplyUseOutcome> UseAsync(string playerId, string? itemId, CancellationToken cancellationToken,
        bool holdBroadcastsForAnswer = false)
    {
        // battle_create (BATTLE_SPEC.md §8.5): a "No-supplies" (PRO) battle disables the whole inventory.
        var settings = battles.SettingsOfPlayer(playerId);
        if (settings?.ProBattle == true)
        {
            return SupplyUseOutcome.Fail(ErrorCodes.SuppliesDisabled);
        }

        var battleId = battles.GetBattleIdOf(playerId);
        if (battleId is null)
        {
            return SupplyUseOutcome.Fail(ErrorCodes.NotInBattle);
        }

        if (rounds is not null && rounds.IsFinished(battleId))
        {
            return SupplyUseOutcome.Fail(ErrorCodes.NotAlive, battleId);
        }

        var id = itemId?.Trim().ToLowerInvariant();
        // A bot carries every supply but the Gold Box (owner decision of 2026-10-01: unlimited supplies, no gold drops).
        var bot = BotRuntime.IsBotId(playerId);
        if (id is null || !SupplyRules.IsSupply(id) || !garage.Catalog.TryGet(id, out var item) || !item.IsSupply
            || (id == MineSupplyId && mines is null) || (bot && id == GoldSupplyId))
        {
            return SupplyUseOutcome.Fail(ErrorCodes.ItemNotFound, battleId, id);
        }

        var parkour = SupplyRules.IsParkour(settings?.Format);
        var refusal = combat.ReserveSupply(battleId, playerId, id, parkour, out var reservation);
        if (refusal is not null)
        {
            return SupplyUseOutcome.Fail(refusal, battleId, id);
        }

        GoldSupplyReservation? goldReservation = null;
        Vector3Dto? mineAnchor = null;
        var committed = false;
        try
        {
            var battle = battles.TryGet(battleId);
            if (battle is null)
            {
                return SupplyUseOutcome.Fail(ErrorCodes.NotInBattle, battleId, id);
            }

            if (id == MineSupplyId)
            {
                var placement = PlaceMine(battle, playerId, out mineAnchor);
                if (placement is not null) return SupplyUseOutcome.Fail(placement, battleId, id);
            }
            else if (id == GoldSupplyId)
            {
                if (gold is null) return SupplyUseOutcome.Fail(ErrorCodes.NoGoldRegion, battleId, id);
                var goldRefusal = gold.ReserveSupplyDrop(battle, playerId, out goldReservation);
                if (goldRefusal is not null) return SupplyUseOutcome.Fail(goldRefusal, battleId, id);
            }

            // A bot has no account and spends nothing: its count is unlimited, everything else (the cooldowns included) as above.
            GarageActionResult? spent = null;
            if (!bot)
            {
                spent = await garage.UseSupplyAsync(playerId, id, cancellationToken).ConfigureAwait(false);
                if (!spent.IsSuccess)
                {
                    return new SupplyUseOutcome(spent.ErrorCode ?? ErrorCodes.InternalError, null, null, battleId, id);
                }
            }

            committed = true;
            var counts = spent?.Response!.Garage.Supplies ?? BotSupplies;
            var activation = combat.CommitSupply(reservation!, counts, parkour, holdBroadcastsForAnswer);
            if (activation is not null)
            {
                if (id == MineSupplyId)
                {
                    Team? team = BattleService.IsTeamMode(battle.Mode) && battles.TryGetTeam(battleId, playerId, out var side) ? side : null;
                    // Fix pass (review findings 3 and 5): laid only while the owner is still the active tank of the same
                    // life and the round is not over — asked under the mines' lock, so a death's removal or the finish's
                    // clear cannot pass in between. Refused → the unit is spent, no mine (ASSUMPTION, like the gold box).
                    var life = reservation!;
                    mines!.TryCommitPlacement(battleId, playerId, team, mineAnchor!, () => combat.IsOnFieldInLife(life), holdBroadcastsForAnswer);
                }
                else if (id == GoldSupplyId)
                {
                    var name = battle.Red.Concat(battle.Blue).FirstOrDefault(p => string.Equals(p.Id, playerId, StringComparison.Ordinal))?.Username;
                    // False only when the round finished or the battle was swept in the milliseconds of the write: then the
                    // unit is spent and no box falls — the finish removes every gold box anyway (ASSUMPTION).
                    if (gold!.CommitSupplyDrop(goldReservation!, name)) goldReservation = null;
                }
            }

            return new SupplyUseOutcome(null, spent, activation, battleId, id, counts.GetValueOrDefault(id));
        }
        finally
        {
            if (!committed) combat.ReleaseSupply(reservation!);
            if (goldReservation is not null) gold?.ReleaseSupplyDrop(goldReservation);
        }
    }

    /// <summary>
    /// The mine's placement half of <c>Mine.activateAction</c> → <c>tryPutMine(player, tankPos)</c> (impl/Mine.java:20-27): the
    /// anchor is the body centre of the owner's latest stored pose (the reference's client-sent <c>tank.state.pos</c>,
    /// TankModel.as:1001-1011 — a P5 hardening: the client flushes a fresh pose right before the use), and it must keep its
    /// distance from the bases (<see cref="MineService.CheckPlacement"/>). Null when the mine may be laid.
    /// </summary>
    public bool TryPlaceOverdriveMine(BattleDto battle, string playerId)
    {
        var life = combat.TryGetCombatant(playerId);
        if (mines is null || life is null || !combat.IsActive(battle.Id, playerId)
            || PlaceMine(battle, playerId, out var anchor) is not null) return false;
        battles.TryGetTeam(battle.Id, playerId, out var team);
        return mines.TryCommitPlacement(battle.Id, playerId, team, anchor!, () =>
            combat.IsActive(battle.Id, playerId) && combat.TryGetCombatant(playerId)?.Incarnation == life.Incarnation,
            holdForAnswer: false) is not null;
    }

    /// <summary>
    /// What a Mine use of <paramref name="playerId"/> would answer about its placement right now (<see cref="PlaceMine"/>):
    /// null when the mine may be laid. A bot asks for a mine only then, so it does not ask in vain.
    /// </summary>
    public string? CheckMinePlacement(BattleDto battle, string playerId)
        => mines is null ? ErrorCodes.ItemNotFound : PlaceMine(battle, playerId, out _);

    private string? PlaceMine(BattleDto battle, string playerId, out Vector3Dto? anchor)
    {
        anchor = null;
        var pose = poses?.LatestWithAge(battle.Id, playerId);
        if (pose is not { } stored || stored.Age > MineService.PoseMaxAge)
        {
            return ErrorCodes.StalePose;
        }

        var hull = HullGeometry.Of(combat.TryGetLoadout(playerId, battle.Id)?.HullId);
        anchor = HullGeometry.Centre(stored.State.Position, stored.State.Rotation, hull);
        return MineService.CheckPlacement(battle, anchor, objectiveMaps?.Find(battle.MapId));
    }
}
