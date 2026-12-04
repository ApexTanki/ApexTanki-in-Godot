namespace Arena.Contracts.Realtime;

// ── gold box (docs/PROTOCOL.md "Gold box"; owner request of 2026-09-24: TankiVerse parity, DECISIONS X1-X3) ────────────
// Positions are Godot metres (a Tanki point (x, y, z) in centimetres is (x, z, -y) x 0.01), like every other battle
// payload. The server owns the gold box end to end; a client only draws it and reports a touch.

/// <summary>
/// The kinds a server-driven bonus carries: the gold box and — supplies rebuild (docs/SUPPLIES_SPEC.md §1.8; owner request of
/// 2026-09-24: TankiVerse parity) — the four supply crates, spelled as the client's <c>BonusAssets.TYPES</c> keys. They are also
/// the bonus type names a map's regions carry once <c>MapRegistry</c> has mapped them from the map XML's spellings (<c>medkit</c> →
/// <c>health</c>, <c>armorup</c> → <c>double_armor</c>, <c>damageup</c> → <c>double_damage</c>, <c>nitro</c>, <c>crystal_100</c> →
/// <c>gold</c>), which is how a region says what it can hold (<c>BonusRegionCatalog</c>).
/// </summary>
public static class BonusKinds
{
    /// <summary>The gold box — <c>BonusType.GOLD</c> in the reference.</summary>
    public const string Gold = "gold";

    /// <summary>The repair crate — <c>BonusType.HEALTH</c>; its effect is the repair kit's (BonusTakeModel.java:59-73).</summary>
    public const string Health = "health";

    /// <summary>The double armour crate — <c>BonusType.ARMOR</c>.</summary>
    public const string DoubleArmor = "double_armor";

    /// <summary>The double damage crate — <c>BonusType.DAMAGE</c>.</summary>
    public const string DoubleDamage = "double_damage";

    /// <summary>The nitro crate — <c>BonusType.NITRO</c>.</summary>
    public const string Nitro = "nitro";

    /// <summary>
    /// The container (owner request of 2026-10-14: "containers dropping from the sky like gold boxes — the siren first, then the
    /// drop — sometimes an ordinary gold box, sometimes a container; the taker's garage gets one container"). NOT in the
    /// reference and NOT a map region type: when the fund calls for a gold box the server sometimes announces a container instead,
    /// with the gold box's whole flow (siren, 28 s, the gold regions, the fall — docs/DROP_ZONES_SPEC.md §11). It pays no crystals and
    /// gives no effect — its pickup adds one default container (<c>container_0</c>) to the taker's garage.
    /// </summary>
    public const string Container = "container";

    /// <summary>
    /// The crystal box (owner request of 2026-11-04, the Christmas map: "crystal boxes must fall every 15 seconds in the zones
    /// outlined in blue … 10 crystals each, not 1000; do not touch the gold boxes"). A map region type (<c>&lt;bonus-type&gt;crystal</c>):
    /// the server drops one box into every crystal ZONE (the regions sharing a <c>name</c>) on a 15 s clock, at a random point of
    /// the zone, with no announcement and no line; its pickup pays the taker 10 crystals. The reference has the kind but never
    /// drops it ("Crystal drops are disabled", BonusesSpawnService.java:181-183).
    /// </summary>
    public const string Crystal = "crystal";
}

/// <summary>Why a gold box was announced (<see cref="GoldAnnouncedPayload.Source"/>).</summary>
public static class GoldSources
{
    /// <summary>The battle fund crossed its gold threshold — <c>spawnBonus(GOLD)</c> from <c>updatedFund</c> (BonusesSpawnService.java:452-467).</summary>
    public const string Fund = "fund";

    /// <summary>A player used the Gold Box supply — <c>spawnInventoryGold</c> (InventoryController.java:86-94).</summary>
    public const string Supply = "supply";

    /// <summary>
    /// An admin typed <c>/dropgold</c> in the battle chat — the reference's <c>/spawngold N</c>, N ×
    /// <c>spawnBonus(GOLD)</c> (BattlefieldChatModel.java:190-195) → <c>spawnGoldBonus(true)</c>, the fund's "soon" line
    /// (docs/CHAT_COMMANDS_SPEC.md §3.5; the value is ASSUMPTION A16).
    /// </summary>
    public const string Command = "command";
}

/// <summary>Why a bonus left the battle without a taker (<see cref="BonusRemovedPayload.Reason"/>).</summary>
public static class BonusRemovedReasons
{
    /// <summary>Its lifetime ran out — <c>remove_bonus</c> (BonusesScheduler.java:16-43).</summary>
    public const string Expired = "expired";

    /// <summary>The round finished — <c>battleFinish</c> clears <c>activeBonuses</c> (BattlefieldModel.java:206-214).</summary>
    public const string Finish = "finish";
}

/// <summary>
/// <c>battle.gold.announced</c>: a gold box will fall at <paramref name="Position"/> in <paramref name="DropInMs"/> (28 000
/// when fresh; less in a late joiner's <see cref="BonusStatePayload"/>). <paramref name="RegionIndex"/> is the map region's
/// 0-based document index (the client's <c>Bonus_%03d</c>) and <paramref name="RegionMin"/> / <paramref name="RegionMax"/>
/// its box, so the client finds the floor under it without depending on its own region list.
/// <paramref name="PlayerId"/> / <paramref name="PlayerName"/> name the supply's user and are absent for a fund gold.
/// <paramref name="Kind"/> is what is coming: <see cref="BonusKinds.Gold"/> (always, but for a fund drop the server rolled a
/// container for) or <see cref="BonusKinds.Container"/> (owner request of 2026-10-14); its <c>BonusId</c> is
/// <c>&lt;kind&gt;_&lt;n&gt;</c>.
/// </summary>
public sealed record GoldAnnouncedPayload(
    string BattleId,
    string BonusId,
    int RegionIndex,
    Vector3Dto Position,
    Vector3Dto RegionMin,
    Vector3Dto RegionMax,
    int DropInMs,
    string Source,
    string? PlayerId = null,
    string? PlayerName = null,
    string Kind = BonusKinds.Gold);

/// <summary>
/// <c>battle.bonus.spawned</c>: the bonus is released at <paramref name="Position"/> and falls from there; it lives
/// <paramref name="LifetimeMs"/> from its release and is <paramref name="AgeMs"/> old now (0 when fresh, the time since the
/// release in a late joiner's <see cref="BonusStatePayload"/>).
/// </summary>
public sealed record BonusSpawnedPayload(
    string BattleId,
    string BonusId,
    string Kind,
    int RegionIndex,
    Vector3Dto Position,
    Vector3Dto RegionMin,
    Vector3Dto RegionMax,
    int LifetimeMs,
    int AgeMs);

/// <summary><c>battle.bonus.taken</c>: <paramref name="PlayerId"/> took the bonus; <paramref name="Crystals"/> is what it paid (1000 for gold).</summary>
public sealed record BonusTakenPayload(
    string BattleId,
    string BonusId,
    string Kind,
    string PlayerId,
    string? PlayerName,
    int Crystals);

/// <summary><c>battle.bonus.removed</c>: the bonus (or an announced gold box) is gone; <paramref name="Reason"/> is a <see cref="BonusRemovedReasons"/> value.</summary>
public sealed record BonusRemovedPayload(string BattleId, string BonusId, string Reason);

/// <summary><c>battle.bonus.state</c>: the joiner's snapshot of the golds being announced and the bonuses out now.</summary>
public sealed record BonusStatePayload(
    string BattleId,
    IReadOnlyList<GoldAnnouncedPayload> Pending,
    IReadOnlyList<BonusSpawnedPayload> Bonuses);

/// <summary><c>battle.bonus.take</c> (client → server): the bonus the local tank touched.</summary>
public sealed record BonusTakeRequest(string? BonusId);

/// <summary><c>battle.bonus.refused</c> (server → the sender): the take of <paramref name="BonusId"/> was refused with <paramref name="Code"/>.</summary>
public sealed record BonusRefusedPayload(string BattleId, string BonusId, string Code);
