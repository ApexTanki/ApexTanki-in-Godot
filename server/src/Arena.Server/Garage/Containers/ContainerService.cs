using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Microsoft.Extensions.Logging.Abstractions;

namespace Arena.Server.Garage.Containers;

/// <summary>Outcome of <see cref="ContainerService.OpenAsync"/>: either <see cref="Response"/> or <see cref="ErrorCode"/> is set.</summary>
public sealed record ContainerOpenResult(string? ErrorCode, OpenContainerResponse? Response)
{
    public bool IsSuccess => Response is not null;

    public static ContainerOpenResult Ok(OpenContainerResponse response) => new(null, response);

    public static ContainerOpenResult Fail(string errorCode) => new(errorCode, null);
}

/// <summary>
/// Opening containers (docs/GARAGE_SPEC.md §10, docs/CONTAINERS_2018.md). The roll is the container of December 2018 (owner request of
/// 2026-10-09): one prize per opened container from a flat weighted list (<see cref="ContainerCatalog.Prizes"/>: crystal packs, supply
/// sets, Premium days, gold boxes, paints, XT skins); a paint or skin prize picks uniformly among the items the player does not own yet
/// and is left out while the player owns them all. What the TankiVerse <c>GiftsServices</c> this started from still gives, and the defects it fixed (research note §1.9):
/// <list type="bullet">
///   <item>An opening needs as many containers as it opens (the reference rolls N rewards even when fewer are held and only
///   skips the decrement at zero, GiftsServices.java:133-134, ContainerSystem.java:114-116) → <c>not_enough_containers</c>,
///   nothing written.</item>
///   <item>Everything — the roll, every grant, the crystals, the decrement and the stored result — happens in ONE
///   <c>BEGIN IMMEDIATE</c> transaction (<see cref="GarageRepository.ExecuteAsync"/>): a failure part-way rolls all of it
///   back, so a container is never spent without its rewards (the reference's NPE after the decrement, GiftsServices.java:216-233).</item>
///   <item>The client's <c>requestId</c> makes the call idempotent: the result is stored in <c>container_openings</c> in the
///   same transaction, and the same id answers the stored opening again (<c>replayed: true</c>) without rolling, granting or
///   spending anything. Two identical requests racing each other are serialised by the IMMEDIATE lock, so the second one
///   sees the first one's row. Reusing an id for a different container or count is <c>request_conflict</c>.</item>
///   <item>Openings stay pending until the client acknowledges the end of the reveal, so a reveal cut short (the game closed,
///   the connection dropped) is replayed from <c>GET /api/garage/containers/pending</c> — the rewards themselves were
///   applied at the opening and are never granted twice.</item>
/// </list>
/// </summary>
public sealed class ContainerService
{
    /// <summary>Longest accepted request id (ASSUMPTION: a UUID is 36 characters; the reference has no such id).</summary>
    public const int MaxRequestIdLength = 64;

    private readonly ContainerCatalog _catalog;
    private readonly GarageRepository _repository;
    private readonly IContainerRandom _random;
    private readonly TimeProvider _timeProvider;
    private readonly ILogger<ContainerService> _logger;
    private readonly GarageService? _garage;

    /// <param name="garage">
    /// Fills the kit offers of the garage state an opening answers with (<see cref="GarageService.WithKitOffers"/>), so that
    /// state is the same one every other garage answer carries; null leaves it without offers.
    /// </param>
    public ContainerService(
        ContainerCatalog catalog,
        GarageRepository repository,
        IContainerRandom? random = null,
        TimeProvider? timeProvider = null,
        ILogger<ContainerService>? logger = null,
        GarageService? garage = null)
    {
        ArgumentNullException.ThrowIfNull(catalog);
        ArgumentNullException.ThrowIfNull(repository);
        _catalog = catalog;
        _repository = repository;
        _random = random ?? new SharedContainerRandom();
        _timeProvider = timeProvider ?? TimeProvider.System;
        _logger = logger ?? NullLogger<ContainerService>.Instance;
        _garage = garage;
    }

    public ContainerCatalog Catalog => _catalog;

    // ── open ─────────────────────────────────────────────────────────────────────

    /// <summary>
    /// <c>POST /api/garage/containers/open</c>: opens <paramref name="count"/> (1, 5 or 15) containers of
    /// <paramref name="containerId"/> and answers <c>{ player, garage, opening, replayed }</c>.
    /// </summary>
    public async Task<ContainerOpenResult> OpenAsync(
        string playerId,
        string? containerId,
        int? count,
        string? requestId,
        CancellationToken cancellationToken)
    {
        var request = NormalizeRequestId(requestId);
        var id = containerId?.Trim();
        if (request is null || string.IsNullOrEmpty(id))
        {
            return ContainerOpenResult.Fail(ErrorCodes.InvalidPayload);
        }

        if (!_catalog.TryGetDefinition(id, out var definition))
        {
            return ContainerOpenResult.Fail(ErrorCodes.ItemNotFound);
        }

        if (count is not { } opened || !ContainerCatalog.AllowedCounts.Contains(opened))
        {
            return ContainerOpenResult.Fail(ErrorCodes.InvalidQuantity);
        }

        ContainerOpeningDto? opening = null;
        var replayed = false;
        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                var previous = await tx.GetOpeningAsync(request, ct).ConfigureAwait(false);
                if (previous is not null)
                {
                    if (!string.Equals(previous.ContainerId, definition.Id, StringComparison.Ordinal) || previous.Count != opened)
                    {
                        return ErrorCodes.RequestConflict;
                    }

                    // Already answered: hand back the stored result, write nothing.
                    opening = ToDto(previous);
                    replayed = true;
                    return null;
                }

                var held = await tx.GetContainerQuantityAsync(definition.Id, ct).ConfigureAwait(false);
                if (held < opened)
                {
                    return ErrorCodes.NotEnoughContainers;
                }

                // What the player already has: a paint or a skin it owns is not rolled again (the "paints you don't already have" footnote).
                var owned = await tx.GetOwnedItemIdsAsync(ct).ConfigureAwait(false);
                var ownedSkins = await tx.GetOwnedSkinIdsAsync(ct).ConfigureAwait(false);
                var rewards = new List<ContainerRewardDto>(opened);
                long crystals = tx.Player.Crystals;
                var now = UtcNow;
                for (var i = 0; i < opened; i++)
                {
                    var roll = Roll(owned, ownedSkins);
                    var reward = await GrantAsync(tx, roll, owned, ownedSkins, now, ct).ConfigureAwait(false);
                    if (roll.Prize.Kind == ContainerPrizeKind.Crystals)
                    {
                        crystals += roll.Prize.Amount;
                    }

                    rewards.Add(reward);
                }

                // ASSUMPTION: the crystal column is an INT; a total past int.MaxValue is clamped (the reference's is unbounded).
                if (crystals != tx.Player.Crystals)
                {
                    await tx.SetCrystalsAsync((int)Math.Min(crystals, int.MaxValue), ct).ConfigureAwait(false);
                }

                await tx.SetContainerQuantityAsync(definition.Id, held - opened, ct).ConfigureAwait(false);

                var createdAtUtc = UtcNow;
                var stored = new StoredContainerOpening(
                    request, definition.Id, opened, JsonSerializer.Serialize(rewards, ArenaJson.Options), createdAtUtc, false);
                await tx.InsertOpeningAsync(stored, ct).ConfigureAwait(false);
                opening = ToDto(stored);
                return null;
            },
            cancellationToken).ConfigureAwait(false);

        if (!outcome.IsSuccess || opening is null)
        {
            return ContainerOpenResult.Fail(outcome.ErrorCode ?? ErrorCodes.InternalError);
        }

        if (!replayed)
        {
            _logger.LogInformation(
                "Player {PlayerId} opened {Count} x {ContainerId} (request {RequestId}): {Rewards}",
                playerId, opened, definition.Id, request, string.Join(", ", opening.Rewards.Select(r => $"{r.ItemId} r{r.Rarity}" + (r.CompensationCrystals > 0 ? $" (+{r.CompensationCrystals})" : string.Empty))));
        }

        var state = _garage?.WithKitOffers(outcome.State!) ?? outcome.State!;
        return ContainerOpenResult.Ok(new OpenContainerResponse(outcome.Player!.ToProfile(UtcNow), state, opening, replayed));
    }

    // ── pending / ack ────────────────────────────────────────────────────────────

    /// <summary><c>GET /api/garage/containers/pending</c>: every opening whose reveal was not acknowledged, oldest first.</summary>
    public async Task<PendingContainerOpeningsDto> GetPendingAsync(string playerId, CancellationToken cancellationToken)
    {
        var stored = await _repository.RunAsync(
            (connection, transaction, ct) => GarageContainerSql.ReadPendingOpeningsAsync(connection, transaction, playerId, ct),
            cancellationToken).ConfigureAwait(false);
        return new PendingContainerOpeningsDto([.. stored.Select(ToDto)]);
    }

    /// <summary>
    /// <c>POST /api/garage/containers/ack</c>: the reveal of <paramref name="requestId"/> was shown to the end. Idempotent; an
    /// unknown id is accepted too (null = ok, else an error code).
    /// </summary>
    public async Task<string?> AcknowledgeAsync(string playerId, string? requestId, CancellationToken cancellationToken)
    {
        var request = NormalizeRequestId(requestId);
        if (request is null)
        {
            return ErrorCodes.InvalidPayload;
        }

        await _repository.RunAsync(
            (connection, transaction, ct) => GarageContainerSql.AcknowledgeOpeningAsync(connection, transaction, playerId, request, ct),
            cancellationToken).ConfigureAwait(false);
        return null;
    }

    // ── grants from other sources ────────────────────────────────────────────────

    /// <summary>
    /// Adds containers to a player (the reference's <c>ContainerSystem.giveContainer</c>, used by its shop, promo codes and
    /// battle pass — none of which exist here yet). Returns the mutation outcome like every garage write.
    /// </summary>
    public Task<GarageMutationOutcome> GrantAsync(string playerId, string containerId, int count, CancellationToken cancellationToken)
    {
        if (!_catalog.TryGetDefinition(containerId, out var definition) || count <= 0)
        {
            return Task.FromResult(GarageMutationOutcome.Fail(count <= 0 ? ErrorCodes.InvalidQuantity : ErrorCodes.ItemNotFound));
        }

        return _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await tx.AddContainersAsync(definition.Id, count, ct).ConfigureAwait(false);
                return null;
            },
            cancellationToken);
    }

    // ── roll ─────────────────────────────────────────────────────────────────────

    /// <summary>One roll: the prize it came up with and, for a paint or skin prize, the item it picked from the pool.</summary>
    internal readonly record struct PrizeRoll(ContainerPrize Prize, string? PoolItemId);

    /// <summary>
    /// One prize's roll: a prize by weight (one <c>NextDouble</c> over the prizes in table order, the weights of the prizes whose pool
    /// the player owns completely left out), then — for a pool prize only — one <c>Next</c> over the items of the pool the player does
    /// not own yet. The 2018 container never gave an item twice: its list marks paints "you don't already have".
    /// </summary>
    /// <param name="ownedItemIds">The turret, hull and paint ids the player owns.</param>
    /// <param name="ownedSkinIds">The skin ids the player owns.</param>
    internal PrizeRoll Roll(IReadOnlySet<string> ownedItemIds, IReadOnlySet<string> ownedSkinIds)
    {
        ArgumentNullException.ThrowIfNull(ownedItemIds);
        ArgumentNullException.ThrowIfNull(ownedSkinIds);
        var available = new List<(ContainerPrize Prize, string[] Receivable)>(_catalog.Prizes.Length);
        var total = 0.0;
        foreach (var prize in _catalog.Prizes)
        {
            var receivable = Array.Empty<string>();
            if (prize.IsPool)
            {
                var owned = prize.Kind is ContainerPrizeKind.SkinPool or ContainerPrizeKind.ShotEffectPool ? ownedSkinIds : ownedItemIds;
                receivable = [.. prize.PoolIds.Where(id => !owned.Contains(id))];
                if (receivable.Length == 0)
                {
                    continue;
                }
            }

            available.Add((prize, receivable));
            total += prize.Weight;
        }

        var value = _random.NextDouble() * total;
        var picked = available[^1];
        var cumulative = 0.0;
        foreach (var candidate in available)
        {
            cumulative += candidate.Prize.Weight;
            if (value < cumulative)
            {
                picked = candidate;
                break;
            }
        }

        return picked.Prize.IsPool
            ? new PrizeRoll(picked.Prize, picked.Receivable[_random.Next(picked.Receivable.Length)])
            : new PrizeRoll(picked.Prize, null);
    }

    /// <summary>
    /// Grants one rolled prize inside the opening's transaction and describes it. Crystals are only described here: the caller writes
    /// the crystal total once. Supplies are added to the stack (capped like every supply), Premium days extend the running premium, a
    /// paint is given at M0 and a skin unmounted, both added to the owned sets so the next opening of the same request sees them.
    /// </summary>
    private async Task<ContainerRewardDto> GrantAsync(
        GarageTransaction tx,
        PrizeRoll roll,
        HashSet<string> ownedItemIds,
        HashSet<string> ownedSkinIds,
        DateTime nowUtc,
        CancellationToken cancellationToken)
    {
        var prize = roll.Prize;
        switch (prize.Kind)
        {
            case ContainerPrizeKind.Crystals:
                return new ContainerRewardDto(ContainerRewardKinds.Crystals, "crystals", "crystals", prize.Amount, prize.WireRarity, 0, prize.Name);

            case ContainerPrizeKind.Supply:
                await tx.AddSupplyAsync(prize.ItemId!, prize.Amount, cancellationToken).ConfigureAwait(false);
                return new ContainerRewardDto(ContainerRewardKinds.Supply, prize.ItemId!, prize.ItemId!, prize.Amount, prize.WireRarity, 0, prize.Name);

            case ContainerPrizeKind.AllSupplies:
                foreach (var supplyId in ContainerPrizes.BattleSupplies)
                {
                    await tx.AddSupplyAsync(supplyId, prize.Amount, cancellationToken).ConfigureAwait(false);
                }

                return new ContainerRewardDto(ContainerRewardKinds.SupplySet, "all_supplies", "all_supplies", prize.Amount, prize.WireRarity, 0, prize.Name);

            case ContainerPrizeKind.Premium:
                await tx.AddPremiumDaysAsync(prize.Amount, nowUtc, cancellationToken).ConfigureAwait(false);
                return new ContainerRewardDto(ContainerRewardKinds.Premium, "premium", "premium", prize.Amount, prize.WireRarity, 0, prize.Name);

            case ContainerPrizeKind.PaintPool:
            {
                var paint = CatalogItem(roll.PoolItemId!);
                await tx.UpsertItemAsync(paint.Id, 0, cancellationToken).ConfigureAwait(false);
                ownedItemIds.Add(paint.Id);
                return new ContainerRewardDto(ContainerRewardKinds.Paint, paint.Id, paint.Id, 1, prize.WireRarity, 0, paint.Name);
            }

            case ContainerPrizeKind.ShotEffectPool:
            {
                var effect = ShotEffectCatalog.Find(roll.PoolItemId)
                    ?? throw new InvalidOperationException($"Unknown shot effect '{roll.PoolItemId}'.");
                await tx.AddSkinAsync(effect.Id, GarageShotEffectSql.Bucket(effect.TurretId), cancellationToken).ConfigureAwait(false);
                ownedSkinIds.Add(effect.Id);
                return new ContainerRewardDto(ContainerRewardKinds.ShotEffect, effect.Id, effect.TurretId, 1, prize.WireRarity, 0, effect.Name);
            }

            case ContainerPrizeKind.SkinPool:
            {
                if (!GarageCatalog.TryGetSkin(roll.PoolItemId, out var skin))
                {
                    throw new InvalidOperationException($"Garage catalog skin '{roll.PoolItemId}' is missing.");
                }

                await tx.AddSkinAsync(skin.Id, skin.ItemId, cancellationToken).ConfigureAwait(false);
                ownedSkinIds.Add(skin.Id);
                return new ContainerRewardDto(ContainerRewardKinds.Skin, skin.Id, skin.ItemId, 1, prize.WireRarity, 0, skin.Name);
            }

            default:
                throw new InvalidOperationException($"Container prize '{prize.Id}' has an unknown kind.");
        }
    }

    private GarageCatalogItem CatalogItem(string itemId)
        => _catalog.Garage.TryGet(itemId, out var item)
            ? item
            : throw new InvalidOperationException($"Garage catalog item '{itemId}' is missing.");

    // ── helpers ──────────────────────────────────────────────────────────────────

    private DateTime UtcNow => _timeProvider.GetUtcNow().UtcDateTime;

    /// <summary>The request id when it is 1..<see cref="MaxRequestIdLength"/> characters of [A-Za-z0-9-], else null.</summary>
    internal static string? NormalizeRequestId(string? requestId)
    {
        if (string.IsNullOrEmpty(requestId) || requestId.Length > MaxRequestIdLength)
        {
            return null;
        }

        foreach (var c in requestId)
        {
            if (!(char.IsAsciiLetterOrDigit(c) || c == '-'))
            {
                return null;
            }
        }

        return requestId;
    }

    private static ContainerOpeningDto ToDto(StoredContainerOpening stored)
    {
        var rewards = JsonSerializer.Deserialize<List<ContainerRewardDto>>(stored.RewardsJson, ArenaJson.Options) ?? [];
        return new ContainerOpeningDto(stored.RequestId, stored.ContainerId, stored.Count, stored.CreatedAtUtc, rewards);
    }
}
