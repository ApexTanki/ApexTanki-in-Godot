using System.Text.Json.Serialization;

namespace Arena.Contracts.Battles;

/// <summary>
/// Payload of the <c>battle.create</c> message. <c>Mode</c> and <c>Theme</c> are kept as raw strings so an
/// unsupported value maps to a result the caller chooses instead of a deserialisation failure — for the mode
/// that is <c>invalid_mode</c>, and for the cosmetic theme it is the default (BattleService.Create).
/// <c>Night</c> is the night-mode toggle; it is ignored for the STORM theme, which does not allow it.
/// <para>
/// <c>Name</c> is the battle's title as the create form shows it (original client: CreateBattleForm.as, the
/// <c>nameGame</c> input). It is OPTIONAL and never fails the call, for the same reason the theme does not: a
/// title is cosmetic. The server trims it, collapses every run of whitespace to one space, drops control
/// characters and keeps at most <see cref="MaxNameLength"/> characters; a missing, empty or whitespace-only
/// name becomes "&lt;map name&gt; &lt;MODE&gt;" (see <c>Battle.NormalizeName</c>). A client that predates the field
/// simply omits it and still gets a named battle.
/// </para>
/// <para>
/// BATTLE SETTINGS (owner request of 2026-09-24: TankiVerse parity, BATTLE_SPEC.md §8). Every field after
/// <c>Name</c> is one control of the reference create form (client-main/src/forms/battlelist/CreateBattleForm.as)
/// and one field of its <c>try_create_battle_*</c> messages (alternativa/tanks/model/BattleSelectModel.as:845-908).
/// All of them are OPTIONAL: a missing one takes the reference form's default, so a client that predates them (an
/// older lobby, <c>tools/mp_client.gd</c>) still creates a battle. None of them is ever a reason for
/// <c>invalid_payload</c> except a value of the wrong JSON type. The server normalises and clamps them the way the
/// reference server does (LobbyManager.java:567-643, :679-755, :757-833, :1018-1097) — see BattleService.Create:
/// <list type="bullet">
/// <item><c>MaxPlayers</c> — TOTAL seats. The reference sends the DM player count, or the TEAM SIZE for team modes;
/// this wire keeps the total it always carried, so a team battle sends teamSize × 2.</item>
/// <item><c>TimeLimitSeconds</c> — the reference <c>time</c>, in seconds (<c>minutes.value * 60</c>,
/// CreateBattleForm.as:286-289); 0 = no time limit.</item>
/// <item><c>ScoreLimit</c> — the reference <c>numKills</c> (DM/TDM "Destroy limit"), <c>numFlags</c> (CTF
/// "Flag limit") or <c>numPointsScore</c> (CP "Score"); 0 = no score limit.</item>
/// <item><c>MinRank</c> / <c>MaxRank</c> — the rank range, 1-based rank indices (1 = Recruit … 31 = Legend, the
/// reference's <c>minRang</c>/<c>maxRang</c>).</item>
/// <item><c>AutoBalance</c>, <c>FriendlyFire</c> — team modes only.</item>
/// <item><c>PrivateBattle</c> — stored and published only; it has no effect in the reference either.</item>
/// <item><c>ProBattle</c> — the reference <c>pay</c> flag, labelled "No-supplies" (en/Text.as
/// <c>BATTLE_CREATE_PANEL_CHECKBOX_PAY_BATTLE</c>): supplies cannot be used in the battle. The create form's
/// "Supplies" drop-down (owner request of 2026-09-24, map settings) sends its inverse here: Supplies Off = true.</item>
/// <item><c>Bonuses</c> — whether the supply crates drop: the form's "Bonus boxes" drop-down. Independent of
/// <c>ProBattle</c> since the map-settings request of 2026-09-24, as the later original client keeps them apart
/// (<c>withoutBonuses</c> / <c>withoutSupplies</c>, client-to-original BattlefieldCC.as); a request WITHOUT the field
/// keeps the reference coupling, <c>!ProBattle</c> (ticking PRO unticks Bonuses, CreateBattleForm.as:543). The reference
/// wire carries its inverse, <c>inventory</c> = without bonuses (LobbyManager.java:649-650); this wire carries the
/// positive flag. It no longer covers the gold box (owner request of 2026-09-30, docs/HOTFIX_0_2_3.md: "a goldbox is not
/// a bonus box"): that follows <c>GoldDropZones</c> alone.</item>
/// <item><c>EquipmentChange</c> — the checkbox the format combo controls: the form's "Rearm" drop-down (the original's
/// <c>reArmorEnabled</c>, BattlefieldCC.as).</item>
/// <item><c>Format</c> — one of <see cref="BattleFormat"/>'s names; a missing or unrecognised one falls back to
/// <see cref="BattleFormat.NONE"/> ("Without Format", the combo's first item), like the theme.</item>
/// </list>
/// MAP SETTINGS (owner request of 2026-09-24: the create form's settings become drop-downs, per game mode). Three more
/// OPTIONAL fields, none of them in the reference form (BATTLE_SPEC.md §8.1), normalised per mode by
/// <c>BattleSettings.Resolve</c> so a value a mode does not offer is never applied:
/// <list type="bullet">
/// <item><c>GoldDropZones</c> — the form's "Goldboxes" On / Off (default true), independent of <c>Bonuses</c> (owner
/// request of 2026-09-30, docs/HOTFIX_0_2_3.md; the field keeps the name of the 2026-09-24 "Dropzones On / Off" row).
/// False means no gold box at all: no fund-driven gold, and <c>/dropgold</c> and the Gold Box supply answer
/// <c>no_gold_region</c>.</item>
/// <item><c>Protection</c> — default true: off makes the battle ignore the tanks' protection modules
/// (protection modules design notes).</item>
/// <item><c>DominationMode</c> — CTF only, stored and published only (default false): NOT IMPLEMENTED, an unresolved
/// requirement (no such behaviour exists in the project or in the reference).</item>
/// </list>
/// BONUS KINDS AND FEATURES (owner request of 2026-10-10: the create form's Bonus boxes and Features groups). Three more
/// OPTIONAL fields, all offered in every mode:
/// <list type="bullet">
/// <item><c>BonusKinds</c> — which supply crates may drop: any of the four kinds ("health" = repair
/// kit, "double_armor", "double_damage", "nitro" = double speed); a missing field means all four, an unknown name is dropped.
/// A battle that ends up with none has <c>Bonuses</c> false — the "all unticked switches Bonus boxes off" rule is the server's
/// as well as the form's, and <c>Bonuses</c> false empties the list. The gold box is not one of them (<c>GoldDropZones</c>).</item>
/// <item><c>Flashbang</c> — whether the flashbang may be used (default true). NOT IMPLEMENTED: no flashbang exists in the game
/// yet, so the flag is stored and published only.</item>
/// <item><c>Overdrive</c> — whether the overdrive charge and its activation work (default true); a battle that has it off
/// refuses <c>battle.overdrive</c> and sends no charge.</item>
/// </list>
/// Integers go through <see cref="LenientInt32JsonConverter"/> because Godot writes a JSON number as a float
/// (8.0) when it came from a float Variant.
/// </para>
/// </summary>
public sealed record CreateBattleRequest(
    string? MapId,
    string? Mode,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? MaxPlayers,
    string? Theme,
    bool? Night,
    string? Name = null,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? TimeLimitSeconds = null,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? ScoreLimit = null,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? MinRank = null,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? MaxRank = null,
    bool? AutoBalance = null,
    bool? FriendlyFire = null,
    bool? PrivateBattle = null,
    bool? ProBattle = null,
    bool? Bonuses = null,
    bool? EquipmentChange = null,
    string? Format = null,
    bool? GoldDropZones = null,
    bool? Protection = null,
    bool? DominationMode = null,
    IReadOnlyList<string>? BonusKinds = null,
    bool? Flashbang = null,
    bool? Overdrive = null)
{
    /// <summary>
    /// The longest battle name the server keeps, counted in characters (Unicode code points, not UTF-16 units).
    /// The original create form limits its name input the same way: <c>nameGame.maxChars = 25</c>
    /// (client-main/src/forms/battlelist/CreateBattleForm.as:376).
    /// </summary>
    public const int MaxNameLength = 25;

    /// <summary>
    /// The time limit a battle gets when the request names neither a time nor a score limit, in seconds: the
    /// reference server's fallback <c>battle.time = 900</c> (server-main/.../lobby/LobbyManager.java:808-811 TDM,
    /// :1052-1055 DM). Its CTF and CP paths write <c>time = 15</c> instead (:730-733, :618-621) — fifteen SECONDS, a
    /// unit bug (the form's default is 15 MINUTES, CreateBattleForm.as:422); the port uses 900 for every mode.
    /// </summary>
    public const int DefaultTimeLimitSeconds = 900;

    /// <summary>
    /// The longest time limit, in seconds: 999 minutes (the form's stepper maximum, CreateBattleForm.as:421) — the
    /// reference server's clamp <c>if (battle.time &gt; 59940) battle.time = 59940</c> (LobbyManager.java:634-636).
    /// </summary>
    public const int MaxTimeLimitSeconds = 59_940;

    /// <summary>
    /// The largest score limit: the form's steppers stop at 999 (CreateBattleForm.as:424, :426, :428) and the reference
    /// server clamps <c>numKills &gt; 999</c> to 999 (LobbyManager.java:625-627).
    /// </summary>
    public const int MaxScoreLimit = 999;

    /// <summary>
    /// The highest rank index a range may name: 31 (Legend). The reference server refuses <c>maxRank &gt; 31</c>
    /// (LobbyManager.java:637-639) and its slider runs 1..31 (CreateBattleForm.as:437-438).
    /// </summary>
    public const int MaxRankIndex = 31;

    /// <summary>
    /// The widest rank range the form's slider allows: <c>_maxRangRange = 28</c>
    /// (client-main/src/controls/slider/SelectRank.as:13). Enforced by the client's slider; the server does not check
    /// it, exactly like the reference server.
    /// </summary>
    public const int MaxRankSpread = 28;
}
