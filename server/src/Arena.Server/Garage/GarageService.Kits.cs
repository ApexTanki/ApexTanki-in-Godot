using System.Collections.Immutable;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Arena.Server.Players;

namespace Arena.Server.Garage;

/// <summary>
/// Product kits in the garage (docs/KITS_SPEC.md): which kits are on offer to a player and at what price, and buying one.
/// The kits are <see cref="GarageKitCatalog"/>'s; the purchase runs inside <see cref="GarageRepository.ExecuteAsync"/> —
/// one <c>BEGIN IMMEDIATE</c> transaction — and answers the usual <c>{ player, garage }</c>.
/// <para>
/// The rules are the wiki's (https://tankionline.fandom.com/wiki/Product_Kits):
/// </para>
/// <list type="number">
/// <item>The price is the sum of the items (each at its price of the moment, the garage sale included) after the kit's
/// own discount: <c>ceil(sum × (100 − d) / 100)</c>.</item>
/// <item>A tank kit gives each turret and hull at the kit's modification — the player may skip the ones below it and the rank
/// that asks for them — and the paint; an item the player has at that modification or higher stays as it is and is paid
/// for anyway, because the price is constant.</item>
/// <item>"In case the player has bought enough of a kit's items, which makes its constant price greater than the price it
/// takes to buy the rest of the kit's items, the kit will not be available to that player": the kit is then not offered and
/// not sold (<see cref="ErrorCodes.KitUnavailable"/>); neither is a kit the player owns all of.</item>
/// <item>Tank kits are rotated (<see cref="GarageOptions.KitRotation"/>); supply kits are permanent.</item>
/// </list>
/// </summary>
public sealed partial class GarageService
{
    private GarageKitCatalog? _kitCatalog;

    /// <summary>The product kits, built once from the catalog.</summary>
    public GarageKitCatalog Kits => _kitCatalog ??= new GarageKitCatalog(_catalog);

    /// <summary>What a kit costs a player at one moment and whether it is on offer to them.</summary>
    private readonly record struct KitQuote(int FullPrice, int Price, DateTime? ExpiresAtUtc, bool Available);

    /// <summary>One kit item at the sale price: <see cref="GarageCatalogItem.KitPrice"/> (a hull's whole way to its level).</summary>
    private int KitLinePrice(GarageCatalogItem item, int level, DateTime nowUtc)
    {
        var listed = item.KitPrice(level);
        return GarageCatalog.IsDiscountable(item)
            ? GarageCatalog.EffectivePrice(listed, ActiveDiscountPercent(nowUtc))
            : Math.Max(0, listed);
    }

    /// <summary>
    /// Prices <paramref name="kit"/> for a player who owns <paramref name="ownedLevel"/> of the turrets, hulls and paints at
    /// <paramref name="nowUtc"/>. A supply kit is always available; a tank kit when it is in the rotation of the moment and
    /// its price is not above the price of what the player lacks of it (which is nothing, and the kit gone, when they own it all).
    /// </summary>
    private KitQuote QuoteKit(GarageKit kit, DateTime nowUtc, Func<string, int?> ownedLevel)
    {
        long full = 0;
        long missing = 0;
        foreach (var item in kit.Items)
        {
            if (!_catalog.TryGet(item.ItemId, out var found))
            {
                continue;
            }

            var line = (long)KitLinePrice(found, item.Modification, nowUtc) * item.Quantity;
            full += line;
            if (!kit.IsSupplyKit && !(ownedLevel(item.ItemId) is int owned && owned >= item.Modification))
            {
                missing += line;
            }
        }

        var fullPrice = (int)Math.Min(full, int.MaxValue);
        var price = GarageCatalog.EffectivePrice(fullPrice, kit.DiscountPercent);
        if (kit.IsSupplyKit)
        {
            return new KitQuote(fullPrice, price, null, true);
        }

        DateTime? expires = null;
        var inRotation = true;
        if (_options.KitRotation)
        {
            var period = GarageKitCatalog.PeriodIndex(nowUtc);
            inRotation = GarageKitCatalog.IsInRotation(kit, period);
            expires = GarageKitCatalog.PeriodEndUtc(period);
        }

        return new KitQuote(fullPrice, price, expires, inRotation && missing > 0 && price <= missing);
    }

    /// <summary>
    /// The kits on offer to the player of <paramref name="state"/> at <paramref name="nowUtc"/>, cheapest rank first
    /// (<c>GarageStateDto.Kits</c>, docs/KITS_SPEC.md §4). Nothing the garage state does not already say is read.
    /// </summary>
    private ImmutableArray<KitOfferDto> BuildKitOffers(GarageStateDto state, DateTime nowUtc)
    {
        var owned = new Dictionary<string, int>(state.Items.Count, StringComparer.Ordinal);
        foreach (var item in state.Items)
        {
            owned[item.ItemId] = item.Modification;
        }

        var offers = new List<(KitOfferDto Offer, int Rank)>();
        foreach (var kit in Kits.All)
        {
            var quote = QuoteKit(kit, nowUtc, id => owned.TryGetValue(id, out var level) ? level : null);
            if (quote.Available)
            {
                offers.Add((new KitOfferDto(kit.Id, quote.FullPrice, quote.Price, quote.ExpiresAtUtc), Progression.RankIndex(kit.MinRankId)));
            }
        }

        return [.. offers
            .OrderBy(o => o.Rank)
            .ThenBy(o => o.Offer.Price)
            .ThenBy(o => o.Offer.KitId, StringComparer.Ordinal)
            .Select(o => o.Offer)];
    }

    /// <summary>
    /// POST /api/garage/kits/buy (docs/KITS_SPEC.md §5). Refusals, in the order they are tried: <c>invalid_payload</c> for a
    /// blank id, <c>item_not_found</c> for an unknown kit, <c>kit_unavailable</c> for a kit that is not on offer to this player
    /// now, <c>rank_too_low</c> (the kit's rank, <see cref="GarageKit.MinRankId"/>), <c>kit_price_changed</c> when
    /// <paramref name="expectedPrice"/> is given and is not the price now, <c>not_enough_crystals</c>, and — a supply kit —
    /// <c>invalid_quantity</c> when a stack would pass <see cref="GarageTransaction.MaxSupplyStack"/> (nothing is charged for
    /// units the cap would discard, like <see cref="BuySupplyAsync"/>). The kit is bought, not equipped.
    /// </summary>
    public async Task<GarageActionResult> BuyKitAsync(
        string playerId, string? kitId, int? expectedPrice, CancellationToken cancellationToken)
    {
        var id = NormalizeId(kitId);
        if (id is null)
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        if (!Kits.TryGet(id, out var kit))
        {
            return GarageActionResult.Fail(ErrorCodes.ItemNotFound);
        }

        var now = UtcNow;
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                var owned = new Dictionary<string, int>(StringComparer.Ordinal);
                if (!kit.IsSupplyKit)
                {
                    foreach (var item in kit.Items)
                    {
                        if (await tx.GetOwnedModificationAsync(item.ItemId, ct).ConfigureAwait(false) is int level)
                        {
                            owned[item.ItemId] = level;
                        }
                    }
                }

                var quote = QuoteKit(kit, now, itemId => owned.TryGetValue(itemId, out var level) ? level : null);
                if (!quote.Available)
                {
                    return ErrorCodes.KitUnavailable;
                }

                if (!Progression.MeetsRank(tx.Player.TotalXp, kit.MinRankId))
                {
                    return ErrorCodes.RankTooLow;
                }

                if (expectedPrice is int expected && expected != quote.Price)
                {
                    return ErrorCodes.KitPriceChanged;
                }

                if (tx.Player.Crystals < quote.Price)
                {
                    return ErrorCodes.NotEnoughCrystals;
                }

                if (kit.IsSupplyKit)
                {
                    foreach (var item in kit.Items)
                    {
                        var current = await tx.GetSupplyQuantityAsync(item.ItemId, ct).ConfigureAwait(false);
                        if ((long)current + item.Quantity > GarageTransaction.MaxSupplyStack)
                        {
                            return ErrorCodes.InvalidQuantity;
                        }
                    }
                }

                await tx.SetCrystalsAsync(tx.Player.Crystals - quote.Price, ct).ConfigureAwait(false);
                foreach (var item in kit.Items)
                {
                    if (kit.IsSupplyKit)
                    {
                        await tx.AddSupplyAsync(item.ItemId, item.Quantity, ct).ConfigureAwait(false);
                    }
                    else if (!(owned.TryGetValue(item.ItemId, out var level) && level >= item.Modification))
                    {
                        await tx.UpsertItemAsync(item.ItemId, item.Modification, ct).ConfigureAwait(false);
                    }
                }

                return null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }
}
