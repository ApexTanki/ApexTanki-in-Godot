using System.Collections.Immutable;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Arena.Server.Players;

namespace Arena.Server.Garage;

/// <summary>Outcome of a garage mutation: either <see cref="Response"/> or <see cref="ErrorCode"/> is set.</summary>
public sealed record GarageActionResult(string? ErrorCode, GarageActionResponse? Response)
{
    public bool IsSuccess => Response is not null;

    public static GarageActionResult Ok(GarageActionResponse response) => new(null, response);

    public static GarageActionResult Fail(string errorCode) => new(errorCode, null);
}

/// <summary>
/// Outcome of <see cref="GarageService.UnlockAllPaintsAsync"/>: <see cref="Granted"/> paints were new to the player out of
/// <see cref="Total"/> the garage has, or <see cref="ErrorCode"/> is set and nothing was written.
/// </summary>
public sealed record PaintUnlockResult(string? ErrorCode, int Granted, int Total)
{
    public bool IsSuccess => ErrorCode is null;
}

/// <summary>
/// Business rules of GARAGE_SPEC.md §1–§2: sale / price rules, rank gates, ownership and modification rules, supply
/// quantities. Every mutation is executed through <see cref="GarageRepository.ExecuteAsync"/> (one SQLite transaction).
/// </summary>
public sealed partial class GarageService
{
    /// <summary>
    /// The quantity one supply purchase may carry: 1..9999 — the reference's stepper <c>minValue 1</c> / <c>maxValue 9999</c>
    /// (client-main ItemInfoPanel.as:154-155) and its server's <c>count</c> bound (server-main/.../lobby/LobbyManager.java:1146).
    /// Supplies rebuild (docs/SUPPLIES_SPEC.md §1.1; owner request of 2026-09-24: TankiVerse parity); it was 1..100.
    /// </summary>
    public const int MinSupplyQuantity = 1;

    /// <inheritdoc cref="MinSupplyQuantity"/>
    public const int MaxSupplyQuantity = 9999;

    private readonly GarageCatalog _catalog;
    private readonly GarageRepository _repository;
    private readonly GarageOptions _options;
    private readonly TimeProvider _timeProvider;
    private readonly Containers.ContainerCatalog? _containers;

    /// <param name="containers">The container kinds listed beside the items (GARAGE_SPEC.md §10); null lists none.</param>
    public GarageService(
        GarageCatalog catalog,
        GarageRepository repository,
        GarageOptions options,
        TimeProvider? timeProvider = null,
        Containers.ContainerCatalog? containers = null)
    {
        ArgumentNullException.ThrowIfNull(catalog);
        ArgumentNullException.ThrowIfNull(repository);
        ArgumentNullException.ThrowIfNull(options);
        _catalog = catalog;
        _repository = repository;
        _options = options;
        _timeProvider = timeProvider ?? TimeProvider.System;
        _containers = containers;
    }

    public GarageCatalog Catalog => _catalog;

    public DateTime UtcNow => _timeProvider.GetUtcNow().UtcDateTime;

    // ── sale ─────────────────────────────────────────────────────────────────────

    /// <summary>True while a positive discount is configured and its end lies in the future.</summary>
    public bool IsSaleActive(DateTime nowUtc)
        => _options.SaleDiscountPercent > 0 && _options.SaleEndsAtUtc is { } ends && ends > nowUtc;

    /// <summary>Discount percent in effect at <paramref name="nowUtc"/> (0 when none).</summary>
    public int ActiveDiscountPercent(DateTime nowUtc)
        => IsSaleActive(nowUtc) ? Math.Clamp(_options.SaleDiscountPercent, 0, 100) : 0;

    /// <summary>
    /// Price the player pays for <paramref name="level"/> of <paramref name="item"/> at <paramref name="nowUtc"/>:
    /// <c>ceil(price * (100 - d) / 100)</c> for turrets, hulls and supplies while the sale runs, the listed price otherwise.
    /// </summary>
    public int EffectivePrice(GarageCatalogItem item, int level, DateTime nowUtc)
    {
        ArgumentNullException.ThrowIfNull(item);
        var listed = item.ListedPrice(level);
        return GarageCatalog.IsDiscountable(item)
            ? GarageCatalog.EffectivePrice(listed, ActiveDiscountPercent(nowUtc))
            : Math.Max(0, listed);
    }

    /// <summary>
    /// The catalog with the current sale stamped on every turret and hull plus the server time, and the container kinds
    /// (GARAGE_SPEC.md §10) beside the items.
    /// </summary>
    public GarageCatalogDto BuildCatalog()
    {
        var now = UtcNow;
        var percent = ActiveDiscountPercent(now);
        var endsAt = percent > 0 ? _options.SaleEndsAtUtc : null;
        // Perf pass: the item records depend only on the fixed catalog and the sale in effect, so they are built once per
        // sale state instead of for every GET /api/garage/catalog (every garage opening) — the same records, shared
        // read-only by every answer. A race builds them twice, harmlessly.
        var cached = _catalogItems;
        if (cached is null || cached.Percent != percent || cached.EndsAtUtc != endsAt)
        {
            cached = new CatalogItems(percent, endsAt, _catalog.BuildItems(percent, endsAt));
            _catalogItems = cached;
        }

        return new GarageCatalogDto(cached.Items, now, _containers is null ? [] : [.. _containers.Definitions], [.. Kits.Definitions]);
    }

    /// <summary>The catalog's item records for one sale state (<see cref="BuildCatalog"/>).</summary>
    private sealed record CatalogItems(int Percent, DateTime? EndsAtUtc, ImmutableArray<GarageItemDto> Items);

    private volatile CatalogItems? _catalogItems;

    // ── state ────────────────────────────────────────────────────────────────────

    public Task EnsureDefaultLoadoutAsync(string playerId, CancellationToken cancellationToken)
        => _repository.EnsureDefaultLoadoutAsync(playerId, cancellationToken);

    /// <summary>The player's garage state with the kits on offer at this moment (<see cref="WithKitOffers"/>).</summary>
    public async Task<GarageStateDto> GetStateAsync(string playerId, CancellationToken cancellationToken)
    {
        var state = await _repository.GetStateAsync(playerId, cancellationToken).ConfigureAwait(false);
        return WithKitOffers(state);
    }

    /// <summary>
    /// <paramref name="state"/> with <c>kits</c> filled: the kits on offer depend on the moment and on what the player owns,
    /// so every state a caller returns carries them (docs/KITS_SPEC.md §4).
    /// </summary>
    public GarageStateDto WithKitOffers(GarageStateDto state)
    {
        ArgumentNullException.ThrowIfNull(state);
        return state with { Kits = BuildKitOffers(state, UtcNow) };
    }

    // ── mutations ────────────────────────────────────────────────────────────────

    /// <summary>
    /// POST /api/garage/buy: turrets, hulls (level 0) and paints. Supplies must use <see cref="BuySupplyAsync"/>. The item
    /// bought is also equipped, in the same transaction: RSC mounts what it sells (every successful purchase ends in
    /// <c>tryMountItem</c>, K/commands/handlers/GarageHandler.kt:395; its client mounts a bought turret, hull or paint,
    /// AS/alternativa/tanks/model/garage/GarageModel.as:635-639).
    /// </summary>
    public Task<GarageActionResult> BuyAsync(string playerId, string? itemId, CancellationToken cancellationToken)
        => BuyAsync(playerId, itemId, mount: true, cancellationToken);

    /// <summary>
    /// <see cref="BuyAsync(string, string?, CancellationToken)"/> with the mount stated: <paramref name="mount"/> false buys
    /// without equipping — the purchase in a battle whose <c>equipmentChange</c> is off (GarageEndpoints). RSC's server
    /// persists the mount before its <c>RearmingEnabled</c> check (GarageHandler.kt:67-89 before :94), so there the
    /// account's equipment changes even in such a battle; that defect is not ported.
    /// </summary>
    public async Task<GarageActionResult> BuyAsync(string playerId, string? itemId, bool mount, CancellationToken cancellationToken)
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

        if (item.IsSupply)
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        // An item marked not purchasable (GarageCatalogItem.Purchasable) is only ever granted, never sold.
        if (!item.Purchasable)
        {
            return GarageActionResult.Fail(ErrorCodes.NotForSale);
        }

        var now = UtcNow;
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                var owned = await tx.GetOwnedModificationAsync(item.Id, ct).ConfigureAwait(false);
                if (owned is not null)
                {
                    return ErrorCodes.AlreadyOwned;
                }

                if (!Progression.MeetsRank(tx.Player.TotalXp, item.MinRankId(0)))
                {
                    return ErrorCodes.RankTooLow;
                }

                var price = EffectivePrice(item, 0, now);
                if (tx.Player.Crystals < price)
                {
                    return ErrorCodes.NotEnoughCrystals;
                }

                await tx.SetCrystalsAsync(tx.Player.Crystals - price, ct).ConfigureAwait(false);
                await tx.UpsertItemAsync(item.Id, 0, ct).ConfigureAwait(false);
                return mount ? await EquipInTransactionAsync(tx, item, ct).ConfigureAwait(false) : null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    /// <summary>
    /// The admin grant behind <c>/addpaint</c> (owner request of 2026-10-06): gives <paramref name="playerId"/> the paint
    /// <paramref name="itemId"/> at level 0 — any paint of the catalog, the container-only TLVK ones included — with no rank, no
    /// price, no sale and no <see cref="GarageCatalogItem.Purchasable"/> check, and without equipping it. An item that is not a
    /// paint is <c>invalid_payload</c>, an unknown id <c>item_not_found</c>, one the player owns <c>already_owned</c>.
    /// </summary>
    public async Task<GarageActionResult> GrantPaintAsync(string playerId, string? itemId, CancellationToken cancellationToken)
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

        if (item.Category != GarageCategories.Paint)
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                if (await tx.GetOwnedModificationAsync(item.Id, ct).ConfigureAwait(false) is not null)
                {
                    return ErrorCodes.AlreadyOwned;
                }

                await tx.UpsertItemAsync(item.Id, 0, ct).ConfigureAwait(false);
                return null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    /// <summary>
    /// The grant behind <c>/unlockgarage</c> (owner request of 2026-10-07): gives <paramref name="playerId"/> every paint of the
    /// catalog they do not own yet, at level 0, in one transaction — the container-only ones included, with no rank, no price, no
    /// sale and no <see cref="GarageCatalogItem.Purchasable"/> check, as <see cref="GrantPaintAsync"/> does for one — and equips
    /// nothing. Running it again grants nothing.
    /// </summary>
    public async Task<PaintUnlockResult> UnlockAllPaintsAsync(string playerId, CancellationToken cancellationToken)
    {
        var paints = _catalog.ByCategory(GarageCategories.Paint);
        var granted = 0;
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                granted = 0;
                var owned = await tx.GetOwnedItemIdsAsync(ct).ConfigureAwait(false);
                foreach (var paint in paints)
                {
                    if (owned.Contains(paint.Id))
                    {
                        continue;
                    }

                    await tx.UpsertItemAsync(paint.Id, 0, ct).ConfigureAwait(false);
                    granted++;
                }

                return null;
            },
            cancellationToken).ConfigureAwait(false);

        return outcome.IsSuccess
            ? new PaintUnlockResult(null, granted, paints.Length)
            : new PaintUnlockResult(outcome.ErrorCode ?? ErrorCodes.InternalError, 0, paints.Length);
    }

    /// <summary>
    /// POST /api/garage/upgrade: next modification of an owned turret / hull, at the normal price after the sale.
    /// <para>
    /// <paramref name="expectedModification"/> is the owned modification the client shows, when it says
    /// (<see cref="GarageUpgradeRequest"/>): another one on the server answers <c>upgrade_state_changed</c> and charges
    /// nothing, so the same request arriving twice cannot buy two modifications (review of 2026-10-04). Null asks nothing.
    /// </para>
    /// <para>
    /// The item is also equipped, in the same transaction, unless <paramref name="mount"/> is false (the purchase in a
    /// battle whose <c>equipmentChange</c> is off, as for <see cref="BuyAsync(string, string?, bool, CancellationToken)"/>):
    /// RSC's client mounts a bought next modification (AS/alternativa/tanks/model/garage/GarageModel.as:668-679) and its
    /// server's purchase ends in <c>tryMountItem</c> (K/commands/handlers/GarageHandler.kt:395).
    /// </para>
    /// </summary>
    public async Task<GarageActionResult> UpgradeAsync(
        string playerId, string? itemId, int? expectedModification, bool mount, CancellationToken cancellationToken)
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

        if (!item.IsUpgradable)
        {
            return GarageActionResult.Fail(ErrorCodes.NotUpgradable);
        }

        var now = UtcNow;
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                var owned = await tx.GetOwnedModificationAsync(item.Id, ct).ConfigureAwait(false);
                if (owned is null)
                {
                    return ErrorCodes.NotOwned;
                }

                var current = Math.Clamp(owned.Value, 0, item.MaxLevel);
                if (expectedModification is int expected && expected != current)
                {
                    return ErrorCodes.UpgradeStateChanged;
                }

                if (current >= item.MaxLevel)
                {
                    return ErrorCodes.MaxModification;
                }

                var next = current + 1;
                if (!Progression.MeetsRank(tx.Player.TotalXp, item.MinRankId(next)))
                {
                    return ErrorCodes.RankTooLow;
                }

                var price = EffectivePrice(item, next, now);
                if (tx.Player.Crystals < price)
                {
                    return ErrorCodes.NotEnoughCrystals;
                }

                await tx.SetCrystalsAsync(tx.Player.Crystals - price, ct).ConfigureAwait(false);
                await tx.UpsertItemAsync(item.Id, next, ct).ConfigureAwait(false);
                return mount ? await EquipInTransactionAsync(tx, item, ct).ConfigureAwait(false) : null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    /// <summary><see cref="UpgradeAsync(string, string?, int?, bool, CancellationToken)"/> asking nothing, mounting (the RSC default).</summary>
    public Task<GarageActionResult> UpgradeAsync(string playerId, string? itemId, CancellationToken cancellationToken)
        => UpgradeAsync(playerId, itemId, null, mount: true, cancellationToken);

    /// <summary><see cref="UpgradeAsync(string, string?, int?, bool, CancellationToken)"/>, mounting (the RSC default).</summary>
    public Task<GarageActionResult> UpgradeAsync(
        string playerId, string? itemId, int? expectedModification, CancellationToken cancellationToken)
        => UpgradeAsync(playerId, itemId, expectedModification, mount: true, cancellationToken);

    /// <summary>POST /api/garage/equip: an owned turret / hull / paint becomes the equipped one of its category.</summary>
    public async Task<GarageActionResult> EquipAsync(string playerId, string? itemId, CancellationToken cancellationToken)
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

        if (item.IsSupply)
        {
            return GarageActionResult.Fail(ErrorCodes.NotEquippable);
        }

        if (item.Category == GarageCategories.Resistance)
        {
            return await EquipResistanceAsync(playerId, item.Id, slot: null, cancellationToken).ConfigureAwait(false);
        }

        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                var owned = await tx.GetOwnedModificationAsync(item.Id, ct).ConfigureAwait(false);
                if (owned is null)
                {
                    return ErrorCodes.NotOwned;
                }

                return await EquipInTransactionAsync(tx, item, ct).ConfigureAwait(false);
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    /// <summary>
    /// Makes the owned <paramref name="item"/> the equipped one of its category inside <paramref name="tx"/> (turret, hull or
    /// paint; written only when it changes) — the equip of <see cref="EquipAsync"/> and the mount of a purchase. Null on
    /// success, <c>not_equippable</c> for any other category.
    /// </summary>
    private static async Task<string?> EquipInTransactionAsync(GarageTransaction tx, GarageCatalogItem item, CancellationToken ct)
    {
        // A protection module mounts into the leftmost free slot; one already in a slot, or with every slot filled, stays as
        // it is (a purchase or an upgrade never fails over its mount).
        if (item.Category == GarageCategories.Resistance)
        {
            await MountResistanceAsync(tx, item.Id, slot: null, ct).ConfigureAwait(false);
            return null;
        }

        var equipped = await tx.GetEquippedAsync(ct).ConfigureAwait(false);
        var updated = item.Category switch
        {
            GarageCategories.Turret => equipped with { TurretId = item.Id },
            GarageCategories.Hull => equipped with { HullId = item.Id },
            GarageCategories.Paint => equipped with { PaintId = item.Id },
            _ => null,
        };
        if (updated is null)
        {
            return ErrorCodes.NotEquippable;
        }

        if (updated != equipped)
        {
            await tx.SetEquippedAsync(updated, ct).ConfigureAwait(false);
        }

        return null;
    }

    /// <summary>
    /// POST /api/garage/supplies/buy: <paramref name="quantity"/> units (<see cref="MinSupplyQuantity"/>..<see cref="MaxSupplyQuantity"/>)
    /// at the unit price after the sale (<see cref="EffectivePrice"/>). The reference's rules (LobbyManager.java:1145-1187):
    /// the supply's rank — <c>rang_m0</c>, refused when <c>getRang() + 1 &lt; rank</c> (:1157-1163) — then the crystals.
    /// Deliberate differences (P3): a quantity out of range is refused with <c>invalid_quantity</c> instead of zeroing the
    /// player's crystals, and every refusal is answered (<c>rank_too_low</c>, <c>not_enough_crystals</c>) instead of being
    /// silent. ASSUMPTION: the rank is checked before the crystals. A purchase that would push the stack past
    /// <see cref="GarageTransaction.MaxSupplyStack"/> (99 999, an overflow guard, design D13) is <c>invalid_quantity</c>.
    /// </summary>
    public async Task<GarageActionResult> BuySupplyAsync(string playerId, string? itemId, int? quantity, CancellationToken cancellationToken)
    {
        var id = NormalizeId(itemId);
        if (id is null || !_catalog.TryGet(id, out var item))
        {
            return GarageActionResult.Fail(ErrorCodes.ItemNotFound);
        }

        if (!item.IsSupply || quantity is null || quantity < MinSupplyQuantity || quantity > MaxSupplyQuantity)
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidQuantity);
        }

        var units = quantity.Value;
        // long: 9999 units of a 250-crystal item already exceed nothing, but a configured price must never overflow.
        var total = (long)EffectivePrice(item, 0, UtcNow) * units;
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                // The stack is capped at MaxSupplyStack; never charge for units the cap would discard.
                var current = await tx.GetSupplyQuantityAsync(item.Id, ct).ConfigureAwait(false);
                if (current + units > GarageTransaction.MaxSupplyStack)
                {
                    return ErrorCodes.InvalidQuantity;
                }

                // The supply's rank (rang_m0), as BuyAsync gates a turret, hull or paint.
                if (!Progression.MeetsRank(tx.Player.TotalXp, item.MinRankId(0)))
                {
                    return ErrorCodes.RankTooLow;
                }

                if (tx.Player.Crystals < total)
                {
                    return ErrorCodes.NotEnoughCrystals;
                }

                await tx.SetCrystalsAsync((int)(tx.Player.Crystals - total), ct).ConfigureAwait(false);
                await tx.AddSupplyAsync(item.Id, units, ct).ConfigureAwait(false);
                return null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    /// <summary>
    /// POST /api/garage/supplies/use (BATTLE_HUD_SPEC.md §3): spends exactly one unit of a supply the player holds and
    /// answers with the updated garage state, so the HUD's slot counts stay the server's and survive a relog. The
    /// count can never go negative — a player who holds none is refused with <c>no_supplies</c> and nothing is written.
    /// Crystals are untouched; this is not a purchase.
    /// </summary>
    public async Task<GarageActionResult> UseSupplyAsync(string playerId, string? itemId, CancellationToken cancellationToken)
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

        if (!item.IsSupply)
        {
            // Symmetric with BuyAsync, which sends supplies to the supplies route: only a supply can be used.
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                // Read and write inside the one transaction: two simultaneous uses of the last unit cannot both win.
                var current = await tx.GetSupplyQuantityAsync(item.Id, ct).ConfigureAwait(false);
                if (current <= 0)
                {
                    return ErrorCodes.NoSupplies;
                }

                await tx.SetSupplyAsync(item.Id, current - 1, ct).ConfigureAwait(false);
                return null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private GarageActionResult ToResult(GarageMutationOutcome outcome)
        => outcome.IsSuccess
            ? GarageActionResult.Ok(new GarageActionResponse(outcome.Player!.ToProfile(UtcNow), WithKitOffers(outcome.State!)))
            : GarageActionResult.Fail(outcome.ErrorCode ?? ErrorCodes.InternalError);

    /// <summary>Trimmed, lower-cased item id; null for a missing / blank value (also the endpoints' reading of a request's id).</summary>
    internal static string? NormalizeId(string? itemId)
    {
        if (string.IsNullOrWhiteSpace(itemId))
        {
            return null;
        }

        return itemId.Trim().ToLowerInvariant();
    }
}
