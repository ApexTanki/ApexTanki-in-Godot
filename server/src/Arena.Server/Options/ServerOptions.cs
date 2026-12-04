namespace Arena.Server.Options;

/// <summary>Section "Jwt". <see cref="Secret"/> may be empty in configuration; Program resolves the effective secret.</summary>
public sealed class JwtOptions
{
    public const string SectionName = "Jwt";
    public const int MinSecretLength = 32;

    public string Secret { get; set; } = "";
    public string Issuer { get; set; } = "arena";
    public string Audience { get; set; } = "arena-client";
    public double LifetimeHours { get; set; } = 12;

    /// <summary>
    /// How long a refresh session lives without being used (<c>POST /api/auth/refresh</c>): every refresh slides the end
    /// forward by this much, so a player who plays at least once a month is never asked for the password again.
    /// ASSUMPTION: 30 days; the reference has no refresh model to take a value from (docs/PROTOCOL.md "Sessions").
    /// </summary>
    public double RefreshLifetimeDays { get; set; } = 30;

    public bool HasUsableSecret => !string.IsNullOrWhiteSpace(Secret) && Secret.Length >= MinSecretLength;
}

/// <summary>
/// Section "Client" (docs/PROTOCOL.md "Client version"): the oldest game client the server accepts and where the update
/// packages the launcher downloads live.
/// </summary>
public sealed class ClientOptions
{
    public const string SectionName = "Client";

    /// <summary>
    /// The oldest client version (<c>client/game/project.godot</c> <c>application/config/version</c>) allowed into the game.
    /// Empty means no check. Raised only when the server stops understanding older clients — never for a server-only
    /// change, which must not make any player update (docs/CONVENTIONS.md "Versioning").
    /// </summary>
    public string MinimumVersion { get; set; } = "";

    /// <summary>
    /// Folder of update packages for the 64-bit client (the default architecture, and every package until 0.2.1), one
    /// sub-folder per version: <c>&lt;dir&gt;/&lt;version&gt;/manifest.json</c> and <c>&lt;dir&gt;/&lt;version&gt;/files/…</c>
    /// (client/deploy/windows/publish_client.ps1). Empty means none is offered. A manifest here must carry no <c>arch</c>.
    /// </summary>
    public string PackageDirectory { get; set; } = "";

    /// <summary>
    /// Folder of update packages for the 32-bit client (0.2.1, docs/PROTOCOL.md "Client version"), the same layout as
    /// <see cref="PackageDirectory"/>, selected by <c>?arch=x86_32</c> on the three client endpoints. Empty means nothing
    /// is offered to an x86_32 launcher (it then reports UP_TO_DATE; it never receives x64 files). A manifest here must
    /// carry <c>"arch": "x86_32"</c>. Environment: <c>ARENA_Client__PackageDirectoryX86_32</c>.
    /// </summary>
    public string PackageDirectoryX86_32 { get; set; } = "";

    /// <summary>
    /// The release-notes file served by <c>GET /api/client/notes</c> (0.2.1, the launcher's "Update history"). Empty means
    /// <c>&lt;PackageDirectory&gt;/release_notes.json</c> — where client/deploy/windows/install_client_package.sh places it for both
    /// architectures; the package store ignores files when scanning versions. Environment:
    /// <c>ARENA_Client__ReleaseNotesFile</c>.
    /// </summary>
    public string ReleaseNotesFile { get; set; } = "";
}

/// <summary>Section "Database". A relative <see cref="Path"/> is resolved next to the binary.</summary>
public sealed class DatabaseOptions
{
    public const string SectionName = "Database";

    public string Path { get; set; } = "arena.db";
}

/// <summary>Section "Chat".</summary>
public sealed class ChatOptions
{
    public const string SectionName = "Chat";

    public int HistorySize { get; set; } = 100;
    public int MaxLength { get; set; } = 300;
    public int MinIntervalMs { get; set; } = 500;

    /// <summary>
    /// Lets every player run <c>/addcry</c> and <c>/addscore</c> (the owner's decision of 2026-09-24, ASSUMPTION A2 of
    /// docs/CHAT_COMMANDS_SPEC.md §2.4): they set crystals and rank at will, which is a test aid. True keeps that. Set it to
    /// false (<c>ARENA_Chat__OpenDevCommands=false</c>) on a public server and only <see cref="Arena.Server.Players.PlayerRoles.Admin"/>
    /// accounts may run them; everyone else is answered like for an unknown command.
    /// </summary>
    public bool OpenDevCommands { get; set; } = true;
}

/// <summary>Section "Battles".</summary>
public sealed class BattlesOptions
{
    public const string SectionName = "Battles";

    /// <summary>
    /// Seconds a battle may stay empty before the sweeper removes it: the reference's
    /// <c>TIME_FOR_REMOVING_EMPTY_BATTLE = 20000L</c> ms (server-main/.../system/BattlesGC.java:17). It was 120 s until
    /// 2026-09-24 (owner request of 2026-09-24: TankiVerse parity, BATTLE_SPEC.md §8.2).
    /// </summary>
    public int EmptyTtlSeconds { get; set; } = 20;

    /// <summary>
    /// Lets a Recruit (rank index 1) create battles. The reference refuses them — "Your rank must be higher than
    /// private." (server-main/.../lobby/LobbyManager.java:570-575) — and so does this server by default
    /// (<c>create_rank_too_low</c>). Every new account starts as a Recruit (Progression.StartingTotalXp = 0), so the
    /// integration tests and the e2e tools, whose accounts are all fresh, switch this on
    /// (<c>Battles:AllowRecruitCreate=true</c> / <c>ARENA_Battles__AllowRecruitCreate=true</c>). Default false, and false
    /// in appsettings.json (production).
    /// <para>
    /// ASSUMPTION (BATTLE_SPEC.md §8.2, §8.7): appsettings.Development.json switches it ON, because that is the
    /// environment run_server.cmd / play.cmd run in (launchSettings.json) and the game has no path yet that earns XP
    /// (PlayerRepository.UpdateProgressAsync has no production caller): with the ban on, every account would stay a
    /// Recruit and the owner's local game could create no battle at all. Remove that override once battles award XP — they
    /// do since 2026-10-15 (docs/EXPERIENCE_2015.md); the override is left for the owner to remove.
    /// </para>
    /// </summary>
    public bool AllowRecruitCreate { get; set; }

    /// <summary>
    /// What a held-fire weapon's tick (firebird, freeze, isida, vulcan <c>battle.hit</c>) gets when no <c>battle.shot</c> press
    /// is behind it (Battles/CombatTickPress.cs; audit of 2026-10-13, finding T1): <c>Off</c>, <c>Log</c> or <c>Enforce</c>
    /// (<c>Battles:TickPress</c> / <c>ARENA_Battles__TickPress</c>). <b>ASSUMPTION</b>: the default is <c>Log</c> — the tick is
    /// resolved as it always was and the first one of each run is written to the log — because the rule has not met real
    /// play yet: a press the server never saw (a frame the inbound budget dropped, a client build that orders its frames
    /// differently) would cost an honest player every tick of that burst. Switch to <c>Enforce</c> once the log of real
    /// battles stays empty; the one-victim tick and the pose-bound distance of the same audit are not behind this switch.
    /// </summary>
    public Arena.Server.Battles.TickPressMode TickPress { get; set; } = Arena.Server.Battles.TickPressMode.Log;

    /// <summary>
    /// The chance that the battle fund's threshold, once reached, drops a GOLD BOX (owner request of 2026-10-14: "make the gold
    /// box drop chance 30 %"): <c>Battles:GoldBoxChance</c> / <c>ARENA_Battles__GoldBoxChance</c>, 0..1, default 0.30. A trigger that
    /// rolls neither a gold box nor a container drops nothing and the fund starts again (<see cref="ContainerChance"/>,
    /// docs/DROP_ZONES_SPEC.md §11). The reference dropped one on every trigger (1.0). The explicit routes - <c>/dropgold</c>,
    /// <c>/dropcont</c>, the Gold Box supply - always drop. Sits behind the battle's own Goldboxes setting.
    /// </summary>
    public double GoldBoxChance { get; set; } = Arena.Server.Battles.GoldBoxService.DefaultGoldBoxChance;

    /// <summary>
    /// The chance that the same trigger drops a CONTAINER instead (owner request of 2026-10-14: "container drop chance 15 %"):
    /// <c>Battles:ContainerChance</c> / <c>ARENA_Battles__ContainerChance</c>, 0..1, default 0.15; 0 turns containers off. The roll is
    /// one number: below <see cref="GoldBoxChance"/> gold, below the two chances together a container, else nothing (so the two are
    /// clamped to a sum of 1). A container is announced exactly like a gold box (the siren, 28 s, a gold region, the parachute
    /// fall), pays nothing and gives no effect; whoever catches it gets one default container in their garage.
    /// </summary>
    public double ContainerChance { get; set; } = Arena.Server.Battles.GoldBoxService.DefaultContainerChance;

    // The global CtfCaptureLimit / CpScoreLimit / ObjectiveRoundSeconds / ObjectiveIntermissionSeconds options are gone
    // (objectives port, owner request of 2026-09-24: TankiVerse parity, decision O7): every battle's time and score limit
    // are its own (BattleDto.TimeLimitSeconds / ScoreLimit), and the finish window is the reference's fixed 10 000 ms
    // (BattleRoundService.FinishWindowMs).
}

/// <summary>
/// Section "Realtime" (BATTLE_HUD_SPEC.md §3 → ping). Both values are clamped when read, so a nonsensical
/// configuration degrades instead of breaking the heartbeat.
/// </summary>
public sealed class RealtimeOptions
{
    public const string SectionName = "Realtime";

    /// <summary>
    /// Seconds between two heartbeats sent to each connection. Three keeps the scoreboard lively (five samples span
    /// 15 s) at a handful of bytes per player per second.
    /// </summary>
    public int HeartbeatSeconds { get; set; } = 3;

    /// <summary>Seconds after the newest answered heartbeat before a session's ping is reported as unknown.</summary>
    public int PingStaleSeconds { get; set; } = 15;

    /// <summary>
    /// Frames per second one WebSocket connection may send (<see cref="Arena.Server.Realtime.InboundBudget"/>'s refill rate);
    /// 0 is no limit. Not set: 120 in Production and no limit elsewhere (Program.cs), so Development and the tests, which send
    /// bursts, are not throttled. An honest client sends well under 60 a second.
    /// </summary>
    public int? MaxInboundFramesPerSecond { get; set; }

    /// <summary>How many frames a connection may send at once before <see cref="MaxInboundFramesPerSecond"/> applies.</summary>
    public int InboundBurstFrames { get; set; } = 240;

    /// <summary>Seconds a connection may keep its budget drained (every frame dropped) before it is closed with 1008.</summary>
    public int InboundAbuseSeconds { get; set; } = 10;

    public TimeSpan HeartbeatInterval => TimeSpan.FromSeconds(Math.Clamp(HeartbeatSeconds, 1, 60));

    /// <summary>Never shorter than two intervals: one missed heartbeat must not blank a healthy player's ping.</summary>
    public TimeSpan PingStaleWindow
    {
        get
        {
            var minimum = (int)Math.Ceiling(HeartbeatInterval.TotalSeconds) * 2;
            return TimeSpan.FromSeconds(Math.Clamp(PingStaleSeconds, minimum, 600));
        }
    }
}

/// <summary>
/// Section "Garage" (GARAGE_SPEC.md → Sale). <see cref="SaleEndsAtUtc"/> may be left unset in configuration; Program calls
/// <see cref="ResolveSaleEnd"/> once at startup so it becomes "server start + 7 days".
/// </summary>
public sealed class GarageOptions
{
    public const string SectionName = "Garage";
    public const int DefaultSaleDays = 7;

    /// <summary>Discount applied to every turret and hull while the sale runs; 0 disables the sale.</summary>
    public int SaleDiscountPercent { get; set; } = 50;

    /// <summary>End of the sale (UTC). Null until <see cref="ResolveSaleEnd"/> runs.</summary>
    public DateTime? SaleEndsAtUtc { get; set; }

    /// <summary>
    /// The product kits' rotation (docs/KITS_SPEC.md §4): true (the wiki's behaviour) offers each tank kit for one
    /// two-week period of every three, with a countdown; false keeps every tank kit on offer all the time. Supply kits are
    /// never rotated either way. Environment: <c>ARENA_Garage__KitRotation=false</c>.
    /// </summary>
    public bool KitRotation { get; set; } = true;

    /// <summary>
    /// Normalises a configured end to UTC (the configuration binder parses "…Z" into local time) or, when nothing is
    /// configured, sets it to <paramref name="now"/> + <see cref="DefaultSaleDays"/>. Idempotent.
    /// </summary>
    public void ResolveSaleEnd(DateTimeOffset now)
    {
        if (SaleEndsAtUtc is { } configured)
        {
            SaleEndsAtUtc = configured.Kind switch
            {
                DateTimeKind.Utc => configured,
                DateTimeKind.Local => configured.ToUniversalTime(),
                _ => DateTime.SpecifyKind(configured, DateTimeKind.Utc),
            };
            return;
        }

        SaleEndsAtUtc = now.UtcDateTime.AddDays(DefaultSaleDays);
    }
}
