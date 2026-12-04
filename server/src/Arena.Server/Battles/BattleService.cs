using System.Collections.Immutable;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>Result of <see cref="BattleService.Create"/>.</summary>
public sealed record CreateBattleResult(string? ErrorCode, BattleDto? Battle)
{
    public bool IsSuccess => Battle is not null;
}

/// <summary>
/// Result of <see cref="BattleService.Join"/>. <see cref="LeftBattle"/> is set only when the player was removed
/// from a <em>different</em> battle first (a team switch inside the same battle produces a single upsert).
/// </summary>
public sealed record JoinBattleResult(string? ErrorCode, BattleDto? Joined, Team Team, BattleDto? LeftBattle)
{
    public bool IsSuccess => Joined is not null;
}

/// <summary>Result of <see cref="BattleService.Leave"/> / <see cref="BattleService.RemovePlayer"/> / <see cref="BattleService.StopSpectating"/>.</summary>
public sealed record LeaveBattleResult(string BattleId, BattleDto Battle);

/// <summary>Who is in a battle (<see cref="BattleService.TryGetHeadcount"/>): humans and bots per side, and its spectators.</summary>
public readonly record struct BattleHeadcount(int HumansRed, int HumansBlue, int BotsRed, int BotsBlue, int Spectators)
{
    public int Humans => HumansRed + HumansBlue;
}

/// <summary>Result of <see cref="BattleService.Spectate"/> (spectator mode, 0.2.1): the watched battle's record, or an error code.</summary>
public sealed record SpectateBattleResult(string? ErrorCode, BattleDto? Battle)
{
    public bool IsSuccess => Battle is not null;
}

/// <summary>
/// Thread-safe in-memory battle registry. All public members lock; all returned data are snapshots.
/// <para>
/// Spectators (spectator mode, 0.2.1, docs/BATTLE_SPEC.md §8.9): never on a roster (<see cref="MemberIds"/> stays
/// players-only — it feeds the gold spawn member count, the objective tanks, the overlap monitor, the restart's
/// <c>visible</c> filter and the combat / effect snapshots, none of which may see a spectator), in every broadcast
/// audience (<see cref="AudienceIds"/>), and they keep the battle alive (<see cref="Battle.IsVacant"/>). One battle per
/// player, seat OR spectator seat, never both (ASSUMPTION S2, <c>already_in_battle</c>).
/// </para>
/// </summary>
public sealed class BattleService
{
    private readonly object _gate = new();
    private readonly Dictionary<string, Battle> _battles = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> _battleByPlayer = new(StringComparer.Ordinal);

    /// <summary>Spectator mode: the battle each spectating player watches. Guarded by <see cref="_gate"/>.</summary>
    private readonly Dictionary<string, string> _battleBySpectator = new(StringComparer.Ordinal);
    private readonly MapCatalog _maps;
    private readonly BattlesOptions _options;
    private readonly TimeProvider _timeProvider;
    private readonly IPingSource? _pings;
    private readonly ICombatScoreSource? _scores;
    private readonly ObjectiveService? _objectives;

    /// <summary>The round clock stamped on every published record as <c>timeLeftMs</c> (objectives fix pass); null in unit tests.</summary>
    private readonly IBattleClockSource? _clock;

    /// <summary>
    /// The flood limit's memory, keyed by player id: when the player last created a battle and how many they created in
    /// the chain that ends there (the reference's <c>AntiCheatData.lastTimeCreationBattle</c> /
    /// <c>countCreatedBattles</c>, LobbyManager.java:576-589, :640-641). Keyed by PLAYER, never by connection, and not
    /// cleared on disconnect: the reference keeps it on the user, so a relog does not reset it. An entry whose last
    /// creation is older than <see cref="CreateFloodWindow"/> means nothing any more and is pruned on the next create.
    /// Guarded by <see cref="_gate"/>.
    /// </summary>
    private readonly Dictionary<string, CreateFloodState> _createFlood = new(StringComparer.Ordinal);

    /// <param name="pings">
    /// Source of the per-player round-trip times stamped on every roster this service publishes (BATTLE_HUD_SPEC.md §3).
    /// Null in unit tests, where rosters simply carry no ping.
    /// </param>
    /// <param name="scores">
    /// Source of the kill / death / score counters stamped on the same rosters (WEAPONS_SPEC.md §5.4). Null in unit
    /// tests, where every roster entry reads 0 — which is also what it reads in a battle nobody has fired in yet.
    /// <see cref="CombatService"/> is the real one, and it takes no dependency on this service, so there is no cycle.
    /// </param>
    public BattleService(
        MapCatalog maps,
        BattlesOptions options,
        TimeProvider? timeProvider = null,
        IPingSource? pings = null,
        ICombatScoreSource? scores = null,
        ObjectiveService? objectives = null,
        IBattleClockSource? clock = null)
    {
        ArgumentNullException.ThrowIfNull(maps);
        ArgumentNullException.ThrowIfNull(options);
        _maps = maps;
        _options = options;
        _timeProvider = timeProvider ?? TimeProvider.System;
        _pings = pings;
        _scores = scores;
        _objectives = objectives;
        _clock = clock;
    }

    public TimeSpan EmptyTtl => TimeSpan.FromSeconds(Math.Max(0, _options.EmptyTtlSeconds));

    /// <summary>The map catalogue this registry creates battles on (the quick-play placement draws new battles from it).</summary>
    public MapCatalog Maps => _maps;

    public int Count
    {
        get
        {
            lock (_gate)
            {
                return _battles.Count;
            }
        }
    }

    /// <summary>All battles ordered by creation time (oldest first).</summary>
    public ImmutableArray<BattleDto> Snapshot()
    {
        lock (_gate)
        {
            return [.. Ordered().Select(b => b.ToDto(_pings, _scores, _clock))];
        }
    }

    /// <summary>
    /// The battles in <see cref="Snapshot"/>'s order, kept between calls and dropped whenever a battle is created or removed
    /// (perf pass S1). Only touched under <see cref="_gate"/>; the <see cref="Battle"/> objects never leave it.
    /// </summary>
    private Battle[]? _ordered;

    /// <summary><see cref="_ordered"/>'s <see cref="Battle.ClockInfo"/>s, handed out as they are (immutable).</summary>
    private ImmutableArray<BattleClockInfo>? _clocks;

    /// <summary>Caller holds <see cref="_gate"/>.</summary>
    private Battle[] Ordered()
        => _ordered ??= [.. _battles.Values.OrderBy(b => b.CreatedAtUtc).ThenBy(b => b.Id, StringComparer.Ordinal)];

    /// <summary>Drops the ordered list after a battle was created or removed. Caller holds <see cref="_gate"/>.</summary>
    private void BattleListChanged()
    {
        _ordered = null;
        _clocks = null;
    }

    /// <summary>
    /// What the round clock needs of every battle, in <see cref="Snapshot"/>'s order (perf pass S1): the objective /
    /// round clock called <see cref="Snapshot"/> every 100 ms, which built the full record of EVERY battle — sorted, and
    /// with each player's ping and counters read under this service's lock (two more locks per player) — to read five fixed
    /// fields of it. One lock, and no allocation unless a battle came or went since the last call.
    /// </summary>
    public ImmutableArray<BattleClockInfo> RoundClocks()
    {
        lock (_gate)
        {
            if (_clocks is not { } clocks)
            {
                var ordered = Ordered();
                var builder = ImmutableArray.CreateBuilder<BattleClockInfo>(ordered.Length);
                foreach (var battle in ordered)
                {
                    // Supplies rebuild: the map and the bonuses flag, which the gold clock makes the supply-crate match from
                    // (GoldBoxService.TickLive) — and the Goldboxes flag, which that match keeps to know a battle with Goldboxes
                    // Off has no gold box (owner request of 2026-09-30). Built only when a battle came or went, like the list itself.
                    builder.Add(battle.ClockInfo with
                    {
                        MapId = battle.MapId,
                        BonusesEnabled = battle.Settings.BonusesEnabled,
                        GoldDropZones = battle.Settings.GoldDropZones,
                        BonusKinds = battle.Settings.EnabledBonusKinds,
                    });
                }

                clocks = builder.MoveToImmutable();
                _clocks = clocks;
            }

            return clocks;
        }
    }

    /// <summary>
    /// The CTF and CP battles in <see cref="Snapshot"/>'s order, as records WITHOUT the per-player ping and counters and the
    /// round clock — what the objective clock reads (ids, maps, modes, limits and the rosters with their names, teams and
    /// ranks), taken under this service's lock alone (perf pass S1: no nested lock, and no record of a DM / TDM battle).
    /// </summary>
    public ImmutableArray<BattleDto> ObjectiveSnapshot()
    {
        lock (_gate)
        {
            ImmutableArray<BattleDto>.Builder? result = null;
            foreach (var battle in Ordered())
            {
                if (battle.Mode is BattleMode.CTF or BattleMode.CP)
                {
                    (result ??= ImmutableArray.CreateBuilder<BattleDto>()).Add(battle.ToDto());
                }
            }

            return result?.ToImmutable() ?? [];
        }
    }

    public BattleDto? TryGet(string? battleId)
    {
        if (battleId is null)
        {
            return null;
        }

        lock (_gate)
        {
            return _battles.TryGetValue(battleId, out var battle) ? battle.ToDto(_pings, _scores, _clock) : null;
        }
    }

    /// <summary>Id of the battle the player currently sits in, or null.</summary>
    public string? GetBattleIdOf(string playerId)
    {
        lock (_gate)
        {
            return _battleByPlayer.TryGetValue(playerId, out var id) ? id : null;
        }
    }

    /// <summary>
    /// Ids of everyone in a battle — the audience of every in-battle broadcast, the sender included
    /// (WEAPONS_SPEC.md §5.3). Empty for a battle that does not exist.
    /// </summary>
    public ImmutableArray<string> MemberIds(string? battleId)
    {
        if (battleId is null)
        {
            return [];
        }

        lock (_gate)
        {
            // The battle's own copy, rebuilt only when its roster changes (perf pass S4: every broadcast and relayed pose).
            return _battles.TryGetValue(battleId, out var battle) ? battle.MemberIdSnapshot : [];
        }
    }

    /// <summary>
    /// Spectator mode (0.2.1): ids of everyone who receives a battle's broadcasts — its members (red first) and then its
    /// spectators, the reference's <c>sendToAllPlayers</c> audience (BattlefieldModel.java:508-528). Empty for a battle
    /// that does not exist. <see cref="MemberIds"/> stays players-only for everything that counts, positions or snapshots tanks.
    /// </summary>
    public ImmutableArray<string> AudienceIds(string? battleId)
    {
        if (battleId is null)
        {
            return [];
        }

        lock (_gate)
        {
            return _battles.TryGetValue(battleId, out var battle) ? battle.AudienceIdSnapshot : [];
        }
    }

    /// <summary>Spectator mode: id of the battle the player currently watches, or null (a seated player watches nothing).</summary>
    public string? SpectatedBattleIdOf(string playerId)
    {
        lock (_gate)
        {
            return _battleBySpectator.TryGetValue(playerId, out var id) ? id : null;
        }
    }

    /// <summary>
    /// Spectator mode: the battle whose audience the player belongs to — their seat, or the battle they watch — or null
    /// when they sit in the lobby. What the <c>battle.upserted</c> audience rule reads, so a spectator gets the watched
    /// battle's rosters and none of another battle's, like a seated player.
    /// </summary>
    public string? AudienceBattleIdOf(string playerId)
    {
        lock (_gate)
        {
            if (_battleByPlayer.TryGetValue(playerId, out var seat))
            {
                return seat;
            }

            return _battleBySpectator.TryGetValue(playerId, out var watched) ? watched : null;
        }
    }

    /// <summary>
    /// The team a player holds in a battle. False when the battle does not exist or the player is not in it — which is
    /// how a <c>battle.hit</c> naming somebody who is not there becomes <c>unknown_target</c>.
    /// </summary>
    public bool TryGetTeam(string? battleId, string? playerId, out Team team)
    {
        team = Team.Red;
        if (battleId is null || playerId is null)
        {
            return false;
        }

        lock (_gate)
        {
            return _battles.TryGetValue(battleId, out var battle) && battle.TryGetTeam(playerId, out team);
        }
    }

    /// <summary>The mode of a battle, or null when it does not exist.</summary>
    public BattleMode? ModeOf(string? battleId)
    {
        if (battleId is null)
        {
            return null;
        }

        lock (_gate)
        {
            return _battles.TryGetValue(battleId, out var battle) ? battle.Mode : null;
        }
    }

    /// <summary>
    /// True when the mode divides players into teams. It is what makes isida heal an ally instead of damaging them
    /// (recon 05 §5.1 gates the heal on <c>battleInfo.team</c>); in a free-for-all isida always damages.
    /// </summary>
    public static bool IsTeamMode(BattleMode mode) => mode is BattleMode.TDM or BattleMode.CTF or BattleMode.CP;

    /// <summary>
    /// The reference flood limit: at most <see cref="CreateFloodLimit"/> battles in a chain whose creations are each
    /// within <see cref="CreateFloodWindow"/> of the previous one — "within 300 000 ms of the last creation and
    /// countCreatedBattles &gt;= 3" (server-main/.../lobby/LobbyManager.java:576-589). The reference kicks after five
    /// refusals; the port only refuses (<c>create_flood</c>) — ASSUMPTION, BATTLE_SPEC.md §8.2.
    /// </summary>
    public const int CreateFloodLimit = 3;

    /// <summary>The flood window: <c>300000L</c> ms (LobbyManager.java:576).</summary>
    public static readonly TimeSpan CreateFloodWindow = TimeSpan.FromMilliseconds(300_000);

    /// <summary>The rank index the reference forbids from creating: Recruit (<c>getRang() &lt; 1</c>, 0-based there).</summary>
    public const int RecruitRank = 1;

    /// <summary>
    /// <c>battle.create</c> as a player sends it (BATTLE_SPEC.md §8.2). The rules, in the reference server's order
    /// (server-main/.../lobby/LobbyManager.java: DOM :567-643, CTF :679-755, TDM :757-833, DM :1018-1097):
    /// <list type="number">
    /// <item>a Recruit is refused (<c>create_rank_too_low</c>) unless <c>Battles:AllowRecruitCreate</c> is on;</item>
    /// <item>the flood limit (<c>create_flood</c>), see <see cref="CreateFloodLimit"/>;</item>
    /// <item>map (<c>map_not_found</c>), mode (<c>invalid_mode</c>), player count (clamped; <c>invalid_max_players</c> only
    /// when missing), then the settings (<see cref="BattleSettings.Resolve"/>: clamps, and <c>invalid_rank_range</c>).</item>
    /// </list>
    /// Only a battle that is actually created counts towards the flood limit, as in the reference (:640-641).
    /// </summary>
    /// <param name="creatorRank">The creator's rank index, 1 (Recruit) .. 31 (Legend), read by the caller from the account.</param>
    public CreateBattleResult Create(string hostPlayerId, CreateBattleRequest request, int creatorRank)
    {
        ArgumentNullException.ThrowIfNull(hostPlayerId);
        ArgumentNullException.ThrowIfNull(request);

        if (creatorRank <= RecruitRank && !_options.AllowRecruitCreate)
        {
            return new CreateBattleResult(ErrorCodes.CreateRankTooLow, null);
        }

        var now = _timeProvider.GetUtcNow().UtcDateTime;
        lock (_gate)
        {
            PruneCreateFlood(now);
            if (_createFlood.TryGetValue(hostPlayerId, out var flood) && flood.Count >= CreateFloodLimit)
            {
                return new CreateBattleResult(ErrorCodes.CreateFlood, null);
            }
        }

        var result = CreateCore(hostPlayerId, request, Math.Clamp(creatorRank, RecruitRank, CreateBattleRequest.MaxRankIndex));
        if (result.IsSuccess)
        {
            lock (_gate)
            {
                // A chain older than the window was pruned above, so an entry still here continues it.
                var count = _createFlood.TryGetValue(hostPlayerId, out var previous) ? previous.Count + 1 : 1;
                _createFlood[hostPlayerId] = new CreateFloodState(now, count);
            }
        }

        return result;
    }

    /// <summary>
    /// Creates a battle with no creator rules — no rank, no flood limit and no "creator must fit the range" check — for
    /// callers that have no player account behind the request: unit tests and tools. The hub never calls this; it
    /// calls <see cref="Create(string, CreateBattleRequest, int)"/>.
    /// </summary>
    /// <param name="themeRaw">
    /// The theme (BATTLE_SPEC.md §1.4), one of <see cref="BattleTheme"/>'s names. Null, empty or unrecognised
    /// falls back to <see cref="BattleTheme.SUMMER"/> rather than failing the call: the theme changes how the map
    /// is lit and what the battle list prints, and no rule of the battle, so a value this server does not know is
    /// not a reason to refuse a battle a player asked for.
    /// </param>
    /// <param name="night">
    /// Night mode. Ignored (forced off) for <see cref="BattleTheme.STORM"/>, which does not allow it; the
    /// <see cref="Battle"/> constructor is where that is enforced, so every path agrees.
    /// </param>
    /// <param name="name">
    /// The battle's title. Optional and never a reason to refuse the call: <see cref="Battle.NormalizeName"/> trims it,
    /// collapses whitespace and cuts it to <see cref="CreateBattleRequest.MaxNameLength"/> characters, and the
    /// <see cref="Battle"/> constructor replaces a missing, empty or whitespace-only one with "&lt;map name&gt; &lt;MODE&gt;",
    /// so every battle has a non-empty <see cref="BattleDto.Name"/>.
    /// </param>
    internal CreateBattleResult Create(string hostPlayerId, string? mapId, string? modeRaw, int? maxPlayers,
        string? themeRaw = null, bool night = false, string? name = null)
    {
        ArgumentNullException.ThrowIfNull(hostPlayerId);
        return CreateCore(hostPlayerId, new CreateBattleRequest(mapId, modeRaw, maxPlayers, themeRaw, night, name), creatorRank: null);
    }

    /// <summary>
    /// Creates a battle with no creator rules (see the positional overload), from a full request — the settings path of
    /// unit tests and tools.
    /// </summary>
    internal CreateBattleResult Create(string hostPlayerId, CreateBattleRequest request)
    {
        ArgumentNullException.ThrowIfNull(hostPlayerId);
        ArgumentNullException.ThrowIfNull(request);
        return CreateCore(hostPlayerId, request, creatorRank: null);
    }

    /// <summary>
    /// Creates a permanent battle (owner decision of 2026-10-01): no creator rules, like the internal
    /// <see cref="Create(string, CreateBattleRequest)"/>, and <see cref="Battle.Pinned"/>, so the empty-battle sweep leaves it
    /// alone. <paramref name="hostPlayerId"/> is a system id, never a player's.
    /// </summary>
    internal CreateBattleResult CreatePinned(string hostPlayerId, CreateBattleRequest request)
    {
        ArgumentNullException.ThrowIfNull(hostPlayerId);
        ArgumentNullException.ThrowIfNull(request);
        return CreateCore(hostPlayerId, request, creatorRank: null, pinned: true);
    }

    /// <summary>
    /// Who is in <paramref name="battleId"/>: humans and bots per side (Deathmatch's one bucket is <c>Red</c>) and the
    /// spectators. Read under the lock, without allocating. False when there is no such battle.
    /// </summary>
    public bool TryGetHeadcount(string battleId, out BattleHeadcount headcount)
    {
        lock (_gate)
        {
            if (!_battles.TryGetValue(battleId, out var battle))
            {
                headcount = default;
                return false;
            }

            int humansRed = 0, humansBlue = 0, botsRed = 0, botsBlue = 0;
            foreach (var player in battle.Red)
            {
                if (Bots.BotRuntime.IsBotId(player.Id)) botsRed++;
                else humansRed++;
            }

            foreach (var player in battle.Blue)
            {
                if (Bots.BotRuntime.IsBotId(player.Id)) botsBlue++;
                else humansBlue++;
            }

            headcount = new BattleHeadcount(humansRed, humansBlue, botsRed, botsBlue, battle.Spectators.Count);
            return true;
        }
    }

    /// <summary><c>MapInfoDto.Theme</c> of a map's winter variant — the only entry a WINTER battle is created on.</summary>
    private const string WinterMapTheme = "WINTER";

    private CreateBattleResult CreateCore(string hostPlayerId, CreateBattleRequest request, int? creatorRank, bool pinned = false)
    {
        if (!_maps.TryGet(request.MapId?.Trim(), out var map))
        {
            return new CreateBattleResult(ErrorCodes.MapNotFound, null);
        }

        if (!TryParseMode(request.Mode, out var mode) || !map.Modes.Contains(mode)
            || (_objectives is not null && !_objectives.Supports(map.Id, mode)))
        {
            return new CreateBattleResult(ErrorCodes.InvalidMode, null);
        }

        if (ClampMaxPlayers(request.MaxPlayers, mode, map.MaxPlayers) is not int size)
        {
            return new CreateBattleResult(ErrorCodes.InvalidMaxPlayers, null);
        }

        var settings = BattleSettings.Resolve(request, map, mode, creatorRank, out var settingsError);
        if (settings is null)
        {
            return new CreateBattleResult(settingsError ?? ErrorCodes.InvalidPayload, null);
        }

        var theme = TryParseEnum<BattleTheme>(request.Theme, out var parsedTheme) ? parsedTheme : BattleTheme.SUMMER;
        // Authored Halloween maps have one supported look, including requests from older clients; its night mode is the
        // night flag like any other map's (owner request of 2026-10-15: the ash falls on the night only).
        if (map.Theme == "HALLOWEEN") theme = BattleTheme.HALLOWEEN;
        else if (theme == BattleTheme.HALLOWEEN) theme = BattleTheme.SUMMER;
        // Winter is a map file of its own, with snow on the ground: a map that ships no winter variant has nothing to
        // show for the name (owner, 2026-10-13). The dialog offers WINTER only for a map that has one and sends that
        // variant's id; a WINTER request on any other entry is created as SUMMER, like an unknown theme.
        if (theme == BattleTheme.WINTER && map.Theme != WinterMapTheme) theme = BattleTheme.SUMMER;
        // …and the other way round: a map that ships ONLY a winter variant has no summer, autumn or storm to show (snow
        // under a summer sky), so every request on it is created as WINTER (night stays the night flag: WINTER NIGHT).
        if (theme != BattleTheme.WINTER && theme != BattleTheme.HALLOWEEN && _maps.IsWinterOnly(map)) theme = BattleTheme.WINTER;
        // A night-only map (map-settings night="always") has no day look to offer: every battle on it is a night one, so
        // a winter-only one is always WINTER NIGHT (owner request of 2026-11-02, the Christmas map).
        var night = map.NightOnly || (request.Night ?? false);

        var now = _timeProvider.GetUtcNow().UtcDateTime;
        var battle = new Battle(Guid.NewGuid().ToString("D"), map.Id, map.Name, mode, size, hostPlayerId, now,
            theme, night, request.Name, settings, pinned);

        lock (_gate)
        {
            _battles[battle.Id] = battle;
            BattleListChanged();
            return new CreateBattleResult(null, battle.ToDto(_pings, _scores, _clock));
        }
    }

    /// <summary>
    /// The TOTAL seat count a create request gets, clamped the way the reference server clamps its player count
    /// instead of refusing it (owner request of 2026-09-24: TankiVerse parity; until then an odd or out-of-range count
    /// was refused with <c>invalid_max_players</c>):
    /// <list type="bullet">
    /// <item>Deathmatch: the player count itself, clamped to 2..map maximum — <c>if (maxPlayers &lt; 2) maxPlayers = 2</c>
    /// (LobbyManager.java:1049-1051) and the map's maximum (:1056-1058). Odd counts are allowed, as the form's DM
    /// stepper allows them (CreateBattleForm.as:763-765).</item>
    /// <item>Team modes: the team size (<paramref name="requested"/> / 2) clamped to 1..map maximum / 2 — the reference
    /// clamps it to 1 (:615-617) and to the map's TOTAL (:622-624), which lets a team battle hold twice the map's
    /// players, a reference bug not copied (BATTLE_SPEC.md §8.7); the form's own team stepper stops at maxP / 2
    /// (CreateBattleForm.as:781-784). The result is team size × 2, always even.</item>
    /// </list>
    /// A missing count is still <c>invalid_max_players</c> (null here): the field was always required.
    /// </summary>
    internal static int? ClampMaxPlayers(int? requested, BattleMode mode, int mapMaxPlayers)
    {
        if (requested is not int value)
        {
            return null;
        }

        var mapMax = Math.Max(2, mapMaxPlayers);
        if (!IsTeamMode(mode))
        {
            return Math.Clamp(value, 2, mapMax);
        }

        var teamSize = Math.Clamp(value / 2, 1, Math.Max(1, mapMax / 2));
        return teamSize * 2;
    }

    /// <summary>Drops flood chains whose last creation is older than the window. Caller holds <see cref="_gate"/>.</summary>
    private void PruneCreateFlood(DateTime nowUtc)
    {
        if (_createFlood.Count == 0)
        {
            return;
        }

        List<string>? stale = null;
        foreach (var (playerId, state) in _createFlood)
        {
            // `System.currentTimeMillis() - lastTimeCreationBattle <= 300000L` keeps the chain (LobbyManager.java:576);
            // anything older starts over (:586-588).
            if (nowUtc - state.LastCreatedUtc > CreateFloodWindow)
            {
                (stale ??= []).Add(playerId);
            }
        }

        if (stale is null)
        {
            return;
        }

        foreach (var playerId in stale)
        {
            _createFlood.Remove(playerId);
        }
    }

    /// <summary>How many flood chains are remembered right now; exposed for tests (no leak).</summary>
    internal int CreateFloodEntryCount
    {
        get
        {
            lock (_gate)
            {
                return _createFlood.Count;
            }
        }
    }

    /// <summary>One player's flood chain (see <see cref="_createFlood"/>).</summary>
    private readonly record struct CreateFloodState(DateTime LastCreatedUtc, int Count);

    /// <summary>
    /// Joins a team. Leaves any other battle first. See PROTOCOL.md → battle.join.
    /// <para>
    /// The battle's settings gate the join (BATTLE_SPEC.md §8.3), after the existing checks (<c>battle_not_found</c>,
    /// <c>already_in_team</c>, <c>team_full</c>), in this order:
    /// <list type="number">
    /// <item><c>rank_out_of_range</c> — <paramref name="playerRank"/> outside [minRank, maxRank]. The reference only
    /// greys the battle out and disables its Play buttons (BattleSelectModel.as:360-362, ViewTDM.as:273-274); its
    /// server lets anyone in (LobbyManager.java:957-1011). Server hardening, BATTLE_SPEC.md §8.7.</item>
    /// <item><c>team_unbalanced</c> — an autobalanced team battle, and the chosen team already has more players than the
    /// other: the reference enables a team's Play button only while <c>countRed &lt;= countBlue</c> (and the other way
    /// round, ViewTDM.as:273-274), counted on the roster as it stands — a player switching teams inside the same battle
    /// counts on the side they are leaving, as their own client shows it. Hardening again.</item>
    /// <item><c>equipment_mismatch</c> — the XP/BP, XP and BP formats and a loadout they do not allow
    /// (<see cref="BattleSettings.AllowsLoadout"/>, LobbyManager.java:905-932). The reference checks team joins only; the
    /// port checks Deathmatch too (the format is a property of the battle, BATTLE_SPEC.md §8.7).</item>
    /// </list>
    /// </para>
    /// </summary>
    /// <param name="playerRank">
    /// The joiner's rank index (1..31), read by the caller from the account; null skips the rank rule (unit tests and
    /// tools that have no account).
    /// </param>
    public JoinBattleResult Join(PlayerRefDto player, string? battleId, Team team, int? playerRank = null)
    {
        ArgumentNullException.ThrowIfNull(player);
        var now = _timeProvider.GetUtcNow().UtcDateTime;

        lock (_gate)
        {
            if (battleId is null || !_battles.TryGetValue(battleId, out var target))
            {
                return new JoinBattleResult(ErrorCodes.BattleNotFound, null, team, null);
            }

            // Spectator mode (ASSUMPTION S2): a spectator leaves first, so the client's leave-first state machine holds.
            if (_battleBySpectator.ContainsKey(player.Id))
            {
                return new JoinBattleResult(ErrorCodes.AlreadyInBattle, null, team, null);
            }

            if (target.TryGetTeam(player.Id, out var currentTeam) && currentTeam == team)
            {
                return new JoinBattleResult(ErrorCodes.AlreadyInTeam, null, team, null);
            }

            if (target.IsTeamFull(team))
            {
                return new JoinBattleResult(ErrorCodes.TeamFull, null, team, null);
            }

            var settingsError = JoinSettingsError(target, player, team, playerRank);
            if (settingsError is not null)
            {
                return new JoinBattleResult(settingsError, null, team, null);
            }

            BattleDto? left = null;
            if (_battleByPlayer.TryGetValue(player.Id, out var previousId)
                && !string.Equals(previousId, target.Id, StringComparison.Ordinal)
                && _battles.TryGetValue(previousId, out var previous))
            {
                previous.RemovePlayer(player.Id, now);
                left = previous.ToDto(_pings, _scores, _clock);
            }

            target.AddPlayer(player, team);
            _battleByPlayer[player.Id] = target.Id;
            return new JoinBattleResult(null, target.ToDto(_pings, _scores, _clock), team, left);
        }
    }

    /// <summary>The settings rules of <see cref="Join"/>; null when the join may go ahead. Caller holds <see cref="_gate"/>.</summary>
    private static string? JoinSettingsError(Battle target, PlayerRefDto player, Team team, int? playerRank)
    {
        var settings = target.Settings;
        if (playerRank is int rank
            && !settings.AllowsRank(Math.Clamp(rank, RecruitRank, CreateBattleRequest.MaxRankIndex)))
        {
            return ErrorCodes.RankOutOfRange;
        }

        // The reference's own button rule on the roster as it stands: `countRed <= countBlue || !autoBalance` enables
        // red, and the other way round (ViewTDM.as:273-274).
        if (IsTeamMode(target.Mode) && settings.AutoBalance)
        {
            var other = team == Team.Red ? Team.Blue : Team.Red;
            if (target.TeamList(team).Count > target.TeamList(other).Count)
            {
                return ErrorCodes.TeamUnbalanced;
            }
        }

        return settings.AllowsLoadout(player.Loadout) ? null : ErrorCodes.EquipmentMismatch;
    }

    /// <summary>
    /// The settings of the battle <paramref name="playerId"/> sits in, or null when they are in none — what the supply
    /// gate reads (<see cref="BattleSupplyService"/>).
    /// </summary>
    public BattleSettings? SettingsOfPlayer(string? playerId)
    {
        if (playerId is null)
        {
            return null;
        }

        lock (_gate)
        {
            return _battleByPlayer.TryGetValue(playerId, out var battleId) && _battles.TryGetValue(battleId, out var battle)
                ? battle.Settings
                : null;
        }
    }

    /// <summary>The settings of a battle, or null when it does not exist — what the friendly-fire gate reads.</summary>
    public BattleSettings? SettingsOf(string? battleId)
    {
        if (battleId is null)
        {
            return null;
        }

        lock (_gate)
        {
            return _battles.TryGetValue(battleId, out var battle) ? battle.Settings : null;
        }
    }

    /// <summary>
    /// Garage in battle (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24: TankiVerse parity): the
    /// roster row of <paramref name="playerId"/> in the battle they sit in now publishes <paramref name="loadout"/> — what
    /// every client builds that tank from from now on, a late joiner included. Team and row order are kept
    /// (<see cref="Battle.UpdateLoadout"/>). Returns the battle's new snapshot, or null when the player is in no battle.
    /// </summary>
    public BattleDto? UpdateLoadout(string playerId, TankLoadoutDto? loadout)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        lock (_gate)
        {
            if (!_battleByPlayer.TryGetValue(playerId, out var battleId)
                || !_battles.TryGetValue(battleId, out var battle)
                || !battle.UpdateLoadout(playerId, loadout))
            {
                return null;
            }

            return battle.ToDto(_pings, _scores, _clock);
        }
    }

    /// <summary>
    /// Chat commands (docs/CHAT_COMMANDS_SPEC.md §3.4): the roster row of <paramref name="playerId"/> in the battle they sit
    /// in now shows rank index <paramref name="rank"/> (1..31) after an <c>/addscore</c> changed it, so the roster,
    /// scoreboard, battle log and chat rank icons follow (<see cref="Battle.UpdateRank"/>; a copy of
    /// <see cref="UpdateLoadout"/>). Returns the battle's new snapshot, or null when the player is in no battle.
    /// </summary>
    public BattleDto? UpdateRank(string playerId, int rank)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        lock (_gate)
        {
            if (!_battleByPlayer.TryGetValue(playerId, out var battleId)
                || !_battles.TryGetValue(battleId, out var battle)
                || !battle.UpdateRank(playerId, rank))
            {
                return null;
            }

            return battle.ToDto(_pings, _scores, _clock);
        }
    }

    /// <summary>
    /// Premium account (owner request of 2026-10-25): the roster row of <paramref name="playerId"/> in the battle they sit in now
    /// shows <paramref name="premium"/> (<see cref="Battle.UpdatePremium"/>; a copy of <see cref="UpdateRank"/>), so the premium rank
    /// icons follow a grant or an expiry without a rejoin. Returns the battle's new snapshot, or null when the player is in no
    /// battle or the row already said so.
    /// </summary>
    public BattleDto? UpdatePremium(string playerId, bool premium)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        lock (_gate)
        {
            if (!_battleByPlayer.TryGetValue(playerId, out var battleId)
                || !_battles.TryGetValue(battleId, out var battle)
                || !battle.UpdatePremium(playerId, premium))
            {
                return null;
            }

            return battle.ToDto(_pings, _scores, _clock);
        }
    }

    /// <summary>Removes the player from their battle. Returns null when they are not in one.</summary>
    public LeaveBattleResult? Leave(string playerId)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        var now = _timeProvider.GetUtcNow().UtcDateTime;

        lock (_gate)
        {
            if (!_battleByPlayer.Remove(playerId, out var battleId))
            {
                return null;
            }

            if (!_battles.TryGetValue(battleId, out var battle))
            {
                return null;
            }

            battle.RemovePlayer(playerId, now);
            return new LeaveBattleResult(battle.Id, battle.ToDto(_pings, _scores, _clock));
        }
    }

    /// <summary>Disconnect path: identical to <see cref="Leave"/>.</summary>
    public LeaveBattleResult? RemovePlayer(string playerId) => Leave(playerId);

    /// <summary>
    /// Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): <c>battle.spectate</c> — the reference's
    /// <c>enterInBattleBySpectator</c> (server-main/.../lobby/LobbyManager.java:662-673): an unknown battle is
    /// <c>battle_not_found</c> (the reference returns silently, :665-667); a player who is seated or already spectating is
    /// <c>already_in_battle</c> (ASSUMPTION S2, no reference refusal); else the player joins the battle's spectators
    /// (<see cref="Battle.AddSpectator"/>, the reference's <c>spectatorModel.addSpectator</c>, :669) and the result carries
    /// the battle's record for the spectator's own <c>battle.upserted</c>. The caller (the hub) has already checked the role.
    /// </summary>
    public SpectateBattleResult Spectate(string playerId, string? battleId)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        lock (_gate)
        {
            if (battleId is null || !_battles.TryGetValue(battleId, out var battle))
            {
                return new SpectateBattleResult(ErrorCodes.BattleNotFound, null);
            }

            if (_battleByPlayer.ContainsKey(playerId) || _battleBySpectator.ContainsKey(playerId))
            {
                return new SpectateBattleResult(ErrorCodes.AlreadyInBattle, null);
            }

            battle.AddSpectator(playerId);
            _battleBySpectator[playerId] = battle.Id;
            return new SpectateBattleResult(null, battle.ToDto(_pings, _scores, _clock));
        }
    }

    /// <summary>
    /// Spectator mode: the player stops watching (leave, disconnect, 4409 replacement — the reference's
    /// <c>spectatorController.onDisconnect()</c> on every exit path, LobbyManager.java:870-895, :1201-1203). Returns the
    /// battle they watched, or null when they watched none. The roster is unchanged, so the caller publishes no upsert.
    /// </summary>
    public LeaveBattleResult? StopSpectating(string playerId)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        var now = _timeProvider.GetUtcNow().UtcDateTime;

        lock (_gate)
        {
            if (!_battleBySpectator.Remove(playerId, out var battleId))
            {
                return null;
            }

            if (!_battles.TryGetValue(battleId, out var battle))
            {
                return null;
            }

            battle.RemoveSpectator(playerId, now);
            return new LeaveBattleResult(battle.Id, battle.ToDto(_pings, _scores, _clock));
        }
    }

    /// <summary>Removes battles that have been vacant (no player, no spectator) for at least <see cref="EmptyTtl"/>. Returns removed ids.</summary>
    public ImmutableArray<string> RemoveExpired()
        => RemoveEmptyOlderThan(EmptyTtl, _timeProvider.GetUtcNow().UtcDateTime);

    /// <summary>
    /// The sweep: a battle goes when it has been <see cref="Battle.IsVacant"/> for <paramref name="ttl"/>. Spectator mode
    /// (0.2.1): a battle somebody watches is never swept, however long it has had no player — the reference's
    /// <c>cancelRemoving</c> on <c>addSpectator</c> (SpectatorModel.java:27-30).
    /// </summary>
    public ImmutableArray<string> RemoveEmptyOlderThan(TimeSpan ttl, DateTime nowUtc)
    {
        lock (_gate)
        {
            var expired = _battles.Values
                .Where(b => !b.Pinned && b.IsVacant && b.EmptySince is DateTime since && nowUtc - since >= ttl)
                .Select(b => b.Id)
                .ToImmutableArray();

            foreach (var id in expired)
            {
                _battles.Remove(id);
            }

            if (!expired.IsEmpty)
            {
                BattleListChanged();
            }

            return expired;
        }
    }

    /// <summary>Force-removes a battle (admin/testing). Players inside are detached; so are its spectators (0.2.1).</summary>
    public bool Remove(string battleId)
    {
        lock (_gate)
        {
            if (!_battles.Remove(battleId, out var battle))
            {
                return false;
            }

            BattleListChanged();
            foreach (var player in battle.Red.Concat(battle.Blue).ToArray())
            {
                _battleByPlayer.Remove(player.Id);
            }

            foreach (var spectator in battle.Spectators)
            {
                _battleBySpectator.Remove(spectator);
            }

            return true;
        }
    }

    public static bool TryParseMode(string? raw, out BattleMode mode) => TryParseEnum(raw, out mode);

    /// <summary>
    /// Parses one of <typeparamref name="TEnum"/>'s names, case-insensitively and trimmed. False for null, blank and
    /// anything that is not a name, including a numeric string — <see cref="Enum.TryParse{TEnum}(string, bool, out TEnum)"/>
    /// accepts "7" and would let an underlying value no member has through, so digits and a leading sign are rejected
    /// before it is asked.
    /// </summary>
    private static bool TryParseEnum<TEnum>(string? raw, out TEnum value) where TEnum : struct, Enum
    {
        value = default;
        if (string.IsNullOrWhiteSpace(raw))
        {
            return false;
        }

        var text = raw.Trim();
        if (text.Length == 0 || char.IsDigit(text[0]) || text[0] == '-')
        {
            return false;
        }

        return Enum.TryParse(text, ignoreCase: true, out value) && Enum.IsDefined(value);
    }
}
