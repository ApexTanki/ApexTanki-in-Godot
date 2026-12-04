using System.Collections.Immutable;
using Arena.Contracts.Battles;
using Arena.Contracts.Maps;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using BonusKindNames = Arena.Contracts.Realtime.BonusKinds;

namespace Arena.Server.Battles;

/// <summary>
/// The normalised settings of one battle — every control of the reference create form after the server has applied
/// the reference server's clamps (owner request of 2026-09-24: TankiVerse parity, BATTLE_SPEC.md §8). Immutable and
/// fixed for the battle's lifetime; <see cref="Battle"/> keeps one and publishes it on every <see cref="BattleDto"/>.
/// The meaning of each field is documented on <see cref="BattleDto"/>.
/// </summary>
public sealed record BattleSettings(
    int TimeLimitSeconds,
    int ScoreLimit,
    int MinRank,
    int MaxRank,
    bool AutoBalance,
    bool FriendlyFire,
    bool PrivateBattle,
    bool ProBattle,
    bool Bonuses,
    bool EquipmentChange,
    BattleFormat Format,
    bool GoldDropZones,
    bool Protection,
    bool DominationMode,
    ImmutableArray<string> BonusKinds = default,
    bool Flashbang = true,
    bool Overdrive = true)
{
    /// <summary>The lowest rank index (Recruit).</summary>
    public const int MinRankIndex = 1;

    /// <summary>
    /// The supply crates the create form's Bonus boxes group offers, in its order: repair kit, double armor, double damage and
    /// double speed (owner request of 2026-10-10). They are the four <see cref="BonusKinds"/> of the reference's crate roll;
    /// the gold box is not one of them (<see cref="GoldDropZones"/>).
    /// </summary>
    public static ImmutableArray<string> AllBonusKinds { get; } =
        [BonusKindNames.Health, BonusKindNames.DoubleArmor,
            BonusKindNames.DoubleDamage, BonusKindNames.Nitro];

    /// <summary>
    /// The crates that may drop in this battle: <see cref="AllBonusKinds"/> or a subset of it, empty when
    /// <see cref="Bonuses"/> is false. A settings value built without the list (<c>default</c>) allows all of them, which is
    /// what every battle did before the setting.
    /// </summary>
    public ImmutableArray<string> EnabledBonusKinds => !Bonuses ? [] : BonusKinds.IsDefault ? AllBonusKinds : BonusKinds;

    /// <summary>
    /// What a battle built without a request carries (tests, tools): the reference form's defaults for a Deathmatch
    /// — 15 minutes (CreateBattleForm.as:422), no score limit, every rank, no PRO, format "Without Format" and
    /// equipment change on (:389-390). AutoBalance and FriendlyFire are team-mode options and read false here. The
    /// map settings of 2026-09-24 take the create form's own defaults: gold drop zones on, protection on (protection modules,
    /// 2026-10-25), domination mode off.
    /// </summary>
    public static BattleSettings Default { get; } = new(
        CreateBattleRequest.DefaultTimeLimitSeconds, 0, MinRankIndex, CreateBattleRequest.MaxRankIndex,
        AutoBalance: false, FriendlyFire: false, PrivateBattle: false, ProBattle: false, Bonuses: true,
        EquipmentChange: true, BattleFormat.NONE,
        GoldDropZones: true, Protection: true, DominationMode: false,
        BonusKinds: AllBonusKinds, Flashbang: true, Overdrive: true);

    /// <summary>
    /// Whether supply crates drop in this battle: the reference creates its bonus spawner only when <c>!isPaid || inventory</c>
    /// (server-main/.../battles/BattlefieldModel.java:112-115). Since the map-settings request of 2026-09-24 the create
    /// form's "Bonus boxes" drop-down sets <see cref="Bonuses"/> on its own, independent of <see cref="ProBattle"/> (Supplies)
    /// — the later original client keeps the two apart as <c>withoutBonuses</c> / <c>withoutSupplies</c>
    /// (client-to-original BattlefieldCC.as, InventoryModel.as:171) — so this is the same flag under the name the drop code
    /// reads. It no longer covers the gold box, which the reference's single spawner ran as well: owner request of
    /// 2026-09-30 (docs/HOTFIX_0_2_3.md), "a goldbox is not a bonus box" — the gold box follows <see cref="GoldDropZones"/> alone.
    /// </summary>
    public bool BonusesEnabled => Bonuses;

    /// <summary>Whether <paramref name="rank"/> (1..31) may join: inside [<see cref="MinRank"/>, <see cref="MaxRank"/>].</summary>
    public bool AllowsRank(int rank) => rank >= MinRank && rank <= MaxRank;

    /// <summary>
    /// Whether a tank of <paramref name="loadout"/> may join under <see cref="Format"/> — the reference's team-join
    /// check (server-main/.../lobby/LobbyManager.java:905-932), case-insensitive on the item ids exactly like its
    /// <c>equalsIgnoreCase</c>:
    /// <list type="bullet">
    /// <item><see cref="BattleFormat.XP_BP"/> (1): hull hornet or wasp, turret railgun;</item>
    /// <item><see cref="BattleFormat.XP"/> (2): hull hornet, turret railgun;</item>
    /// <item><see cref="BattleFormat.BP"/> (3): hull wasp, turret railgun;</item>
    /// <item>"Without Format" (0) and Parkour (4): anything.</item>
    /// </list>
    /// A player whose garage could not be read (a null loadout) cannot prove the equipment and is refused in a
    /// restricted format — ASSUMPTION (the reference always had the garage in memory).
    /// </summary>
    public bool AllowsLoadout(TankLoadoutDto? loadout)
    {
        if (Format is BattleFormat.NONE or BattleFormat.PARKOUR)
        {
            return true;
        }

        if (loadout is null || !IsItem(loadout.TurretId, RailgunId))
        {
            return false;
        }

        return Format switch
        {
            BattleFormat.XP_BP => IsItem(loadout.HullId, HornetId) || IsItem(loadout.HullId, WaspId),
            BattleFormat.XP => IsItem(loadout.HullId, HornetId),
            BattleFormat.BP => IsItem(loadout.HullId, WaspId),
            _ => true,
        };
    }

    private const string RailgunId = "railgun";
    private const string HornetId = "hornet";
    private const string WaspId = "wasp";

    private static bool IsItem(string? itemId, string expected)
        => string.Equals(itemId?.Trim(), expected, StringComparison.OrdinalIgnoreCase);

    /// <summary>
    /// Normalises the settings half of a <c>battle.create</c> request for <paramref name="map"/> and
    /// <paramref name="mode"/>, following the reference server's creation code rule for rule
    /// (server-main/.../lobby/LobbyManager.java: DOM :567-643, CTF :679-755, TDM :757-833, DM :1018-1097). A missing
    /// field takes the reference create form's default. Returns null and sets <paramref name="errorCode"/> only for a
    /// rank range the reference refuses; every other out-of-range value is clamped, as the reference clamps it.
    /// </summary>
    /// <param name="creatorRank">
    /// The creator's rank index (1..31), or null when the caller has no player behind the request (tests, tools) — then
    /// the "creator must fit the range" rule is skipped.
    /// </param>
    public static BattleSettings? Resolve(CreateBattleRequest request, MapInfoDto map, BattleMode mode, int? creatorRank,
        out string? errorCode)
    {
        ArgumentNullException.ThrowIfNull(request);
        ArgumentNullException.ThrowIfNull(map);
        errorCode = null;

        // Rank range. The slider's bounds are the map's range capped to 1..31 (CreateBattleForm.as:677-689); a request
        // that names no range gets that whole span, so a client that predates the field opens its battle to everyone
        // the map allows.
        var floor = Math.Max(MinRankIndex, map.MinRank);
        var ceiling = Math.Min(CreateBattleRequest.MaxRankIndex, map.MaxRank <= 0 ? CreateBattleRequest.MaxRankIndex : map.MaxRank);
        var minRank = request.MinRank ?? floor;
        var maxRank = request.MaxRank ?? ceiling;

        // `if (battle.maxRank < battle.minRank) battle.maxRank = battle.minRank;` (LobbyManager.java:612-614).
        if (maxRank < minRank)
        {
            maxRank = minRank;
        }

        // Refused silently by the reference (`return;`): maxRank > 31 (:637-639), map.minRank > minRank (:631-633),
        // creator below the range (`rang + 1 < minRank`, :628-630). The port answers invalid_rank_range instead of
        // saying nothing, and adds three checks the reference left to its client's slider (SelectRank.as:38-95,
        // CreateBattleForm.as:677-689) — hardening, BATTLE_SPEC.md §8.7: a range below rank 1, a range above the map's
        // own maximum, and a creator ABOVE the range.
        if (minRank < floor || maxRank > ceiling)
        {
            errorCode = ErrorCodes.InvalidRankRange;
            return null;
        }

        if (creatorRank is int rank && (rank < minRank || rank > maxRank))
        {
            errorCode = ErrorCodes.InvalidRankRange;
            return null;
        }

        // Limits. `time <= 0 && limit <= 0` → the default time (LobbyManager.java:808-811 TDM, :1052-1055 DM; the CTF
        // and DOM paths write 15 — seconds — a unit bug, CreateBattleRequest.DefaultTimeLimitSeconds). Then the clamps
        // to 59 940 s (:634-636) and 999 (:625-627). A negative value is treated as 0, which the form cannot send.
        var time = Math.Clamp(request.TimeLimitSeconds ?? CreateBattleRequest.DefaultTimeLimitSeconds, 0,
            CreateBattleRequest.MaxTimeLimitSeconds);
        var score = Math.Clamp(request.ScoreLimit ?? 0, 0, CreateBattleRequest.MaxScoreLimit);
        if (time <= 0 && score <= 0)
        {
            time = CreateBattleRequest.DefaultTimeLimitSeconds;
        }

        // Format. `if (battleFormat != 0 && battleFormat != 4) equipmentChange = false;` (LobbyManager.java:608-610); the
        // server applies it whatever a client sent.
        var format = TryParseFormat(request.Format, out var parsed) ? parsed : BattleFormat.NONE;
        var restrictedFormat = format is not (BattleFormat.NONE or BattleFormat.PARKOUR);
        var equipmentChange = !restrictedFormat && (request.EquipmentChange ?? true);

        // Team options: the form shows them only in team modes (triggerTypeGame, CreateBattleForm.as:747-833) and the
        // reference DM message does not carry them (BattleSelectModel.as:905-908). Defaults: autobalance on, friendly
        // fire off (:453-454).
        var teamMode = BattleService.IsTeamMode(mode);
        var autoBalance = teamMode && (request.AutoBalance ?? true);
        var friendlyFire = teamMode && (request.FriendlyFire ?? false);

        // PRO ("No-supplies", the form's Supplies: Off) and Bonus boxes, independent since the map settings of 2026-09-24
        // (the original's withoutSupplies / withoutBonuses, BattlefieldCC.as). A request that says nothing about bonuses
        // keeps the reference coupling: ticking PRO unticks Bonuses (`inventoryCheck.checked = !payCheck.checked`,
        // CreateBattleForm.as:543), and a battle that is not PRO has them (`inventory = false`, BattleSelectModel.as:826-842).
        var pro = request.ProBattle ?? false;
        var bonuses = request.Bonuses ?? !pro;

        // Bonus kinds (owner request of 2026-10-10: the Bonus boxes group of the create form): the crates that may drop. A
        // request without the list allows all four; one with it keeps the known kinds, once each, in the form's order. A battle
        // left with none — every box unticked — has no bonus boxes at all, and a battle without bonus boxes has no kinds, so the
        // flag and the list never disagree whatever a client sent.
        var bonusKinds = request.BonusKinds is null
            ? AllBonusKinds
            : [.. AllBonusKinds.Where(kind => request.BonusKinds.Contains(kind, StringComparer.OrdinalIgnoreCase))];
        bonuses = bonuses && bonusKinds.Length > 0;
        if (!bonuses)
        {
            bonusKinds = [];
        }

        // Map settings (owner request of 2026-09-24: per-mode drop-downs, BATTLE_SPEC.md §8.1); none is in the reference
        // form. A setting the mode does not offer takes its "outside" value whatever was sent, so a choice made under
        // another mode is never applied:
        // - Goldboxes On (default) / Off — every mode, independent of Bonus boxes (owner request of 2026-09-30,
        //   docs/HOTFIX_0_2_3.md); Off means no gold box at all. Until then the row was "Dropzones On / Off".
        // - Protection On (default) / Off — every mode: Off makes the battle ignore the tanks' protection modules
        //   (CombatLoadout.ForProtection; protection modules design notes).
        // - Domination mode — CTF only, stored only: NOT IMPLEMENTED, an unresolved requirement (in the reference
        //   "Domination" is the Control Points mode itself, DominationModel.java); false everywhere else.
        var goldDropZones = request.GoldDropZones ?? true;
        var protection = request.Protection ?? true;
        var dominationMode = mode == BattleMode.CTF && (request.DominationMode ?? false);
        // The Features group of the create form (owner request of 2026-10-10): Flashbang (stored only: no flashbang
        // exists yet) and Overdrive, each on by default and offered in every mode. The group's own switch is the form's:
        // both off is "Features Off", which is the same two flags on the wire.
        var flashbang = request.Flashbang ?? true;
        var overdrive = request.Overdrive ?? true;

        return new BattleSettings(
            time,
            score,
            minRank,
            maxRank,
            autoBalance,
            friendlyFire,
            request.PrivateBattle ?? false,
            pro,
            bonuses,
            equipmentChange,
            format,
            goldDropZones,
            protection,
            dominationMode,
            bonusKinds,
            flashbang,
            overdrive);
    }

    /// <summary>
    /// Parses one of <see cref="BattleFormat"/>'s names, case-insensitively and trimmed. Digits are refused for the
    /// same reason <c>BattleService.TryParseMode</c> refuses them: <see cref="Enum.TryParse{TEnum}(string, bool, out TEnum)"/>
    /// would accept any number.
    /// </summary>
    public static bool TryParseFormat(string? raw, out BattleFormat format)
    {
        format = BattleFormat.NONE;
        if (string.IsNullOrWhiteSpace(raw))
        {
            return false;
        }

        var text = raw.Trim();
        if (char.IsDigit(text[0]) || text[0] == '-')
        {
            return false;
        }

        return Enum.TryParse(text, ignoreCase: true, out format) && Enum.IsDefined(format);
    }
}
