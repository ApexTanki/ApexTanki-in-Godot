using Arena.Contracts.Players;

namespace Arena.Contracts.Battles;

/// <summary>
/// Battle (PROTOCOL.md). Each team holds <c>MaxPlayers / 2</c> players.
/// </summary>
/// <remarks>
/// <see cref="Theme"/> and <see cref="Night"/> are the theme and the night-mode toggle the host created the
/// battle with. They are published on every snapshot and upsert so all players see the same look and the
/// battle list can print the same caption — "Sandbox Autumn" plus a moon badge.
/// <para>
/// <see cref="Night"/> is always false for <see cref="BattleTheme.STORM"/>: that theme is already the darkest
/// the game has, and the create dialog does not offer night on top of it. The server normalises the pair on
/// creation, so a client never has to decide what "storm at night" would mean.
/// </para>
/// <para>
/// <see cref="Name"/> is the battle's title — what the host typed in the create form, normalised by the server
/// (<c>Battle.NormalizeName</c>: trimmed, whitespace collapsed, at most <see cref="CreateBattleRequest.MaxNameLength"/>
/// characters), or "&lt;map name&gt; &lt;MODE&gt;" when the host gave none. The server ALWAYS publishes a non-empty
/// one; the <c>""</c> default exists only so a DTO built by hand (a test, a tool) needs no name, and a client
/// still falls back to its own map caption when it reads an empty or absent <c>name</c>.
/// </para>
/// <para>
/// BATTLE SETTINGS (owner request of 2026-09-24: TankiVerse parity, BATTLE_SPEC.md §8) — what the host chose in the
/// create form, AFTER the server normalised it (BattleService.Create). Fixed for the battle's lifetime, published on
/// every snapshot and upsert so the lobby list, the details panel and the battle screen all read the same values:
/// <list type="bullet">
/// <item><see cref="MaxPlayers"/> — TOTAL seats. DM may be odd (the reference form's DM stepper runs 2..map max,
/// CreateBattleForm.as:763-765); a team battle is always even, each team holding <c>MaxPlayers / 2</c>.</item>
/// <item><see cref="TimeLimitSeconds"/> — the round's time limit in seconds, 0 = none (reference
/// <c>BattleInfo.time</c>; enforced by the round clock, BATTLE_SPEC.md §8.6).</item>
/// <item><see cref="ScoreLimit"/> — the round's score limit, 0 = none: kills of one player in DM and TDM, captured
/// flags of one team in CTF, points of one team in CP (reference <c>numKills</c> / <c>numFlags</c>; enforced by the
/// round clock, BATTLE_SPEC.md §8.6).</item>
/// <item><see cref="MinRank"/> / <see cref="MaxRank"/> — the rank indices (1..31) allowed to JOIN; enforced on
/// <c>battle.join</c> (<c>rank_out_of_range</c>).</item>
/// <item><see cref="AutoBalance"/> — team modes: a team may be joined only while it is not larger than the other
/// (<c>team_unbalanced</c>). Always false in DM.</item>
/// <item><see cref="FriendlyFire"/> — team modes: off (the default) means teammates take no damage from each other;
/// on means they do, and a teammate kill scores nothing (CombatService). Always false in DM.</item>
/// <item><see cref="PrivateBattle"/> — stored and shown only (no effect in the reference either).</item>
/// <item><see cref="ProBattle"/> — "No-supplies" (the create form's Supplies: Off): supplies cannot be used
/// (<c>supplies_disabled</c>).</item>
/// <item><see cref="Bonuses"/> — whether the supply crates drop — the create form's "Bonus boxes"; independent of
/// <see cref="ProBattle"/> since 2026-09-24 (default <c>!ProBattle</c> for a request that does not name it). The gold box
/// is not a bonus box (owner request of 2026-09-30, docs/HOTFIX_0_2_3.md): it follows <see cref="GoldDropZones"/> alone.</item>
/// <item><see cref="EquipmentChange"/> — the create form's "Rearm": whether equipment may be changed during the
/// battle (the in-battle garage reads it); forced false for the XP/BP, XP and BP formats.</item>
/// <item><see cref="Format"/> — the battle format; XP/BP, XP and BP restrict the equipment a player may join with
/// (<c>equipment_mismatch</c>).</item>
/// </list>
/// The defaults below exist only so a DTO built by hand (a test, a tool) needs none of them; the server always
/// writes every one.
/// </para>
/// <para>
/// <see cref="TimeLeftMs"/> (objectives fix pass, owner request of 2026-09-24: TankiVerse parity; BATTLE_SPEC.md §8.6) —
/// NOT a setting: the milliseconds left on the running round's clock at the moment this record was built, so the lobby
/// details panel can count the round down (the reference's battle info carries <c>timeCurrent</c> =
/// <c>getTimeLeft()</c>, server-main/.../json/JSONUtils.java:674, BattlefieldModel.java:236-238). 0 while the round is in
/// its finish window (the in-battle <c>battle.round.state</c> reads 0 then too); null — omitted from the JSON — when the
/// battle has no time limit, or when no round clock is wired (a DTO built by hand).
/// </para>
/// <para>
/// MAP SETTINGS (owner request of 2026-09-24: the create form's settings as per-mode drop-downs; BATTLE_SPEC.md §8) —
/// more settings, after <see cref="TimeLeftMs"/> so every positional construction keeps compiling:
/// <list type="bullet">
/// <item><see cref="GoldDropZones"/> — the create form's "Goldboxes" On / Off (default On), independent of
/// <see cref="Bonuses"/> (owner request of 2026-09-30, docs/HOTFIX_0_2_3.md: "a goldbox is not a bonus box"; the name is
/// that of the 2026-09-24 "Dropzones On / Off" row). Off: the battle has no gold box at all — no fund-driven gold, and
/// <c>/dropgold</c> and the Gold Box supply answer <c>no_gold_region</c> — while its supply crates are unaffected.</item>
/// <item><see cref="Protection"/> — whether the battle counts the tanks' protection modules (on by default).</item>
/// <item><see cref="DominationMode"/> — CTF only, stored and shown only: NOT IMPLEMENTED (an unresolved requirement).
/// Always false outside CTF.</item>
/// <item><see cref="BonusKinds"/> — the supply crates that may drop (owner request of 2026-10-10): a subset of "health" (repair
/// kit), "double_armor", "double_damage", "nitro" (double speed). Empty exactly when <see cref="Bonuses"/> is false; a record
/// that predates the field (null) allows all four.</item>
/// <item><see cref="Flashbang"/> — stored and shown only: NOT IMPLEMENTED (the game has no flashbang yet). Default true.</item>
/// <item><see cref="Overdrive"/> — whether the overdrive charges and may be activated (default true).</item>
/// </list>
/// </para>
/// </remarks>
public sealed record BattleDto(
    string Id,
    string MapId,
    string MapName,
    BattleMode Mode,
    int MaxPlayers,
    string HostPlayerId,
    DateTime CreatedAtUtc,
    IReadOnlyList<PlayerRefDto> Red,
    IReadOnlyList<PlayerRefDto> Blue,
    BattleTheme Theme = BattleTheme.SUMMER,
    bool Night = false,
    string Name = "",
    int TimeLimitSeconds = 0,
    int ScoreLimit = 0,
    int MinRank = 1,
    int MaxRank = CreateBattleRequest.MaxRankIndex,
    bool AutoBalance = false,
    bool FriendlyFire = false,
    bool PrivateBattle = false,
    bool ProBattle = false,
    bool Bonuses = true,
    bool EquipmentChange = true,
    BattleFormat Format = BattleFormat.NONE,
    int? TimeLeftMs = null,
    bool GoldDropZones = true,
    bool Protection = false,
    bool DominationMode = false,
    IReadOnlyList<string>? BonusKinds = null,
    bool Flashbang = true,
    bool Overdrive = true);
