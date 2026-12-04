namespace Arena.Server.Bots;

public sealed class BotOptions
{
    /// <summary>
    /// Off unless the operator turns it on (<c>Bots:Enabled</c>; appsettings.Development.json does): <c>/addbot</c> starts a
    /// headless Godot process per battle, which a public server must not offer to every battle creator by default.
    /// </summary>
    public bool Enabled { get; set; }
    public string[]? EnabledModes { get; set; }
    public string Skill { get; set; } = "expert";
    // Null defaults matter: ConfigurationBinder appends to pre-populated arrays.
    public string[]? Turrets { get; set; }
    public string[] Modes() => EnabledModes ?? ["DM", "TDM", "CP", "CTF"];
    /// <summary>
    /// The turrets bots may get (each bot draws one its rank allows, BotLoadoutPolicy); null = every turret of the game
    /// (owner decision of 2026-10-01: random hull and turret by rank).
    /// </summary>
    public string[] Loadouts() => Turrets ?? AllTurrets;

    public static readonly string[] AllTurrets =
        ["smoky", "twins", "thunder", "railgun", "ricochet", "hammer", "firebird", "freeze", "vulcan", "isida", "shaft"];

    /// <summary>What every bot's display name starts with (owner decision of 2026-10-01: a visible marker).</summary>
    public string NamePrefix { get; set; } = "[BOT] ";

    /// <summary>The server-wide cap (below 1) or boost (above 1) of the rank-based skill curve (BotRankProfile).</summary>
    public double SkillScale { get; set; } = 1.0;

    /// <summary>
    /// The rank band of bots that join a battle with no human inside (rank indexes 1..31). ASSUMPTION: a mid band, so a
    /// player of any rank who arrives meets neither recruits nor marshals; bots that join later follow the humans.
    /// </summary>
    public int IdleRankMin { get; set; } = 8;
    public int IdleRankMax { get; set; } = 16;
    public BotTuning Expert { get; set; } = new();
    /// <summary>
    /// Whether battle hosts and admins may add bots with <c>/addbot</c>. Off on the public server (server/deploy/install.sh): its bots
    /// fill the permanent battles only, because a bot kill pays into the battle fund and a host could otherwise farm the fund
    /// with bots of their own.
    /// </summary>
    public bool AddBotCommand { get; set; } = true;
    public bool Diagnostics { get; set; }
    public string GodotExecutable { get; set; } = "";
    public string ProjectPath { get; set; } = "";
    /// <summary>
    /// A packaged worker (server/deploy/build_bot_worker.ps1, the "Linux Bot Worker" export): when set it is run instead of
    /// Godot with <see cref="ProjectPath"/>, from its own pack. The folders below are what it reads its map data, converted tank
    /// models and original tank data from (the worker's ARENA_BOT_MAPS, ARENA_BOT_TANK_GLTF, ARENA_BOT_TANK_DATA); an empty
    /// one leaves the worker's own default, the development tree's. <see cref="MapsPath"/> names the MAPS FOLDER, the layout of
    /// <c>server/maps</c>: <c>&lt;MapFile&gt;</c> under it is the catalog's <c>MapFile</c>, e.g. <c>Garadoki/map_garadoki.xml</c> (the map's
    /// one XML file, docs/MAP_XML.md). Beside a packaged worker it defaults to <c>&lt;worker folder&gt;/maps</c>
    /// (build_bot_worker.ps1 puts it there).
    /// </summary>
    public string WorkerExecutable { get; set; } = "";
    public string MapsPath { get; set; } = "";
    public string TankModelsPath { get; set; } = "";
    public string TankDataPath { get; set; } = "";
    /// <summary>Where the workers' Godot logs go; empty = <c>arena-bot-worker</c> under the system temp directory.</summary>
    public string LogDirectory { get; set; } = "";
    public int MaxBotsPerBattle { get; set; } = 8;
    public int MaxSimulations { get; set; } = 2;
    public int StartupTimeoutSeconds { get; set; } = 60;

    /// <summary>How many workers may be starting at once, server-wide (each loads a whole map). Clamped 1..4.</summary>
    public int MaxConcurrentStarts { get; set; } = 1;

    /// <summary>
    /// The wait before a battle's worker is started again after it died or misbehaved; it doubles with each failure up to
    /// <see cref="RestartBackoffMaxMs"/>, and drops back once a worker has run <see cref="HealthyResetSeconds"/>.
    /// </summary>
    public int RestartBackoffMs { get; set; } = 1000;
    public int RestartBackoffMaxMs { get; set; } = 60_000;
    public int HealthyResetSeconds { get; set; } = 120;

    /// <summary>
    /// The breaker: this many worker failures of one battle within <see cref="BreakerWindowSeconds"/> stop its restarts
    /// for <see cref="BreakerPauseSeconds"/> (logged as an error), so a worker that cannot run does not burn the CPU.
    /// </summary>
    public int BreakerFailures { get; set; } = 8;
    public int BreakerWindowSeconds { get; set; } = 600;
    public int BreakerPauseSeconds { get; set; } = 600;

    /// <summary>A worker whose working set grows past this many MB is replaced. 0 = no limit.</summary>
    public int WorkerMemoryLimitMb { get; set; }

    /// <summary>
    /// While humans are in a permanent battle, bots join it one at a time, this far apart, so a battle refilling after a
    /// player left does not flood the roster; with nobody inside they all join at once.
    /// </summary>
    public int FillAddIntervalMs { get; set; } = 750;

    /// <summary>An <c>/addbot</c> battle whose bots are all gone (none seated, none asked for) ends its worker after this long.</summary>
    public int IdleWorkerSeconds { get; set; } = 5;
}

// Proposed tuning defaults, not measurements of human skill. Every profile obeys normal tank limits.
public sealed record BotSkill(double ReactionSeconds, double AimErrorRadians, double MemorySeconds)
{
    public static BotSkill? Find(string name) => name.ToLowerInvariant() switch
    {
        "easy" => new(0.65, 0.028, 3),
        "normal" => new(0.32, 0.012, 6),
        "hard" => new(0.22, 0.008, 7),
        "expert" => new(0.18, 0.004, 7),
        _ => null
    };
}

public sealed class BotTuning
{
    public double DecisionSeconds { get; set; } = 0.22;
    public double ReactionSeconds { get; set; } = 0.18;
    public double AimErrorRadians { get; set; } = 0.004;
    public double MemorySeconds { get; set; } = 7;
    public double MinimumMemoryConfidence { get; set; } = .15;
    public double PerceptionSeconds { get; set; } = .2;
    public double GeometrySeconds { get; set; } = 1.2;
    public double ReplanSeconds { get; set; } = .8;
    public double PredictionSeconds { get; set; } = 1.2;
    public double CommitmentSeconds { get; set; } = 1.5;
    public double SwitchMargin { get; set; } = 0.22;
    public double RetreatHealth { get; set; } = 0.3;
    public double AcceptableThreatRatio { get; set; } = 1.7;
    public double PreferredRangeScale { get; set; } = 1;
    public double ObjectiveWeight { get; set; } = 1.5;
    public double RoleCommitmentSeconds { get; set; } = 4;
    public double StuckSeconds { get; set; } = 2.2;
    public int RecoveryAttempts { get; set; } = 3;

    /// <summary>How long a railgun's target must have stayed in a clear sight line before the bot starts the charge.</summary>
    public double StableSightSeconds { get; set; } = .25;

    /// <summary>How long a Vulcan keeps its barrels turning after its last shot while it has lost its target.</summary>
    public double KeepSpunSeconds { get; set; } = .6;

    /// <summary>How long after losing sight of a target a splash gun still fires at the spot it was last seen.</summary>
    public double SplashMemorySeconds { get; set; } = 1.5;

    /// <summary>How much a target the bot believes it has nearly finished (its own damage over the hull's armour) outranks others.</summary>
    public double FinishWeight { get; set; } = .6;

    /// <summary>How long one strafing leg lasts, drawn at random between these (so the reversals have no rhythm).</summary>
    public double StrafeMinSeconds { get; set; } = 1.2;
    public double StrafeMaxSeconds { get; set; } = 3.0;

    /// <summary>How far a bot keeps from friends when it picks a lane or an orbit point.</summary>
    public double SeparationMetres { get; set; } = 6;

    /// <summary>How long a bot may turn in place toward its route without headway before it counts as stuck.</summary>
    public double TurnStuckSeconds { get; set; } = 3;

    /// <summary>A repair kit below this health; and below <see cref="RepairUnderFireHealth"/> while being hurt.</summary>
    public double RepairHealth { get; set; } = .35;
    public double RepairUnderFireHealth { get; set; } = .6;

    /// <summary>Double damage on a target the bot believes it has taken this much of (its damage over the hull's armour).</summary>
    public double FinishHurt { get; set; } = .4;

    /// <summary>Nitro for a goal farther than this with no enemy in sight.</summary>
    public double NitroDistanceMetres { get; set; } = 60;

    /// <summary>
    /// How much more a target is worth while it hurts the bot (within <see cref="ThreatMemorySeconds"/>) and while its gun
    /// points at the bot (docs/BOT_TACTICS_RESEARCH.md: strong players answer whoever is shooting them). ASSUMPTION (AI tuning).
    /// </summary>
    public double HurtByWeight { get; set; } = .6;
    public double AimedAtWeight { get; set; } = .4;
    public double ThreatMemorySeconds { get; set; } = 3;

    /// <summary>
    /// A gun reloading at least this long ducks into cover between shots (docs/BOT_TACTICS_RESEARCH.md: peek, shoot, hide
    /// with Railgun, Thunder, Shaft); a quicker one keeps fighting through its reload. ASSUMPTION (AI tuning).
    /// </summary>
    public double CoverReloadSeconds { get; set; } = 2.5;

    /// <summary>How many bots go for a gold box (bot plan phase 13: one, two at most).</summary>
    public int GoldCollectors { get; set; } = 1;

    /// <summary>The drop zone's truce: no bot fires into or out of this circle round the box (owner decision of 2026-10-01: about 40 m).</summary>
    public double TruceRadiusMetres { get; set; } = 40;

    /// <summary>The second collector goes in once the box has been within reach this long and is still there (bot plan phase 13).</summary>
    public double GoldLateSeconds { get; set; } = 3;

    /// <summary>ASSUMPTION (AI tuning): the collectors give up a box still there this long after it came within reach (a roof, a hole).</summary>
    public double GoldGiveUpSeconds { get; set; } = 30;

    /// <summary>ASSUMPTION (AI tuning): how long the bots inside the zone drive out of it once the box is gone.</summary>
    public double LeaveZoneSeconds { get; set; } = 4;
    public int Seed { get; set; } = 1729;
    public BotSkill Skill() => new(Math.Clamp(ReactionSeconds, .1, 2),
        Math.Clamp(AimErrorRadians, .001, .1), Math.Clamp(MemorySeconds, 1, 15));
}
