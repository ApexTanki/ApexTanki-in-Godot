using System.Security.Claims;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Battles;
using Arena.Server.Http;
using Arena.Server.Persistence;

namespace Arena.Server.Garage;

/// <summary>
/// GARAGE_SPEC.md → §2 REST: <c>GET /api/garage/catalog</c> (anonymous), <c>GET /api/garage/me</c>,
/// <c>POST /api/garage/buy</c>, <c>/upgrade</c>, <c>/equip</c>, <c>/supplies/buy</c> (Bearer), plus
/// <c>/supplies/use</c> from BATTLE_HUD_SPEC.md §3 — the same <c>{ player, garage }</c> contract as every other
/// mutation, so the HUD updates from the response exactly like the garage screen does.
/// Skins (§4, §6.3): <c>POST /api/garage/skins/buy</c> and <c>/skins/mount</c>, the same answer again.
/// </summary>
public static class GarageEndpoints
{
    public static IEndpointRouteBuilder MapGarageEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/garage");
        group.MapGet("/catalog", GetCatalog).AllowAnonymous();
        group.MapGet("/me", GetMeAsync).RequireAuthorization();
        group.MapPost("/buy", BuyAsync).RequireAuthorization();
        group.MapPost("/upgrade", UpgradeAsync).RequireAuthorization();
        group.MapPost("/equip", EquipAsync).RequireAuthorization();
        group.MapPost("/resistances/equip", EquipResistanceAsync).RequireAuthorization();
        group.MapPost("/resistances/unequip", UnequipResistanceAsync).RequireAuthorization();
        group.MapPost("/skins/buy", BuySkinAsync).RequireAuthorization();
        group.MapPost("/skins/mount", MountSkinAsync).RequireAuthorization();
        group.MapPost("/shot-effects/mount", MountShotEffectAsync).RequireAuthorization();
        group.MapPost("/kits/buy", BuyKitAsync).RequireAuthorization();
        group.MapPost("/supplies/buy", BuySupplyAsync).RequireAuthorization();
        group.MapPost("/supplies/use", UseSupplyAsync).RequireAuthorization();
        // containers (GARAGE_SPEC.md §10): /api/garage/containers/open, /pending, /ack.
        Containers.ContainerEndpoints.MapContainerEndpoints(app);
        return app;
    }

    private static IResult GetCatalog(GarageService garage) => ApiResults.Ok(garage.BuildCatalog());

    private static async Task<IResult> MountShotEffectAsync(HttpContext context, ClaimsPrincipal user,
        GarageService garage, CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null) return ApiResults.Unauthorized();
        var request = await ApiResults.ReadBodyAsync<MountShotEffectRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null) return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        return ToResult(await garage.MountShotEffectAsync(playerId, request.ItemId, request.EffectId, cancellationToken).ConfigureAwait(false));
    }

    /// <summary>
    /// GET /api/garage/me — the garage state; while the player sits in a battle it also carries <c>remountDelay</c>, the
    /// seeds of the in-battle garage's re-mount countdowns (<see cref="CombatService.RemountDelayOf"/>; RSC sends them with
    /// the garage init only, K/client/UserSocket.kt:722).
    /// </summary>
    private static async Task<IResult> GetMeAsync(
        ClaimsPrincipal user,
        PlayerRepository players,
        GarageService garage,
        BattleService battles,
        CombatService combat,
        BattleRoundService rounds,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var record = await players.GetByIdAsync(playerId, cancellationToken).ConfigureAwait(false);
        if (record is null)
        {
            // Token is genuine but the player row is gone (database reset): same 401 ApiError body as a bad token.
            return ApiResults.Unauthorized();
        }

        var state = await garage.GetStateAsync(record.Id, cancellationToken).ConfigureAwait(false);
        if (battles.GetBattleIdOf(record.Id) is { } battleId)
        {
            var (round, finished, _) = rounds.Clock(battleId);
            state = state with { RemountDelay = combat.RemountDelayOf(battleId, record.Id, round, finished) };
        }

        return ApiResults.Ok(state);
    }

    /// <summary>
    /// POST /api/garage/buy — <c>{ itemId }</c>: buys the item and mounts it (<see cref="GarageService.BuyAsync(string, string?, bool, CancellationToken)"/>),
    /// except in a battle whose <c>equipmentChange</c> is off, where it is bought and not mounted (<see cref="MountsAPurchase"/>).
    /// A mount in a battle restarts the category's re-mount counter (<see cref="StartRemountDelayInBattle"/>).
    /// </summary>
    private static async Task<IResult> BuyAsync(
        HttpContext context,
        ClaimsPrincipal user,
        GarageService garage,
        BattleService battles,
        CombatService combat,
        BattleRoundService rounds,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<GarageItemRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        var settings = battles.SettingsOfPlayer(playerId);
        var result = await garage.BuyAsync(playerId, request.ItemId, MountsAPurchase(settings), cancellationToken).ConfigureAwait(false);
        if (result.IsSuccess)
        {
            StartRemountDelayInBattle(playerId, request.ItemId, settings, battles, combat, rounds, garage.Catalog);
        }

        return ToResult(result);
    }

    /// <summary>
    /// POST /api/garage/upgrade — <c>{ itemId, expectedModification? }</c>: buys the next modification and mounts the item
    /// (<see cref="GarageService.UpgradeAsync(string, string?, int?, bool, CancellationToken)"/>), with the same exception
    /// and the same re-mount counter as <see cref="BuyAsync"/>.
    /// </summary>
    private static async Task<IResult> UpgradeAsync(
        HttpContext context,
        ClaimsPrincipal user,
        GarageService garage,
        BattleService battles,
        CombatService combat,
        BattleRoundService rounds,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<GarageUpgradeRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        var settings = battles.SettingsOfPlayer(playerId);
        var result = await garage.UpgradeAsync(
            playerId, request.ItemId, request.ExpectedModification, MountsAPurchase(settings), cancellationToken).ConfigureAwait(false);
        if (result.IsSuccess)
        {
            StartRemountDelayInBattle(playerId, request.ItemId, settings, battles, combat, rounds, garage.Catalog);
        }

        return ToResult(result);
    }

    /// <summary>
    /// Whether a purchase mounts what it bought, given the battle the buyer sits in (<paramref name="settings"/>, null out
    /// of a battle): always, except in a battle whose <c>equipmentChange</c> is off — RSC's server does not change a tank
    /// there (<c>RearmingEnabled</c>, K/commands/handlers/GarageHandler.kt:94) and its client mounts nothing
    /// (AS/alternativa/tanks/model/garage/GarageModel.as:648-651), so the item is bought and stays unmounted, as
    /// <see cref="EquipAsync"/> is refused there (DECISIONS G3). In a battle that allows the change the mount is the same as
    /// an Equip's: the next <c>battle.garage.close</c> answers "changed" and starts the ordinary in-battle change
    /// (docs/BATTLE_LIFECYCLE.md "Garage in battle").
    /// </summary>
    private static bool MountsAPurchase(BattleSettings? settings) => settings is not { EquipmentChange: false };

    /// <summary>
    /// The RSC re-mount counter of an in-battle mount (K/commands/handlers/GarageHandler.kt:92-152): after a successful buy,
    /// next-modification purchase or equip of a turret or hull (<paramref name="itemId"/>) by a player sitting in a battle
    /// whose <c>equipmentChange</c> is on (<paramref name="settings"/>, read before the mutation), the category's counter
    /// restarts on the battle's round clock (<see cref="CombatService.StartRemountDelay"/>). A paint, a battle without
    /// equipment change (nothing was mounted there) and a player out of a battle start nothing. Nothing is refused during a
    /// running delay: RSC's lock is its client's Equip button (AS/alternativa/tanks/gui/ItemInfoPanel.as:988-1025).
    /// </summary>
    private static void StartRemountDelayInBattle(
        string playerId,
        string? itemId,
        BattleSettings? settings,
        BattleService battles,
        CombatService combat,
        BattleRoundService rounds,
        GarageCatalog catalog)
    {
        if (settings is not { EquipmentChange: true }
            || !catalog.TryGet(GarageService.NormalizeId(itemId), out var item)
            || battles.GetBattleIdOf(playerId) is not { } battleId)
        {
            return;
        }

        var (round, finished, _) = rounds.Clock(battleId);
        combat.StartRemountDelay(battleId, playerId, item.Category, round, finished);
    }

    /// <summary>
    /// POST /api/garage/equip — <c>{ itemId }</c>: refused in a battle whose <c>equipmentChange</c> is off; in a battle that
    /// allows it a turret or hull mount restarts its category's re-mount counter (<see cref="StartRemountDelayInBattle"/>).
    /// </summary>
    private static async Task<IResult> EquipAsync(
        HttpContext context,
        ClaimsPrincipal user,
        GarageService garage,
        BattleService battles,
        CombatService combat,
        BattleRoundService rounds,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<GarageItemRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        // Garage in battle (DECISIONS G3; owner request of 2026-09-24: TankiVerse parity): in a battle whose
        // equipmentChange is off the reference locks the in-battle garage's Equip button for turrets, hulls, paints and
        // resistances (client-main GarageModel.as:395-420, lockMountButton); the server refuses the request itself.
        var settings = battles.SettingsOfPlayer(playerId);
        if (settings is { EquipmentChange: false })
        {
            return ToResult(GarageActionResult.Fail(ErrorCodes.EquipmentChangeDisabled));
        }

        var result = await garage.EquipAsync(playerId, request.ItemId, cancellationToken).ConfigureAwait(false);
        if (result.IsSuccess)
        {
            StartRemountDelayInBattle(playerId, request.ItemId, settings, battles, combat, rounds, garage.Catalog);
        }

        return ToResult(result);
    }

    /// <summary>
    /// POST /api/garage/resistances/equip — <c>{ itemId, slot? }</c>: a protection module into a slot
    /// (<see cref="GarageService.EquipResistanceAsync"/>); refused, like <see cref="EquipAsync"/>, in a battle whose
    /// <c>equipmentChange</c> is off.
    /// </summary>
    private static async Task<IResult> EquipResistanceAsync(
        HttpContext context, ClaimsPrincipal user, GarageService garage, BattleService battles, CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null) return ApiResults.Unauthorized();
        var request = await ApiResults.ReadBodyAsync<ResistanceSlotRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null) return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        if (battles.SettingsOfPlayer(playerId) is { EquipmentChange: false })
        {
            return ToResult(GarageActionResult.Fail(ErrorCodes.EquipmentChangeDisabled));
        }

        return ToResult(await garage.EquipResistanceAsync(playerId, request.ItemId, request.Slot, cancellationToken).ConfigureAwait(false));
    }

    /// <summary>POST /api/garage/resistances/unequip — <c>{ slot }</c>: empties a protection slot (same battle rule).</summary>
    private static async Task<IResult> UnequipResistanceAsync(
        HttpContext context, ClaimsPrincipal user, GarageService garage, BattleService battles, CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null) return ApiResults.Unauthorized();
        var request = await ApiResults.ReadBodyAsync<ResistanceSlotRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null) return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        if (battles.SettingsOfPlayer(playerId) is { EquipmentChange: false })
        {
            return ToResult(GarageActionResult.Fail(ErrorCodes.EquipmentChangeDisabled));
        }

        return ToResult(await garage.UnequipResistanceAsync(playerId, request.Slot, cancellationToken).ConfigureAwait(false));
    }

    /// <summary>
    /// POST /api/garage/skins/buy — <c>{ skinId }</c>: buys the skin for crystals (<see cref="GarageService.BuySkinAsync"/>;
    /// docs/GARAGE_2017_2019_SPEC.md §4.3, owner decision OD-9).
    /// </summary>
    private static async Task<IResult> BuySkinAsync(
        HttpContext context,
        ClaimsPrincipal user,
        GarageService garage,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<SkinBuyRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        return ToResult(await garage.BuySkinAsync(playerId, request.SkinId, cancellationToken).ConfigureAwait(false));
    }

    /// <summary>
    /// POST /api/garage/skins/mount — <c>{ itemId, skinId | null }</c>: the skin the turret or hull wears, null for the
    /// standard look (<see cref="GarageService.MountSkinAsync"/>). Unlike <see cref="EquipAsync"/> it does not ask about
    /// the player's battle: a skin is not equipment and is changed without limits even where the battle forbids changing
    /// equipment (docs/GARAGE_2017_2019_SPEC.md §4.1 S7, §4.5).
    /// </summary>
    private static async Task<IResult> MountSkinAsync(
        HttpContext context,
        ClaimsPrincipal user,
        GarageService garage,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<SkinMountRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        return ToResult(await garage.MountSkinAsync(playerId, request.ItemId, request.SkinId, cancellationToken).ConfigureAwait(false));
    }

    /// <summary>
    /// POST /api/garage/kits/buy — <c>{ kitId, expectedPrice? }</c>: a product kit for its price of the moment
    /// (<see cref="GarageService.BuyKitAsync"/>, docs/KITS_SPEC.md §5). Answers the usual <c>{ player, garage }</c>.
    /// </summary>
    private static async Task<IResult> BuyKitAsync(
        HttpContext context,
        ClaimsPrincipal user,
        GarageService garage,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<KitBuyRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        return ToResult(await garage.BuyKitAsync(playerId, request.KitId, request.ExpectedPrice, cancellationToken).ConfigureAwait(false));
    }

    private static async Task<IResult> BuySupplyAsync(
        HttpContext context,
        ClaimsPrincipal user,
        GarageService garage,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<BuySupplyRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        return ToResult(await garage.BuySupplyAsync(playerId, request.ItemId, request.Quantity, cancellationToken).ConfigureAwait(false));
    }

    /// <summary>
    /// POST /api/garage/supplies/use — spends one unit of the supply (BATTLE_HUD_SPEC.md §3). Body is the same
    /// <see cref="GarageItemRequest"/> the other item routes take; no quantity, a use is always exactly one.
    /// </summary>
    private static async Task<IResult> UseSupplyAsync(
        HttpContext context,
        ClaimsPrincipal user,
        BattleSupplyService supplies,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<GarageItemRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        // Supplies rebuild (docs/SUPPLIES_SPEC.md §2.7, design D19): kept as a legacy wrapper of the one activation path the
        // WebSocket battle.supply.use takes; the effect / mine / gold broadcasts it causes leave from the hub's clocks.
        var outcome = await supplies.UseAsync(playerId, request.ItemId, cancellationToken).ConfigureAwait(false);
        return ToResult(outcome.Garage ?? GarageActionResult.Fail(outcome.Error ?? ErrorCodes.InternalError));
    }

    /// <summary>
    /// Status mapping (task brief): 400 invalid_payload / invalid_quantity / not_upgradable / not_equippable /
    /// supplies_disabled, 404 item_not_found, 409 already_owned / max_modification / not_owned / not_enough_crystals /
    /// rank_too_low / no_supplies / no_gold_region (the Gold Box supply with no free gold region, goldbox port) and — supplies
    /// rebuild (docs/SUPPLIES_SPEC.md §2.7) — mine_near_base / stale_pose / not_in_battle of the legacy supplies/use, and
    /// not_for_sale (a buy of a <c>purchasable: false</c> item), 401 when the player row is gone. 409 too for the codes of
    /// docs/GARAGE_2017_2019_SPEC.md §6.3: upgrade_state_changed, skin_not_owned / skin_owned.
    /// </summary>
    private static IResult ToResult(GarageActionResult result)
    {
        if (result.IsSuccess)
        {
            return ApiResults.Ok(result.Response);
        }

        var code = result.ErrorCode ?? ErrorCodes.InternalError;
        return code switch
        {
            ErrorCodes.Unauthorized => ApiResults.Unauthorized(),
            ErrorCodes.ItemNotFound => ApiResults.Error(StatusCodes.Status404NotFound, code),
            ErrorCodes.AlreadyOwned
                or ErrorCodes.UpgradeStateChanged
                or ErrorCodes.SkinNotOwned
                or ErrorCodes.SkinOwned
                or ErrorCodes.KitUnavailable
                or ErrorCodes.KitPriceChanged
                or ErrorCodes.MaxModification
                or ErrorCodes.NotOwned
                or ErrorCodes.NotEnoughCrystals
                or ErrorCodes.RankTooLow
                or ErrorCodes.NotAlive
                or ErrorCodes.HealthFull
                or ErrorCodes.TooSoon
                or ErrorCodes.NoSupplies
                or ErrorCodes.EquipmentChangeDisabled
                or ErrorCodes.NoGoldRegion
                // supplies rebuild: the legacy supplies/use shares BattleSupplyService with battle.supply.use.
                or ErrorCodes.MineNearBase
                or ErrorCodes.StalePose
                or ErrorCodes.NotInBattle
                // An item marked not purchasable is never sold.
                or ErrorCodes.NotForSale => ApiResults.Conflict(code),
            ErrorCodes.InternalError => ApiResults.Error(StatusCodes.Status500InternalServerError, code),
            _ => ApiResults.BadRequest(code),
        };
    }
}
