namespace Arena.Contracts.Realtime;

/// <summary>Error codes used in REST <c>ApiError</c> bodies and WebSocket <c>error</c> payloads (PROTOCOL.md).</summary>
public static class ErrorCodes
{
    // The next-modification purchase's stale expectation and skins (docs/GARAGE_2017_2019_SPEC.md §6.3), all 409.
    public const string UpgradeStateChanged = "upgrade_state_changed";
    public const string SkinNotOwned = "skin_not_owned";
    public const string SkinOwned = "skin_owned";

    // Product kits (docs/KITS_SPEC.md §5), both 409. ASSUMPTIONS: authored texts, the reference has no such refusals.

    /// <summary><c>POST /api/garage/kits/buy</c> of a kit that is not on offer to the player now: out of the rotation, or
    /// the player has bought enough of it that its price is above that of the rest (the wiki's rule).</summary>
    public const string KitUnavailable = "kit_unavailable";

    /// <summary><c>POST /api/garage/kits/buy</c> whose <c>expectedPrice</c> is not the price now (a sale ended, an item was
    /// bought); nothing was charged.</summary>
    public const string KitPriceChanged = "kit_price_changed";

    // REST
    public const string InvalidUsername = "invalid_username";
    public const string WeakPassword = "weak_password";
    public const string UsernameTaken = "username_taken";
    public const string ValidationFailed = "validation_failed";
    public const string InvalidCredentials = "invalid_credentials";
    public const string Unauthorized = "unauthorized";

    // --- sessions and client version (docs/PROTOCOL.md "Sessions", "Client version") ----------------------------------
    // The three session codes are the only answers after which the launcher asks for the password again; every other
    // failure of POST /api/auth/refresh (no network, a 5xx) keeps the remembered session. ASSUMPTIONS: authored texts,
    // the reference has neither sessions nor a version check.

    /// <summary><c>POST /api/auth/refresh</c> with a token no session holds (never issued, or superseded twice over).</summary>
    public const string SessionInvalid = "session_invalid";

    /// <summary><c>POST /api/auth/refresh</c> with the token of a session that was logged out.</summary>
    public const string SessionRevoked = "session_revoked";

    /// <summary><c>POST /api/auth/refresh</c> with the token of a session left unused past <c>Jwt:RefreshLifetimeDays</c>.</summary>
    public const string SessionExpired = "session_expired";

    /// <summary>The reason of the WebSocket close 4426: the client is older than <c>Client:MinimumVersion</c>.</summary>
    public const string ClientOutdated = "client_outdated";

    /// <summary><c>GET /api/client/manifest</c> or <c>/api/client/files/…</c> when the server offers no such package.</summary>
    public const string PackageUnavailable = "package_unavailable";

    /// <summary>
    /// <c>GET /api/client/notes</c> (0.2.1) when the server has no valid <c>release_notes.json</c> to serve
    /// (<c>Client:ReleaseNotesFile</c>; docs/PROTOCOL.md "Client version"). ASSUMPTION: authored text; the reference has no
    /// release notes.
    /// </summary>
    public const string ReleaseNotesUnavailable = "release_notes_unavailable";

    // WebSocket
    public const string InvalidPayload = "invalid_payload";
    public const string UnknownType = "unknown_type";
    public const string RateLimited = "rate_limited";
    public const string MessageTooLong = "message_too_long";
    public const string MessageEmpty = "message_empty";
    public const string MapNotFound = "map_not_found";
    public const string InvalidMode = "invalid_mode";
    public const string InvalidMaxPlayers = "invalid_max_players";
    public const string BattleNotFound = "battle_not_found";
    public const string TeamFull = "team_full";
    public const string AlreadyInTeam = "already_in_team";
    public const string NotInBattle = "not_in_battle";

    /// <summary>
    /// Spectator mode (0.2.1, docs/BATTLE_SPEC.md §8.9): <c>battle.spectate</c> from a player who is seated in a battle or
    /// already spectating one, and <c>battle.join</c> from a player who is spectating. ASSUMPTION S2: the reference has
    /// no such refusal (its client cannot send a second enter while in a battle); the port refuses so the client's
    /// leave-first state machine is never bypassed.
    /// </summary>
    public const string AlreadyInBattle = "already_in_battle";

    // Garage (REST, GARAGE_SPEC.md → §2)
    public const string NotEnoughCrystals = "not_enough_crystals";
    public const string RankTooLow = "rank_too_low";
    public const string ItemNotFound = "item_not_found";
    public const string AlreadyOwned = "already_owned";
    public const string MaxModification = "max_modification";
    public const string NotOwned = "not_owned";
    public const string InvalidQuantity = "invalid_quantity";
    public const string NotEquippable = "not_equippable";
    public const string NotUpgradable = "not_upgradable";

    /// <summary>All three protection-module slots are filled (protection modules design notes).</summary>
    public const string ResistanceSlotsFull = "resistance_slots_full";

    /// <summary>The protection module already sits in a slot; a module fills one slot at most.</summary>
    public const string ResistanceAlreadyEquipped = "resistance_already_equipped";

    /// <summary>The player tried to use a supply they hold none of (BATTLE_HUD_SPEC.md §3).</summary>
    public const string NoSupplies = "no_supplies";
    public const string HealthFull = "health_full";

    // Combat (WebSocket, WEAPONS_SPEC.md §5.4)

    /// <summary>
    /// The shot (or the tick of a continuous weapon) arrived before the server's own reload clock allowed it
    /// (WEAPONS_SPEC.md §5.6). Unlike the original, which only compared an integer the client chose, this clock is real.
    /// </summary>
    public const string TooSoon = "too_soon";

    /// <summary>The player is dead, or waiting out a respawn, and cannot shoot, be damaged or be healed.</summary>
    public const string NotAlive = "not_alive";

    /// <summary>The turret (or its modification) named in the message is not the one the player has equipped.</summary>
    public const string WrongTurret = "wrong_turret";

    /// <summary>A <c>battle.hit</c> named a player who is not a member of the shooter's battle.</summary>
    public const string UnknownTarget = "unknown_target";

    // --- battle_create: battle settings (owner request of 2026-09-24: TankiVerse parity, BATTLE_SPEC.md §8) ---------

    /// <summary>
    /// <c>battle.create</c> from a Recruit. The reference answers <c>getRang() &lt; 1</c> (rank index 1 here) with
    /// "Your rank must be higher than private." (server-main/.../lobby/LobbyManager.java:570-575). Lifted by the
    /// server option <c>Battles:AllowRecruitCreate</c> (tests, the e2e tools, and appsettings.Development.json until the
    /// game awards XP — BATTLE_SPEC.md §8.2).
    /// </summary>
    public const string CreateRankTooLow = "create_rank_too_low";

    /// <summary>
    /// <c>battle.create</c> refused by the flood limit: a fourth battle within five minutes of the last one
    /// (LobbyManager.java:576-589). The reference also kicks after five such refusals; the port only refuses.
    /// </summary>
    public const string CreateFlood = "create_flood";

    /// <summary>
    /// <c>battle.create</c> with a rank range the server refuses: above rank 31 or the map's maximum, below the map's
    /// minimum, or not containing the creator (LobbyManager.java:628-639; the reference returns silently).
    /// </summary>
    public const string InvalidRankRange = "invalid_rank_range";

    /// <summary><c>battle.join</c> by a player whose rank is outside the battle's range (reference: client-only, ViewTDM.as:273-274).</summary>
    public const string RankOutOfRange = "rank_out_of_range";

    /// <summary>
    /// <c>battle.join</c> into the larger team of an autobalanced team battle: a team may be joined only while it has
    /// no more players than the other (reference: client-only, ViewTDM.as:273-274).
    /// </summary>
    public const string TeamUnbalanced = "team_unbalanced";

    /// <summary>
    /// <c>battle.join</c> with equipment the battle's format does not allow (reference <c>error_enter_equipment</c>,
    /// LobbyManager.java:905-932).
    /// </summary>
    public const string EquipmentMismatch = "equipment_mismatch";

    /// <summary>A supply used in a "No-supplies" (PRO) battle (reference: the inventory is disabled, InventoryController.java:48-59).</summary>
    public const string SuppliesDisabled = "supplies_disabled";

    // --- containers: garage REST (owner request of 2026-09-24: TankiVerse parity, GARAGE_SPEC.md §10) -------------

    /// <summary>
    /// <c>POST /api/garage/containers/open</c> for more containers than the player holds. ASSUMPTION: the reference has no
    /// such error — it rolls the rewards anyway (GiftsServices.java:133-134), a defect this port does not copy.
    /// </summary>
    public const string NotEnoughContainers = "not_enough_containers";

    /// <summary>
    /// An opening request id reused for a different container or count. ASSUMPTION: the reference has no request ids.
    /// </summary>
    public const string RequestConflict = "request_conflict";

    // --- promo codes: shop REST (owner request of 2026-10-15) ----------------------------------------------------------

    /// <summary><c>POST /api/shop/promo</c> with a code the server does not know (or none). ASSUMPTION: authored.</summary>
    public const string PromoInvalid = "promo_invalid";

    /// <summary><c>POST /api/shop/promo</c> with a code this account has already redeemed. ASSUMPTION: authored, one use per account.</summary>
    public const string PromoAlreadyUsed = "promo_already_used";

    // --- garage in battle: equipment change (owner request of 2026-09-24: TankiVerse parity, BATTLE_LIFECYCLE.md) ----

    /// <summary>
    /// <c>POST /api/garage/equip</c> of a turret, hull or paint while the player sits in a battle whose
    /// <c>equipmentChange</c> is off. The reference only locks the in-battle Equip button on the client
    /// (client-main GarageModel.as:404-419, <c>lockMountButton</c>); the server refusing it is hardening
    /// (DECISIONS G3) and the text is an ASSUMPTION.
    /// </summary>
    public const string EquipmentChangeDisabled = "equipment_change_disabled";

    // --- gold box (owner request of 2026-09-24: TankiVerse parity, DECISIONS X2-X3, docs/DROP_ZONES_SPEC.md "Gold box") ---

    /// <summary>
    /// <c>POST /api/garage/supplies/use</c> of the Gold Box supply when no gold region of the battle's map is free: the
    /// map has none (the reference returns silently, InventoryController.java:87-89) or every one already holds a gold
    /// box (the reference consumes the supply anyway and drops nothing, BonusesSpawnService.java:204-207 — a defect this
    /// port does not copy, DECISIONS X3). Nothing is consumed. The client shows no toast for it, as the reference shows none.
    /// </summary>
    public const string NoGoldRegion = "no_gold_region";

    /// <summary>
    /// <c>battle.bonus.refused</c>: the bonus is not in the battle any more — already taken (the one-winner rule of the
    /// reference's <c>synchronized onTakeBonus</c>, BattlefieldModel.java:256-271), expired, or never existed.
    /// </summary>
    public const string BonusNotFound = "bonus_not_found";

    /// <summary><c>battle.bonus.refused</c>: the server holds no recent enough pose of the sender's tank to check the touch against (ASSUMPTION, DECISIONS P5).</summary>
    public const string StalePose = "stale_pose";

    /// <summary><c>battle.bonus.refused</c>: the sender's stored pose cannot reach the bonus (ASSUMPTION, DECISIONS P5; the reference checks nothing).</summary>
    public const string TooFar = "too_far";

    // --- supplies rebuild: mines (owner request of 2026-09-24: TankiVerse parity, docs/SUPPLIES_SPEC.md §2.6) --------------

    /// <summary>
    /// <c>battle.supply.refused</c> (REST 409): the Mine supply was used with the owner's body centre within
    /// <c>minDistanceFromBase</c> 6 m (mine.cfg; client-main BattleMinesModel.as:331-343) minus a 1.5 m slack of a CTF flag
    /// base or a CP point. The reference only locks the client's slot (FORCED); the server refusing it is hardening (P5)
    /// and the text an ASSUMPTION. Nothing is consumed.
    /// </summary>
    public const string MineNearBase = "mine_near_base";

    /// <summary>
    /// <c>battle.mine.refused</c>: the touched mine is not in the battle — it exploded under somebody else, its owner's mines
    /// were removed, or it never existed. The reference broadcasts <c>hit_mine</c> even for an unknown id
    /// (BattleMinesModel.java:92-108), a defect not copied; the text is an ASSUMPTION.
    /// </summary>
    public const string MineNotFound = "mine_not_found";

    // --- refusals of a known item or an authenticated caller ----------------------------------------------------------
    // The reference has neither, so both texts are ASSUMPTIONS (authored).

    /// <summary>
    /// <c>POST /api/garage/buy</c> of a catalog item marked <c>purchasable: false</c>: an item that is only ever granted,
    /// never sold. 409. ASSUMPTION: the reference sells every colormap it lists.
    /// </summary>
    public const string NotForSale = "not_for_sale";

    /// <summary>An authenticated caller without the right to the request — a non-admin's <c>battle.spectate</c>.</summary>
    public const string Forbidden = "forbidden";

    // Both
    public const string InternalError = "internal_error";

    /// <summary>Default English message for a code (client localises by code, this is a fallback).</summary>
    public static string DefaultMessage(string code) => code switch
    {
        InvalidUsername => "Username must be 3-20 letters, digits or underscores.",
        WeakPassword => "Password must be 8-64 characters.",
        UsernameTaken => "This username is already taken.",
        ValidationFailed => "The request is malformed.",
        InvalidCredentials => "Username or password is incorrect.",
        Unauthorized => "Authentication required.",
        SessionInvalid => "This sign-in is not valid. Please log in again.",
        SessionRevoked => "This sign-in was ended. Please log in again.",
        SessionExpired => "This sign-in has expired. Please log in again.",
        ClientOutdated => "This game client is out of date. Update it in the launcher.",
        PackageUnavailable => "No update package is available.",
        ReleaseNotesUnavailable => "No release notes are available.",   // ASSUMPTION: authored (0.2.1)
        InvalidPayload => "The request payload is invalid.",
        UnknownType => "Unknown message type.",
        RateLimited => "You are sending messages too fast.",
        MessageTooLong => "Message is too long.",
        MessageEmpty => "Message is empty.",
        MapNotFound => "Map not found.",
        InvalidMode => "This mode is not available on the selected map.",
        InvalidMaxPlayers => "Invalid number of players.",
        BattleNotFound => "Battle no longer exists.",
        TeamFull => "This team is full.",
        AlreadyInTeam => "You are already in this team.",
        NotInBattle => "You are not in a battle.",
        AlreadyInBattle => "Leave your battle first.",                 // ASSUMPTION S2: authored (spectator mode, 0.2.1)
        NotEnoughCrystals => "Not enough crystals.",
        RankTooLow => "Your rank is too low for this item.",
        UpgradeStateChanged => "The upgrade changed. Try again.",
        SkinNotOwned => "You do not own this skin.",
        SkinOwned => "You already own this skin.",
        KitUnavailable => "This kit is not available to you right now.",
        KitPriceChanged => "The price of the kit changed. Try again.",
        ItemNotFound => "Item not found.",
        AlreadyOwned => "You already own this item.",
        MaxModification => "This item is already at the maximum modification.",
        NotOwned => "You do not own this item.",
        InvalidQuantity => "Invalid quantity.",
        NotEquippable => "This item cannot be equipped.",
        ResistanceSlotsFull => "All protection slots are filled.",
        ResistanceAlreadyEquipped => "This protection module is already equipped.",
        NotUpgradable => "This item cannot be upgraded.",
        NoSupplies => "You have none of this supply left.",
        HealthFull => "Your tank is already at full health.",
        TooSoon => "Your weapon has not reloaded yet.",
        NotAlive => "Your tank is destroyed.",
        WrongTurret => "That is not the turret you have equipped.",
        UnknownTarget => "That player is not in this battle.",
        // battle_create (BATTLE_SPEC.md §8): the reference's own sentences where it has one; the rest are ASSUMPTIONS
        // (BATTLE_SPEC.md §8.7), because the reference refuses those cases silently or only on the client.
        CreateRankTooLow => "Your rank must be higher than private.",       // LobbyManager.java:572
        CreateFlood => "You can create more battles after 5 minutes.",      // LobbyManager.java:582
        InvalidRankRange => "This rank range is not allowed.",              // ASSUMPTION: authored (reference returns silently, LobbyManager.java:628-639)
        RankOutOfRange => "Your rank does not match this battle.",          // first sentence of en/Text.as:339 (HELP_BATTLE_SELECT_LOCKED_MAP_HELPER_TEXT)
        TeamUnbalanced => "This team has more players than the other.",     // ASSUMPTION: authored (reference: client-only button gate, ViewTDM.as:273-274)
        EquipmentMismatch => "Your equipment does not match the battle requirements", // client-main/src/Lobby.as:356
        SuppliesDisabled => "Supplies cannot be used in this battle.",      // ASSUMPTION: authored (reference sends an empty inventory, InventoryController.java:48-59)
        // containers (GARAGE_SPEC.md §10): ASSUMPTIONS, the reference has neither error.
        NotEnoughContainers => "You do not have enough containers.",
        RequestConflict => "This request was already used for a different opening.",
        // promo codes (owner request of 2026-10-15): ASSUMPTIONS, authored.
        PromoInvalid => "This promo code does not exist.",
        PromoAlreadyUsed => "You have already used this promo code.",
        // garage in battle (DECISIONS G3): ASSUMPTION, authored — the reference only disables the button.
        EquipmentChangeDisabled => "Equipment cannot be changed in this battle.",
        // gold box (DECISIONS X2-X3): ASSUMPTIONS, authored — the reference answers none of these.
        NoGoldRegion => "There is no free place for a gold box.",
        BonusNotFound => "That bonus is gone.",
        StalePose => "Your tank's position is not known yet.",
        TooFar => "Your tank is too far from that bonus.",
        // supplies rebuild (docs/SUPPLIES_SPEC.md §2.6): ASSUMPTIONS, authored — the reference answers neither.
        MineNearBase => "A mine cannot be placed this close to a base.",
        MineNotFound => "That mine is gone.",
        // not for sale, forbidden: ASSUMPTIONS, authored — the reference answers neither.
        NotForSale => "This item is not for sale.",
        Forbidden => "You are not allowed to do this.",
        InternalError => "Internal server error.",
        _ => "Unexpected error.",
    };
}
