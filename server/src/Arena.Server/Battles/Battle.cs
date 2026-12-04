using System.Collections.Immutable;
using System.Runtime.InteropServices;
using System.Text;
using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Server.Realtime;

namespace Arena.Server.Battles;

/// <summary>Mutable battle state. Only <see cref="BattleService"/> touches instances, always under its lock.</summary>
public sealed class Battle
{
    public Battle(
        string id,
        string mapId,
        string mapName,
        BattleMode mode,
        int maxPlayers,
        string hostPlayerId,
        DateTime createdAtUtc,
        BattleTheme theme = BattleTheme.SUMMER,
        bool night = false,
        string? name = null,
        BattleSettings? settings = null,
        bool pinned = false)
    {
        Id = id;
        Pinned = pinned;
        Settings = settings ?? BattleSettings.Default;
        MapId = mapId;
        MapName = mapName;
        Name = ResolveName(name, mapName, mode);
        Mode = mode;
        MaxPlayers = maxPlayers;
        HostPlayerId = hostPlayerId;
        CreatedAtUtc = createdAtUtc;
        Theme = theme;
        // Normalised here rather than trusted from the caller, so no path can produce a stormy night.
        Night = night && theme != BattleTheme.STORM;
        EmptySince = createdAtUtc;
        ClockInfo = new BattleClockInfo(id, mode, createdAtUtc, Settings.TimeLimitSeconds, Settings.ScoreLimit);
    }

    /// <summary>The round clock's view of this battle (<see cref="BattleService.RoundClocks"/>); every field is fixed for its lifetime.</summary>
    public BattleClockInfo ClockInfo { get; }

    public string Id { get; }

    /// <summary>
    /// A permanent battle (owner decision of 2026-10-01): the server keeps it alive with bots, so the empty-battle sweep
    /// (<see cref="BattleService.RemoveEmptyOlderThan"/>) never removes it.
    /// </summary>
    public bool Pinned { get; }

    public string MapId { get; }
    public string MapName { get; }

    /// <summary>
    /// The battle's title, as published to every player. Never empty: it is the host's name normalised by
    /// <see cref="NormalizeName"/>, or "&lt;map name&gt; &lt;MODE&gt;" when the host gave none (see <see cref="ResolveName"/>).
    /// Fixed for the battle's lifetime, like the map and the mode.
    /// </summary>
    public string Name { get; }

    public BattleMode Mode { get; }
    public int MaxPlayers { get; }
    public string HostPlayerId { get; }
    public DateTime CreatedAtUtc { get; }

    /// <summary>The theme this battle was created with; fixed for its lifetime, like the map and the mode.</summary>
    public BattleTheme Theme { get; }

    /// <summary>
    /// Whether this battle is in night mode. Also fixed for its lifetime, and always false for
    /// <see cref="BattleTheme.STORM"/>, which does not allow it (see the constructor).
    /// </summary>
    public bool Night { get; }

    /// <summary>
    /// What the host chose in the create form, normalised by <see cref="BattleSettings.Resolve"/> (BATTLE_SPEC.md §8).
    /// Fixed for the battle's lifetime; <see cref="BattleSettings.Default"/> for a battle built without a request.
    /// </summary>
    public BattleSettings Settings { get; }

    /// <summary>
    /// The red roster. Players join and leave it only through <see cref="AddPlayer"/> / <see cref="RemovePlayer"/>, which
    /// keep <see cref="MemberIdSnapshot"/> right; a row may be replaced in place with the same id (a new loadout or rank).
    /// </summary>
    public List<PlayerRefDto> Red { get; } = [];

    /// <summary>The blue roster; the same rule as <see cref="Red"/>.</summary>
    public List<PlayerRefDto> Blue { get; } = [];

    /// <summary>
    /// Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): the ids of the admins watching this battle. Never in
    /// <see cref="Red"/> / <see cref="Blue"/>, never in <see cref="MemberIds"/>, never on the wire — the reference's battle
    /// record lists players only (<c>parseBattleInfoShow</c>, server-main JSONUtils.java:638-697) and its spectators live
    /// in a map of their own (SpectatorModel.java:19-30). Only <see cref="AddSpectator"/> / <see cref="RemoveSpectator"/>
    /// touch it, so <see cref="AudienceIdSnapshot"/> stays right.
    /// </summary>
    public HashSet<string> Spectators { get; } = new(StringComparer.Ordinal);

    /// <summary>
    /// UTC instant since which the battle has had zero players AND zero spectators (<see cref="IsVacant"/>); null while
    /// anybody is in it. A spectator alone keeps it null: the reference cancels the removal of a battle a spectator enters
    /// (SpectatorModel.java:27-30 <c>battlesGC.cancelRemoving</c>) and re-arms it only when <c>players.size() == 0 &amp;&amp;
    /// spectators.size() == 0</c> (:45-47).
    /// </summary>
    public DateTime? EmptySince { get; private set; }

    /// <summary>
    /// Cleans a host-supplied battle name: every run of whitespace or control characters becomes one space, leading
    /// and trailing ones vanish, and at most <see cref="CreateBattleRequest.MaxNameLength"/> characters are kept
    /// (truncated, never rejected — the original form stops typing at the same limit, CreateBattleForm.as:376).
    /// Characters are counted as Unicode code points, so a name is never cut through the middle of a surrogate pair and
    /// a Georgian or Cyrillic name gets the same 25 characters as an English one. Null, empty and whitespace-only
    /// input all give <c>""</c>, which <see cref="ResolveName"/> then replaces with the default.
    /// </summary>
    public static string NormalizeName(string? raw)
    {
        if (string.IsNullOrEmpty(raw))
        {
            return "";
        }

        var name = new StringBuilder(Math.Min(raw.Length, CreateBattleRequest.MaxNameLength * 2));
        var length = 0;
        var pendingSpace = false;
        foreach (var rune in raw.EnumerateRunes())
        {
            if (Rune.IsWhiteSpace(rune) || Rune.IsControl(rune))
            {
                pendingSpace = length > 0;
                continue;
            }

            // A separator is only written together with the character after it, so the result never ends in a space
            // and the limit counts it.
            var needed = pendingSpace ? 2 : 1;
            if (length + needed > CreateBattleRequest.MaxNameLength)
            {
                break;
            }

            if (pendingSpace)
            {
                name.Append(' ');
                length++;
                pendingSpace = false;
            }

            name.Append(rune.ToString());
            length++;
        }

        return name.ToString();
    }

    /// <summary>
    /// The name a battle carries: the host's own when <see cref="NormalizeName"/> leaves anything of it, otherwise
    /// "&lt;map name&gt; &lt;MODE&gt;" — the same shape the original create form pre-fills (CreateBattleForm.as:578-600,
    /// "Monte Carlo DM"). The default goes through the same cleaning, so a long map name cannot push it past the limit
    /// and it can never be empty: the mode code is always there.
    /// </summary>
    private static string ResolveName(string? requested, string mapName, BattleMode mode)
    {
        var name = NormalizeName(requested);
        return name.Length > 0 ? name : NormalizeName($"{mapName} {mode}");
    }

    public int TeamCapacity => MaxPlayers / 2;

    public int PlayerCount => Red.Count + Blue.Count;

    /// <summary>No players on either roster. Spectators do not count; the sweep rule reads <see cref="IsVacant"/>.</summary>
    public bool IsEmpty => PlayerCount == 0;

    /// <summary>
    /// Nobody in the battle at all — no player and no spectator: the reference's GC condition
    /// (SpectatorModel.java:45-47). What <see cref="BattleService.RemoveEmptyOlderThan"/> sweeps by.
    /// </summary>
    public bool IsVacant => PlayerCount == 0 && Spectators.Count == 0;

    public List<PlayerRefDto> TeamList(Team team) => team == Team.Blue ? Blue : Red;

    /// <summary>
    /// Whether <paramref name="team"/> has no free seat. A team battle holds <see cref="TeamCapacity"/> per team. A
    /// Deathmatch has ONE capacity, <see cref="MaxPlayers"/>, shared by the two protocol buckets — the reference's DM
    /// join checks <c>players.size() &gt;= maxPeople</c> (server-main/.../lobby/LobbyManager.java:969-971) and its DM
    /// player count may be odd (CreateBattleForm.as:763-765) — so a DM bucket is full exactly when the battle is.
    /// </summary>
    public bool IsTeamFull(Team team) => Mode is BattleMode.DM
        ? PlayerCount >= MaxPlayers
        : TeamList(team).Count >= TeamCapacity;

    public bool TryGetTeam(string playerId, out Team team)
    {
        // Loops rather than LINQ (perf pass S4): this runs per pose of the objective clock and per hit target, and a
        // lambda over playerId allocated a closure every call. Same test, same order: red first.
        if (Contains(Red, playerId))
        {
            team = Team.Red;
            return true;
        }

        if (Contains(Blue, playerId))
        {
            team = Team.Blue;
            return true;
        }

        team = Team.Red;
        return false;
    }

    private static bool Contains(List<PlayerRefDto> team, string playerId)
    {
        foreach (var player in team)
        {
            if (player.Id == playerId)
            {
                return true;
            }
        }

        return false;
    }

    /// <summary>Adds the player to <paramref name="team"/> (caller checked capacity) and clears <see cref="EmptySince"/>.</summary>
    public void AddPlayer(PlayerRefDto player, Team team)
    {
        RemovePlayer(player.Id, DateTime.MinValue);
        TeamList(team).Add(player);
        EmptySince = null;
        _memberIds = null;
        _audienceIds = null;
    }

    /// <summary>
    /// Removes the player from either team. Marks <see cref="EmptySince"/> = <paramref name="nowUtc"/> when the battle
    /// becomes <see cref="IsVacant"/> — a player leaving while a spectator watches does not start the sweep clock
    /// (SpectatorModel.java:45-47).
    /// </summary>
    public bool RemovePlayer(string playerId, DateTime nowUtc)
    {
        var removed = Red.RemoveAll(p => p.Id == playerId) > 0;
        removed |= Blue.RemoveAll(p => p.Id == playerId) > 0;
        if (IsVacant && EmptySince is null)
        {
            EmptySince = nowUtc;
        }

        if (removed)
        {
            _memberIds = null;
            _audienceIds = null;
        }

        return removed;
    }

    /// <summary>
    /// Spectator mode: <paramref name="playerId"/> starts watching. Clears <see cref="EmptySince"/> — the reference's
    /// <c>addSpectator</c> → <c>battlesGC.cancelRemoving(bfModel)</c> (SpectatorModel.java:27-30). False when already watching.
    /// </summary>
    public bool AddSpectator(string playerId)
    {
        var added = Spectators.Add(playerId);
        EmptySince = null;
        if (added)
        {
            _audienceIds = null;
        }

        return added;
    }

    /// <summary>
    /// Spectator mode: <paramref name="playerId"/> stops watching. Starts the sweep clock at <paramref name="nowUtc"/> only
    /// when the battle is then <see cref="IsVacant"/> — <c>players.size() == 0 &amp;&amp; spectators.size() == 0</c> →
    /// <c>battlesGC.addBattleForRemove</c> (SpectatorModel.java:45-47). False when they were not watching.
    /// </summary>
    public bool RemoveSpectator(string playerId, DateTime nowUtc)
    {
        var removed = Spectators.Remove(playerId);
        if (IsVacant && EmptySince is null)
        {
            EmptySince = nowUtc;
        }

        if (removed)
        {
            _audienceIds = null;
        }

        return removed;
    }

    /// <summary>
    /// Garage in battle (owner request of 2026-09-24: TankiVerse parity): replaces the published <c>loadout</c> of the
    /// player's roster row in place — same team, same position in it, everything else on the row kept — the port of the
    /// reference's <c>res1_user</c> re-sending the tank with the new garage (BattlefieldModel.java:336-339). False when
    /// the player is not on this roster.
    /// </summary>
    public bool UpdateLoadout(string playerId, TankLoadoutDto? loadout)
    {
        foreach (var team in new[] { Red, Blue })
        {
            var index = team.FindIndex(p => p.Id == playerId);
            if (index >= 0)
            {
                team[index] = team[index] with { Loadout = loadout };
                return true;
            }
        }

        return false;
    }

    /// <summary>
    /// Chat commands (docs/CHAT_COMMANDS_SPEC.md §3.4): re-stamps the <c>rank</c> of the player's roster row in place after
    /// an <c>/addscore</c> changed their rank index — same team, same position, everything else kept (a copy of
    /// <see cref="UpdateLoadout"/>). ASSUMPTION A14: the reference has no battle-side rank message; its chat reads the live
    /// rank (BattlefieldChatModel.java:290-293). False when the player is not on this roster.
    /// </summary>
    public bool UpdateRank(string playerId, int rank)
    {
        foreach (var team in new[] { Red, Blue })
        {
            var index = team.FindIndex(p => p.Id == playerId);
            if (index >= 0)
            {
                team[index] = team[index] with { Rank = rank };
                return true;
            }
        }

        return false;
    }

    /// <summary>
    /// Premium account (owner request of 2026-10-25): re-stamps the <c>premium</c> of the player's roster row in place after a grant or
    /// the expiry sweep changed it — <c>true</c> while it runs, null (absent on the wire) otherwise; a copy of <see cref="UpdateRank"/>.
    /// False when the player is not on this roster or the row already says so.
    /// </summary>
    public bool UpdatePremium(string playerId, bool premium)
    {
        bool? stamp = premium ? true : null;
        foreach (var team in new[] { Red, Blue })
        {
            var index = team.FindIndex(p => p.Id == playerId);
            if (index >= 0)
            {
                if (team[index].Premium == stamp)
                {
                    return false;
                }

                team[index] = team[index] with { Premium = stamp };
                return true;
            }
        }

        return false;
    }

    /// <summary>
    /// Ids of everyone in the battle, red first, as an immutable array built once per roster change (perf pass S4: every
    /// broadcast, every relayed pose and every objective tick asked for a fresh copy — two arrays per call). Players only
    /// ever join and leave through <see cref="AddPlayer"/> and <see cref="RemovePlayer"/>, which drop it; a row replaced in
    /// place (a loadout, a rank) keeps its id. Read under <see cref="BattleService"/>'s lock like everything else here.
    /// </summary>
    public ImmutableArray<string> MemberIdSnapshot
    {
        get
        {
            if (_memberIds is not { } ids)
            {
                ids = ImmutableCollectionsMarshal.AsImmutableArray(MemberIds());
                _memberIds = ids;
            }

            return ids;
        }
    }

    private ImmutableArray<string>? _memberIds;

    /// <summary>
    /// Spectator mode (0.2.1): the ids of everyone who receives the battle's broadcasts — <see cref="MemberIds"/> (red
    /// first) followed by the spectators — the reference's <c>sendToAllPlayers</c> audience, which sends to every inited
    /// player and then to every spectator (server-main BattlefieldModel.java:508-528). Cached like
    /// <see cref="MemberIdSnapshot"/> and dropped on any roster or spectator change. Read under <see cref="BattleService"/>'s lock.
    /// </summary>
    public ImmutableArray<string> AudienceIdSnapshot
    {
        get
        {
            if (_audienceIds is not { } ids)
            {
                if (Spectators.Count == 0)
                {
                    ids = MemberIdSnapshot;
                }
                else
                {
                    var all = new string[PlayerCount + Spectators.Count];
                    MemberIds().CopyTo(all, 0);
                    Spectators.CopyTo(all, PlayerCount);
                    ids = ImmutableCollectionsMarshal.AsImmutableArray(all);
                }

                _audienceIds = ids;
            }

            return ids;
        }
    }

    private ImmutableArray<string>? _audienceIds;

    /// <summary>Ids of everyone in the battle, red first. A new array; the caller may keep it.</summary>
    public string[] MemberIds()
    {
        var ids = new string[PlayerCount];
        var index = 0;
        foreach (var player in Red)
        {
            ids[index++] = player.Id;
        }

        foreach (var player in Blue)
        {
            ids[index++] = player.Id;
        }

        return ids;
    }

    /// <summary>
    /// Immutable wire snapshot (new lists). Each roster entry is stamped with the ping <paramref name="pings"/> reports
    /// for that player <em>right now</em> (BATTLE_HUD_SPEC.md §3), so every publish of a battle carries fresh values and
    /// nothing has to be pushed separately; with no source the field stays null and is omitted from the JSON.
    /// <paramref name="scores"/> stamps <c>kills</c> / <c>deaths</c> / <c>score</c> the same way (WEAPONS_SPEC.md §5.4),
    /// asking for the counters earned in <em>this</em> battle, so a player just arrived from another one never carries
    /// its counters here; with no source all three stay 0, which is also what they read before anyone has fired.
    /// <paramref name="clock"/> stamps <c>timeLeftMs</c>, the round clock the lobby counts down (objectives fix pass,
    /// BATTLE_SPEC.md §8.6); with no source it stays null and is omitted.
    /// </summary>
    public BattleDto ToDto(IPingSource? pings = null, ICombatScoreSource? scores = null, IBattleClockSource? clock = null) => new(
        Id,
        MapId,
        MapName,
        Mode,
        MaxPlayers,
        HostPlayerId,
        CreatedAtUtc,
        SnapshotTeam(Red, Id, pings, scores),
        SnapshotTeam(Blue, Id, pings, scores),
        Theme,
        Night,
        Name,
        Settings.TimeLimitSeconds,
        Settings.ScoreLimit,
        Settings.MinRank,
        Settings.MaxRank,
        Settings.AutoBalance,
        Settings.FriendlyFire,
        Settings.PrivateBattle,
        Settings.ProBattle,
        Settings.Bonuses,
        Settings.EquipmentChange,
        Settings.Format,
        clock?.TimeLeftMs(Id, CreatedAtUtc, Settings.TimeLimitSeconds),
        GoldDropZones: Settings.GoldDropZones,
        Protection: Settings.Protection,
        DominationMode: Settings.DominationMode,
        BonusKinds: Settings.EnabledBonusKinds,
        Flashbang: Settings.Flashbang,
        Overdrive: Settings.Overdrive);

    private static PlayerRefDto[] SnapshotTeam(List<PlayerRefDto> team, string battleId, IPingSource? pings, ICombatScoreSource? scores)
    {
        var snapshot = new PlayerRefDto[team.Count];
        for (var i = 0; i < team.Count; i++)
        {
            var player = team[i];
            var pingMs = pings?.TryGetPingMs(player.Id);
            var counters = scores?.GetCounters(player.Id, battleId) ?? CombatCounters.Empty;
            snapshot[i] = pingMs == player.PingMs
                          && counters.Kills == player.Kills
                          && counters.Deaths == player.Deaths
                          && counters.Score == player.Score
                ? player
                : player with
                {
                    PingMs = pingMs,
                    Kills = counters.Kills,
                    Deaths = counters.Deaths,
                    Score = counters.Score,
                };
        }

        return snapshot;
    }
}
