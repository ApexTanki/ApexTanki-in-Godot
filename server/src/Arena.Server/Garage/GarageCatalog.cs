using System.Collections.Immutable;
using System.Collections.ObjectModel;
using Arena.Contracts.Garage;
using Arena.Server.Persistence;

namespace Arena.Server.Garage;

/// <summary>Item category ids (GARAGE_SPEC.md → Categories).</summary>
public static class GarageCategories
{
    public const string Turret = "turret";
    public const string Hull = "hull";
    public const string Paint = "paint";
    public const string Supply = "supply";

    /// <summary>Protection modules (protection modules design notes): M0..M4, three slots.</summary>
    public const string Resistance = "resistance";

    public static bool IsUpgradable(string category) => category is Turret or Hull or Resistance;

    /// <summary>A turret or a hull: the categories with skins and kits.</summary>
    public static bool IsTankPart(string category) => category is Turret or Hull;
}

/// <summary>
/// One modification level of a catalog item (server-side model; see <see cref="ItemModificationDto"/>).
/// <para>
/// <paramref name="ImpactCoeff"/> is the turret's impact in coefficient points — RSC <c>physics.impactForce</c> for the
/// nine RSC turrets (docs/RSC_PORT_SPEC.md §2; policy P-PHYS where RSC has no physics block), the TankiVerse
/// <c>impactCoeff</c> of <c>server-main/weapons/&lt;id&gt;.cfg</c> for hammer and vulcan — and is <b>internal</b>:
/// <see cref="ToDto"/> leaves it out. Combat reads it to turn a hit into the newton-seconds
/// <c>battle.damaged.impulse</c> carries. 0 for hulls, paints and supplies, which have no such coefficient.
/// </para>
/// <para>
/// <paramref name="Mechanics"/> carries the RSC mechanics of an RSC turret modification (weakening, crit, pierce, splash,
/// ranges, ticks, shaft data, the 1 650 N·s scale) for combat; null for hammer, vulcan and every non-turret. Internal
/// like <paramref name="ImpactCoeff"/>: never on the wire.
/// </para>
/// <para>
/// <paramref name="Weakening"/> is the distance falloff of hammer and vulcan, which have no <paramref name="Mechanics"/>
/// (docs/BALANCE_2017.md: the wiki's "range of max / min damage" and "weak damage"); null for everything else. Internal too.
/// </para>
/// <para>
/// <paramref name="Properties"/> is the RSC client's modification-table row of an RSC turret or hull (docs/RSC_PORT_SPEC.md D6;
/// AS/alternativa/tanks/gui/ModTable.as, columns in AS/alternativa/tanks/service/itempropertyparams/Nijazote.as:49-83 order,
/// generated from <c>rsc_items.json</c> <c>garageTable</c>), published as <c>modifications[].properties</c>; null for hammer,
/// vulcan, the striker, paints and supplies.
/// </para>
/// </summary>
public sealed record GarageModification(
    int Level,
    int Price,
    string MinRankId,
    IReadOnlyDictionary<string, double> Stats,
    double ImpactCoeff = 0.0,
    TurretMechanics? Mechanics = null,
    TurretWeakening? Weakening = null,
    IReadOnlyList<GaragePropertyDto>? Properties = null)
{
    public ItemModificationDto ToDto() => new(Level, Price, MinRankId, Stats, Properties);
}

/// <summary>
/// The RSC mechanics of one turret modification, for combat (docs/RSC_PORT_SPEC.md §4.10 "TurretCfg"): generated from
/// <c>server/tools/rsc/rsc_items.json</c> into <c>GarageCatalog.Rsc.g.cs</c>. Every nullable field is absent for a turret
/// the RSC data gives no such number. Units are Arena's: metres, milliseconds, coefficient points, per cent as named.
/// </summary>
/// <param name="ImpulsePerPointNs">N·s per coefficient point: 1 650 (spec §1.6, A-1).</param>
/// <param name="ImpactForce">Victim push, points: <c>physics.impactForce</c> (or P-PHYS, spec §0.6).</param>
/// <param name="Kickback">Shooter recoil, points: <c>physics.kickback</c> (or the wire fallback 1.4043, A-9).</param>
/// <param name="Weakening">The garage <c>damage.weakening</c> block (equal to the shots-data triple, spec §1.7); null for
/// railgun and isida (<c>has_wwd</c> false).</param>
/// <param name="FixedDamage"><c>damage.fixed</c>: HP per tick for firebird, freeze and isida (spec §4.6-4.8, A-3).</param>
/// <param name="HealPerTick">Isida <c>damage.heal.fixed</c>, HP per tick to an ally (O-W8).</param>
/// <param name="SelfHealPercent">Isida <c>ISIS_SELF_HEALING_PERCENT</c> (O-W8, P-DATA).</param>
/// <param name="PierceCoeff">Railgun <c>special_entity.weakeningCoeff</c>, the per-target factor <c>k^i</c> (O-W3).</param>
/// <param name="ChargeMs">Railgun <c>special_entity.chargingTimeMsec</c>.</param>
/// <param name="Splash">Thunder <c>special_entity</c> splash (correction C4).</param>
/// <param name="RangeM">The reach the RSC client uses: firebird <c>range</c>, freeze <c>damageAreaRange</c>, isida
/// <c>radius</c>, ricochet <c>shotDistance</c>, twins' shell flight limit <c>min_damage_radius</c> (O-G5 range checks).</param>
/// <param name="TickMs">The tick period: firebird / freeze <c>tickIntervalMsec</c>, isida <c>checkPeriodMsec</c>.</param>
/// <param name="Shaft">Shaft's aimed-shot data (spec §4.9).</param>
/// <param name="Striker">The striker's lock and salvo timing (docs/STRIKER_SPEC.md section 6); null for every other turret. Its
/// <see cref="RangeM"/> is the laser's reach and its <see cref="Splash"/> the explosion.</param>
public sealed record TurretMechanics(
    double ImpulsePerPointNs,
    double ImpactForce,
    double Kickback,
    TurretWeakening? Weakening,
    double? FixedDamage,
    double? HealPerTick,
    double? SelfHealPercent,
    double? PierceCoeff,
    int? ChargeMs,
    TurretSplash? Splash,
    double? RangeM,
    int? TickMs,
    ShaftMechanics? Shaft,
    StrikerMechanics? Striker = null);

/// <summary>
/// The striker's server-side rules (docs/STRIKER_SPEC.md section 6): how long the laser must hold a target before a salvo
/// may start (<paramref name="AcquisitionMs"/>), how long a lost target may be taken up again with the progress kept
/// (<paramref name="LockGraceMs"/>), how many rockets a salvo has and how far apart they leave
/// (<paramref name="SalvoRockets"/>, <paramref name="SalvoIntervalMs"/>), how long a rocket flies before the client removes
/// it (<paramref name="MaxFlightMs"/>; the server forgets an unreported rocket after <c>CombatService.ShotHitWindowMs</c>), and
/// the farthest it can have gone in that time (<paramref name="MaxTravelM"/>: the bound a reported burst is held to), and how
/// long the reload is after a lock-on salvo (<paramref name="SalvoReloadMs"/>: the cycle that started with a guided salvo waits
/// this, or the weapon's reload when that is longer; the one that started with a tap waits the reload itself; 0 = no
/// difference). Every value is from <see cref="StrikerProfileData"/>.
/// </summary>
public sealed record StrikerMechanics(
    int AcquisitionMs,
    int LockGraceMs,
    int SalvoRockets,
    int SalvoIntervalMs,
    int MaxFlightMs,
    double MaxTravelM = 0.0,
    int SalvoReloadMs = 0);

/// <summary>
/// The distance weakening <c>W(d)</c> (docs/RSC_PORT_SPEC.md §1.7): 1 when <c>to − from ≤ 0</c> or <c>d ≤ from</c>;
/// <c>minimum</c> when <c>d ≥ to</c>; else <c>minimum + (to − d)(1 − minimum)/(to − from)</c>. The client form
/// (<c>O/cefivofyh/DistanceWeakening.as:23-38</c>) and the server form (<c>K/battles/DamageCalculator.kt:64-76</c>) are the
/// same curve; the first rule is the client's, which is why shaft's <c>{100, 100, 1}</c> means no weakening (C3).
/// </summary>
public sealed record TurretWeakening(double FromM, double ToM, double MinFraction)
{
    public double At(double distanceM)
    {
        if (ToM - FromM <= 0 || distanceM <= FromM)
        {
            return 1.0;
        }

        if (distanceM >= ToM)
        {
            return MinFraction;
        }

        return MinFraction + (ToM - distanceM) * (1.0 - MinFraction) / (ToM - FromM);
    }
}

/// <summary>
/// Thunder's splash (<c>SplashParams</c>, <c>O/buzoduhe/Lyfiqok.as:38-48</c>; correction C4): full strength inside
/// <paramref name="MaxDamageRadiusM"/>, falling linearly to <paramref name="MinPercent"/> % at <paramref name="RadiusM"/>,
/// and the push at the centre is <paramref name="ImpactForce"/> points.
/// <para>
/// The 2018 balance (docs/BALANCE_2018.md) has a third point: <paramref name="AvgPercent"/> % at <paramref name="AvgRadiusM"/>
/// (Update 518, 2018-07-20: "added new parameters range of average impact and percentage of average impact"; Thunder
/// 1 m / 5 m at 90 % / 12 m at 25 %). With both set the curve is two straight lines; without them it is the RSC line.
/// </para>
/// </summary>
public sealed record TurretSplash(
    double MaxDamageRadiusM, double RadiusM, double MinPercent, double ImpactForce, double? AvgRadiusM = null, double? AvgPercent = null)
{
    /// <summary>
    /// <c>S(d)</c> (<c>O/buzoduhe/Luvidiki.as:31-50</c>): 1 for <c>d &lt; r0</c>, <c>0.01·(p + (R − d)(100 − p)/(R − r0))</c> up to
    /// <c>R</c>, 0 beyond it — splash candidates satisfy <c>d ≤ R</c> (<c>Lyfiqok.as:62,73</c>), so RSC's unreachable
    /// <c>0.1·p</c> branch is not ported (spec §8.3).
    /// </summary>
    public double Falloff(double distanceM)
    {
        if (distanceM < MaxDamageRadiusM)
        {
            return 1.0;
        }

        if (distanceM > RadiusM || RadiusM - MaxDamageRadiusM <= 0)
        {
            return 0.0;
        }

        if (AvgRadiusM is { } avgRadius && AvgPercent is { } avgPercent && avgRadius > MaxDamageRadiusM && avgRadius < RadiusM)
        {
            // Full inside the first radius, AvgPercent % at the second, MinPercent % at the third: two straight lines.
            return distanceM <= avgRadius
                ? 0.01 * (100.0 - ((100.0 - avgPercent) * (distanceM - MaxDamageRadiusM) / (avgRadius - MaxDamageRadiusM)))
                : 0.01 * (MinPercent + ((RadiusM - distanceM) * (avgPercent - MinPercent) / (RadiusM - avgRadius)));
        }

        return 0.01 * (MinPercent + (RadiusM - distanceM) * (100.0 - MinPercent) / (RadiusM - MaxDamageRadiusM));
    }
}

/// <summary>
/// Shaft's aimed-shot numbers (docs/RSC_PORT_SPEC.md §4.9): <c>SHAFT_AIMING_MODE_MAX_DAMAGE</c> and the
/// <c>special_entity</c> energy model (<c>max_energy</c>, <c>charge_rate</c>, <c>discharge_rate</c> per second,
/// <c>fastShotEnergy</c>, <c>minAimedShotEnergy</c>) and <c>aimingImpact</c> points.
/// </summary>
public sealed record ShaftMechanics(
    double AimMaxDamage,
    double AimingImpact,
    double MaxEnergy,
    double ChargeRate,
    double DischargeRate,
    double FastShotEnergy,
    double MinAimedShotEnergy);

/// <summary>
/// One catalog entry (server-side model; sale-free — the sale is applied when building DTOs). <paramref name="Purchasable"/>
/// false (PROJECT_POLICY; no catalog item uses it at present) marks an item the garage never sells: it stays in the catalog
/// for everyone (other players' tanks resolve its paint through the viewer's catalog), but only another system grants it,
/// and <see cref="GarageService.BuyAsync"/> refuses it with <c>not_for_sale</c>.
/// </summary>
public sealed record GarageCatalogItem(
    string Id,
    string Category,
    LocalizedTextDto Name,
    LocalizedTextDto Description,
    ImmutableArray<GarageModification> Modifications,
    PaintDto? Paint,
    bool Purchasable = true)
{
    /// <summary>True for turrets and hulls (levels 0..4, M0..M4); paints and supplies have a single level 0.</summary>
    public bool IsUpgradable => GarageCategories.IsUpgradable(Category);

    public bool IsSupply => Category == GarageCategories.Supply;

    /// <summary>Highest modification level (4 for turrets and hulls since M4, 0 otherwise).</summary>
    public int MaxLevel => Math.Max(0, Modifications.Length - 1);

    /// <summary>Listed (undiscounted) price of a level; level 0 for anything out of range.</summary>
    public int ListedPrice(int level)
    {
        if (Modifications.IsDefaultOrEmpty)
        {
            return 0;
        }

        var clamped = Math.Clamp(level, 0, Modifications.Length - 1);
        return Modifications[clamped].Price;
    }

    /// <summary>
    /// What owning <paramref name="level"/> outright is worth at listed prices, for a kit: a turret's M_k price (buying M_k
    /// directly, as RSC sells it), or for a hull (levels, GarageCatalog.HullLevels.cs) every level price from 0 up to it.
    /// </summary>
    public int KitPrice(int level)
    {
        if (Category != GarageCategories.Hull || Modifications.IsDefaultOrEmpty)
        {
            return ListedPrice(level);
        }

        long sum = 0;
        for (var l = 0; l <= Math.Clamp(level, 0, Modifications.Length - 1); l++)
        {
            sum += Modifications[l].Price;
        }

        return (int)Math.Min(sum, int.MaxValue);
    }

    /// <summary>Minimum rank id of a level; "recruit" for anything out of range.</summary>
    public string MinRankId(int level)
    {
        if (Modifications.IsDefaultOrEmpty)
        {
            return "recruit";
        }

        var clamped = Math.Clamp(level, 0, Modifications.Length - 1);
        return Modifications[clamped].MinRankId;
    }
}

/// <summary>
/// Static garage content (GARAGE_SPEC.md → Catalog contents): 12 turrets (the striker, a hand-written row beside hammer and
/// vulcan: <c>GarageCatalog.Striker.cs</c>), 7 hulls, 50 paints (the 8 original ones plus the
/// 42 TankiVerse paints the container pool needs, <see cref="ReferencePaints"/>), 6 supplies with en+ru texts (the sixth,
/// the Gold Box, added by the goldbox port — 74 items).
/// Stats retain their source values per level. The sale is not part of the content — <see cref="BuildItems"/> applies it
/// to turrets, hulls and supplies (<see cref="IsDiscountable"/>). The 39 skins of the turrets and hulls
/// (XT, Legacy and Tanki X XT; docs/GARAGE_2017_2019_SPEC.md §4) are a table of their own, <see cref="Skins"/> (<c>GarageCatalog.Skins.cs</c>),
/// published on each item's record.
/// <para>
/// <b>RSC turrets and hulls</b> (docs/RSC_PORT_SPEC.md D1-D6). Smoky, firebird, twins, railgun, isida, thunder, freeze,
/// ricochet and shaft, and all seven hulls, take every number from the RSC data again (D6, owner decision of 2026-10-18),
/// generated into <c>GarageCatalog.Rsc.g.cs</c> by <c>server/tools/rsc/generate_catalogs.js</c> from
/// <c>server/tools/rsc/rsc_items.json</c> (written by <c>extract_rsc.js</c> alone): rank and price per modification (D5: the
/// RSC rank value is the 1-based index of the docs/RANKS.md ladder), the damage roll (<c>damage.range</c>, or
/// <c>damage.fixed</c> per tick; corrections C1-C6), the shots-data reload, the turret speed and acceleration
/// (<c>physics</c>, or P-PHYS), the impact and kickback points, the hull physics and <c>armor = maxHealth</c> (the server
/// values, C2). They have their four RSC modifications plus the derived M4 (server/tools/progression/m4_progression.json). Their published garage stats are the combat stats alone —
/// a turret's damage roll, reload and rotation, a hull's armor and physics; the garage shows the RSC client's modification
/// table itself (<see cref="GarageModification.Properties"/>, <c>modifications[].properties</c> on the wire), RSC's display
/// values in RSC's columns, including the ones that differ from the server row (C2) and the hull's "Power"
/// (<c>HULL_ACCELERATION</c> × 100).
/// </para>
/// <para>
/// <b>Hammer and vulcan</b> are not in RSC and stay exactly as they were (D3): the TankiVerse weapon configs
/// (docs/WEAPONS_SPEC.md §3.1, decision D-6), <c>server-main/weapons/&lt;id&gt;.cfg</c> for <c>min_damage</c> /
/// <c>max_damage</c>, <c>reloadMsec</c>, <c>turretRotationSpeed</c> / <c>turretRotationAccel</c> and the combat-only
/// <c>impactCoeff</c>, with their display-only <c>range</c> / <c>impact</c> bars, prices and ranks unchanged.
/// </para>
/// <para>
/// Everything is published as PHYSICS_SPEC.md §3 requires: metres and seconds for the linear quantities, <b>degrees</b>
/// for every angular one (the sources store radians; the client converts once).
/// </para>
/// </summary>
public sealed partial class GarageCatalog
{
    /// <summary>Default loadout ids (the repository seeds them; the catalog guarantees they exist).</summary>
    public const string DefaultTurretId = GarageRepository.DefaultTurretId;
    public const string DefaultHullId = GarageRepository.DefaultHullId;
    public const string DefaultPaintId = GarageRepository.DefaultPaintId;

    // Declared BEFORE DefaultItems on purpose: static initialisers run in textual order and BuildDefaultItems() uses it.
    private static readonly IReadOnlyDictionary<string, double> NoStats =
        new ReadOnlyDictionary<string, double>(new Dictionary<string, double>(0, StringComparer.Ordinal));

    /// <summary>
    /// Whether the protection modules (GarageCatalog.Resistances.cs) are on sale. Off for release 1.1.4b (owner request of
    /// 2026-10-28: "the VDS without protection modules"): <see cref="DefaultItems"/> leaves them out, so nobody can buy, slot or
    /// wear one and combat never reduces a hit. The client's switch is <c>ResistanceModules.ENABLED</c>; turn both on together.
    /// </summary>
    public const bool ProtectionModulesEnabled = false;

    /// <summary>Every item the code defines, the protection modules included whatever <see cref="ProtectionModulesEnabled"/> says.</summary>
    public static ImmutableArray<GarageCatalogItem> AllItems { get; } = BuildDefaultItems();

    // Declared after AllItems on purpose: static initialisers run in textual order.
    public static ImmutableArray<GarageCatalogItem> DefaultItems { get; } = ProtectionModulesEnabled
        ? AllItems
        : [.. AllItems.Where(item => item.Category != GarageCategories.Resistance)];

    private readonly ImmutableArray<GarageCatalogItem> _items;
    private readonly ImmutableDictionary<string, GarageCatalogItem> _byId;

    public GarageCatalog() : this(DefaultItems)
    {
    }

    public GarageCatalog(IEnumerable<GarageCatalogItem> items)
    {
        _items = [.. items];
        _byId = _items.ToImmutableDictionary(i => i.Id, i => i, StringComparer.Ordinal);
    }

    /// <summary>Every item in display order: turrets, hulls, paints, supplies.</summary>
    public ImmutableArray<GarageCatalogItem> All => _items;

    public ImmutableArray<GarageCatalogItem> ByCategory(string? category)
        => category is null ? [] : [.. _items.Where(i => i.Category == category)];

    public bool TryGet(string? itemId, out GarageCatalogItem item)
    {
        if (itemId is not null && _byId.TryGetValue(itemId, out var found))
        {
            item = found;
            return true;
        }

        item = null!;
        return false;
    }

    /// <summary>
    /// The paint an admin means by <paramref name="query"/> (<c>/addpaint</c>): its id, else its English name, else its Russian
    /// name, compared without case, spaces, underscores, hyphens and punctuation ("Liquid Metal", "liquid_metal" and
    /// "LIQUID-METAL" are one paint). An id wins over a name, so <c>red</c> is the reference red and not another paint named
    /// "Red"; between two names the first paint in catalog order wins.
    /// </summary>
    public bool TryFindPaint(string? query, out GarageCatalogItem paint)
    {
        var key = LookupKey(query);
        if (key.Length > 0)
        {
            foreach (var pick in new Func<GarageCatalogItem, string>[] { item => item.Id, item => item.Name.En, item => item.Name.Ru })
            {
                foreach (var item in _items)
                {
                    if (item.Category == GarageCategories.Paint && LookupKey(pick(item)) == key)
                    {
                        paint = item;
                        return true;
                    }
                }
            }
        }

        paint = null!;
        return false;
    }

    /// <summary>Letters and digits only, lower-cased: what <see cref="TryFindPaint"/> compares.</summary>
    internal static string LookupKey(string? text)
        => text is null ? string.Empty : new string([.. text.Where(char.IsLetterOrDigit).Select(char.ToLowerInvariant)]);

    /// <summary>
    /// Price after the sale: <c>ceil(price * (100 - d) / 100)</c>. A percent outside 0..100 is clamped; 0 leaves the price.
    /// </summary>
    public static int EffectivePrice(int listedPrice, int discountPercent)
    {
        var percent = Math.Clamp(discountPercent, 0, 100);
        if (percent == 0 || listedPrice <= 0)
        {
            return Math.Max(0, listedPrice);
        }

        return (int)Math.Ceiling(listedPrice * (100 - percent) / 100.0);
    }

    /// <summary>
    /// True when the sale applies to an item at all: turrets, hulls and — supplies rebuild, design D10 — supplies, the
    /// reference's INVENTORY items (client-main ItemInfoPanel.as:1607-1613, ConfirmAlert.as:115-119, the badge in
    /// PartsList.as:482-506; server intent LobbyManager.java:1152-1156, whose literal formula makes the item free — a P3 defect
    /// not copied: <see cref="EffectivePrice"/> is the intended rule). Paints are never discounted.
    /// </summary>
    public static bool IsDiscountable(GarageCatalogItem item) => item.IsUpgradable || item.IsSupply;

    /// <summary>
    /// Wire items with the current sale stamped on every turret, hull and supply. Pass <c>discountPercent = 0</c> (or a null
    /// end) when no sale is active: the discount fields are then <c>null</c>.
    /// </summary>
    public ImmutableArray<GarageItemDto> BuildItems(int discountPercent, DateTime? discountEndsAtUtc)
        => [.. _items.Select(i => ToDto(i, discountPercent, discountEndsAtUtc))];

    public static GarageItemDto ToDto(GarageCatalogItem item, int discountPercent, DateTime? discountEndsAtUtc)
    {
        var percent = Math.Clamp(discountPercent, 0, 100);
        var onSale = IsDiscountable(item) && percent > 0 && discountEndsAtUtc is not null;
        return new GarageItemDto(
            item.Id,
            item.Category,
            item.Name,
            item.Description,
            onSale ? percent : null,
            onSale ? discountEndsAtUtc : null,
            item.Modifications.Select(m => m.ToDto()).ToArray(),
            item.Paint,
            // Omitted for every ordinary item, so their wire records are unchanged.
            item.Purchasable ? null : false,
            // The skins of a turret or hull (docs/GARAGE_2017_2019_SPEC.md §6.1, GarageCatalog.Skins.cs); null — omitted —
            // for a paint or a supply.
            GarageCategories.IsTankPart(item.Category) ? SkinDtosOf(item.Id) : null);
    }

    // ── RSC rows (docs/RSC_PORT_SPEC.md §2, §5; generated into GarageCatalog.Rsc.g.cs) ──────────

    /// <summary>
    /// One RSC turret modification as <c>generate_catalogs.js</c> writes it. <paramref name="RankId"/> /
    /// <paramref name="Price"/>: the <c>W/&lt;id&gt;.json</c> <c>rank</c> (as the docs/RANKS.md id, D5) and <c>price</c>;
    /// <paramref name="ReloadMs"/>: shots-data <c>reload</c> (0 for firebird, freeze and isida, whose gate is their tick);
    /// <paramref name="DamageMin"/> / <paramref name="DamageMax"/>: <c>damage.range</c>, or <c>damage.fixed</c> twice;
    /// <paramref name="TurretRotationSpeed"/> rad/s and <paramref name="TurretTurnAcceleration"/> rad/s²: <c>physics</c>
    /// (or P-PHYS); <paramref name="Table"/>: the RSC client's modification-table row (<see cref="GarageModification.Properties"/>).
    /// </summary>
    private sealed record RscTurretRow(
        int Level,
        string RankId,
        int Price,
        int ReloadMs,
        double DamageMin,
        double DamageMax,
        double TurretRotationSpeed,
        double TurretTurnAcceleration,
        TurretMechanics Mechanics,
        GaragePropertyDto[] Table);

    /// <summary>
    /// One RSC hull modification as <c>generate_catalogs.js</c> writes it (<c>H/&lt;hull&gt;.json</c>, spec §5.1):
    /// <paramref name="MaxHealth"/> becomes <c>armor</c>; <paramref name="Speed"/> m/s, the three accelerations m/s²,
    /// <paramref name="TurnSpeed"/> rad/s and the two turn accelerations rad/s² (converted to degrees once, here),
    /// <paramref name="Damping"/> N per m/s, <paramref name="MassKg"/> kg, and <paramref name="Table"/>, the RSC client's
    /// modification-table row (<see cref="GarageModification.Properties"/>; its HULL_POWER is RSC's garage "Power",
    /// <c>HULL_ACCELERATION</c> × 100, AS/alternativa/tanks/service/itempropertyparams/Nijazote.as:53, display only).
    /// </summary>
    private sealed record RscHullRow(
        int Level,
        string RankId,
        int Price,
        int MaxHealth,
        double Speed,
        double TurnSpeed,
        double Acceleration,
        double ReverseAcceleration,
        double SideAcceleration,
        double TurnAcceleration,
        double ReverseTurnAcceleration,
        double Damping,
        double MassKg,
        GaragePropertyDto[] Table);

    /// <summary>
    /// Adds the display-only stats of <see cref="DisplayRowsOf"/> (the numbers the 2017-2019 garage listed that are not the
    /// combat stats: the vulcan's damage per second and overheat time, the striker's shell speed) to a turret modification's
    /// <paramref name="stats"/>. <paramref name="column"/> is the modification (0..4). A key the
    /// modification already publishes keeps its value. The nine RSC turrets have none: the garage shows their RSC table
    /// (<see cref="GarageModification.Properties"/>).
    /// </summary>
    private static void AddDisplayStats(Dictionary<string, double> stats, string turretId, int column)
    {
        if (DisplayRowsOf(turretId) is not { } rows)
        {
            return;
        }

        foreach (var (key, values) in rows)
        {
            stats.TryAdd(key, values[column]);
        }
    }

    // ── turret numbers of hammer and vulcan (docs/WEAPONS_SPEC.md §3.1, decision D-6) ──────────

    /// <summary>
    /// One modification block of a TankiVerse weapon config, <c>server-main/weapons/&lt;id&gt;.cfg</c> — hammer and vulcan
    /// only since the RSC port (D3) — reduced to the six keys
    /// the server needs, spelled exactly as the file spells them: <paramref name="ReloadMsec"/> is the reload gate in
    /// milliseconds, <paramref name="MinDamage"/> / <paramref name="MaxDamage"/> the damage roll in HP against the hull's
    /// <c>armor</c>, <paramref name="TurretRotationSpeed"/> the yaw rate cap in rad/s and <paramref name="TurretRotationAccel"/>
    /// its ramp in rad/s². Nothing here is converted — <see cref="Turret"/> does that once, so a row can be checked against
    /// the file by eye.
    /// <para>
    /// <paramref name="ImpactCoeff"/> is the odd one out: the first five are published on the garage wire, it is not. It rides
    /// on <see cref="GarageModification.ImpactCoeff"/> for combat alone, which multiplies it by
    /// <c>Arena.Server.Battles.CombatService.ImpulseNewtonSecondsPerCoeff</c> (1 500 N·s per point) to get the knockback
    /// <c>battle.damaged.impulse</c> carries.
    /// </para>
    /// <para>
    /// Since the balance update (docs/BALANCE_2017.md) the two display numbers are the wiki's own, as the RSC turrets show
    /// theirs, and no longer the invented 0..100 bars of docs/WEAPONS_SPEC.md §2.5: <c>range</c> is the end of the distance
    /// falloff, <paramref name="Weakening"/>'s <c>ToM</c> (the wiki's "range of min damage", metres), and <c>impact</c> is
    /// <paramref name="ImpactDisplay"/>, the wiki's impact force (which is <paramref name="ImpactCoeff"/> × 100). The falloff
    /// itself rides on <see cref="GarageModification.Weakening"/> for combat.
    /// </para>
    /// </summary>
    private readonly record struct TurretCfg(
        int ReloadMsec,
        double MinDamage,
        double MaxDamage,
        double TurretRotationSpeed,
        double TurretRotationAccel,
        double ImpactCoeff,
        TurretWeakening Weakening,
        double ImpactDisplay);

    /// <summary>
    /// rad → ° for the two turret rotation stats. The client reads <c>turnSpeed</c> / <c>turnAcceleration</c> in degrees —
    /// <c>PlayerTank.apply_turret_stats</c> wraps both in <c>deg_to_rad(...)</c> (client/game/scenes/battle/player_tank.gd) — and
    /// the hulls already publish degrees, so the wire stays uniform. Full precision, never rounded: 1.3 rad/s becomes
    /// 74.48451336700703 °/s, and the client's <c>deg_to_rad</c> lands back on the <c>.cfg</c> radians.
    /// </summary>
    private const double DegreesPerRadian = 180.0 / Math.PI;

    /// <summary><c>reloadMsec</c> is milliseconds; <c>reloadSeconds</c> is the seconds the client's reload cycle runs on.</summary>
    private const double MillisecondsPerSecond = 1000.0;

    // ── content ──────────────────────────────────────────────────────────────────

    private static ImmutableArray<GarageCatalogItem> BuildDefaultItems()
    {
        // Rank ids from docs/RANKS.md §1: hammer's and vulcan's M0..M4 gates are the owner's rebalance of 2026-11-05
        // (server/tools/progression/derive_m4.js OWNER_TURRET_RANKS: ricochet, hammer and vulcan share one ladder). Every RSC
        // turret takes its ranks from GarageCatalog.Rsc.g.cs instead (D5); hulls have levels (HullLevels).
        var upper = new[] { "master_corporal", "sergeant_major", "first_lieutenant", "marshal", "legend" };
        var top = upper;

        return
        [
            // ── turrets. The nine RSC turrets: every number from GarageCatalog.Rsc.g.cs (docs/RSC_PORT_SPEC.md §2). Hammer
            //    and vulcan: range / impact (display-only, unchanged) + the TankiVerse .cfg per modification —
            //    new(reloadMsec, min_damage, max_damage, turretRotationSpeed rad/s, turretRotationAccel rad/s², impactCoeff),
            //    each row's trailing comment giving the file's lines for exactly those keys, in that order
            //    (docs/WEAPONS_SPEC.md §3.1). impactCoeff is the combat-only sixth key; it never reaches the garage wire ──
            // W/smoky.json:5-6, :9-10
            RscTurret("smoky",
                "Smoky", "Смоки",
                "Medium-caliber tank gun which is generally used in light and training tanks. The key to its popularity is low price and ease of maintenance. Put it on a light hull and use wearing-out strategy against heavy clumsy tanks of your opponents. Several upgrades can significantly increase the damage dealt by this little baby. Remember that Smoky’s effectiveness decreases with distance.",
                "Среднекалиберная танковая пушка. В основном, устанавливается на лёгкие истребительные и учебные танки. Получила распространение из-за дешевизны и простоты обслуживания. Установите её на быстрый корпус и, шныряя между ошарашенными врагами, берите тяжёлые неповоротливые танки на измор. Разработанные апгрейды способны существенно увеличить убойную силу этой малышки. Стоит помнить, что урон этой пушки падает на расстоянии."),
            // W/flamethrower.json:5-6, :9-10
            RscTurret("firebird",
                "Firebird", "Огнемёт",
                "When battles take place in close quarters, there is no better weapon than a firebird. This is a weapon of mass annihilation which can and will melt down any tank and its crew in no time. It is highly effective in confined spaces against slow moving tanks. Firebird is relatively slow when it comes to recharging but you can also shoot with a partially recharged gun.",
                "В тесных городских кварталах, когда картина боя напоминает скорее муравейник, нет лучшего оружия, чем Огнемёт. Огнемёт является этаким оружием массового поражения для ближнего боя. Высокая температура горения смеси позволит быстро поджечь экипаж танка зазевавшегося противника, после чего скрыться за углом, пока враг догорает. Идеальное оружие против медленных танков в условиях ограниченного пространства. Из недостатков можно отметить сравнительно долгое время перезарядки, однако стрелять можно и из частично перезаряженного оружия."),
            // W/twins.json:5-6, :10. Correction C7 (lead ruling D7): RSC's English text :9 is Thunder's (W/thunder.json:9),
            // so the English is a faithful translation of the twins' own Russian text :10.
            RscTurret("twins",
                "Twins", "Твинс",
                "This rapid-fire twin-barreled plasma gun will turn an enemy into a heap of molten iron in an instant. Since a hit on an enemy tank knocks its aim off, this weapon is ideal for dynamic battle at medium range.",
                "Скорострельный двуствольный плазмомёт вмиг превратит врага в кучу расплавленного железа. Учитывая то, что попадание во вражеский танк сбивает ему прицел, это оружие идеально подходит для динамичного боя на средней дистанции."),
            // W/railgun.json:5-6, :9-10
            RscTurret("railgun",
                "Railgun", "Рельса",
                "If mid-caliber guns are not enough for your self-expression, this weapon is right for you. Large-caliber gun with huge muzzle speed and shells using depleted uranium. Extremely powerful and accurate kinetic projectile can go right through the enemy’s tank or hit several targets standing on the line of fire with a single shot. An ideal choice for long-range trench warfare and sniping. Remember that it takes a lot of time to recharge the gun and make sure your opponents will not take advantage of it.",
                "Если среднекалиберные пушки уже не утоляют вашу жажду самовыражения, то эта игрушка специально для вас. Крупнокалиберная пушка, обладающая огромной дульной скоростью и снарядами с сердечниками из обеднённого урана. Сверхмощный и сверхточный кинетический снаряд способен пробить танк насквозь, поразив несколько целей, стоящих на одной прямой. Идеальное оружие для позиционного боя на дальней дистанции. Следует помнить, что это оружие довольно долго перезаряжается, чем обязательно воспользуется опытный противник."),
            // W/isida.json:5-6, :9-10
            RscTurret("isida",
                "Isida", "Изида",
                "The idea of this unique weapon arose in the times of the cold war but was brought to life only with the development of quantum physics and nanotechnologies. The heart of this wonder-machine is generator of nanorobots able to reproduce or destroy the structure of any non-biologocal material. The weapon is equipped with impulse emitter which allows transporting nanomass in the magnetic channel at a distance of about twenty meters. Molecular material, derived when nanorobots are functioning in the mode of target destruction, is used to fix shooter’s own chassis. Thus, Isida deals damage to enemies and heals allies, which makes it invaluable in team battles.",
                "Уникальная идея этого оружия зародилась ещё во времена холодной войны, но смогла воплотиться только с развитием квантовой физики и нанотехнологий. Сердце этой чудо-машины — генератор нанороботов, способных воспроизвести или разрушить структуру любого материала небиологического происхождения. Импульсный излучатель, которым оборудована пушка, позволяет транспортировать наномассу в магнитном канале на расстояние в пару десятков метров. Молекулярный материал, получаемый при работе нанороботов в режиме разрушения цели, используется для починки собственного шасси. Таким образом, это оружие наносит урон врагам и восстанавливает союзников, что особенно необходимо при командной игре."),
            // W/thunder.json:5-6, :9-10
            RscTurret("thunder",
                "Thunder", "Гром",
                "This second generation middle-caliber gun is the best choice for dynamic battle. Splash damage (make sure you don’t hit yourself!) allows you to attack a group of enemy vehicles. Quick recharge will give you a distinct advantage over heavy tanks of enemy. Equipped with light armor Thunder is one of the most dangerous weapons on the battlefield.",
                "Среднекалиберная пушка — это лучший выбор для любителей динамичного боя. Разрывной снаряд Грома (осторожно, можно нанести урон самому себе) позволяет атаковать группу соперников, а быстрая перезарядка поможет получить неоспоримое преимущество перед тяжёлыми танками противника. В сочетании с быстрым корпусом Гром становится грозным оружием в руках умелого танкиста."),
            Turret("hammer",
                "Hammer", "Молот",
                "A triple-barrel shotgun for those who prefer conversations at arm's length. Devastating up close, polite from afar.",
                "Трёхствольный дробовик для любителей разговоров на расстоянии вытянутой руки. Разрушителен вблизи, вежлив издалека.",
                [1_250, 19_700, 78_100, 223_900, 419_000], upper,
                // Every number is the wiki's turret page as it stood on 2018-10-15 (docs/BALANCE_2018.md,
                // server/tools/balance/balance_2018/balance_2018_pre_oct16.json, hammer): the damage of one shot (nine pellets), the
                // reload between shots (the gate here is per shot, and the client's own three-round clip never lets a round go sooner;
                // the clip's own reload, 6 s on M0 and 5 s on M3+, is the client's), the rotation in deg/s -> rad/s, the impact force
                // / 100, and the falloff (range of max damage -> range of min damage, weak damage 25 % since Update 519). Each row is
                // verified on two snapshots of the wiki either side of the cutoff. The 2017 balance's numbers (441 / 2.43 s ...) and
                // snowman.cfg's own rows are replaced.
                [
                    new(2500, 540, 540, 1.396263402, 1.396263402, 3.1500, new TurretWeakening(40, 50, 0.25), 315),                    // m0
                    new(2270, 714.71, 714.71, 1.791580477, 1.791580477, 4.1700, new TurretWeakening(46.47, 56.47, 0.25), 417),        // m1
                    new(2130, 825.88, 825.88, 2.043082422, 2.043082422, 4.8200, new TurretWeakening(50.59, 60.59, 0.25), 482),        // m2
                    new(1960, 952.94, 952.94, 2.33053815, 2.33053815, 5.5600, new TurretWeakening(55.29, 65.29, 0.25), 556),          // m3
                    // m4 (owner 2026-10-25): the same page's fully upgraded M3 column ("M3+"), m4_progression.json.
                    new(1800, 1080, 1080, 2.617993878, 2.617993878, 6.3000, new TurretWeakening(60, 70, 0.25), 630),                 // m4
                ]),
            // W/freeze.json:5-6, :9-10
            RscTurret("freeze",
                "Freeze", "Фриз",
                "The idea of Freeze weapon system was born in a desolate Russian village. Using an old broken refrigerator «Sever» and avacuum cleaner «Buran» local inventor made the «freeze thrower». A professional engineer who had been fishing near the village noticed this invention and brought it to the Zhukov Research Institute. There the clumsy «freeze thrower» became the formidable Freeze gun. It showers enemy with the chemical composition based on freon. Victims take damage and all their movements and processes become slower. Though a flow of fire can unfreeze the target.",
                "Концепция грозной установки «Фриз» родилась в глухой русской деревне. Из неисправного холодильника «Север» и пылесоса «Буран» местный кулибин собрал «хладомёт». Новинку заметил рыбачивший в тех краях инженер. После доработки в закрытом НИИ им. Жукова «хладомёт» превратился в танковое орудие «Фриз». Заливая противника химическим составом на основе фреона, пушка наносит урон и замораживает объект, замедляя все его движения и процессы. Правда, струя пламени может разморозить жертву."),
            // W/ricochet.json:5-6, :9-10
            RscTurret("ricochet",
                "Ricochet", "Рикошет",
                "Ricochet plasma gun is a new secret project of Siberian scientists. To produce this gun team of 22 high-class professionals have been working in the underground bunker more than three years without permission to exit on the surface. And they have created a unique weapon. It throws plasma charges cloaked with clever minus-field. When such charge hits the tank it explodes but it bounces of any other surface. So with Ricochet you can heat targets out of your visibility range. But be careful! Do not stand in the way of a released charge, as you can't do damage to yourself.",
                "Плазмомёт «Рикошет» — это новая секретная разработка сибирских ученых. Чтобы поставить её на вооружение, команда из 22 специалистов три года работала в подземном бункере без права выхода на поверхность. В итоге они создали уникальное оружие. Оно выпускает плазменные заряды, окутанные «умным» минус-полем. При попадании в танк заряд взрывается, но от других поверхностей отскакивает и продолжает полёт. Таким образом, из Рикошета можно поразить цель, даже не видя её."),
            // W/shaft.json:5-6, :9-10
            RscTurret("shaft",
                "Shaft", "Шафт",
                "The Shaft gun was designed by scientists who gave its enormous possibilities. It can make coffee, deliver pizzas, pay bills, but its main feature is the sniper mode, which allows you to stay one step ahead of your opponents. Get a unique opportunity to fight at long and short distances, as you can fire from Shaft without using its sniper scope.",
                "Пушка Шафт была спроектирована учеными, которые наделили её огромным количеством функций. Она может варить кофе, доставлять пиццу, оплачивать счета, но главной её особенностью стал снайперский режим, который позволяет быть на шаг впереди своих противников. Получи уникальную возможность вести бой на дальних и ближних дистанциях, ведь из Шафта также можно стрелять, не используя снайперский прицел."),
            Turret("vulcan",
                "Vulcan", "Вулкан",
                "A rotary machine gun that spins up into a wall of lead. Reloading is for other turrets.",
                "Многоствольный пулемёт, раскручивающийся в стену свинца. Перезарядка — это для других пушек.",
                [2_000, 24_900, 89_500, 232_350, 434_800], top,
                // vulcan.cfg: a held weapon whose fan re-runs every weaponTickMsec 50.7 ms while spun up (vulcan.cfg:17,
                // 00_PORT_SPEC.md D-8) and reports damage once per 250 ms (spinup_weapon.gd, D-12), which is why reloadMsec is a garage
                // number only here too (00_PORT_SPEC.md §3.2 †). The rest is the wiki's turret page as it stood on 2018-10-15
                // (docs/BALANCE_2018.md, balance_2018_pre_oct16.json, vulcan): the roll is the wiki's damage per second x 0.25 s per
                // report, rotation deg/s -> rad/s, impact force / 100, and the falloff (range of max damage -> range of min damage, weak
                // damage 50 %). vulcan.cfg's rows (10-20 HP, 1.8 rad/s, impactCoeff 1.5) are replaced; the garage's reload stays 1 000.
                [
                    new(1000, 86.25, 86.25, 1.221730476, 1.221730476, 0.5000, new TurretWeakening(70, 100, 0.5), 50),                  // m0
                    new(1000, 114.155, 114.155, 1.504124749, 1.504124749, 1.3088, new TurretWeakening(79.71, 116.18, 0.5), 130.88),    // m1
                    new(1000, 126.8375, 126.8375, 1.632406449, 1.632406449, 1.6765, new TurretWeakening(84.12, 123.53, 0.5), 167.65),  // m2
                    new(1000, 152.205, 152.205, 1.889144382, 1.889144382, 2.4118, new TurretWeakening(92.94, 138.24, 0.5), 241.18),    // m3
                    // m4 (owner 2026-10-25): the same page's fully upgraded M3 column ("M3+"), m4_progression.json.
                    new(1000, 172.5, 172.5, 2.094395102, 2.094395102, 3.0000, new TurretWeakening(100, 150, 0.5), 300),               // m4
                ]),

            // ── the striker (docs/STRIKER_SPEC.md): the twelfth turret. Its numbers are the generated table of
            //    GarageCatalog.Striker.g.cs (server/tools/striker/striker_profile.json) and every per-modification one is
            //    provisional; the rules live in CombatStriker.cs. ──
            StrikerTurret(),

            // ── hulls: every number from GarageCatalog.Rsc.g.cs (docs/RSC_PORT_SPEC.md §5.1): rank, price, armor = the RSC
            //    maxHealth (D5; the server damages against it, K/battles/BattleTank.kt:42) and the RSC physics block; the garage
            //    shows the RSC table (properties, HULL_POWER = HULL_ACCELERATION × 100 among them). This replaces the TankiVerse
            //    hull "hp" (DECISIONS H1), ProTLVK's physics and the TankiVerse hulls.json power. The names and descriptions of
            //    the 16 RSC items are RSC's (G-25). ──
            // H/wasp.json:5-6, :9-10
            RscHull("wasp",
                "Wasp", "Васп",
                "Lightweight, economical, easy to operate – Wasp is a perfect hull for beginners. Upgraded wasp can reach fairly high speed, which in combination with small size gives the freedom of action on the battlefield. Because of low weight, Wasp can easily be rolled over by an enemy’s gunfire.",
                "Легкий, экономичный, простой в эксплуатации — идеальный корпус начального уровня. После прокачки позволяет развивать довольно большую скорость, что в сочетании с небольшими габаритами даёт свободу действий на поле боя. Из-за небольшой массы подвержен переворотам от ударов мощного вражеского оружия."),
            // H/hornet.json:5-6, :9-10
            RscHull("hornet",
                "Hornet", "Хорнет",
                "This compact hull uses the latest generation of composite materials, which makes it light, quick and grants high survivability even after a direct hit. Hornet is perfect for quick attacks.",
                "Корпус для тех, кто хотел бы получить скорость выше средней, при этом не забыв про броню. Немного тугой в поворотах, но очень устойчивый малыш. Хорошо смотрится почти с любой пушкой. Корпус используется при совершении молниеносных нападений, также им комплектуются танки десанта. В народе этот корпус зовётся «Хорьком»."),
            // H/hunter.json:5-6, :9-10
            RscHull("hunter",
                "Hunter", "Хантер",
                "Hunter is the most versatile hull in the game. Thanks to balance between reinforced steel armor plates and low energy consumption this armor is an all-purpose one. It is good for everybody, from sprinters to snipers. Being so versatile, you'll never stay without a job on a field of war.",
                "Этот корпус, обшитый бронёй из армированной стали, является наиболее универсальным. Он хорошо подойдет как поклонникам активного, динамичного боя, так и игрокам, предпочитающим позиционный стиль игры. Вы никогда не останетесь без работы, будь то удержание высоты или жестокая битва за квартал разрушенного города."),
            // RSC list order: dictator's index 19 (H/dictator.json:3) before viking's 20 (H/viking.json:3).
            // H/dictator.json:5-6, :9-10
            RscHull("dictator",
                "Dictator", "Диктатор",
                "Because of improved active defense system and usage of newest composite materials, this armor effectively absorbs energy of an impact of almost any caliber gun. With Dictator you can fight on the front line of any battle. Being one of the fastest and best protected hulls in the game, Dictator is large which makes it an easy target.",
                "Благодаря усовершенствованной системе активной защиты и применению новейших композитных материалов данный корпус эффективно поглощает энергию взрыва снаряда любого калибра. Обладатель такого корпуса может смело вести товарищей в атаку, принимая основной удар на себя. Будучи одним из самых быстрых и защищённых, этот корпус имеет большие габариты, что делает его лёгкой мишенью для врага."),
            // H/viking.json:5-6, :9-10
            RscHull("viking",
                "Viking", "Викинг",
                "This armor incorporates all modern military technologies. Reinforced armor and «Type 2» engine make Viking one of the most versatile hulls. Attack the enemy or cover your teammates – this hull will prove itself as a good and trustful one in any situation.",
                "Этот корпус воплощает в себе все самые современные наработки военной инженерии. Усиленная броня и гусеничная система второго поколения делают его великолепным универсалом. Корпус прекрасно подходит для решения любых боевых задач — от удержания высоты до лобовой атаки."),
            // H/titan.json:5-6, :9-10
            RscHull("titan",
                "Titan", "Титан",
                "Titan alloy armor plates combined with special geometry make this hull highly effective even against large-caliber weapons. With Titan, you can plunge into the thick of a battle without any hesitation. Please note that due to low speed this hull is not suitable for fast attacks behind enemy lines.",
                "Броня из сверхпрочного титанового сплава вкупе с грамотно спроектированной геометрией позволяет данному корпусу отлично противостоять даже крупнокалиберным пушкам. Танк, оборудованный данным корпусом, может без раздумий отправляться в самое пекло. Следует отметить, что из-за низкой скорости этот корпус непригоден для быстрых атак в тыл врага."),
            // H/mammoth.json:5-6, :9-10
            RscHull("mammoth",
                "Mammoth", "Мамонт",
                "This is not a tank – this is a fortress on tracks. Mammoth is the flagship among other hulls. Extremely heavy, strengthened with super-concrete this hull is slow, which does not prevent Mammoth from successfully fighting against several enemy tanks.",
                "Самоходная крепость на гусеничном ходу. Флагман среди танковых корпусов. Цельнолитой, тяжёлый, упрочнённый супербетоном, имеет низкую скорость, что не мешает ему с успехом противостоять одновременно нескольким вражеским орудиям."),

            // ── protection modules: the 2018 garage's thirteen single-source modules on the M4 ladder
            //    (GarageCatalog.Resistances.cs; protection modules design notes) ──
            .. ResistanceItems(),

            // ── paints (single level, never discounted) ──
            Paint("green",
                "Green", "Зелёный",
                "The factory coat every tank wears on its first day. Free, and it never goes out of style.",
                "Заводская краска, в которой каждый танк выходит в первый день. Бесплатно и никогда не выйдет из моды.",
                0, "#4c7a3c", "#8fd35f"),
            // Holiday was the classic garage's other starting paint (every new tanker began with Green and Holiday), so it stayed
            // when the owner kept only the official garage paints (2026-10-15); free like green. It came in with the paints folder
            // (2026-10-06, an "exotic" there): name, description and colour are that folder's. The client redirects its colour map
            // and picture by occasion (HolidayOccasion).
            Paint("holiday",
                "Holiday", "Праздник",
                "A unique and \"smart\" paint that can change its appearance depending on the occasion. On a regular day, it is simply a gray and white, checkered texture. But when a holiday kicks in, its appearance changes dramatically.",
                "Это уникальное «умное» покрытие умеет изменять свой вид в зависимости от конкретного повода. В обычный день это серо-белая клетка, но с наступлением праздника разительно преображается.",
                0, "#d8d8d8", "#d8d8d8"),
            Paint("sandstone",
                "Sandstone", "Песчаник",
                "Desert camouflage in warm sandy tones. Blends into dunes and ruins alike.",
                "Пустынный камуфляж в тёплых песочных тонах. Одинаково сливается с дюнами и руинами.",
                900, "#c2a26b", "#e8d6ad"),
            Paint("emerald",
                "Emerald", "Изумруд",
                "A rich green with a jewel-like shine. For tanks that deserve better than the factory coat.",
                "Насыщенный зелёный с блеском драгоценного камня. Для танков, заслуживших большего, чем заводская краска.",
                2_500, "#1f8a5b", "#6fe0aa"),
            // "nordic" (3 200) left on 2026-10-15 with the folder paints: the owner kept only the official Tanki Online garage
            // paints, and nordic was this project's own flat colour, no Tanki paint (SqliteDatabase.RetiredPaintRefunds).
            Paint("inferno",
                "Inferno", "Инферно",
                "Blazing red with tongues of orange flame. Warn your enemies before you arrive.",
                "Пылающий красный с языками оранжевого пламени. Предупредите врагов до своего появления.",
                6_500, "#b3261e", "#ff8c3a"),
            // Claude (owner request of 2026-10-25): this project's own animated paint, coral rings round the Claude logo that open
            // into a code editor typing in coral, white, blue and green (client/deploy/paints/make_claude_paint.cs draws the sheet).
            // Never sold: it drops from the container only, at the legendary rarity (ContainerPrizes "paint_claude").
            Paint("claude",
                "Claude", "Клод",
                "Coral, dark coral and white rings turn round the Claude logo, then open into code raining down in coral, white, blue and green. An animated paint from the container.",
                "Коралловые, тёмно-коралловые и белые кольца вращаются вокруг логотипа Claude, а затем раскрываются в дождь из кода — коралловый, белый, синий и зелёный. Анимированная краска из контейнера.",
                25_000, "#d97757", "#f5f0e8") with { Purchasable = false },
            // The six LineageTanks legendary paints (owner request of 2026-10-25): this project's own animated paints, drawn from
            // formulas by client/deploy/paints/make_legendary_paints.cs after the owner's GIFs. Never sold: they drop from the
            // container only, at the legendary rarity (ContainerPrizes "paint_lineage_legendary").
            Paint("bloodshard",
                "Bloodshard", "Кровавый осколок",
                "Dark crystal shards split by cracks that pulse with blood-red light. A legendary animated paint from the container.",
                "Тёмные кристаллы, расколотые трещинами, в которых пульсирует кроваво-красный свет. Легендарная анимированная краска из контейнера.",
                25_000, "#3a0d10", "#ff2d28") with { Purchasable = false },
            Paint("infernal_silk",
                "Infernal Silk", "Адский шёлк",
                "Black silk folding and flowing, its crests lit blood red. A legendary animated paint from the container.",
                "Чёрный шёлк струится складками, гребни которых горят кроваво-красным. Легендарная анимированная краска из контейнера.",
                25_000, "#140305", "#eb1e2d") with { Purchasable = false },
            Paint("ember_synapse",
                "Ember Synapse", "Тлеющий синапс",
                "Orange star-nodes burn and breathe on the dark, linked by faint flickering filaments. A legendary animated paint from the container.",
                "Оранжевые узлы-звёзды горят и дышат во тьме, связанные слабо мерцающими нитями. Легендарная анимированная краска из контейнера.",
                25_000, "#0c1416", "#ff7828") with { Purchasable = false },
            Paint("neon_mosaic",
                "Neon Mosaic", "Неоновая мозаика",
                "Blue and violet glass tiles drift and shift their hue between dark leading. A legendary animated paint from the container.",
                "Синие и фиолетовые стеклянные плитки плывут и меняют оттенок между тёмными швами. Легендарная анимированная краска из контейнера.",
                25_000, "#2a2fa8", "#966eff") with { Purchasable = false },
            Paint("phantom_static",
                "Phantom Static", "Фантомные помехи",
                "Grey streaks of static drift through black like a signal from nowhere. A legendary animated paint from the container.",
                "Серые полосы помех плывут сквозь черноту, словно сигнал из ниоткуда. Легендарная анимированная краска из контейнера.",
                25_000, "#0a0a0a", "#c8c8c8") with { Purchasable = false },
            Paint("silver_dune",
                "Silver Dune", "Серебряная дюна",
                "Stippled grey dunes roll under thin white wind lines. A legendary animated paint from the container.",
                "Серые дюны в крапинку перекатываются под тонкими белыми линиями ветра. Легендарная анимированная краска из контейнера.",
                25_000, "#3c3c3c", "#ebebeb") with { Purchasable = false },
            // The premium paint (owner request of 2026-10-25: the RSC premium account): drawn with the ProTLVK colormap
            // special/Premium.jpg (client/gamedata/protlvk_data/colormaps.json, entry "premium_account" on that file). Never sold: it is
            // given while the Premium Account runs and taken back when it ends (PremiumService.PaintId, PremiumSql). Not the id
            // "premium", which is on the removed folder-paint list the startup migration strips.
            Paint(Players.PremiumService.PaintId,
                "Premium", "Премиум",
                "The paint of Premium tankers. It is yours while your Premium Account is active and is taken back when it runs out.",
                "Краска премиум-танкистов. Она ваша, пока активен Премиум-аккаунт, и исчезает, когда он заканчивается.",
                0, ReferencePaintFallbackColor, ReferencePaintFallbackColor) with { Purchasable = false },

            // ── containers: the TankiVerse paints the container pool needs whose art the owner's colormap data has
            //    (DECISIONS C2, GarageCatalog.ReferencePaints.cs, docs/GARAGE_SPEC.md §10) ──
            .. ReferencePaints(),

            // ── the paints of the owner's paints folder (owner request of 2026-10-06): never sold, listed by the garage once owned
            //    (GarageCatalog.FolderPaints.cs; generated from server/tools/garage/paints_folder.json). None since 2026-10-15,
            //    when the owner kept only the official garage paints (the file says "removed") ──
            .. FolderPaintItems(),

            // ── supplies (price per unit; single level 0) — supplies rebuild (docs/SUPPLIES_SPEC.md §1.1; owner request of
            //    2026-09-24: TankiVerse parity, design D9): verbatim from server-main/inventory.json — name_en / name_ru,
            //    description_en / description_ru, price_m0, and rang_m0 (the wire's 1-based rank, getRang() + 1, JSONUtils.java:297,
            //    :409: 1 = recruit, 3 = gefreiter, 4 = corporal, 8 = master_sergeant). The ids stay the target's (repair_kit for the
            //    reference's "health", double_armor for "armor", nitro for "n2o": no database migration) and the catalog order is
            //    inventory.json's, which is the reference's slot order (GarageItemsLoader.java:37-39, :166-169). The global sale
            //    applies to them (IsDiscountable, design D10). ──
            Supply("repair_kit",
                "Repair Kit", "Аптечка",                                     // inventory.json:5-6
                "Gradually restores health.",                                // inventory.json:7
                "Постепенно восстанавливает здоровье.",                      // inventory.json:8
                150, "gefreiter"),                                           // price_m0 :11, rang_m0 "3" :12
            Supply("double_armor",
                "Double Armor", "Двойная защита",                            // inventory.json:17-18
                "Doubles protection.",                                       // inventory.json:19
                "Удваивает защиту.",                                         // inventory.json:20
                50, "corporal"),                                             // price_m0 :23, rang_m0 "4" :24
            Supply("double_damage",
                "Double Damage", "Двойная энергия",                          // inventory.json:29-30
                "Doubles damage.",                                           // inventory.json:31
                "Удваивает урон.",                                           // inventory.json:32
                50, "corporal"),                                             // price_m0 :35, rang_m0 "4" :36
            Supply("nitro",
                "Nitro", "Ускорение",                                        // inventory.json:41-42
                "Increases speed.",                                          // inventory.json:43
                "Увеличивает скорость.",                                     // inventory.json:44
                50, "corporal"),                                             // price_m0 :47, rang_m0 "4" :48
            // The mine's property strip: inventory.json:62-67 says damage "1200-2400", which disagrees with the roll the mine
            // really deals — mine.cfg minDamage 800 / maxDamage 1800 (server-main/configurations/runner/mine.cfg:34-43,
            // BattleMinesModel.java:35-39). The catalog publishes the real roll (design D15, a P3 fix of that data defect).
            Supply("mine",
                "Mine", "Мина",                                              // inventory.json:53-54
                "Undermines enemies.",                                       // inventory.json:55
                "Подрывает противников.",                                    // inventory.json:56
                50, "master_sergeant",                                       // price_m0 :59, rang_m0 "8" :60
                new Dictionary<string, double>(2, StringComparer.Ordinal) { ["damageMin"] = 800, ["damageMax"] = 1800 }),
            // goldbox port (owner request of 2026-09-24: TankiVerse parity, DECISIONS X3): the Gold Box supply, verbatim from
            // server-main/inventory.json:69-81 — id "gold", name_en/name_ru, description_en/description_ru, price_m0 "250",
            // rang_m0 "1" (recruit). Sixth in catalog order, which is the reference's slot 6. Using it drops a server-driven gold
            // box (BattleSupplyService). Owner request of 2026-11-05: it is bought from Warrant Officer 1 (the reference's rang_m0 "1",
            // a recruit, is not used).
            Supply("gold",
                "Gold Box", "Золотой ящик",                                  // inventory.json:70-71
                "Drops a gold box into battle.",                             // inventory.json:72
                "Сбрасывает золотой ящик в битву.",                          // inventory.json:73
                250, "warrant_officer_1"),                                   // price_m0 :76
        ];
    }

    private static GarageCatalogItem Turret(
        string id,
        string nameEn, string nameRu,
        string descriptionEn, string descriptionRu,
        int[] prices, string[] ranks,
        TurretCfg[] cfg)
    {
        if (prices.Length != cfg.Length || ranks.Length != cfg.Length)
        {
            throw new InvalidOperationException($"Turret '{id}': {prices.Length} prices, {ranks.Length} ranks, {cfg.Length} rows");
        }

        var modifications = ImmutableArray.CreateBuilder<GarageModification>(cfg.Length);
        for (var level = 0; level < cfg.Length; level++)
        {
            modifications.Add(TurretModification(id, level, prices[level], ranks[level], cfg[level]));
        }

        return new GarageCatalogItem(
            id,
            GarageCategories.Turret,
            new LocalizedTextDto(nameEn, nameRu),
            new LocalizedTextDto(descriptionEn, descriptionRu),
            modifications.MoveToImmutable(),
            null);
    }

    /// <summary>The garage modification of one hammer / vulcan row (<see cref="Turret"/>).</summary>
    private static GarageModification TurretModification(string id, int level, int price, string rank, TurretCfg c)
    {
        var stats = new Dictionary<string, double>(7, StringComparer.Ordinal)
        {
            // server-main/weapons/<id>.cfg, verbatim (docs/WEAPONS_SPEC.md §3.1, D-6): the damage roll in HP, and the reload
            // gate turned from the file's milliseconds into the seconds PlayerTank's reload cycle runs on.
            ["damageMin"] = c.MinDamage,
            ["damageMax"] = c.MaxDamage,
            ["reloadSeconds"] = c.ReloadMsec / MillisecondsPerSecond,

            // The two display numbers of the hammer's and the vulcan's own garage columns: the end of the distance falloff in
            // metres, and the impact force (the coefficient × 100). They were invented 0..100 bars until the balance update,
            // whose wiki gives both (docs/BALANCE_2017.md). The coefficient itself travels beside these stats on
            // GarageModification.ImpactCoeff, and the falloff on GarageModification.Weakening, never inside them.
            ["range"] = c.Weakening.ToM,
            ["impact"] = c.ImpactDisplay,

            // PHYSICS_SPEC.md §3 — degrees on the wire: turretRotationSpeed rad/s × 180/π and turretRotationAccel rad/s² × 180/π,
            // the same conversion the hull angles go through, undone by deg_to_rad in PlayerTank.apply_turret_stats.
            ["turnSpeed"] = c.TurretRotationSpeed * DegreesPerRadian,
            ["turnAcceleration"] = c.TurretRotationAccel * DegreesPerRadian,
        };
        AddDisplayStats(stats, id, level);
        return new GarageModification(
            level,
            price,
            rank,
            new ReadOnlyDictionary<string, double>(stats),
            // Combat only — ToDto() drops both, so the garage wire carries neither (docs/WEAPONS_SPEC.md §2.5).
            c.ImpactCoeff,
            Weakening: c.Weakening);
    }

    /// <summary>
    /// One RSC turret (docs/RSC_PORT_SPEC.md §2): its five generated rows (M0..M3 from RSC, M4 derived) (<c>GarageCatalog.Rsc.g.cs</c>) as garage
    /// modifications (<see cref="RscTurretModification"/>).
    /// </summary>
    private static GarageCatalogItem RscTurret(
        string id,
        string nameEn, string nameRu,
        string descriptionEn, string descriptionRu)
    {
        var rows = RscTurretRows(id) ?? throw new InvalidOperationException($"No RSC rows for turret '{id}' (GarageCatalog.Rsc.g.cs)");
        var modifications = ImmutableArray.CreateBuilder<GarageModification>(rows.Length);
        for (var level = 0; level < rows.Length; level++)
        {
            var row = rows[level];
            if (row.Level != level)
            {
                throw new InvalidOperationException($"RSC turret '{id}' row {level} carries level {row.Level}");
            }

            modifications.Add(RscTurretModification(level, row));
        }

        return new GarageCatalogItem(
            id,
            GarageCategories.Turret,
            new LocalizedTextDto(nameEn, nameRu),
            new LocalizedTextDto(descriptionEn, descriptionRu),
            modifications.MoveToImmutable(),
            null);
    }

    /// <summary>
    /// The garage modification of one generated turret row (<see cref="RscTurret"/>). Published: the damage roll,
    /// <c>reloadSeconds = reload / 1000</c>, the turret speed and acceleration in degrees, and the RSC client's
    /// modification table (<see cref="GarageModification.Properties"/>), which the garage shows.
    /// <see cref="GarageModification.ImpactCoeff"/> is the impact in points and <see cref="GarageModification.Mechanics"/>
    /// the rest of the RSC mechanics, both for combat only.
    /// </summary>
    private static GarageModification RscTurretModification(int level, RscTurretRow row)
    {
        var stats = new Dictionary<string, double>(5, StringComparer.Ordinal)
        {
            // The damage roll in HP against the hull's armor: damage.range, or damage.fixed per tick (spec §2, §4.1).
            ["damageMin"] = row.DamageMin,
            ["damageMax"] = row.DamageMax,
            // The shots-data reload (WP/WeaponObject.as:29-33) in the seconds PlayerTank's reload cycle runs on; 0 for the
            // tick weapons, whose press gate is their tick period (CombatService.ExpectedTickPeriodMs).
            ["reloadSeconds"] = row.ReloadMs / MillisecondsPerSecond,
            // PHYSICS_SPEC.md §3 — degrees on the wire, undone by deg_to_rad in PlayerTank.apply_turret_stats.
            ["turnSpeed"] = row.TurretRotationSpeed * DegreesPerRadian,
            ["turnAcceleration"] = row.TurretTurnAcceleration * DegreesPerRadian,
        };

        return new GarageModification(
            level,
            row.Price,
            row.RankId,
            new ReadOnlyDictionary<string, double>(stats),
            // Combat only — ToDto() drops both.
            row.Mechanics.ImpactForce,
            row.Mechanics,
            Properties: row.Table);
    }

    /// <summary>
    /// One RSC hull (docs/RSC_PORT_SPEC.md §5.1): its five generated rows (M0..M3 from RSC, M4 derived) as garage modifications
    /// (<see cref="RscHullModification"/>).
    /// </summary>
    private static GarageCatalogItem RscHull(
        string id,
        string nameEn, string nameRu,
        string descriptionEn, string descriptionRu)
    {
        var rows = RscHullRows(id) ?? throw new InvalidOperationException($"No RSC rows for hull '{id}' (GarageCatalog.Rsc.g.cs)");
        for (var level = 0; level < rows.Length; level++)
        {
            if (rows[level].Level != level)
            {
                throw new InvalidOperationException($"RSC hull '{id}' row {level} carries level {rows[level].Level}");
            }
        }

        if (rows.Length != 5)
        {
            throw new InvalidOperationException($"RSC hull '{id}' has {rows.Length} rows, expected M0..M4");
        }

        // Since 2026-11-05 a hull has levels 0..30 between its M0 and M4 rows (GarageCatalog.HullLevels.cs).
        return new GarageCatalogItem(
            id,
            GarageCategories.Hull,
            new LocalizedTextDto(nameEn, nameRu),
            new LocalizedTextDto(descriptionEn, descriptionRu),
            HullLevels(id, rows[0], rows[4]),
            null);
    }

    /// <summary>
    /// The garage modification of one generated hull row (<see cref="RscHull"/>): the armor and the physics, published in
    /// the units PHYSICS_SPEC.md §3 fixes (m/s, m/s², degrees, N per m/s, kg), with the RSC client's modification table
    /// (<see cref="GarageModification.Properties"/>), which the garage shows.
    /// </summary>
    private static GarageModification RscHullModification(int level, RscHullRow row)
    {
        var stats = new Dictionary<string, double>(10, StringComparer.Ordinal)
        {
            // The hull's max health: the RSC maxHealth (D5; the server value, C2), what CombatService starts a tank at
            // (GarageLoadoutSource) and what the RSC server damages against (K/battles/BattleTank.kt:42).
            ["armor"] = row.MaxHealth,

            // PHYSICS_SPEC.md §3 — m/s, m/s², degrees (from the RSC radians at full precision), N per m/s, kg.
            ["speed"] = row.Speed,
            ["acceleration"] = row.Acceleration,
            ["reverseAcceleration"] = row.ReverseAcceleration,
            ["sideAcceleration"] = row.SideAcceleration,
            ["turnSpeed"] = row.TurnSpeed * DegreesPerRadian,
            ["turnAcceleration"] = row.TurnAcceleration * DegreesPerRadian,
            ["reverseTurnAcceleration"] = row.ReverseTurnAcceleration * DegreesPerRadian,
            ["damping"] = row.Damping,
            ["massKg"] = row.MassKg,
        };
        return new GarageModification(level, row.Price, row.RankId, new ReadOnlyDictionary<string, double>(stats), Properties: row.Table);
    }

    private static GarageCatalogItem Paint(
        string id,
        string nameEn, string nameRu,
        string descriptionEn, string descriptionRu,
        int price, string color, string accent)
        => new(
            id,
            GarageCategories.Paint,
            new LocalizedTextDto(nameEn, nameRu),
            new LocalizedTextDto(descriptionEn, descriptionRu),
            [new GarageModification(0, price, "recruit", NoStats)],
            new PaintDto(color, accent));

    /// <summary>
    /// One supply: a single level 0 at <paramref name="unitPrice"/> per unit, bought from <paramref name="rankId"/> up (the
    /// reference's <c>rang_m0</c>, enforced by <see cref="GarageService.BuySupplyAsync"/>), with optional display
    /// <paramref name="stats"/> (only the mine has any).
    /// </summary>
    private static GarageCatalogItem Supply(
        string id,
        string nameEn, string nameRu,
        string descriptionEn, string descriptionRu,
        int unitPrice,
        string rankId,
        Dictionary<string, double>? stats = null)
        => new(
            id,
            GarageCategories.Supply,
            new LocalizedTextDto(nameEn, nameRu),
            new LocalizedTextDto(descriptionEn, descriptionRu),
            [new GarageModification(0, unitPrice, rankId, stats is null ? NoStats : new ReadOnlyDictionary<string, double>(stats))],
            null);
}
