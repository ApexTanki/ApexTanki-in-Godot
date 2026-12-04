using System.Collections.Immutable;
using System.Globalization;
using Arena.Server.Garage;
using Arena.Server.Options;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Logging.Abstractions;

namespace Arena.Server.Persistence;

/// <summary>Connection factory and schema owner. A relative <c>Database:Path</c> is resolved next to the binary.</summary>
public sealed class SqliteDatabase
{
    /// <summary>Column that replaced the level / xp pair (docs/RANKS.md §2); the legacy columns stay but are never read.</summary>
    public const string TotalXpColumn = "total_xp";

    /// <summary>
    /// The chat-command role (docs/CHAT_COMMANDS_SPEC.md §2.1): <c>TEXT NOT NULL DEFAULT 'player'</c>, values of
    /// <see cref="Players.PlayerRoles"/>, set by <c>Arena.Server set-role</c>. No CHECK constraint, so a future role needs no
    /// table rebuild; anything else stored reads as <c>player</c> (<see cref="Players.PlayerRoles.Normalize"/>).
    /// </summary>
    public const string RoleColumn = "role";

    /// <summary>
    /// Premium account (owner request of 2026-10-25): <c>player_premium.welcome_pending</c>, <c>TEXT NULL</c> — the greeting the
    /// client still owes the player (<c>welcome</c> / <c>return</c>, <see cref="Arena.Contracts.Players.PremiumWelcomeKinds"/>),
    /// set by a grant that starts a Premium and cleared by <c>POST /api/premium/welcome-seen</c> or the expiry sweep.
    /// </summary>
    public const string PremiumWelcomeColumn = "welcome_pending";

    /// <summary>
    /// The four paints of the removed War: Domination event (the seasonal territory war, deleted on the owner's request
    /// of 2026-10-03): its JOIN granted one and its faction assignment swapped it for another.
    /// <see cref="RemoveWarLeftoversAsync"/> takes them out of a database that ran the event.
    /// </summary>
    internal static readonly ImmutableArray<string> RemovedWarPaintIds =
        ["war_distributor", "war_bears", "war_lions", "war_wolves"];

    /// <summary>
    /// The paints deleted on the owner's request of 2026-10-06, each with what its owners are refunded — frozen, because no price
    /// paid is stored and a refund pays back what the garage asked: purple, carbon and cobalt at their list prices (the TLVK paints
    /// replaced them), and the TLVK paints of 1.0.3b that the paints folder did not keep, at the tier price of the old container stage
    /// (<see cref="GarageCatalog.RetiredTlvkPaintRefunds"/>, generated from <c>retired_paints.json</c>; a TLVK id the catalog still has
    /// is not in it). <see cref="RemoveRetiredPaintsAsync"/> credits every owner, turns an equipped one into green and deletes the rows.
    /// The owner's request of 2026-10-15 (only the official Tanki Online garage paints stay) adds nordic at its list price and every
    /// paint of the paints folder (<see cref="GarageCatalog.RemovedFolderPaintIds"/>) at 0: none of those was ever sold for crystals,
    /// and <c>/unlockgarage</c> gave all of them to anyone who asked, so a list-price refund would mint crystals.
    /// Never reuse these ids for a new paint: the cleanup would delete it again at every start.
    /// </summary>
    internal static readonly ImmutableDictionary<string, int> RetiredPaintRefunds = BuildRetiredPaintRefunds();

    private static ImmutableDictionary<string, int> BuildRetiredPaintRefunds()
    {
        var all = new Dictionary<string, int>(StringComparer.Ordinal)
        {
            ["purple"] = 1_200,
            ["carbon"] = 4_000,
            ["cobalt"] = 5_000,
            ["nordic"] = 3_200,
        };
        foreach (var (id, refund) in GarageCatalog.RetiredTlvkPaintRefunds)
        {
            all[id] = refund;
        }

        foreach (var id in GarageCatalog.RemovedFolderPaintIds)
        {
            all[id] = 0;
        }

        return all.ToImmutableDictionary(StringComparer.Ordinal);
    }

    /// <summary>
    /// The refund of the paint in column <c>item_id</c> as one SQL expression, grouped by price (a handful of branches instead of one
    /// per paint): <c>CASE WHEN item_id IN (...) THEN 400 ... ELSE 0 END</c>. The ids are constants of this class.
    /// </summary>
    private static string RefundCase() => RefundCase("item_id", RetiredPaintRefunds);

    /// <summary><see cref="RefundCase()"/> for any column and refund table; the column name and the ids are constants of this class.</summary>
    private static string RefundCase(string column, ImmutableDictionary<string, int> refunds)
        => "CASE " + string.Join(" ", refunds.GroupBy(pair => pair.Value).OrderBy(group => group.Key).Select(
            group => $"WHEN {column} IN ({string.Join(", ", group.Select(pair => $"'{pair.Key}'"))}) THEN {group.Key}")) + " ELSE 0 END";

    /// <summary>
    /// The table of the removed turret alterations (owner request of 2026-10-09: every turret plays as its stock version).
    /// A player bought each alteration once, for its list price and never discounted, and the row says which: <c>player_id</c>,
    /// <c>alteration_id</c>, <c>item_id</c> (the turret), <c>mounted</c>. <see cref="RemoveRetiredAlterationsAsync"/> refunds the
    /// prices and drops it; <see cref="SchemaSql"/> no longer creates it.
    /// </summary>
    internal const string RetiredAlterationsTable = "garage_alterations";

    /// <summary>
    /// What each of the 44 removed alterations cost — frozen, because the catalog that listed them is gone and a refund pays
    /// back what the garage asked: the price was set by the rank that unlocked the alteration alone (20 000 crystals at master
    /// sergeant up to 200 000 at general), identical for every player and never reduced by a sale. The six that were never
    /// offered (Hammer's five and Firebird's Compact fuel tanks) cannot have been bought and are listed only so that no row
    /// goes unpriced. Never reuse these ids for something new: the cleanup would refund and delete it again at every start.
    /// </summary>
    internal static readonly ImmutableDictionary<string, int> RetiredAlterationRefunds =
        new Dictionary<string, int>(StringComparer.Ordinal)
        {
            ["smoky_assault_rounds"] = 20_000,
            ["smoky_supercumulative_rounds"] = 30_000,
            ["smoky_high_precision_aiming_system"] = 50_000,
            ["smoky_incendiary_rounds"] = 70_000,
            ["smoky_cryo_rounds"] = 100_000,
            ["smoky_autocannon"] = 180_000,
            ["firebird_high_pressure_pump"] = 20_000,
            ["firebird_compact_fuel_tanks"] = 70_000,
            ["firebird_incendiary_mix"] = 160_000,
            ["twins_plasma_accelerators"] = 20_000,
            ["twins_stabilized_plasma"] = 45_000,
            ["twins_heavy_plasmagun"] = 80_000,
            ["railgun_reinforced_aiming_transmission"] = 20_000,
            ["railgun_round_stabilization"] = 35_000,
            ["railgun_round_destabilization"] = 55_000,
            ["railgun_electromagnetic_accelerator_scout"] = 80_000,
            ["railgun_large_caliber_rounds"] = 100_000,
            ["railgun_death_herald_compulsator"] = 140_000,
            ["railgun_hyperspace_rounds"] = 180_000,
            ["isida_broadband_radiators"] = 20_000,
            ["isida_support_nanobots"] = 55_000,
            ["isida_nanomass_reactor"] = 80_000,
            ["thunder_subcaliber_rounds"] = 20_000,
            ["thunder_small_caliber_charging_machine"] = 65_000,
            ["thunder_sledgehammer_rounds"] = 120_000,
            ["hammer_slugger"] = 20_000,
            ["hammer_dragon_breath"] = 35_000,
            ["hammer_high_capacity_ammo_clip"] = 60_000,
            ["hammer_duplet"] = 100_000,
            ["hammer_adaptive_reload"] = 200_000,
            ["freeze_high_pressure_pump"] = 20_000,
            ["freeze_corrosive_mix"] = 90_000,
            ["freeze_shock_freeze"] = 180_000,
            ["ricochet_minus_field_stabilization"] = 20_000,
            ["ricochet_destabilized_plasma"] = 65_000,
            ["ricochet_plasma_torch"] = 120_000,
            ["ricochet_berserk"] = 200_000,
            ["shaft_short_band_emitter"] = 20_000,
            ["shaft_heavy_capacitors"] = 50_000,
            ["shaft_light_capacitors"] = 70_000,
            ["shaft_rapid_fire_mode"] = 120_000,
            ["vulcan_reinforced_aiming_transmission"] = 20_000,
            ["vulcan_incendiary_band"] = 60_000,
            ["vulcan_shooting_speed_regulator"] = 140_000,
        }.ToImmutableDictionary(StringComparer.Ordinal);

    /// <summary>
    /// The table of the two weapon alterations of 2026-10-14, Zenith and Cinder on the striker (removed again on the owner's
    /// request of 2026-10-15: the stock striker only): <c>player_id</c>, <c>alteration_id</c>, <c>turret_id</c>,
    /// <c>mounted</c>. Not <see cref="RetiredAlterationsTable"/>, the table of the 44 alterations of 2026-10-09.
    /// <see cref="RemoveRetiredWeaponAlterationsAsync"/> refunds the prices and drops it; <see cref="SchemaSql"/> no longer
    /// creates it.
    /// </summary>
    internal const string RetiredWeaponAlterationsTable = "garage_weapon_alterations";

    /// <summary>
    /// What each of the two removed weapon alterations cost — frozen, because the table that listed them
    /// (<c>server/tools/garage/alterations.json</c>) is gone and a refund pays back what the garage asked: a flat price, no
    /// rank, never reduced by a sale, identical for every player (Zenith 85 000 crystals, Cinder 55 000). Never reuse these ids
    /// for something new: the cleanup would refund and delete it again at every start.
    /// </summary>
    internal static readonly ImmutableDictionary<string, int> RetiredWeaponAlterationRefunds =
        new Dictionary<string, int>(StringComparer.Ordinal)
        {
            ["striker_zenith"] = 85_000,
            ["striker_cinder"] = 55_000,
        }.ToImmutableDictionary(StringComparer.Ordinal);

    /// <summary>
    /// The 35 skins removed on the owner's requests of 2026-10-15 ("on weapons and tanks, in the skin selection leave only Legacy,
    /// XT and Tanki X XT skins": every Prime, Demonic, Ultra and Dark skin of 2026-10-06) and 2026-10-25 ("remove tanki x skins": the 9
    /// Tanki X XT skins of 2026-10-15), each with what its owners are refunded —
    /// frozen, because the rows of <c>server/tools/garage/skins.json</c> that priced them are gone and a refund pays back what the
    /// skins window asked: the list price of the skin's type (Prime 5 500, Demonic 2 500, Ultra and Dark 7 500, Tanki X XT 5 000), identical for
    /// every player and never reduced by a sale (a skin is never discounted). None of them was in the container's pool, so a
    /// player owns one only by buying it. <see cref="RemoveRetiredSkinsAsync"/> credits every owner, takes the skin out of
    /// <c>garage_skins</c> — the mounted flag is the same row, so an equipped one goes back to the standard look — and leaves
    /// every XT and Legacy row alone. Never reuse these ids for a new skin: the cleanup would refund and delete it
    /// again at every start.
    /// </summary>
    internal static readonly ImmutableDictionary<string, int> RetiredSkinRefunds =
        new Dictionary<string, int>(StringComparer.Ordinal)
        {
            // Prime, 7 skins
            ["hornet_pr"] = 5_500,
            ["hunter_pr"] = 5_500,
            ["viking_pr"] = 5_500,
            ["titan_pr"] = 5_500,
            ["railgun_pr"] = 5_500,
            ["thunder_pr"] = 5_500,
            ["vulcan_pr"] = 5_500,
            // Demonic, 8 skins
            ["wasp_dc"] = 2_500,
            ["hunter_dc"] = 2_500,
            ["viking_dc"] = 2_500,
            ["firebird_dc"] = 2_500,
            ["isida_dc"] = 2_500,
            ["hammer_dc"] = 2_500,
            ["shaft_dc"] = 2_500,
            ["vulcan_dc"] = 2_500,
            // Ultra, 7 skins
            ["hornet_ut"] = 7_500,
            ["hunter_ut"] = 7_500,
            ["viking_ut"] = 7_500,
            ["mammoth_ut"] = 7_500,
            ["railgun_ut"] = 7_500,
            ["thunder_ut"] = 7_500,
            ["vulcan_ut"] = 7_500,
            // Dark, 4 skins
            ["hornet_dk"] = 7_500,
            ["viking_dk"] = 7_500,
            ["thunder_dk"] = 7_500,
            ["freeze_dk"] = 7_500,
            // Tanki X XT, 9 skins, removed on the owner's request of 2026-10-25 ("remove tanki x skins for hulls / weapons"): the
            // price of the XT type they sold at (ASSUMPTION A-SK-8). Never in a container pool, so bought only.
            ["wasp_tx"] = 5_000,
            ["hornet_tx"] = 5_000,
            ["hunter_tx"] = 5_000,
            ["viking_tx"] = 5_000,
            ["titan_tx"] = 5_000,
            ["smoky_tx"] = 5_000,
            ["twins_tx"] = 5_000,
            ["railgun_tx"] = 5_000,
            ["thunder_tx"] = 5_000,
        }.ToImmutableDictionary(StringComparer.Ordinal);

    /// <summary>The removed event's tables; <see cref="RemoveWarLeftoversAsync"/> drops them with their indexes.</summary>
    internal static readonly ImmutableArray<string> RemovedWarTables =
    [
        "war_seasons", "war_factions", "war_memberships", "war_turns", "war_ownership", "war_orders", "war_star_entries",
        "war_player_turns", "war_vault_claims", "war_rewards", "war_multipliers", "war_resolution_runs", "war_audit",
        "war_web_tickets", "war_web_sessions",
    ];

    /// <summary>
    /// The two tables of the removed Loadout screen (owner request of 2026-10-03, docs/GARAGE_2017_2019_SPEC.md §8): its
    /// invented 50-step micro-upgrades and its invented weapon configurations. <see cref="RemoveRetiredLoadoutAsync"/>
    /// refunds the first and drops both; <see cref="SchemaSql"/> no longer creates them.
    /// </summary>
    internal static readonly ImmutableArray<string> RetiredLoadoutTables =
        ["garage_micro_upgrades", "garage_weapon_configurations"];

    /// <summary>The most steps the removed micro-upgrades had (<c>MicroUpgradeRules.MaxSteps</c>, the table's <c>CHECK</c>).</summary>
    internal const int RetiredMicroMaxSteps = 50;

    /// <summary>
    /// The listed prices M0 … M3 of the eleven turrets as the released servers charged them — git baseline
    /// <c>1388e92</c>, <c>GarageCatalog.cs</c> — frozen here for <see cref="RetiredMicroRefund"/>. Not today's catalog: the
    /// RSC port has re-priced it, and a refund pays back what was paid (docs/GARAGE_2017_2019_SPEC.md §6.5). Hulls never
    /// had micro-upgrade rows: the old feature was turret-only.
    /// </summary>
    internal static readonly ImmutableDictionary<string, ImmutableArray<int>> RetiredMicroPrices =
        new Dictionary<string, ImmutableArray<int>>(StringComparer.Ordinal)
        {
            ["smoky"] = [450, 12_400, 61_800, 152_500],
            ["firebird"] = [650, 14_200, 66_300, 161_000],
            ["twins"] = [700, 15_100, 68_900, 168_400],
            ["railgun"] = [800, 17_600, 79_200, 199_300],
            ["isida"] = [900, 16_800, 72_500, 174_900],
            ["thunder"] = [1_100, 18_900, 76_400, 186_200],
            ["hammer"] = [1_250, 19_700, 78_100, 190_700],
            ["freeze"] = [1_300, 20_400, 80_600, 195_300],
            ["ricochet"] = [1_500, 21_800, 83_300, 203_800],
            ["shaft"] = [1_800, 23_600, 86_900, 212_400],
            ["vulcan"] = [2_000, 24_900, 89_500, 219_600],
        }.ToImmutableDictionary(StringComparer.Ordinal);

    private const string SchemaSql = """
        CREATE TABLE IF NOT EXISTS players (
            id TEXT PRIMARY KEY,
            username TEXT NOT NULL UNIQUE COLLATE NOCASE,
            password_hash TEXT NOT NULL,
            level INT NOT NULL DEFAULT 1,
            xp INT NOT NULL DEFAULT 0,
            total_xp INT NOT NULL DEFAULT 0,
            crystals INT NOT NULL DEFAULT 0,
            stars INT NOT NULL DEFAULT 0,
            created_at_utc TEXT NOT NULL,
            role TEXT NOT NULL DEFAULT 'player'
        );
        CREATE TABLE IF NOT EXISTS garage_items (
            player_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            modification INT NOT NULL DEFAULT 0,
            PRIMARY KEY (player_id, item_id)
        );
        CREATE TABLE IF NOT EXISTS garage_equipped (
            player_id TEXT PRIMARY KEY,
            turret_id TEXT NOT NULL,
            hull_id TEXT NOT NULL,
            paint_id TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS garage_supplies (
            player_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            quantity INT NOT NULL DEFAULT 0,
            PRIMARY KEY (player_id, item_id)
        );
        -- Protection modules (protection modules design notes): the three slots of the 2018
        -- garage, one row per filled slot. A module sits in one slot at most; ownership and level stay in garage_items.
        CREATE TABLE IF NOT EXISTS garage_resistance_slots (
            player_id TEXT NOT NULL,
            slot INT NOT NULL CHECK (slot BETWEEN 0 AND 2),
            item_id TEXT NOT NULL,
            PRIMARY KEY (player_id, slot),
            UNIQUE (player_id, item_id)
        );
        -- Skins (docs/GARAGE_2017_2019_SPEC.md §6.4): one row per skin a player owns — TankiVerse's
        -- user_skins(user_id, skin_id, mounted) (TV server-main/gtanks.sql:593-597) with the item the skin belongs to
        -- beside it, so "the other skins of this item" is one WHERE. At most one row per (player, item) has mounted = 1;
        -- none means the standard look. A skin can be held without its item (§4.1 S5).
        CREATE TABLE IF NOT EXISTS garage_skins (
            player_id TEXT NOT NULL,
            skin_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            mounted INT NOT NULL DEFAULT 0,
            PRIMARY KEY (player_id, skin_id)
        );
        -- containers (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10): how many of each
        -- container kind a player holds (reference table user_container, gtanks.sql:561-573), every opening with its
        -- rewards keyed by the client's request id (idempotency + replay of an interrupted reveal), and one-time grants.
        CREATE TABLE IF NOT EXISTS garage_containers (
            player_id TEXT NOT NULL,
            container_id TEXT NOT NULL,
            quantity INT NOT NULL DEFAULT 0,
            PRIMARY KEY (player_id, container_id)
        );
        CREATE TABLE IF NOT EXISTS container_openings (
            player_id TEXT NOT NULL,
            request_id TEXT NOT NULL,
            container_id TEXT NOT NULL,
            count INT NOT NULL,
            rewards_json TEXT NOT NULL,
            created_at_utc TEXT NOT NULL,
            acknowledged INT NOT NULL DEFAULT 0,
            PRIMARY KEY (player_id, request_id)
        );
        -- Premium account (docs/CONTAINERS_2018.md; owner request of 2026-10-25): the moment the player's premium runs out, and
        -- the greeting still owed ('welcome' / 'return', NULL when none). A row exists once the player has ever had premium,
        -- which is what tells "welcome" from "welcome back". welcome_pending is added to older files by MigratePremiumWelcomeAsync.
        CREATE TABLE IF NOT EXISTS player_premium (
            player_id TEXT PRIMARY KEY,
            until_utc TEXT NOT NULL,
            welcome_pending TEXT NULL
        );
        CREATE TABLE IF NOT EXISTS player_grants (
            player_id TEXT NOT NULL,
            grant_id TEXT NOT NULL,
            granted_at_utc TEXT NOT NULL,
            PRIMARY KEY (player_id, grant_id)
        );
        -- Battle experience (docs/EXPERIENCE_2015.md §6): one watermark per player and battle. applied_seq is the highest
        -- ledger sequence already added to players.total_xp, so a flush that is retried (or replayed after a crash between
        -- commit and acknowledgement) adds nothing twice. base_xp / premium_xp are what this battle gave; premium_remainder
        -- is the fraction of the +50 % Premium bonus not yet paid, in hundredths of a point. Pruned after a week.
        CREATE TABLE IF NOT EXISTS player_xp_battles (
            player_id TEXT NOT NULL,
            battle_key TEXT NOT NULL,
            applied_seq INTEGER NOT NULL DEFAULT 0,
            base_xp INTEGER NOT NULL DEFAULT 0,
            premium_xp INTEGER NOT NULL DEFAULT 0,
            premium_remainder INT NOT NULL DEFAULT 0,
            updated_at_utc TEXT NOT NULL,
            PRIMARY KEY (player_id, battle_key)
        );
        -- Launcher sign-in sessions (docs/PROTOCOL.md "Sessions"): one row per sign-in, holding only the SHA-256 of the
        -- current refresh token and of the one it replaced. Created on the first start of a server that has it, like
        -- every table above; existing databases need no migration.
        CREATE TABLE IF NOT EXISTS auth_sessions (
            id TEXT PRIMARY KEY,
            player_id TEXT NOT NULL,
            token_hash TEXT NOT NULL UNIQUE,
            previous_token_hash TEXT NULL,
            created_at_utc TEXT NOT NULL,
            last_used_at_utc TEXT NOT NULL,
            expires_at_utc TEXT NOT NULL,
            revoked_at_utc TEXT NULL,
            revoked_reason TEXT NULL
        );
        CREATE INDEX IF NOT EXISTS ix_auth_sessions_player ON auth_sessions (player_id);
        CREATE INDEX IF NOT EXISTS ix_auth_sessions_previous ON auth_sessions (previous_token_hash);
        -- Refresh tokens a session has rotated away (docs/PROTOCOL.md "Sessions", reuse detection): only their SHA-256,
        -- deleted with their session. One of them presented again revokes the whole session. Created like the tables above.
        CREATE TABLE IF NOT EXISTS auth_session_retired_tokens (
            token_hash TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            retired_at_utc TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS ix_auth_session_retired_tokens_session ON auth_session_retired_tokens (session_id);
        """;

    private readonly string _connectionString;
    private readonly ILogger<SqliteDatabase> _logger;

    public SqliteDatabase(DatabaseOptions options, ILogger<SqliteDatabase>? logger = null)
    {
        ArgumentNullException.ThrowIfNull(options);
        _logger = logger ?? NullLogger<SqliteDatabase>.Instance;
        FilePath = ResolvePath(options.Path);
        _connectionString = new SqliteConnectionStringBuilder
        {
            DataSource = FilePath,
            Mode = SqliteOpenMode.ReadWriteCreate,
            Pooling = true,
        }.ToString();
    }

    /// <summary>Absolute path of the database file (or the raw value for special names such as ":memory:").</summary>
    public string FilePath { get; }

    public async Task<SqliteConnection> OpenConnectionAsync(CancellationToken cancellationToken)
    {
        var connection = new SqliteConnection(_connectionString);
        try
        {
            await connection.OpenAsync(cancellationToken).ConfigureAwait(false);
            return connection;
        }
        catch
        {
            await connection.DisposeAsync().ConfigureAwait(false);
            throw;
        }
    }

    /// <summary>Creates the schema if needed and applies the guarded migrations. Called once at startup.</summary>
    public async Task InitializeAsync(CancellationToken cancellationToken)
    {
        var directory = Path.GetDirectoryName(FilePath);
        if (!string.IsNullOrEmpty(directory) && !FilePath.StartsWith(':'))
        {
            Directory.CreateDirectory(directory);
        }

        await using var connection = await OpenConnectionAsync(cancellationToken).ConfigureAwait(false);

        await using (var pragma = connection.CreateCommand())
        {
            pragma.CommandText = "PRAGMA journal_mode=WAL;";
            await pragma.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await using (var schema = connection.CreateCommand())
        {
            schema.CommandText = SchemaSql;
            await schema.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await MigrateTotalXpAsync(connection, cancellationToken).ConfigureAwait(false);
        await MigrateRoleAsync(connection, cancellationToken).ConfigureAwait(false);
        await MigratePremiumWelcomeAsync(connection, cancellationToken).ConfigureAwait(false);
        await RemoveMicroUpgradesAsync(connection, cancellationToken).ConfigureAwait(false);
        await RemoveWarLeftoversAsync(connection, cancellationToken).ConfigureAwait(false);
        await RemoveRetiredPaintsAsync(connection, cancellationToken).ConfigureAwait(false);
        await RemoveRetiredLoadoutAsync(connection, cancellationToken).ConfigureAwait(false);
        await RemoveRetiredAlterationsAsync(connection, cancellationToken).ConfigureAwait(false);
        await RemoveRetiredWeaponAlterationsAsync(connection, cancellationToken).ConfigureAwait(false);
        await RemoveRetiredSkinsAsync(connection, cancellationToken).ConfigureAwait(false);
        await PruneBattleXpAsync(connection, cancellationToken).ConfigureAwait(false);
        await MigrateHullLevelsAsync(connection, cancellationToken).ConfigureAwait(false);

        _logger.LogInformation("SQLite database ready at {Path}", FilePath);
    }

    /// <summary>The marker table of the one-time data migrations that a schema check cannot tell apart (name = migration).</summary>
    private const string MarkersTable = "schema_markers";

    private const string HullLevelsMarker = "hull_levels_2026_11_05";

    /// <summary>The seven hulls, whose stored modification became a level on 2026-11-05.</summary>
    private static readonly string[] LevelledHullIds = ["wasp", "hornet", "hunter", "viking", "dictator", "titan", "mammoth"];

    /// <summary>
    /// Hull levels (owner rebalance of 2026-11-05, GarageCatalog.HullLevels.cs): a hull's <c>garage_items.modification</c>
    /// held M0..M4 and now holds the level 0..30, so every owned hull moves to the level at the same fraction of its M0 → M4
    /// line (<see cref="GarageCatalog.HullLevelOfOldModification"/>: M1 → 8, M2 → 15, M3 → 23, M4 → 30). Nothing is charged
    /// or refunded, and a level above the player's rank is kept (ranks gate only the next upgrade). Runs once: the marker row is
    /// written in the same write transaction and checked again under the write lock.
    /// </summary>
    private async Task MigrateHullLevelsAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        await ExecuteAsync(connection, null,
            $"CREATE TABLE IF NOT EXISTS {MarkersTable} (name TEXT PRIMARY KEY, applied_at_utc TEXT NOT NULL);",
            cancellationToken).ConfigureAwait(false);
        var markerSql = $"SELECT EXISTS (SELECT 1 FROM {MarkersTable} WHERE name = '{HullLevelsMarker}');";
        if (await ScalarAsync(connection, null, markerSql, cancellationToken).ConfigureAwait(false) != 0)
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (await ScalarAsync(connection, transaction, markerSql, cancellationToken).ConfigureAwait(false) != 0)
        {
            return;
        }

        var hulls = string.Join(", ", LevelledHullIds.Select(id => $"'{id}'"));
        var levelCase = "CASE " + string.Join(" ", Enumerable.Range(1, 3).Select(m =>
            $"WHEN modification = {m} THEN {GarageCatalog.HullLevelOfOldModification(m)}"))
            + $" WHEN modification >= 4 THEN {GarageCatalog.HullLevelOfOldModification(4)} ELSE 0 END";
        var moved = await ExecuteAsync(connection, transaction,
            $"UPDATE garage_items SET modification = {levelCase} WHERE item_id IN ({hulls}) AND modification <> 0;",
            cancellationToken).ConfigureAwait(false);
        await ExecuteAsync(connection, transaction,
            $"INSERT INTO {MarkersTable} (name, applied_at_utc) VALUES ('{HullLevelsMarker}', '{DateTime.UtcNow:O}');",
            cancellationToken).ConfigureAwait(false);
        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation("Hull levels: {Count} owned hull(s) moved from M1..M4 to their level", moved);
    }

    /// <summary>
    /// What one row of the removed <c>garage_micro_upgrades</c> cost its player, in crystals, or null for an item the old
    /// feature never priced (docs/GARAGE_2017_2019_SPEC.md §6.5). The deleted rules, verbatim: a step cost
    /// <c>max(1, ceil(B · (step + 1) / 1275))</c> (<c>MicroUpgradeRules.Price</c>), <c>B</c> being the listed price of the
    /// NEXT modification, or M3's own at M3 (<c>GarageService.MicroUpgradeAsync</c>), and it was charged when it STARTED —
    /// so <paramref name="paidSteps"/> is the stored <c>step</c> plus one while <c>ready_at_ms</c> was set, clamped to
    /// 0 … <see cref="RetiredMicroMaxSteps"/>. Listed prices: no sale was active on the released configuration (ASSUMPTION
    /// A-MIG-1). Worked values: smoky M0 at step 10 → 540, the same with the eleventh step running → 647, railgun M1 at
    /// step 25 → 20 200, thunder M3 at step 50 → 186 225, vulcan M2 at step 1 → 173.
    /// </summary>
    internal static long? RetiredMicroRefund(string itemId, int modification, int paidSteps)
    {
        if (!RetiredMicroPrices.TryGetValue(itemId, out var prices))
        {
            return null;
        }

        var basis = prices[Math.Min(Math.Clamp(modification, 0, 3) + 1, 3)];
        long refund = 0;
        for (var step = 0; step < Math.Clamp(paidSteps, 0, RetiredMicroMaxSteps); step++)
        {
            refund += Math.Max(1, (int)Math.Ceiling((double)basis * (step + 1) / 1275.0));
        }

        return refund;
    }

    /// <summary>
    /// The one-time cleanup of a database that ran the removed Loadout screen (owner request of 2026-10-03,
    /// docs/GARAGE_2017_2019_SPEC.md §6.5), in one write transaction: every player is refunded the crystals the old,
    /// invented micro-upgrade steps on record cost (<see cref="RetiredMicroRefund"/>; summed per player and capped at
    /// <see cref="int.MaxValue"/> like every crystal credit), and the two tables are dropped. Idempotent, because the
    /// tables are dropped inside the transaction; a file without them is only read; checked again under the write lock,
    /// like <see cref="RemoveWarLeftoversAsync"/>.
    /// <para>
    /// What is not refunded, by owner decision OD-3: speed-ups (the price paid was never stored — <c>speed_up_price</c> was
    /// only the quote of a running step); a free modification already taken is kept (its row was reset); steps on a
    /// modification the player later replaced by a paid purchase, whose row the old <c>UpgradeAsync</c> overwrote, are on
    /// no record (ASSUMPTION A-MIG-3). <c>garage_weapon_configurations</c> is only dropped: choosing an invented
    /// configuration cost nothing. The frozen prices assume this migration ships with the RSC price port (ASSUMPTION A-MIG-2).
    /// </para>
    /// </summary>
    private async Task RemoveRetiredLoadoutAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (!await HasRetiredLoadoutAsync(connection, null, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (!await HasRetiredLoadoutAsync(connection, transaction, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        var refunds = new Dictionary<string, long>(StringComparer.Ordinal);
        var rows = 0;
        var microUpgrades = await ScalarAsync(connection, transaction,
            "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'garage_micro_upgrades';",
            cancellationToken).ConfigureAwait(false);
        if (microUpgrades > 0)
        {
            await using var select = connection.CreateCommand();
            select.Transaction = transaction;
            select.CommandText = """
                SELECT player_id, item_id, modification, step, ready_at_ms FROM garage_micro_upgrades
                WHERE player_id IN (SELECT id FROM players);
                """;
            await using var reader = await select.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
            while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            {
                rows++;
                var playerId = reader.GetString(0);
                var itemId = reader.GetString(1);
                // A step is charged when it starts; its completion later turns ready_at_ms into step + 1.
                var paidSteps = reader.GetInt32(3) + (reader.IsDBNull(4) ? 0 : 1);
                if (RetiredMicroRefund(itemId, reader.GetInt32(2), paidSteps) is not { } refund)
                {
                    _logger.LogWarning(
                        "Retired micro-upgrade row of {PlayerId} names the unknown item {ItemId}; nothing refunded for it",
                        playerId, itemId);
                    continue;
                }

                refunds[playerId] = refunds.GetValueOrDefault(playerId) + refund;
            }
        }

        long refunded = 0;
        var refundedPlayers = 0;
        foreach (var (playerId, refund) in refunds)
        {
            if (refund <= 0)
            {
                continue;
            }

            await using var credit = connection.CreateCommand();
            credit.Transaction = transaction;
            credit.CommandText = "UPDATE players SET crystals = MIN(crystals + @refund, 2147483647) WHERE id = @player;";
            credit.Parameters.AddWithValue("@refund", refund);
            credit.Parameters.AddWithValue("@player", playerId);
            await credit.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
            refunded += refund;
            refundedPlayers++;
        }

        var drops = string.Concat(RetiredLoadoutTables.Select(table => $"DROP TABLE IF EXISTS {table};\n"));
        await ExecuteAsync(connection, transaction, drops, cancellationToken).ConfigureAwait(false);

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation(
            "Removed the Loadout leftovers: refunded {Crystals} crystal(s) to {Players} player(s) for {Rows} retired " +
            "micro-upgrade row(s), dropped garage_micro_upgrades and garage_weapon_configurations",
            refunded, refundedPlayers, rows);
    }

    /// <summary>True while one of the <see cref="RetiredLoadoutTables"/> exists. The names are constants of this class.</summary>
    private static async Task<bool> HasRetiredLoadoutAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        CancellationToken cancellationToken)
    {
        var tables = string.Join(", ", RetiredLoadoutTables.Select(table => $"'{table}'"));
        return await ScalarAsync(connection, transaction,
            $"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name IN ({tables}));",
            cancellationToken).ConfigureAwait(false) != 0;
    }

    /// <summary>
    /// The one-time cleanup of a database that ran the removed War: Domination event (owner request of 2026-10-03), in
    /// one write transaction: every member is refunded what their memberships cost
    /// (<c>war_memberships.paid_crystals</c>, summed over the seasons and capped at <see cref="int.MaxValue"/> like every
    /// crystal credit); a war paint still equipped becomes <see cref="GarageRepository.DefaultPaintId"/> (owned since the
    /// default loadout, granted again if missing); the war paints leave <c>garage_items</c>; and the <c>war_*</c> tables
    /// are dropped with their indexes. The containers the event delivered stay. Idempotent: the refund runs only while
    /// <c>war_memberships</c> exists, and that table is dropped in the same transaction; a file with nothing left to clean
    /// is only read. Checked again under the write lock, like <see cref="MigrateRoleAsync"/>, so <c>set-role</c> and a
    /// starting server cannot both refund one file.
    /// </summary>
    private async Task RemoveWarLeftoversAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (!await HasWarLeftoversAsync(connection, null, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (!await HasWarLeftoversAsync(connection, transaction, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        var paints = string.Join(", ", RemovedWarPaintIds.Select(id => $"'{id}'"));
        var memberships = await ScalarAsync(connection, transaction,
            "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'war_memberships';",
            cancellationToken).ConfigureAwait(false);
        long refunded = 0;
        var refundedPlayers = 0;
        if (memberships > 0)
        {
            refunded = await ScalarAsync(connection, transaction, """
                SELECT COALESCE(SUM(MAX(paid_crystals, 0)), 0) FROM war_memberships
                WHERE player_id IN (SELECT id FROM players);
                """, cancellationToken).ConfigureAwait(false);
            refundedPlayers = await ExecuteAsync(connection, transaction, """
                UPDATE players SET crystals = MIN(crystals + (
                        SELECT SUM(MAX(paid_crystals, 0)) FROM war_memberships WHERE war_memberships.player_id = players.id),
                    2147483647)
                WHERE id IN (SELECT player_id FROM war_memberships WHERE paid_crystals > 0);
                """, cancellationToken).ConfigureAwait(false);
        }

        await ExecuteAsync(connection, transaction, $"""
            INSERT OR IGNORE INTO garage_items (player_id, item_id, modification)
                SELECT player_id, '{GarageRepository.DefaultPaintId}', 0 FROM garage_equipped WHERE paint_id IN ({paints});
            """, cancellationToken).ConfigureAwait(false);
        var unequipped = await ExecuteAsync(connection, transaction,
            $"UPDATE garage_equipped SET paint_id = '{GarageRepository.DefaultPaintId}' WHERE paint_id IN ({paints});",
            cancellationToken).ConfigureAwait(false);
        var removedPaints = await ExecuteAsync(connection, transaction,
            $"DELETE FROM garage_items WHERE item_id IN ({paints});", cancellationToken).ConfigureAwait(false);
        var drops = string.Concat(RemovedWarTables.Select(table => $"DROP TABLE IF EXISTS {table};\n"));
        await ExecuteAsync(connection, transaction, drops, cancellationToken).ConfigureAwait(false);

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation(
            "Removed the War: Domination leftovers: refunded {Crystals} crystal(s) to {Players} player(s), reset {Equipped} " +
            "equipped paint(s), deleted {Paints} owned paint(s), dropped the war_* tables",
            refunded, refundedPlayers, unequipped, removedPaints);
    }

    /// <summary>
    /// True while any <c>war_*</c> table exists or any player still owns or wears a war paint. The table and paint names are
    /// constants of this class.
    /// </summary>
    private static async Task<bool> HasWarLeftoversAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        CancellationToken cancellationToken)
    {
        var tables = string.Join(", ", RemovedWarTables.Select(table => $"'{table}'"));
        var paints = string.Join(", ", RemovedWarPaintIds.Select(id => $"'{id}'"));
        return await ScalarAsync(connection, transaction, $"""
            SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name IN ({tables}))
                OR EXISTS (SELECT 1 FROM garage_items WHERE item_id IN ({paints}))
                OR EXISTS (SELECT 1 FROM garage_equipped WHERE paint_id IN ({paints}));
            """, cancellationToken).ConfigureAwait(false) != 0;
    }

    /// <summary>
    /// The paints retired on 2026-10-06 and 2026-10-15 (<see cref="RetiredPaintRefunds"/>): every player who owns one is credited
    /// its refund (the list price, 0 for a folder paint; clamped to int.MaxValue like every crystal credit), one still equipped becomes
    /// <see cref="GarageRepository.DefaultPaintId"/> (owned since the default loadout, granted again if missing) and the rows
    /// leave <c>garage_items</c>. Idempotent: it runs while any row names a retired paint, and the same transaction deletes
    /// them. Checked again under the write lock, like <see cref="RemoveWarLeftoversAsync"/>.
    /// </summary>
    private async Task RemoveRetiredPaintsAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (!await HasRetiredPaintsAsync(connection, null, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (!await HasRetiredPaintsAsync(connection, transaction, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        var paints = string.Join(", ", RetiredPaintRefunds.Keys.Select(id => $"'{id}'"));
        var refundCase = RefundCase();
        var refunded = await ScalarAsync(connection, transaction, $"""
            SELECT COALESCE(SUM({refundCase}), 0) FROM garage_items
            WHERE item_id IN ({paints}) AND player_id IN (SELECT id FROM players);
            """, cancellationToken).ConfigureAwait(false);
        var refundedPlayers = await ExecuteAsync(connection, transaction, $"""
            UPDATE players SET crystals = MIN(crystals + (
                    SELECT SUM({refundCase}) FROM garage_items
                    WHERE garage_items.player_id = players.id AND item_id IN ({paints})),
                2147483647)
            WHERE id IN (SELECT player_id FROM garage_items WHERE item_id IN ({paints}));
            """, cancellationToken).ConfigureAwait(false);
        await ExecuteAsync(connection, transaction, $"""
            INSERT OR IGNORE INTO garage_items (player_id, item_id, modification)
                SELECT player_id, '{GarageRepository.DefaultPaintId}', 0 FROM garage_equipped WHERE paint_id IN ({paints});
            """, cancellationToken).ConfigureAwait(false);
        var unequipped = await ExecuteAsync(connection, transaction,
            $"UPDATE garage_equipped SET paint_id = '{GarageRepository.DefaultPaintId}' WHERE paint_id IN ({paints});",
            cancellationToken).ConfigureAwait(false);
        var removed = await ExecuteAsync(connection, transaction,
            $"DELETE FROM garage_items WHERE item_id IN ({paints});", cancellationToken).ConfigureAwait(false);

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation(
            "Removed the retired paints ({Retired} ids: purple, carbon, cobalt, nordic, the TLVK paints of 1.0.3b and the paints folder): refunded {Crystals} crystal(s) to {Players} player(s), reset " +
            "{Equipped} equipped paint(s), deleted {Paints} owned paint(s)",
            RetiredPaintRefunds.Count, refunded, refundedPlayers, unequipped, removed);
    }

    /// <summary>True while any player still owns or wears a retired paint. The paint ids are constants of this class.</summary>
    private static async Task<bool> HasRetiredPaintsAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        CancellationToken cancellationToken)
    {
        var paints = string.Join(", ", RetiredPaintRefunds.Keys.Select(id => $"'{id}'"));
        return await ScalarAsync(connection, transaction, $"""
            SELECT EXISTS (SELECT 1 FROM garage_items WHERE item_id IN ({paints}))
                OR EXISTS (SELECT 1 FROM garage_equipped WHERE paint_id IN ({paints}));
            """, cancellationToken).ConfigureAwait(false) != 0;
    }

    /// <summary>
    /// The one-time cleanup of a database that ran the turret alterations (owner request of 2026-10-09), in one write
    /// transaction: every player is credited the list price of each alteration they own
    /// (<see cref="RetiredAlterationRefunds"/>, summed per player and capped at <see cref="int.MaxValue"/> like every crystal
    /// credit) and <see cref="RetiredAlterationsTable"/> is dropped. What the player had mounted needs no cleanup: the turret
    /// simply plays as its stock version. Idempotent, because the table is dropped inside the transaction; a file without it
    /// is only read; checked again under the write lock, like <see cref="RemoveRetiredPaintsAsync"/>. A row naming an id
    /// that is not in the refund table (none exists in a database this server wrote) is refunded nothing and logged.
    /// </summary>
    private async Task RemoveRetiredAlterationsAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (!await HasRetiredAlterationsAsync(connection, null, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (!await HasRetiredAlterationsAsync(connection, transaction, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        var refundCase = RefundCase("alteration_id", RetiredAlterationRefunds);
        var table = RetiredAlterationsTable;
        var rows = await ScalarAsync(connection, transaction,
            $"SELECT COUNT(*) FROM {table} WHERE player_id IN (SELECT id FROM players);", cancellationToken).ConfigureAwait(false);
        var refunded = await ScalarAsync(connection, transaction, $"""
            SELECT COALESCE(SUM({refundCase}), 0) FROM {table}
            WHERE player_id IN (SELECT id FROM players);
            """, cancellationToken).ConfigureAwait(false);
        var refundedPlayers = await ExecuteAsync(connection, transaction, $"""
            UPDATE players SET crystals = MIN(crystals + (
                    SELECT SUM({refundCase}) FROM {table} WHERE {table}.player_id = players.id),
                2147483647)
            WHERE id IN (SELECT player_id FROM {table});
            """, cancellationToken).ConfigureAwait(false);
        var unpriced = await ScalarAsync(connection, transaction, $"""
            SELECT COUNT(*) FROM {table}
            WHERE alteration_id NOT IN ({string.Join(", ", RetiredAlterationRefunds.Keys.Select(id => $"'{id}'"))});
            """, cancellationToken).ConfigureAwait(false);
        await ExecuteAsync(connection, transaction, $"DROP TABLE IF EXISTS {table};", cancellationToken).ConfigureAwait(false);

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation(
            "Removed the turret alterations: refunded {Crystals} crystal(s) to {Players} player(s) for {Rows} owned alteration(s) " +
            "({Unpriced} unpriced), dropped {Table}",
            refunded, refundedPlayers, rows, unpriced, table);
    }

    /// <summary>True while <see cref="RetiredAlterationsTable"/> exists. The name is a constant of this class.</summary>
    private static async Task<bool> HasRetiredAlterationsAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        CancellationToken cancellationToken)
        => await ScalarAsync(connection, transaction,
            $"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '{RetiredAlterationsTable}');",
            cancellationToken).ConfigureAwait(false) != 0;

    /// <summary>
    /// The one-time cleanup of a database that ran the weapon alterations of 2026-10-14 (Zenith and Cinder; owner request of
    /// 2026-10-15 to remove them), in one write transaction: every player is credited the list price of each alteration they own
    /// (<see cref="RetiredWeaponAlterationRefunds"/>, summed per player and capped at <see cref="int.MaxValue"/> like every
    /// crystal credit) and <see cref="RetiredWeaponAlterationsTable"/> is dropped, the mounted choice with it. What the player
    /// had mounted needs no further cleanup: the striker simply plays as its stock version. Idempotent, because the table is
    /// dropped inside the transaction; a file without it is only read; checked again under the write lock, like
    /// <see cref="RemoveRetiredAlterationsAsync"/>, which it follows and does not touch (that one handles
    /// <see cref="RetiredAlterationsTable"/>, the 44 alterations of 2026-10-09). A row naming an id that is not in the refund
    /// table (none exists in a database this server wrote) is refunded nothing and logged.
    /// </summary>
    private async Task RemoveRetiredWeaponAlterationsAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (!await HasRetiredWeaponAlterationsAsync(connection, null, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (!await HasRetiredWeaponAlterationsAsync(connection, transaction, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        var refundCase = RefundCase("alteration_id", RetiredWeaponAlterationRefunds);
        var table = RetiredWeaponAlterationsTable;
        var rows = await ScalarAsync(connection, transaction,
            $"SELECT COUNT(*) FROM {table} WHERE player_id IN (SELECT id FROM players);", cancellationToken).ConfigureAwait(false);
        var refunded = await ScalarAsync(connection, transaction, $"""
            SELECT COALESCE(SUM({refundCase}), 0) FROM {table}
            WHERE player_id IN (SELECT id FROM players);
            """, cancellationToken).ConfigureAwait(false);
        var refundedPlayers = await ExecuteAsync(connection, transaction, $"""
            UPDATE players SET crystals = MIN(crystals + (
                    SELECT SUM({refundCase}) FROM {table} WHERE {table}.player_id = players.id),
                2147483647)
            WHERE id IN (SELECT player_id FROM {table});
            """, cancellationToken).ConfigureAwait(false);
        var unpriced = await ScalarAsync(connection, transaction, $"""
            SELECT COUNT(*) FROM {table}
            WHERE alteration_id NOT IN ({string.Join(", ", RetiredWeaponAlterationRefunds.Keys.Select(id => $"'{id}'"))});
            """, cancellationToken).ConfigureAwait(false);
        await ExecuteAsync(connection, transaction, $"DROP TABLE IF EXISTS {table};", cancellationToken).ConfigureAwait(false);

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation(
            "Removed the weapon alterations (Zenith, Cinder): refunded {Crystals} crystal(s) to {Players} player(s) for {Rows} owned " +
            "alteration(s) ({Unpriced} unpriced), dropped {Table}",
            refunded, refundedPlayers, rows, unpriced, table);
    }

    /// <summary>True while <see cref="RetiredWeaponAlterationsTable"/> exists. The name is a constant of this class.</summary>
    private static async Task<bool> HasRetiredWeaponAlterationsAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        CancellationToken cancellationToken)
        => await ScalarAsync(connection, transaction,
            $"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '{RetiredWeaponAlterationsTable}');",
            cancellationToken).ConfigureAwait(false) != 0;

    /// <summary>
    /// The one-time cleanup of the skins removed on 2026-10-15 and 2026-10-25 (<see cref="RetiredSkinRefunds"/>: Prime, Demonic, Ultra,
    /// Dark and Tanki X XT),
    /// in one write transaction: every player who owns one is credited its list price (summed per player and capped at
    /// <see cref="int.MaxValue"/> like every crystal credit) and the row leaves <c>garage_skins</c>. The mounted choice is the
    /// same row (<c>mounted</c>), so a removed skin the player wore is gone with it and the turret or hull is back on its
    /// standard look — no other table names a mounted skin, and <see cref="GarageSkinSql.ReadAsync"/> and the battle loadout
    /// already publish only skins the catalog has. Rows of XT and Legacy skins, and of any id this table does not
    /// list, are not touched. Idempotent: it runs while any row names a retired skin and the same transaction deletes them; a
    /// database without such rows (a fresh file, or one already cleaned) is only read; checked again under the write lock, like
    /// <see cref="RemoveRetiredPaintsAsync"/>. A row of a player who no longer exists is deleted and refunded to nobody.
    /// </summary>
    private async Task RemoveRetiredSkinsAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (!await HasRetiredSkinsAsync(connection, null, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (!await HasRetiredSkinsAsync(connection, transaction, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        var skins = string.Join(", ", RetiredSkinRefunds.Keys.Select(id => $"'{id}'"));
        var refundCase = RefundCase("skin_id", RetiredSkinRefunds);
        var rows = await ScalarAsync(connection, transaction, $"""
            SELECT COUNT(*) FROM garage_skins
            WHERE skin_id IN ({skins}) AND player_id IN (SELECT id FROM players);
            """, cancellationToken).ConfigureAwait(false);
        var refunded = await ScalarAsync(connection, transaction, $"""
            SELECT COALESCE(SUM({refundCase}), 0) FROM garage_skins
            WHERE skin_id IN ({skins}) AND player_id IN (SELECT id FROM players);
            """, cancellationToken).ConfigureAwait(false);
        var refundedPlayers = await ExecuteAsync(connection, transaction, $"""
            UPDATE players SET crystals = MIN(crystals + (
                    SELECT SUM({refundCase}) FROM garage_skins
                    WHERE garage_skins.player_id = players.id AND skin_id IN ({skins})),
                2147483647)
            WHERE id IN (SELECT player_id FROM garage_skins WHERE skin_id IN ({skins}));
            """, cancellationToken).ConfigureAwait(false);
        var unmounted = await ScalarAsync(connection, transaction,
            $"SELECT COUNT(*) FROM garage_skins WHERE mounted <> 0 AND skin_id IN ({skins});",
            cancellationToken).ConfigureAwait(false);
        var removed = await ExecuteAsync(connection, transaction,
            $"DELETE FROM garage_skins WHERE skin_id IN ({skins});", cancellationToken).ConfigureAwait(false);

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation(
            "Removed the retired skins ({Retired} ids: Prime, Demonic, Ultra, Dark, Tanki X XT): refunded {Crystals} crystal(s) to {Players} " +
            "player(s) for {Rows} owned skin(s), {Unmounted} of them worn (back to the standard look), deleted {Removed} row(s)",
            RetiredSkinRefunds.Count, refunded, refundedPlayers, rows, unmounted, removed);
    }

    /// <summary>True while any <c>garage_skins</c> row names a retired skin. The skin ids are constants of this class.</summary>
    private static async Task<bool> HasRetiredSkinsAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        CancellationToken cancellationToken)
    {
        var skins = string.Join(", ", RetiredSkinRefunds.Keys.Select(id => $"'{id}'"));
        return await ScalarAsync(connection, transaction,
            $"SELECT EXISTS (SELECT 1 FROM garage_skins WHERE skin_id IN ({skins}));",
            cancellationToken).ConfigureAwait(false) != 0;
    }

    /// <summary>
    /// Days a <c>player_xp_battles</c> watermark row is kept after its last write (docs/EXPERIENCE_2015.md §6). A row only
    /// guards against re-applying a flush of a battle that is still running or was just left, so a week is far more than a
    /// battle lasts; deleting older rows keeps the table small. <b>ASSUMPTION</b>, a housekeeping bound only.
    /// </summary>
    internal const int BattleXpRetentionDays = 7;

    /// <summary>Deletes the <c>player_xp_battles</c> rows not written for <see cref="BattleXpRetentionDays"/> days.</summary>
    private async Task PruneBattleXpAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.CommandText = "DELETE FROM player_xp_battles WHERE updated_at_utc < @cutoff;";
        command.Parameters.AddWithValue(
            "@cutoff",
            DateTime.UtcNow.AddDays(-BattleXpRetentionDays).ToString("O", CultureInfo.InvariantCulture));
        var removed = await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        if (removed > 0)
        {
            _logger.LogInformation(
                "Pruned {Rows} battle xp watermark row(s) older than {Days} days", removed, BattleXpRetentionDays);
        }
    }

    private static async Task<long> ScalarAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        string sql,
        CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = sql;
        var value = await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return Convert.ToInt64(value, CultureInfo.InvariantCulture);
    }

    private static async Task<int> ExecuteAsync(
        SqliteConnection connection,
        SqliteTransaction transaction,
        string sql,
        CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = sql;
        return await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// docs/RANKS.md §2: a players table created before the rank ladder has no <c>total_xp</c>. Add it and back-fill
    /// every row from the legacy <c>level</c> / <c>xp</c> pair with the old curve
    /// <c>total = Σ_{l=1}^{level−1} (100 + (l−1)·50) + xp = 100·L + 25·L·(L−1) + xp</c> where <c>L = level − 1</c>.
    /// Runs only when the column is missing, so an already migrated file is never back-filled twice.
    /// </summary>
    private async Task MigrateTotalXpAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (await ColumnExistsAsync(connection, "players", TotalXpColumn, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);

        await using (var alter = connection.CreateCommand())
        {
            alter.Transaction = transaction;
            alter.CommandText = "ALTER TABLE players ADD COLUMN total_xp INT NOT NULL DEFAULT 0;";
            await alter.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        int migrated;
        await using (var backfill = connection.CreateCommand())
        {
            backfill.Transaction = transaction;
            backfill.CommandText = """
                UPDATE players SET total_xp =
                    100 * MAX(level - 1, 0)
                    + 25 * MAX(level - 1, 0) * MAX(level - 2, 0)
                    + MAX(xp, 0);
                """;
            migrated = await backfill.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation("Added players.total_xp and back-filled {Count} row(s) from level / xp", migrated);
    }

    /// <summary>
    /// docs/CHAT_COMMANDS_SPEC.md §2.1: a players table created before the chat commands has no <c>role</c>. Add it with
    /// its default, so every existing player is <c>player</c>; there is no back-fill. Runs only when the column is missing,
    /// like <see cref="MigrateTotalXpAsync"/>.
    /// </summary>
    private async Task MigrateRoleAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (await ColumnExistsAsync(connection, "players", RoleColumn, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        // Checked again under the write lock: `set-role` and a starting server can both migrate one legacy file, and the
        // one that waited for the lock must not ALTER a column the other has just added ("duplicate column name").
        if (await ColumnExistsAsync(connection, "players", RoleColumn, cancellationToken, transaction).ConfigureAwait(false))
        {
            return;
        }

        await using (var alter = connection.CreateCommand())
        {
            alter.Transaction = transaction;
            alter.CommandText = "ALTER TABLE players ADD COLUMN role TEXT NOT NULL DEFAULT 'player';";
            await alter.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation("Added players.role; every existing player is 'player'");
    }

    /// <summary>
    /// Premium account (owner request of 2026-10-25): a <c>player_premium</c> table created before the welcome alert has no
    /// <see cref="PremiumWelcomeColumn"/>. Add it as NULL, so no existing player is greeted for a premium they already had; there is
    /// no back-fill. Runs only when the column is missing and checks again under the write lock, like <see cref="MigrateRoleAsync"/>.
    /// </summary>
    private async Task MigratePremiumWelcomeAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (await ColumnExistsAsync(connection, "player_premium", PremiumWelcomeColumn, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (await ColumnExistsAsync(connection, "player_premium", PremiumWelcomeColumn, cancellationToken, transaction).ConfigureAwait(false))
        {
            return;
        }

        await using (var alter = connection.CreateCommand())
        {
            alter.Transaction = transaction;
            alter.CommandText = $"ALTER TABLE player_premium ADD COLUMN {PremiumWelcomeColumn} TEXT NULL;";
            await alter.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
        }

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation("Added player_premium.{Column}; no existing player has a greeting pending", PremiumWelcomeColumn);
    }

    /// <summary>The table of the removed micro-upgrades (one row per player, item and modification).</summary>
    private const string RemovedMicroUpgradesTable = "garage_item_upgrades";

    /// <summary>
    /// The one-time cleanup of a database that ran the micro-upgrades (owner request of 2026-10-19 to remove the system): the
    /// table <see cref="RemovedMicroUpgradesTable"/> is dropped with every player's progress and installing steps, in one
    /// write transaction, and <b>nothing is refunded</b> — the owner chose to drop it rather than credit the crystals. What the
    /// player had equipped needs no cleanup: the turret and hull simply play as their stock modification. Idempotent, because
    /// the table is dropped inside the transaction; a file without it is only read; checked again under the write lock.
    /// </summary>
    private async Task RemoveMicroUpgradesAsync(SqliteConnection connection, CancellationToken cancellationToken)
    {
        if (!await HasRemovedMicroUpgradesAsync(connection, null, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        await using var transaction = connection.BeginTransaction(deferred: false);
        if (!await HasRemovedMicroUpgradesAsync(connection, transaction, cancellationToken).ConfigureAwait(false))
        {
            return;
        }

        var table = RemovedMicroUpgradesTable;
        var rows = await ScalarAsync(connection, transaction, $"SELECT COUNT(*) FROM {table};", cancellationToken).ConfigureAwait(false);
        await ExecuteAsync(connection, transaction, $"DROP TABLE IF EXISTS {table};", cancellationToken).ConfigureAwait(false);

        await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
        _logger.LogInformation("Removed the micro-upgrades: dropped {Table} with {Rows} row(s), no refund", table, rows);
    }

    /// <summary>True while <see cref="RemovedMicroUpgradesTable"/> exists. The name is a constant of this class.</summary>
    private static async Task<bool> HasRemovedMicroUpgradesAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        CancellationToken cancellationToken)
        => await ScalarAsync(connection, transaction,
            $"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = '{RemovedMicroUpgradesTable}');",
            cancellationToken).ConfigureAwait(false) != 0;

    private static async Task<bool> ColumnExistsAsync(
        SqliteConnection connection,
        string table,
        string column,
        CancellationToken cancellationToken,
        SqliteTransaction? transaction = null)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = $"PRAGMA table_info({table});";
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        var nameOrdinal = reader.GetOrdinal("name");
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            if (!reader.IsDBNull(nameOrdinal)
                && string.Equals(reader.GetString(nameOrdinal), column, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
        }

        return false;
    }

    /// <summary>
    /// The file a <c>Database:Path</c> value names. Internal so Program can place the JWT key file next to it before the
    /// service container exists (<see cref="Auth.SigningKeyStore"/>).
    /// </summary>
    internal static string ResolvePath(string? configured)
    {
        var value = string.IsNullOrWhiteSpace(configured) ? "arena.db" : configured.Trim();
        if (value.StartsWith(':'))
        {
            return value; // ":memory:" and friends
        }

        return Path.IsPathRooted(value)
            ? Path.GetFullPath(value)
            : Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, value));
    }
}
