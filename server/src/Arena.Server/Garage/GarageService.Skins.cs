using Arena.Contracts.Realtime;
using Arena.Server.Persistence;

namespace Arena.Server.Garage;

/// <summary>
/// Skins in the garage (docs/GARAGE_2017_2019_SPEC.md §4, §6.3, §6.6): buying one for crystals and choosing the one a
/// turret or hull wears. The skins are <see cref="GarageCatalog.Skins"/>; the rows are <see cref="GarageSkinSql"/>'s.
/// Both mutations run inside <see cref="GarageRepository.ExecuteAsync"/> — one <c>BEGIN IMMEDIATE</c> transaction — and
/// answer the usual <c>{ player, garage }</c>.
/// <para>
/// A skin changes the look only (§4.1 S1), so neither route asks about the battle the player may be in: mounting a skin
/// is never refused with <c>equipment_change_disabled</c>, takes no tank off the field and starts no pause — the new look
/// is published with the player's next spawn (§4.5, ASSUMPTION A-SK-4, from [SKINS-RU]: "skins can be changed in battle
/// without limits, even where changing equipment is switched off"; <c>CombatLoadout.SameEquipmentAs</c> /
/// <c>RefreshedFrom</c>).
/// </para>
/// </summary>
public sealed partial class GarageService
{
    /// <summary>
    /// POST /api/garage/skins/buy (§6.3; ASSUMPTION A-SK-1, owner decision OD-9): the skin for its listed crystal price —
    /// TankiVerse's <c>garage;buy_skin</c> (<c>TV\server-main\…\lobby\LobbyManager.java:386-388</c>,
    /// <c>skin\SkinSystem.java:37-56</c>), which checks the crystals and nothing else: no rank (§4.1 S2) and no need to
    /// own the turret or hull, because a skin received before its item is kept until the item is there (S5). The garage
    /// sale does not touch the price (TankiVerse charges <c>skinToBuy.getPrice()</c>). The skin is bought, not mounted
    /// (<c>giveSkin</c> saves <c>mounted(false)</c>, <c>:58-71</c>). Refusals: <c>item_not_found</c> for an id that is no
    /// skin; <c>not_for_sale</c> for a skin without a price; <c>skin_owned</c> — where TankiVerse silently does nothing;
    /// <c>not_enough_crystals</c> — where TankiVerse silently returns.
    /// </summary>
    public async Task<GarageActionResult> BuySkinAsync(string playerId, string? skinId, CancellationToken cancellationToken)
    {
        var id = NormalizeId(skinId);
        if (id is null)
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        if (!GarageCatalog.TryGetSkin(id, out var skin))
        {
            return GarageActionResult.Fail(ErrorCodes.ItemNotFound);
        }

        if (skin.Price is not { } price)
        {
            return GarageActionResult.Fail(ErrorCodes.NotForSale);
        }

        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                if (await tx.OwnsSkinAsync(skin.Id, ct).ConfigureAwait(false))
                {
                    return ErrorCodes.SkinOwned;
                }

                if (tx.Player.Crystals < price)
                {
                    return ErrorCodes.NotEnoughCrystals;
                }

                await tx.SetCrystalsAsync(tx.Player.Crystals - price, ct).ConfigureAwait(false);
                await tx.AddSkinAsync(skin.Id, skin.ItemId, ct).ConfigureAwait(false);
                return null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    /// <summary>
    /// POST /api/garage/skins/mount (§6.3): <paramref name="skinId"/> becomes the one skin <paramref name="itemId"/> wears
    /// — the original's <c>MountSkinItemModel.mountSkin</c> (ORIG
    /// <c>projects\tanks\client\garage\skins\MountSkinItemModelServer.as:40-55</c>), TankiVerse's <c>equip_skin</c>
    /// (<c>LobbyManager.java:410-413</c>; <c>SkinSystem.equipSkin</c>, <c>:118-134</c>: every other skin of the item is
    /// unmounted first). A null or blank <paramref name="skinId"/> is "Standard settings": every skin of the item is
    /// unmounted (<c>unequip_skin</c>, <c>LobbyManager.java:424-427</c>). At most one skin is mounted per item.
    /// <para>
    /// The skin must be one of the item's and the player must own it, else <c>skin_not_owned</c>; that is the only
    /// ownership asked for, as in TankiVerse — a skin held without its item (§4.1 S5) can be chosen ahead and shows once the
    /// item is owned and equipped. <c>item_not_found</c> for an id the catalog does not have, <c>invalid_payload</c> for an
    /// item that takes no skin (a paint, a supply). Never refused in a battle (§4.5).
    /// </para>
    /// </summary>
    public async Task<GarageActionResult> MountSkinAsync(string playerId, string? itemId, string? skinId, CancellationToken cancellationToken)
    {
        var id = NormalizeId(itemId);
        if (id is null)
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        if (!_catalog.TryGet(id, out var item))
        {
            return GarageActionResult.Fail(ErrorCodes.ItemNotFound);
        }

        if (!GarageCategories.IsTankPart(item.Category))
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        // Null = the standard look. A skin of another item, or an id that is no skin at all, is one nobody owns FOR this
        // item: the same refusal as a skin the player has not got.
        var requested = NormalizeId(skinId);
        var skin = requested is null ? null : GarageCatalog.SkinOfItemOrNull(requested, item.Id);
        if (requested is not null && skin is null)
        {
            return GarageActionResult.Fail(ErrorCodes.SkinNotOwned);
        }

        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                if (skin is not null && !await tx.OwnsSkinAsync(skin, ct).ConfigureAwait(false))
                {
                    return ErrorCodes.SkinNotOwned;
                }

                await tx.MountSkinAsync(item.Id, skin, ct).ConfigureAwait(false);
                return null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }
}
