using System.Collections.Immutable;
using Arena.Contracts.Garage;

namespace Arena.Server.Garage.Containers;

/// <summary>Reward kinds on the wire (<see cref="ContainerRewardDto.Kind"/>); the client's reveal knows every one of them.</summary>
public static class ContainerRewardKinds
{
    public const string Crystals = "crystals";
    public const string Supply = "supply";

    /// <summary>One reward that is a set of every supply but the gold box ("100x of all supplies").</summary>
    public const string SupplySet = "supply_set";

    public const string Premium = "premium";
    public const string Paint = "paint";
    public const string Skin = "skin";
    public const string ShotEffect = "shot_effect";
}

/// <summary>What one entry of the container's prize list gives.</summary>
public enum ContainerPrizeKind
{
    /// <summary><see cref="ContainerPrize.Amount"/> crystals.</summary>
    Crystals,

    /// <summary><see cref="ContainerPrize.Amount"/> units of the supply <see cref="ContainerPrize.ItemId"/> (the gold box is a supply too).</summary>
    Supply,

    /// <summary><see cref="ContainerPrize.Amount"/> units of each of the five battle supplies (everything but the gold box).</summary>
    AllSupplies,

    /// <summary><see cref="ContainerPrize.Amount"/> days of Premium.</summary>
    Premium,

    /// <summary>One paint of <see cref="ContainerPrize.PoolIds"/> that the player does not own yet.</summary>
    PaintPool,

    /// <summary>One skin of <see cref="ContainerPrize.PoolIds"/> that the player does not own yet.</summary>
    SkinPool,
    ShotEffectPool,
}

/// <summary>
/// One entry of the container's prize list: a flat list rolled by <paramref name="Weight"/> (the 2018 container had no tiers and no
/// keys — one random item per container). <paramref name="WireRarity"/> (0..5 = Common, Uncommon, Rare, Epic, Legendary, Exotic) is only
/// what the client tints the reveal with. A pool prize (paints, skins) is left out of a roll while the player owns every item of its
/// pool, the "paints you don't already have" footnote of the official list.
/// </summary>
public sealed record ContainerPrize(
    string Id,
    ContainerPrizeKind Kind,
    double Weight,
    int WireRarity,
    int Amount,
    string? ItemId,
    ImmutableArray<string> PoolIds,
    LocalizedTextDto Name)
{
    public bool IsPool => Kind is ContainerPrizeKind.PaintPool or ContainerPrizeKind.SkinPool or ContainerPrizeKind.ShotEffectPool;
}

/// <summary>
/// The container of December 2018 (owner request of 2026-10-09: "containers exactly as they were in 2018"; research in
/// <c>docs/CONTAINERS_2018.md</c>). It replaces the paints-only four-tier container of 2026-10-06. One container kind, one random prize
/// per opened container from <see cref="ContainerPrizes"/>; the odds are the community's measurement of 534 openings, not an official
/// table (the developers never published one), so every number is an ASSUMPTION kept in one place. Construction fails when a prize
/// names an item the catalogs do not have, so a bad table can never reach a player.
/// </summary>
public sealed class ContainerCatalog
{
    /// <summary>The only container kind (server-main/gtanks.sql:145 in the reference).</summary>
    public const string DefaultContainerId = "container_0";

    /// <summary>The "category" every container definition carries (TankiVerse ItemTypeEnum.SPECIAL).</summary>
    public const string SpecialCategory = "special";

    /// <summary>Containers a new player receives (DatabaseManagerImpl.java:70, AuthService.java:165).</summary>
    public const int StarterGrantCount = 5;

    /// <summary><c>player_grants.grant_id</c> of that one-time grant.</summary>
    public const string StarterGrantId = "starter_containers";

    /// <summary>
    /// Largest stack of one container kind (ASSUMPTION: the reference column is an unbounded INT; the cap mirrors the
    /// supplies' <c>GarageTransaction.MaxSupplyStack</c>).
    /// </summary>
    public const int MaxContainerStack = 99_999;

    /// <summary>Highest rarity the client's reveal knows (<c>container_reveal.gd</c>: six categories, 0..5).</summary>
    public const int MaxWireRarity = 5;

    /// <summary>Openings allowed in one request: the three buttons of GiftView.as:113-127 (Open 1 / 5 / 15).</summary>
    public static ImmutableArray<int> AllowedCounts { get; } = [1, 5, 15];

    /// <summary>The single container definition (server-main/gtanks.sql:145: title and description, en + ru).</summary>
    public static ContainerDefinitionDto DefaultDefinition { get; } = new(
        DefaultContainerId,
        SpecialCategory,
        new LocalizedTextDto("Container", "Контейнер"),
        new LocalizedTextDto("A mysterious container with rewards.", "Загадочный контейнер с наградами."));

    private readonly GarageCatalog _garage;
    private readonly ImmutableArray<ContainerPrize> _prizes;

    /// <summary>The 2018 prize list (<see cref="ContainerPrizes.Default"/>), checked against <paramref name="garage"/>.</summary>
    public ContainerCatalog(GarageCatalog garage)
        : this(garage, ContainerPrizes.Default(garage))
    {
    }

    /// <summary>A given prize list (tests); every prize must still be valid.</summary>
    public ContainerCatalog(GarageCatalog garage, IEnumerable<ContainerPrize> prizes)
    {
        ArgumentNullException.ThrowIfNull(garage);
        ArgumentNullException.ThrowIfNull(prizes);
        _garage = garage;
        _prizes = [.. prizes];
        if (_prizes.IsDefaultOrEmpty)
        {
            throw new InvalidOperationException("The container has no prizes.");
        }

        var ids = new HashSet<string>(StringComparer.Ordinal);
        var pooled = new HashSet<string>(StringComparer.Ordinal);
        foreach (var prize in _prizes)
        {
            if (string.IsNullOrEmpty(prize.Id) || !ids.Add(prize.Id))
            {
                throw new InvalidOperationException($"Container prize id '{prize.Id}' is empty or used twice.");
            }

            if (!(prize.Weight > 0.0) || double.IsInfinity(prize.Weight))
            {
                throw new InvalidOperationException($"Container prize '{prize.Id}' needs a positive weight.");
            }

            if (prize.WireRarity is < 0 or > MaxWireRarity)
            {
                throw new InvalidOperationException($"Container prize '{prize.Id}' has the rarity {prize.WireRarity}: it must be 0..{MaxWireRarity}.");
            }

            switch (prize.Kind)
            {
                case ContainerPrizeKind.Crystals:
                case ContainerPrizeKind.AllSupplies:
                case ContainerPrizeKind.Premium:
                    RequireAmount(prize);
                    break;

                case ContainerPrizeKind.Supply:
                    RequireAmount(prize);
                    if (!garage.TryGet(prize.ItemId, out var supply) || !supply.IsSupply)
                    {
                        throw new InvalidOperationException($"Container prize '{prize.Id}' names '{prize.ItemId}', which is not a supply of the garage catalog.");
                    }

                    break;

                case ContainerPrizeKind.PaintPool:
                    RequirePool(prize);
                    foreach (var paintId in prize.PoolIds)
                    {
                        if (!garage.TryGet(paintId, out var paint) || paint.Category != GarageCategories.Paint)
                        {
                            throw new InvalidOperationException($"Container prize '{prize.Id}' names '{paintId}', which is not a paint of the garage catalog.");
                        }

                        if (!pooled.Add(paintId))
                        {
                            throw new InvalidOperationException($"Container paint '{paintId}' is in two prizes.");
                        }
                    }

                    break;

                case ContainerPrizeKind.ShotEffectPool:
                    RequirePool(prize);
                    foreach (var effectId in prize.PoolIds)
                    {
                        if (ShotEffectCatalog.Find(effectId) is null || !pooled.Add(effectId))
                            throw new InvalidOperationException($"Invalid or duplicated shot effect '{effectId}'.");
                    }
                    break;

                case ContainerPrizeKind.SkinPool:
                    RequirePool(prize);
                    foreach (var skinId in prize.PoolIds)
                    {
                        if (!GarageCatalog.TryGetSkin(skinId, out _))
                        {
                            throw new InvalidOperationException($"Container prize '{prize.Id}' names '{skinId}', which is not a skin of the garage catalog.");
                        }

                        if (!pooled.Add(skinId))
                        {
                            throw new InvalidOperationException($"Container skin '{skinId}' is in two prizes.");
                        }
                    }

                    break;

                default:
                    throw new InvalidOperationException($"Container prize '{prize.Id}' has an unknown kind.");
            }
        }
    }

    /// <summary>The garage catalog the prizes were checked against (names).</summary>
    public GarageCatalog Garage => _garage;

    /// <summary>The prizes, in table order (the roll walks them in this order).</summary>
    public ImmutableArray<ContainerPrize> Prizes => _prizes;

    /// <summary>The container kinds of <c>GET /api/garage/catalog</c>.</summary>
    public ImmutableArray<ContainerDefinitionDto> Definitions { get; } = [DefaultDefinition];

    /// <summary>The prize whose pool holds <paramref name="itemId"/> (a paint or a skin id), or null.</summary>
    public ContainerPrize? PrizeOf(string? itemId)
    {
        if (itemId is null)
        {
            return null;
        }

        foreach (var prize in _prizes)
        {
            if (prize.IsPool && prize.PoolIds.Contains(itemId))
            {
                return prize;
            }
        }

        return null;
    }

    public bool TryGetDefinition(string? containerId, out ContainerDefinitionDto definition)
    {
        foreach (var candidate in Definitions)
        {
            if (string.Equals(candidate.Id, containerId, StringComparison.Ordinal))
            {
                definition = candidate;
                return true;
            }
        }

        definition = null!;
        return false;
    }

    private static void RequireAmount(ContainerPrize prize)
    {
        if (prize.Amount <= 0)
        {
            throw new InvalidOperationException($"Container prize '{prize.Id}' needs a positive amount.");
        }
    }

    private static void RequirePool(ContainerPrize prize)
    {
        if (prize.PoolIds.IsDefaultOrEmpty)
        {
            throw new InvalidOperationException($"Container prize '{prize.Id}' has an empty pool.");
        }
    }
}
