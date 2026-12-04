namespace Arena.Server.Options;

/// <summary>
/// Section "PermanentBattles": the battles the server keeps alive with bots (owner decision of 2026-10-01). Off unless
/// <see cref="Enabled"/>; each battle is created at startup and again whenever it is gone (<c>PermanentBattleService</c>).
/// </summary>
public sealed class PermanentBattlesOptions
{
    public const string SectionName = "PermanentBattles";

    public bool Enabled { get; set; }

    /// <summary>The host id the permanent battles carry: a system id, never a player's (so only an admin may /addbot there).</summary>
    public string HostId { get; set; } = "system";

    /// <summary>How often the service checks that every permanent battle and its bots exist.</summary>
    public int CheckSeconds { get; set; } = 5;

    /// <summary>
    /// The battles. Null keeps <see cref="Defaults"/>; a configured list replaces them (null by default because the
    /// configuration binder appends to a pre-filled array).
    /// </summary>
    public PermanentBattleOptions[]? Battles { get; set; }

    public PermanentBattleOptions[] Resolved() => Battles ?? Defaults;

    /// <summary>
    /// The one permanent battle of the public server. Owner decision of 2026-10-04: "On the public server delete all the 24/7
    /// bot maps and leave only one Sandbox map for the bots" — the server keeps a single Sandbox battle for the bots, and the
    /// other 19 permanent battles were removed. Sandbox went with every map resource (2026-10-15) and is one of the map XML
    /// files of server/maps again. Players still create their own battles on every map of the catalog, and a configured
    /// <see cref="Battles"/> list still replaces this one. Every rank may join; crates, gold drops and equipment change are
    /// on. Sandbox seats 8 at most; the bot target of 6 is an ASSUMPTION to tune.
    /// </summary>
    public static readonly PermanentBattleOptions[] Defaults =
    [
        new() { Name = "Sandbox Summer", MapId = "sandbox_summer", Theme = "SUMMER", Mode = "DM", MaxPlayers = 8, BotTarget = 6 },
    ];
}

/// <summary>One permanent battle: what it is created with, and how many tanks its bots keep it at.</summary>
public sealed class PermanentBattleOptions
{
    public string Name { get; set; } = "";
    public string MapId { get; set; } = "";
    public string Theme { get; set; } = "SUMMER";
    public string Mode { get; set; } = "DM";
    public int MaxPlayers { get; set; } = 8;

    /// <summary>The number of tanks bots keep the battle at (Bots fill policy); 0 = no bots.</summary>
    public int BotTarget { get; set; }

    /// <summary>Null for both keeps the battle defaults (a 900 s round).</summary>
    public int? TimeLimitSeconds { get; set; }
    public int? ScoreLimit { get; set; }
}
