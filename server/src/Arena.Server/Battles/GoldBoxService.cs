using System.Collections.Immutable;
using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Maps;

namespace Arena.Server.Battles;

/// <summary>
/// One thing the hub owes the battle after a gold box changed (<see cref="GoldBoxService.TakeEvents"/>): an optional
/// <c>battle.notice</c> of <paramref name="NoticeKind"/> first (the reference's line and siren), then
/// <paramref name="MessageType"/> with <paramref name="Payload"/> to every member, then — for a pickup — the taker's
/// crystals credited in the database with a <c>profile.updated</c> to the taker.
/// <para>
/// Supplies rebuild: a supply crate's pickup names its taker and effect (<paramref name="DropEffectPlayerId"/>,
/// <paramref name="DropEffectId"/>, an <see cref="EffectIds"/> value); the hub applies that effect and publishes its
/// <c>battle.effect.started</c> BEFORE the <c>battle.bonus.taken</c> — the reference's <c>enable_effect</c> inside
/// <c>onTakeBonus</c> comes before <c>take_bonus_by</c> (BonusTakeModel.java:78-86, BattlefieldModel.java:262-266).
/// </para>
/// <para>
/// <paramref name="GrantContainerPlayerId"/> (owner request of 2026-10-14): a container's pickup names the taker whose garage
/// gets one default container; the hub writes it after the <c>battle.bonus.taken</c> was queued, exactly once, never for a bot.
/// </para>
/// <para>
/// <paramref name="Broadcast"/> false makes a NOTICE-ONLY event: its line and siren go out and its state message does not.
/// Map settings of 2026-09-24 used it for a battle whose drop zones were off (<see cref="BattleSettings.GoldDropZones"/>),
/// which kept the box and hid its region; since the owner request of 2026-09-30 (docs/HOTFIX_0_2_3.md, "a goldbox is not a
/// bonus box") that setting means no gold box at all — <see cref="GoldBoxService.ApplyFund"/>,
/// <see cref="GoldBoxService.SpawnGold"/> and <see cref="GoldBoxService.ReserveSupplyDrop"/> return before any announcement
/// exists — so no event is built with it false any more and the hub's branch for it is unreachable.
/// </para>
/// </summary>
public sealed record GoldBoxEvent(
    string BattleId,
    string MessageType,
    object Payload,
    string? NoticeKind = null,
    string? NoticePlayerId = null,
    string? NoticePlayerName = null,
    string? CreditPlayerId = null,
    int CreditCrystals = 0,
    string? DropEffectPlayerId = null,
    string? DropEffectId = null,
    bool Broadcast = true,
    string? GrantContainerPlayerId = null);

/// <summary>
/// What the hub knows about a player who reported touching a gold box: whether the tank is an ACTIVE one of the battle
/// (<see cref="CombatService.IsActive"/>, decision R6), the body centre of its latest stored pose
/// (<see cref="HullGeometry.Centre"/>; null without a pose), its hull's bounding radius and how old that pose is.
/// </summary>
public sealed record GoldTakeContext(bool Active, Vector3Dto? BodyCentre, double BoundingRadius, TimeSpan? PoseAge);

/// <summary>A gold region held for a Gold Box supply whose inventory unit is being spent (<see cref="GoldBoxService.ReserveSupplyDrop"/>).</summary>
public sealed record GoldSupplyReservation(string BattleId, string PlayerId, int RegionIndex, long Token);

/// <summary>
/// The server-authoritative gold box of every battle (owner request of 2026-09-24: TankiVerse parity, DECISIONS X2-X3;
/// docs/DROP_ZONES_SPEC.md "Gold box", docs/PROTOCOL.md "Gold box"). The client only draws it and reports a touch.
/// <para>
/// A port of server-main/.../battles/bonuses/BonusesSpawnService.java (gold half), GoldSchedule.java,
/// BonusesScheduler.java, BonusTakeModel.java and BattlefieldModel.onTakeBonus/spawnBonus/battleFinish:
/// <list type="bullet">
/// <item><b>Trigger</b> — <see cref="ApplyFund"/> is <c>updatedFund</c> (:452-467), run once per fund step
/// (<see cref="BattleRoundService.TakeFundUpdates"/>): the difference of the whole-crystal fund since the last step is
/// added to a private gold accumulator, and once it reaches <c>nextGoldFund / 20</c> (DM) or <c>/ 5</c> (every other mode,
/// integer division) a gold box is announced, the accumulator is zeroed and the next threshold is drawn from 7000..7300
/// (the first from 700..730, :39) — whether or not a region was free.</item>
/// <item><b>Region</b> — a gold region that is not in use, picked at random among the free ones (owner request of 2026-09-30,
/// docs/HOTFIX_0_2_3.md: "Drops choose a free eligible zone randomly"; the reference's <c>getSpawnPos</c> :130-154 takes the first
/// free one in map order, its own random pick being commented out, :148-151), marked in use until the box is taken; none free,
/// no box. The supply crates keep the first-free rule.</item>
/// <item><b>Timing</b> — the box drops <see cref="AnnounceToDropMs"/> after its announcement (GoldSchedule.java:7, :19-24)
/// and lives <see cref="LifetimeMs"/> from its drop (<c>spawnBonus(bonus, inc, 9999)</c> +
/// <c>runRemoveTask</c>'s <c>disappearingTime * 1000 - 1250</c>, BonusesScheduler.java:16-22).</item>
/// <item><b>Pickup</b> — exactly one winner: the box is removed under the lock by the first valid take
/// (<c>synchronized onTakeBonus</c>, BattlefieldModel.java:256-271), which pays <see cref="GoldCrystals"/>
/// (<c>GOLD_BONUS_COST</c>, BonusTakeModel.java:25, :49-58) and frees the region (:40). The reference validates nothing;
/// this port checks the taker is an active tank and that its stored pose can reach the box (DECISIONS P5, every
/// tolerance an ASSUMPTION below).</item>
/// <item><b>Supply</b> — <see cref="ReserveSupplyDrop"/> / <see cref="CommitSupplyDrop"/> are <c>activateGold</c>
/// (InventoryController.java:86-94): the same region choice and 28 s drop, "dropped gold box" instead of the "soon" line.</item>
/// </list>
/// Deviations from reference defects (DECISIONS P3): an announced gold is cancelled at the round's finish (the
/// reference's <c>GoldSchedule</c> thread still drops it, BattlefieldModel.java:206-234); an expired box frees its region
/// and its icon (BonusesScheduler.java:33-43 does neither); a supply finding no free region is refused and not consumed
/// (BonusesSpawnService.java:204-207 consumes it); a late joiner is told of a gold still being announced (the reference
/// keeps it only in the <c>GoldSchedule</c> thread, BonusesSpawnService.java:469-485).
/// </para>
/// One lock; events are queued in the order they happen and drained by the hub (<see cref="TakeEvents"/>).
/// <para>
/// <b>Supply crates</b> (supplies rebuild, docs/SUPPLIES_SPEC.md §1.8 / §3.5, docs/DROP_ZONES_SPEC.md §8; owner request of
/// 2026-09-24: TankiVerse parity, design D2) — the other half of BonusesSpawnService.java, generalised here in place (the class
/// keeps its name): every live battle with bonuses gets a match on the first clock pass that sees it (the reference's
/// spawner is made in the battle's constructor, BattlefieldModel.java:112-115); every <see cref="SupplyRollIntervalMs"/> (a
/// fixed delay, the first 5 s after the match, :505-521) it rolls <c>spawnRandomBonus</c> (:68-99): 50 % and at least one
/// player, a kind from <see cref="RollKinds"/>, 0..3 crates each into the first free region of that kind in document order
/// (<c>getSpawnPos</c> :130-154), released at the region's XY centre 20 m above its top (:436-442) with the gold box's
/// lifetime. A region holds its crate until it is taken, expires or the round finishes; regions are held per (kind, index), so
/// a region listing two kinds can hold one crate of each. The first valid take wins (the gold box's checks), frees the region
/// and gives the taker the crate's effect (the hub, <see cref="GoldBoxEvent.DropEffectId"/>); no crystals, no line
/// (BonusTakeModel.java:49-58 writes a line for gold only). Deviations (P3): regions are freed at expiry and at the finish
/// (the reference never frees them, R1); a map without gold regions still gets crates (the reference's spawner
/// stops, :507-510, R2); a late joiner sees the crate where it is (<c>ageMs</c>, R3). Faithful: rolls go on in the finish
/// window and crates dropped then carry into the next round (R9, design D5).
/// </para>
/// <para>
/// <b>Crystal boxes</b> (owner request of 2026-11-04, the Christmas map: "crystal boxes must fall every 15 seconds in the zones
/// outlined in blue … 10 crystals each, not 1000; do not touch the gold boxes") — not the reference's (it never drops the kind): every
/// <see cref="CrystalDropIntervalMs"/> a battle with bonuses and at least one player gets one box in each crystal zone holding fewer than
/// <see cref="MaxCrystalBoxesPerZone"/>, at a random point of the zone (<see cref="DropCrystals"/>); it lives
/// <see cref="CrystalLifetimeMs"/>, pays its taker <see cref="CrystalBoxCrystals"/> and writes no line. The gold box, the container and the
/// crates do not see it: it holds no region.
/// </para>
/// </summary>
public sealed class GoldBoxService
{
    // ── supply crates (BonusesSpawnService.java; supplies rebuild) ─────────────────────────────────────────────────────

    /// <summary><c>Thread.sleep(5000L)</c> between two <c>spawnRandomBonus</c> (BonusesSpawnService.java:513-516): a fixed delay.</summary>
    public const int SupplyRollIntervalMs = 5_000;

    /// <summary>
    /// The kind of <c>random.nextInt(5)</c>: 0 NITRO, 1 ARMOR, 2 HEALTH, 3 DAMAGE, 4 NITRO (BonusesSpawnService.java:71-93) —
    /// nitro twice as likely as each other kind.
    /// </summary>
    public static readonly ImmutableArray<string> RollKinds =
        [BonusKinds.Nitro, BonusKinds.DoubleArmor, BonusKinds.Health, BonusKinds.DoubleDamage, BonusKinds.Nitro];

    /// <summary><c>random.nextInt(4)</c>: 0..3 crates of the rolled kind (BonusesSpawnService.java:94-97).</summary>
    public const int MaxSupplyCountExclusive = 4;

    /// <summary>A crate lives as long as a gold box: <c>spawnBonus(bonus, inc, 9999)</c> (:190-191) → 9 997 750 ms.</summary>
    public const int SupplyLifetimeMs = LifetimeMs;

    /// <summary><c>GoldSchedule.time = 28000</c> (GoldSchedule.java:7): announcement → drop.</summary>
    public const int AnnounceToDropMs = 28_000;

    /// <summary>
    /// <c>spawnBonus(bonus, inc, 9999)</c> (GoldSchedule.java:22) → <c>runRemoveTask</c> schedules the removal at
    /// <c>9999 * 1000 - 1250</c> ms (BonusesScheduler.java:21).
    /// </summary>
    public const int LifetimeMs = (9_999 * 1_000) - 1_250;

    /// <summary><c>GOLD_BONUS_COST = 1000</c> (BonusTakeModel.java:25), added to the taker only (:49-58).</summary>
    public const int GoldCrystals = 1_000;

    /// <summary>The first gold threshold, <c>RandomUtils.getRandom(700f, 730f)</c> (BonusesSpawnService.java:39).</summary>
    public const int FirstThresholdMin = 700;
    public const int FirstThresholdMax = 730;

    /// <summary>Every later threshold, <c>RandomUtils.getRandom(7000f, 7300f)</c> (BonusesSpawnService.java:433, :462).</summary>
    public const int NextThresholdMin = 7_000;
    public const int NextThresholdMax = 7_300;

    /// <summary><c>goldMultiplier = 5</c> … <c>if battleType == "DM" → 20</c> (BonusesSpawnService.java:456-459).</summary>
    public const int TeamDivisor = 5;
    public const int DmDivisor = 20;

    // ── containers from the sky (owner request of 2026-10-14; docs/DROP_ZONES_SPEC.md §11; not in the reference) ──────────

    /// <summary>
    /// Owner request of 2026-10-14 ("make the gold box drop chance 30 % and the container drop chance 15 %"): what the battle
    /// fund's threshold, once reached, becomes. One roll in [0, 1): below <see cref="DefaultGoldBoxChance"/> a gold box, below
    /// that plus <see cref="DefaultContainerChance"/> a container, and otherwise NOTHING (55 %) — the fund's accumulator and
    /// threshold reset all the same, as they do for a drop that finds no free region. Interpretation: the chances are per fund
    /// trigger, the only random drop there is; the drop itself is the gold box's flow in every way (the siren, 28 s, the gold
    /// regions, the fall). <c>/dropgold</c>, <c>/dropcont</c> and the Gold Box supply are explicit acts and always drop.
    /// Configurable as <c>Battles:GoldBoxChance</c> / <c>Battles:ContainerChance</c>.
    /// </summary>
    public const double DefaultGoldBoxChance = 0.30;
    public const double DefaultContainerChance = 0.15;

    /// <summary>
    /// The roll of one fund trigger: <see cref="BonusKinds.Gold"/>, <see cref="BonusKinds.Container"/> or null (nothing falls).
    /// <paramref name="goldChance"/> and <paramref name="containerChance"/> are clamped to 0..1 and to a sum of at most 1;
    /// <paramref name="random"/> (0 ≤ value &lt; 1) is <see cref="Random.Shared"/> when null — a fixed one for tests.
    /// </summary>
    public static Func<string?> FundDropRoll(double goldChance, double containerChance, Func<double>? random = null)
    {
        var gold = double.IsFinite(goldChance) ? Math.Clamp(goldChance, 0.0, 1.0) : 0.0;
        var container = double.IsFinite(containerChance) ? Math.Clamp(containerChance, 0.0, 1.0 - gold) : 0.0;
        var next = random ?? Random.Shared.NextDouble;
        return () =>
        {
            var value = next();
            if (value < gold) return BonusKinds.Gold;
            return value < gold + container ? BonusKinds.Container : null;
        };
    }

    // ── crystal boxes (owner request of 2026-11-04; not dropped by the reference) ────────────────────────────────────────

    /// <summary>
    /// Owner request of 2026-11-04 (the Christmas map): "crystal boxes must fall every 15 seconds in the zones outlined in blue".
    /// A fixed delay like the supply roll's, the first one this long after the match is made.
    /// </summary>
    public const int CrystalDropIntervalMs = 15_000;

    /// <summary>
    /// ASSUMPTION: how many crystal boxes one zone holds at most. A zone that is full skips the drop, so an empty battle field does
    /// not fill up with boxes over a long round (a box lives <see cref="CrystalLifetimeMs"/>).
    /// </summary>
    public const int MaxCrystalBoxesPerZone = 3;

    /// <summary>The owner's "10 crystals each, not 1000" (the gold box's <see cref="GoldCrystals"/> stays as it is).</summary>
    public const int CrystalBoxCrystals = 10;

    /// <summary>The crystal box's <c>lifeTimeMs</c> in the original's bonuses.json ("crystal": 900 000 ms, 15 min).</summary>
    public const int CrystalLifetimeMs = 900_000;

    /// <summary>
    /// ASSUMPTION: how far from a zone rectangle's edges a crystal box may land, metres — a little more than the crate's half size, so a
    /// box never hangs over the rim of the zone the owner drew.
    /// </summary>
    public const double CrystalZoneInsetMetres = 1.5;

    // ── pickup validation (DECISIONS P5: the reference trusts the client; every number here is an ASSUMPTION) ──────────

    /// <summary>
    /// Half the crate's side — the reference's <c>BOX_HALF_SIZE</c> 75 (ParaBonus.as:35-43) and the client's
    /// <c>BonusBox.HALF_SIZE</c> 0.75 m.
    /// </summary>
    public const double CrateHalfSizeMetres = 0.75;

    /// <summary>
    /// The crate's descent on the client, m/s — <c>BonusBox.FALL_SPEED</c> 1.5 (library.swf's 150 units/s, docs/DROP_ZONES_SPEC.md
    /// §3). The server has no floor, so it only uses this to bound how high the crate can still be.
    /// </summary>
    public const double FallSpeedMetresPerSecond = 1.5;

    /// <summary>
    /// How far the swinging crate strays from under its canopy: the client's 4.5 m arm (<c>BonusBox.BONUS_OFFSET</c>,
    /// <c>BonusConst.BONUS_OFFSET_Z</c> 450) at the swing's 0.1 rad amplitude (<c>FallController.MAX_ANGLE_X</c>).
    /// </summary>
    public static readonly double SwingReachMetres = 4.5 * Math.Sin(0.1);

    /// <summary>
    /// ASSUMPTION: slack on every distance of the pickup check, for the pose stream's delay and the crate's own lag on
    /// the taker's screen — the same 1.5 m the CTF flag touch allows (<see cref="ObjectiveService.FlagTouchToleranceMetres"/>).
    /// </summary>
    public const double PickupToleranceMetres = ObjectiveService.FlagTouchToleranceMetres;

    /// <summary>
    /// ASSUMPTION: the oldest stored pose a take is checked against — more than the pose stream's 2000 ms keepalive
    /// (a resting tank sends that seldom: <c>TankStateSender.KEEPALIVE_MS</c>, the reference's
    /// <c>ChassisStateCorrectionTask.MAX_INTERVAL_MS</c>), plus half a second. The client also sends a fresh pose right
    /// before its take, as the reference's <c>mandatoryUpdate()</c> does (BattlefieldModel.as:486-496).
    /// </summary>
    public static readonly TimeSpan PoseMaxAge = TimeSpan.FromMilliseconds(2_500);

    private readonly object _gate = new();
    private readonly BonusRegionCatalog _regions;
    private readonly TimeProvider _time;
    private readonly Func<double> _random;
    private readonly Func<int, int> _nextInt;
    private readonly Func<bool> _nextBool;

    /// <summary>
    /// Owner request of 2026-10-14: what THIS fund trigger drops — <see cref="BonusKinds.Gold"/>, <see cref="BonusKinds.Container"/>
    /// or null for nothing (null at construction = always gold, the behaviour before containers; production passes
    /// <see cref="FundDropRoll"/> with the configured chances). Called once per fund trigger, before a region is looked for, and
    /// for nothing else.
    /// </summary>
    private readonly Func<string?> _fundDrop;
    private readonly Dictionary<string, GoldMatch> _matches = new(StringComparer.Ordinal);
    private readonly Queue<GoldBoxEvent> _events = new();

    /// <summary>The live battle ids of the running <see cref="TickLive"/>, reused from one pass to the next (perf pass S1). Under the lock.</summary>
    private readonly HashSet<string> _live = new(StringComparer.Ordinal);

    /// <summary>The matches whose supply roll is due in the running <see cref="TickLive"/>, reused from one pass to the next. Under the lock.</summary>
    private readonly List<string> _dueRolls = [];

    /// <summary>The matches whose crystal drop is due in the running <see cref="TickLive"/> (owner request of 2026-11-04). Under the lock.</summary>
    private readonly List<string> _dueCrystals = [];

    /// <summary>
    /// Final fix pass: battles whose round finished before the clock had made their match (<see cref="FinishRound"/> found
    /// none) — the match made later starts on the post-finish threshold 7000..7300, not the battle's first 700..730
    /// (BonusesSpawnService.java:39 vs :429-434). Pruned with the matches (<see cref="TickLive"/>). Under the lock.
    /// </summary>
    private readonly HashSet<string> _finishedBeforeMatch = new(StringComparer.Ordinal);
    private long _nextToken;

    /// <param name="random">
    /// The <c>Math.random()</c> the thresholds draw from (0 ≤ value &lt; 1) and, for a gold box, the pick of its region among
    /// the free ones (<c>FirstFree</c>: the free region at index <c>(int)(value × free regions)</c>); null uses
    /// <see cref="Random.Shared"/>. Tests pass a fixed one.
    /// </param>
    /// <param name="nextInt">
    /// Supplies rebuild: the spawner's <c>random.nextInt(n)</c> (0 ≤ value &lt; n; the crate kind and count); null uses
    /// <see cref="Random.Shared"/>. Tests pass a fixed sequence.
    /// </param>
    /// <param name="nextBool">Supplies rebuild: the spawner's <c>random.nextBoolean()</c> (whether a roll drops anything); null uses <see cref="Random.Shared"/>.</param>
    /// <param name="fundDrop">
    /// Owner request of 2026-10-14: asked once for every fund trigger — what it drops: gold, a container or nothing (production:
    /// <see cref="FundDropRoll"/> with 30 % / 15 %). Null is ALWAYS GOLD, so every caller that predates containers (the tests of
    /// the gold box and the crates) sees exactly the events and random draws it always did.
    /// </param>
    public GoldBoxService(BonusRegionCatalog regions, TimeProvider time, Func<double>? random = null,
        Func<int, int>? nextInt = null, Func<bool>? nextBool = null, Func<string?>? fundDrop = null)
    {
        ArgumentNullException.ThrowIfNull(regions);
        ArgumentNullException.ThrowIfNull(time);
        _regions = regions;
        _time = time;
        _random = random ?? Random.Shared.NextDouble;
        _nextInt = nextInt ?? Random.Shared.Next;
        _nextBool = nextBool ?? (() => Random.Shared.Next(2) == 1);
        _fundDrop = fundDrop ?? (static () => BonusKinds.Gold);
    }

    /// <summary>
    /// Whether a battle drops SUPPLY CRATES: the reference creates its spawner only when <c>!isPaid || inventory</c>
    /// (BattlefieldModel.java:112-115, the same guard on <c>updatedFund</c>, TankKillModel.java:450) — the battle
    /// record's own <see cref="BattleSettings.BonusesEnabled"/> rule, which since the map settings of 2026-09-24 is the
    /// create form's "Bonus boxes" alone (<see cref="BattleDto.Bonuses"/>, no longer tied to PRO). The gold box does not read
    /// it (owner request of 2026-09-30, docs/HOTFIX_0_2_3.md, "a goldbox is not a bonus box"): its guard is
    /// <see cref="BattleDto.GoldDropZones"/>.
    /// </summary>
    public static bool BonusesEnabled(BattleDto battle) => battle.Bonuses;

    /// <summary>
    /// <c>updatedFund()</c> (BonusesSpawnService.java:452-467) for one fund step of <paramref name="battle"/>:
    /// <paramref name="fund"/> is the whole-crystal fund after it. Announces a gold box when the threshold is reached.
    /// Ignored for a battle whose Goldboxes setting is Off (<see cref="BattleDto.GoldDropZones"/>) — whatever its Bonus boxes
    /// say: a gold box is not a bonus box (owner request of 2026-09-30, docs/HOTFIX_0_2_3.md).
    /// </summary>
    public void ApplyFund(BattleDto battle, int fund)
    {
        ArgumentNullException.ThrowIfNull(battle);
        if (!battle.GoldDropZones) return;
        lock (_gate)
        {
            var match = GetOrCreate(battle);
            var difference = fund - match.PrevFund;
            match.GoldFund += difference;
            var divisor = battle.Mode == BattleMode.DM ? DmDivisor : TeamDivisor;
            if (match.GoldFund >= match.NextGoldFund / divisor)
            {
                Announce(match, GoldSources.Fund, null, null);
                // Unconditional, like the reference (:461-463): the threshold resets even when no region was free.
                match.NextGoldFund = Threshold(NextThresholdMin, NextThresholdMax);
                match.GoldFund = 0;
            }

            match.PrevFund = fund;
        }
    }

    /// <summary>
    /// The round of <paramref name="battleId"/> finished — <c>battleFinish</c> (BattlefieldModel.java:206-226): every gold
    /// box and every gold still being announced goes (<see cref="BonusRemovedReasons.Finish"/>), the fund accumulator is
    /// reset and the next threshold drawn from 7000..7300 (<c>battleFinished</c>, BonusesSpawnService.java:429-434).
    /// A supply reservation in flight is invalidated, so its commit announces nothing.
    /// </summary>
    public void FinishRound(string battleId)
    {
        lock (_gate)
        {
            if (!_matches.TryGetValue(battleId, out var match))
            {
                // Final fix pass: nothing out yet, but the threshold still moves to the post-finish one (GetOrCreate).
                if (!string.IsNullOrEmpty(battleId)) _finishedBeforeMatch.Add(battleId);
                return;
            }

            // A battle with Goldboxes Off (owner request of 2026-09-30) never has an announced gold, so its Pending is empty
            // and there is nothing on any client to remove.
            foreach (var pending in match.GoldDropZones ? match.Pending : [])
            {
                _events.Enqueue(new GoldBoxEvent(battleId, MessageTypes.BattleBonusRemoved,
                    new BonusRemovedPayload(battleId, pending.BonusId, BonusRemovedReasons.Finish)));
            }

            foreach (var active in match.Active.Values.OrderBy(a => a.Inc))
            {
                _events.Enqueue(new GoldBoxEvent(battleId, MessageTypes.BattleBonusRemoved,
                    new BonusRemovedPayload(battleId, active.BonusId, BonusRemovedReasons.Finish)));
            }

            match.Pending.Clear();
            match.Active.Clear();
            match.Reservations.Clear();
            match.Used.Clear();
            // supplies rebuild: the crates went with the golds above (removed "finish") and every supply region is free again
            // (P3 R1: the reference's usedRegions is never cleared). The roll timer keeps running (R9, design D5).
            match.UsedSupply.Clear();
            // Crystal boxes (owner request of 2026-11-04) went with the rest; every zone is empty again and the clock keeps running.
            match.CrystalCounts.Clear();
            match.NextExpiryAt = null;
            match.PrevFund = 0;
            match.GoldFund = 0;
            match.NextGoldFund = Threshold(NextThresholdMin, NextThresholdMax);
        }
    }

    /// <summary>
    /// One pass of the clock: matches of battles that no longer exist are dropped, every announced gold whose 28 s are up
    /// is released (<c>battle.bonus.spawned</c>), every box whose lifetime is up is removed (<c>battle.bonus.removed</c>
    /// "expired") and frees its region.
    /// </summary>
    /// <remarks>
    /// Supplies rebuild: this overload counts nobody for the supply-crate rolls (a due roll finds no player and drops nothing,
    /// BonusesSpawnService.java:70), so a caller that drives the gold box through it sees gold only; the hub's clock calls
    /// <see cref="TickLive"/> with the real member count.
    /// </remarks>
    public void Tick(IReadOnlyCollection<BattleDto> liveBattles)
    {
        ArgumentNullException.ThrowIfNull(liveBattles);
        TickLive(liveBattles.Select(BattleClockInfo.Of).ToArray());
    }

    /// <summary>
    /// <see cref="Tick(IReadOnlyCollection{BattleDto})"/> over the round clock's view of the live battles
    /// (<see cref="BattleService.RoundClocks"/>). What the hub's gold clock calls; it allocates nothing when no match came or
    /// went and nothing is due (perf pass S1). Supplies rebuild: every live battle with bonuses gets its match here (the
    /// reference makes its spawner with the battle, BattlefieldModel.java:112-115), and every match whose supply roll is due
    /// rolls it — <paramref name="memberCount"/> (the battle's player count, read outside this service's lock and only for a due
    /// roll, once per 5 s per battle) is the reference's <c>players.size()</c>; without it nobody is counted and nothing drops.
    /// </summary>
    public void TickLive(IReadOnlyCollection<BattleClockInfo> liveBattles, Func<string, int>? memberCount = null)
    {
        ArgumentNullException.ThrowIfNull(liveBattles);
        string[]? due = null;
        string[]? dueCrystals = null;
        lock (_gate)
        {
            _live.Clear();
            foreach (var battle in liveBattles)
            {
                if (_matches.TryGetValue(battle.Id, out var existing))
                {
                    existing.SuppliesEnabled = battle.BonusesEnabled;
                    existing.EnabledKinds = battle.BonusKinds;
                }

                _live.Add(battle.Id);
                if (battle.BonusesEnabled && battle.MapId is { Length: > 0 } mapId && !_matches.ContainsKey(battle.Id))
                {
                    GetOrCreate(battle.Id, mapId, battle.Mode, battle.GoldDropZones).EnabledKinds = battle.BonusKinds;
                }
            }

            List<string>? gone = null;
            foreach (var id in _matches.Keys)
            {
                if (!_live.Contains(id)) (gone ??= []).Add(id);
            }

            if (gone is not null)
            {
                foreach (var id in gone) _matches.Remove(id);
            }

            if (_finishedBeforeMatch.Count > 0) _finishedBeforeMatch.RemoveWhere(id => !_live.Contains(id) || _matches.ContainsKey(id));

            var now = _time.GetUtcNow();
            foreach (var match in _matches.Values)
            {
                for (var i = 0; i < match.Pending.Count;)
                {
                    var pending = match.Pending[i];
                    if (pending.DropAt > now)
                    {
                        i++;
                        continue;
                    }

                    match.Pending.RemoveAt(i);
                    var active = new ActiveBonus(pending.Kind, pending.BonusId, pending.Inc, pending.Region, pending.DropAt);
                    AddActive(match, active);
                    _events.Enqueue(new GoldBoxEvent(match.BattleId, MessageTypes.BattleBonusSpawned, Spawned(match.BattleId, active, now)));
                }

                if (match.SuppliesEnabled && now >= match.NextRollAt)
                {
                    // A fixed delay from this roll, no catch-up burst after a stall (Thread.sleep(5000L), :513).
                    match.NextRollAt = now.AddMilliseconds(SupplyRollIntervalMs);
                    _dueRolls.Add(match.BattleId);
                }

                // Crystal boxes (owner request of 2026-11-04): the battle's Bonus boxes switch them like the crates; a fixed delay.
                if (match.SuppliesEnabled && match.CrystalZones.Length > 0 && now >= match.NextCrystalAt)
                {
                    match.NextCrystalAt = now.AddMilliseconds(CrystalDropIntervalMs);
                    _dueCrystals.Add(match.BattleId);
                }

                // Nothing due to expire: no query (perf pass S1; supplies rebuild: the crates stay out for hours, so the scan
                // runs only when the earliest end is reached).
                if (match.NextExpiryAt is not { } expiry || expiry > now) continue;
                foreach (var expired in match.Active.Values.Where(a => a.SpawnedAt.AddMilliseconds(LifetimeOf(a.Kind)) <= now).OrderBy(a => a.Inc).ToArray())
                {
                    RemoveActive(match, expired);
                    _events.Enqueue(new GoldBoxEvent(match.BattleId, MessageTypes.BattleBonusRemoved,
                        new BonusRemovedPayload(match.BattleId, expired.BonusId, BonusRemovedReasons.Expired)));
                }

                match.NextExpiryAt = EarliestExpiry(match);
            }

            if (_dueRolls.Count > 0)
            {
                due = [.. _dueRolls];
                _dueRolls.Clear();
            }

            if (_dueCrystals.Count > 0)
            {
                dueCrystals = [.. _dueCrystals];
                _dueCrystals.Clear();
            }
        }

        foreach (var battleId in due ?? [])
        {
            RollSupplies(battleId, memberCount?.Invoke(battleId) ?? 0);
        }

        foreach (var battleId in dueCrystals ?? [])
        {
            DropCrystals(battleId, memberCount?.Invoke(battleId) ?? 0);
        }
    }

    /// <summary>
    /// One crystal drop of <paramref name="battleId"/> (owner request of 2026-11-04, the Christmas map: "crystal boxes must fall every
    /// 15 seconds in the zones outlined in blue"). Nothing with no player (<paramref name="memberCount"/> 0), like the crates' roll;
    /// otherwise every crystal zone — the regions that share a name, <see cref="BonusRegionCatalog.CrystalRegions"/> — that holds fewer
    /// than <see cref="MaxCrystalBoxesPerZone"/> boxes gets one: a rectangle of the zone picked by its floor area, a uniformly random
    /// point of it <see cref="CrystalZoneInsetMetres"/> inside its edges, and a box region of the crate's own size around that point
    /// (the region index is the source region's, its release height the source's). Each box is <c>crystal_&lt;inc&gt;</c> with the
    /// battle's one counter and is queued as <c>battle.bonus.spawned</c> with age 0. No announcement and no line: it is not a gold box.
    /// </summary>
    public void DropCrystals(string battleId, int memberCount)
    {
        lock (_gate)
        {
            if (battleId is null || !_matches.TryGetValue(battleId, out var match) || memberCount <= 0) return;
            var now = _time.GetUtcNow();
            foreach (var zone in match.CrystalZones)
            {
                if (match.CrystalCounts.GetValueOrDefault(zone.Key) >= MaxCrystalBoxesPerZone) continue;
                var region = CrystalBoxRegion(PickByArea(zone.Regions));
                match.CrystalCounts[zone.Key] = match.CrystalCounts.GetValueOrDefault(zone.Key) + 1;
                var active = new ActiveBonus(BonusKinds.Crystal, BonusKinds.Crystal + "_" + match.Inc, match.Inc, region, now, zone.Key);
                match.Inc++;
                AddActive(match, active);
                _events.Enqueue(new GoldBoxEvent(match.BattleId, MessageTypes.BattleBonusSpawned, Spawned(match.BattleId, active, now)));
            }
        }
    }

    /// <summary>How long a bonus of <paramref name="kind"/> stays out: <see cref="CrystalLifetimeMs"/> for a crystal box, <see cref="LifetimeMs"/> for everything else.</summary>
    public static int LifetimeOf(string kind) => kind == BonusKinds.Crystal ? CrystalLifetimeMs : LifetimeMs;

    /// <summary>One of <paramref name="regions"/> (at least one), each as likely as its share of their floor area.</summary>
    private BonusRegionDefinition PickByArea(ImmutableArray<BonusRegionDefinition> regions)
    {
        var total = regions.Sum(Area);
        if (regions.Length == 1 || total <= 0) return regions[0];
        var target = Math.Clamp(_random(), 0.0, Math.BitDecrement(1.0)) * total;
        foreach (var region in regions)
        {
            target -= Area(region);
            if (target < 0) return region;
        }

        return regions[^1];
    }

    private static double Area(BonusRegionDefinition region) => (region.Max.X - region.Min.X) * (region.Max.Z - region.Min.Z);

    /// <summary>A crate-sized box region at a uniformly random point of <paramref name="source"/>'s footprint, inside its edges.</summary>
    private BonusRegionDefinition CrystalBoxRegion(BonusRegionDefinition source)
    {
        var x = RandomBetween(source.Min.X, source.Max.X);
        var z = RandomBetween(source.Min.Z, source.Max.Z);
        return source with
        {
            Min = new Vector3Dto(Math.Round(x - CrateHalfSizeMetres, 5), source.Min.Y, Math.Round(z - CrateHalfSizeMetres, 5)),
            Max = new Vector3Dto(Math.Round(x + CrateHalfSizeMetres, 5), source.Max.Y, Math.Round(z + CrateHalfSizeMetres, 5)),
            Release = new Vector3Dto(Math.Round(x, 5), source.Release.Y, Math.Round(z, 5)),
        };
    }

    /// <summary>A uniformly random value between <paramref name="low"/> and <paramref name="high"/> inset by <see cref="CrystalZoneInsetMetres"/>; the middle when the span is too narrow for the inset.</summary>
    private double RandomBetween(double low, double high)
    {
        var from = low + CrystalZoneInsetMetres;
        var to = high - CrystalZoneInsetMetres;
        if (to <= from) return (low + high) / 2.0;
        return from + (Math.Clamp(_random(), 0.0, 1.0) * (to - from));
    }

    /// <summary>
    /// One <c>spawnRandomBonus()</c> of <paramref name="battleId"/> (BonusesSpawnService.java:68-99): <c>nextBoolean()</c> false or
    /// no player (<paramref name="memberCount"/> 0) → nothing; otherwise a kind (<see cref="RollKinds"/>[<c>nextInt(5)</c>]) and
    /// a count (<c>nextInt(4)</c>), and that many crates of the kind, each into the first free region of the kind in document
    /// order (<c>getSpawnPos</c>, :130-154), stopping at the first kind that has none free. Each crate is <c>&lt;type&gt;_&lt;inc&gt;</c>
    /// (<c>health</c>, <c>armor</c>, <c>damage</c>, <c>nitro</c> — BonusType.java:21-46, BattlefieldModel.java:277) with the
    /// battle's one counter, shared with the gold box (:31), and is queued as <c>battle.bonus.spawned</c> with age 0.
    /// </summary>
    public void RollSupplies(string battleId, int memberCount)
    {
        lock (_gate)
        {
            if (battleId is null || !_matches.TryGetValue(battleId, out var match)) return;
            if (!_nextBool() || memberCount <= 0) return;
            // Bonus kinds (owner request of 2026-10-10): the roll draws from the kinds the battle lets drop, keeping the reference's
            // weights (nitro twice as likely). All four allowed is RollKinds itself, so the draw is the same one as before the setting.
            var enabled = match.EnabledKinds;
            var pool = enabled is null ? RollKinds : [.. RollKinds.Where(kind => enabled.Contains(kind))];
            if (pool.Length == 0) return;
            var kind = pool[Math.Clamp(_nextInt(pool.Length), 0, pool.Length - 1)];
            var count = Math.Clamp(_nextInt(MaxSupplyCountExclusive), 0, MaxSupplyCountExclusive - 1);
            var now = _time.GetUtcNow();
            for (var i = 0; i < count; i++)
            {
                var region = FirstFreeSupply(match, kind);
                if (region is null) return; // spawnBonus finds no free region and drops nothing (:186-189)
                match.UsedSupply.Add((kind, region.Index));
                var active = new ActiveBonus(kind, CrateIdPrefix(kind) + "_" + match.Inc, match.Inc, region, now);
                match.Inc++;
                AddActive(match, active);
                _events.Enqueue(new GoldBoxEvent(match.BattleId, MessageTypes.BattleBonusSpawned, Spawned(match.BattleId, active, now)));
            }
        }
    }

    /// <summary>The reference's id prefix of a crate kind (<c>BonusType.toString()</c>, BonusType.java:21-46).</summary>
    public static string CrateIdPrefix(string kind) => kind switch
    {
        BonusKinds.Health => "health",
        BonusKinds.DoubleArmor => "armor",
        BonusKinds.DoubleDamage => "damage",
        BonusKinds.Nitro => "nitro",
        _ => kind,
    };

    /// <summary>
    /// The supply effect a crate of <paramref name="kind"/> gives its taker (<c>activateDrop</c>, BonusTakeModel.java:59-73):
    /// HEALTH → the repair kit's, ARMOR → double armour, DAMAGE → double damage, NITRO → nitro. Null for gold.
    /// </summary>
    public static string? EffectOfCrate(string kind) => kind switch
    {
        BonusKinds.Health => EffectIds.RepairKit,
        BonusKinds.DoubleArmor => EffectIds.DoubleArmor,
        BonusKinds.DoubleDamage => EffectIds.DoubleDamage,
        BonusKinds.Nitro => EffectIds.Nitro,
        _ => null,
    };

    /// <summary>
    /// The Gold Box supply's first half (<c>activateGold</c>, InventoryController.java:86-94): holds a free gold region of
    /// <paramref name="battle"/> — picked at random among the free ones, like a fund gold's — for <paramref name="playerId"/>
    /// while the unit is spent. Returns null and the
    /// reservation, or <see cref="ErrorCodes.NoGoldRegion"/> when the map has no gold region, every one is in use or the
    /// battle's Goldboxes setting is Off (<see cref="BattleDto.GoldDropZones"/>; owner request of 2026-09-30) — then nothing
    /// may be spent (DECISIONS X3). Follow with <see cref="CommitSupplyDrop"/> or <see cref="ReleaseSupplyDrop"/>.
    /// </summary>
    public string? ReserveSupplyDrop(BattleDto battle, string playerId, out GoldSupplyReservation? reservation)
    {
        ArgumentNullException.ThrowIfNull(battle);
        reservation = null;
        if (!battle.GoldDropZones) return ErrorCodes.NoGoldRegion;
        lock (_gate)
        {
            var match = GetOrCreate(battle);
            var region = FirstFree(match);
            if (region is null) return ErrorCodes.NoGoldRegion;
            match.Used.Add(region.Index);
            var token = ++_nextToken;
            match.Reservations[token] = region;
            reservation = new GoldSupplyReservation(battle.Id, playerId, region.Index, token);
            return null;
        }
    }

    /// <summary>
    /// The supply's unit was spent: the gold box is announced from the reserved region with the "dropped gold box" line
    /// (<c>sendUserLogMessage(nick, "dropped gold box")</c> + <c>spawnInventoryGold</c>, InventoryController.java:90-91) and
    /// no "soon" line (<c>spawnGoldBonus(false)</c>, BonusesSpawnService.java:169-171). False when the reservation was
    /// invalidated meanwhile (the round finished, the battle was swept).
    /// </summary>
    public bool CommitSupplyDrop(GoldSupplyReservation reservation, string? playerName)
    {
        ArgumentNullException.ThrowIfNull(reservation);
        lock (_gate)
        {
            if (!_matches.TryGetValue(reservation.BattleId, out var match)
                || !match.Reservations.Remove(reservation.Token, out var region))
            {
                return false;
            }

            AnnounceAt(match, region, GoldSources.Supply, reservation.PlayerId, playerName);
            return true;
        }
    }

    /// <summary>The supply's unit was not spent: the reserved region is free again.</summary>
    public void ReleaseSupplyDrop(GoldSupplyReservation reservation)
    {
        ArgumentNullException.ThrowIfNull(reservation);
        lock (_gate)
        {
            if (_matches.TryGetValue(reservation.BattleId, out var match) && match.Reservations.Remove(reservation.Token, out var region))
            {
                match.Used.Remove(region.Index);
            }
        }
    }

    /// <summary>
    /// <c>/dropgold [count]</c> (docs/CHAT_COMMANDS_SPEC.md §3.5): the reference's <c>/spawngold N</c> — N ×
    /// <c>spawnBonus(GOLD)</c> → <c>spawnGoldBonus(true)</c> (BattlefieldChatModel.java:190-195,
    /// BonusesSpawnService.java:173-217). Each gold takes a free gold region picked at random, with the "soon" line and the 28 s
    /// drop, exactly like a fund gold; the fund accumulator is untouched (the reference's command bypasses
    /// <c>updatedFund</c>). Stops when no region is free. Returns how many were announced; 0 when
    /// <paramref name="count"/> &lt; 1 or the battle's Goldboxes setting is Off (<see cref="BattleDto.GoldDropZones"/>) — a
    /// battle with only its Bonus boxes off still announces: a gold box is not a bonus box (owner request of 2026-09-30,
    /// docs/HOTFIX_0_2_3.md).
    /// </summary>
    public int SpawnGold(BattleDto battle, int count) => SpawnCommand(battle, count, BonusKinds.Gold);

    /// <summary>
    /// <c>/dropcont [count]</c> (owner request of 2026-10-14, docs/CHAT_COMMANDS_SPEC.md §3.10; not in the reference): <see cref="SpawnGold"/>
    /// for containers — each takes a free gold region picked at random and goes through the gold box's whole flow (the
    /// <c>container_soon</c> line and siren, source <c>command</c>, 28 s, the fall), with the fund untouched. Stops when no region is
    /// free; 0 when <paramref name="count"/> &lt; 1 or the battle's Goldboxes setting is Off. It does not read
    /// the fund's chances (<see cref="FundDropRoll"/>): an administrator who types it gets a container.
    /// </summary>
    public int SpawnContainer(BattleDto battle, int count) => SpawnCommand(battle, count, BonusKinds.Container);

    private int SpawnCommand(BattleDto battle, int count, string kind)
    {
        ArgumentNullException.ThrowIfNull(battle);
        if (count < 1 || !battle.GoldDropZones) return 0;
        lock (_gate)
        {
            var match = GetOrCreate(battle);
            var announced = 0;
            while (announced < count && FirstFree(match) is { } region)
            {
                match.Used.Add(region.Index);
                AnnounceAt(match, region, GoldSources.Command, null, null, kind);
                announced++;
            }

            return announced;
        }
    }

    /// <summary>
    /// <c>battle.bonus.take</c>: <paramref name="playerId"/> of <paramref name="battleId"/> says its tank touched
    /// <paramref name="bonusId"/>. Returns null when the take won — the box is gone, its region free, and the pickup's
    /// events are queued (the "has taken the gold box" notice, <c>battle.bonus.taken</c>, the 1000-crystal credit) — or the
    /// refusal's code. Exactly one take of a box can win: the second finds nothing (<see cref="ErrorCodes.BonusNotFound"/>).
    /// </summary>
    public string? TryTake(string battleId, string playerId, string? playerName, string bonusId, GoldTakeContext context)
    {
        ArgumentNullException.ThrowIfNull(context);
        lock (_gate)
        {
            if (!_matches.TryGetValue(battleId, out var match) || !match.Active.TryGetValue(bonusId, out var active))
                return ErrorCodes.BonusNotFound;
            // Decision R6: only an active tank picks up a bonus (a newcome tank has no BONUS_WITH_TANK group,
            // TankModel.as:1453-1490); a dead, joining or phantom one is refused.
            if (!context.Active) return ErrorCodes.NotAlive;
            if (context.BodyCentre is null || context.PoseAge is not { } age || age > PoseMaxAge) return ErrorCodes.StalePose;
            if (!Reaches(active, context, _time.GetUtcNow())) return ErrorCodes.TooFar;

            RemoveActive(match, active); // removeRegion (BonusTakeModel.java:40)
            if (active.Kind == BonusKinds.Container)
            {
                // Containers (owner request of 2026-10-14): no crystals and no effect — the taker's garage gets one container
                // (the hub writes it, GoldBoxEvent.GrantContainerPlayerId) and the battle reads "<name> has taken the container".
                _events.Enqueue(new GoldBoxEvent(battleId, MessageTypes.BattleBonusTaken,
                    new BonusTakenPayload(battleId, bonusId, BonusKinds.Container, playerId, playerName, 0),
                    NoticeKind: BattleNoticeKinds.ContainerTaken, NoticePlayerId: playerId, NoticePlayerName: playerName,
                    GrantContainerPlayerId: playerId));
                return null;
            }

            if (active.Kind == BonusKinds.Crystal)
            {
                // Crystal boxes (owner request of 2026-11-04): 10 crystals to the taker, no line, no effect.
                _events.Enqueue(new GoldBoxEvent(battleId, MessageTypes.BattleBonusTaken,
                    new BonusTakenPayload(battleId, bonusId, BonusKinds.Crystal, playerId, playerName, CrystalBoxCrystals),
                    CreditPlayerId: playerId, CreditCrystals: CrystalBoxCrystals));
                return null;
            }

            if (active.Kind != BonusKinds.Gold)
            {
                // Supplies rebuild: a crate pays no crystals and writes no line; the taker gets its effect (activateDrop,
                // BonusTakeModel.java:59-86), applied by the hub before the taken broadcast.
                _events.Enqueue(new GoldBoxEvent(battleId, MessageTypes.BattleBonusTaken,
                    new BonusTakenPayload(battleId, bonusId, active.Kind, playerId, playerName, 0),
                    DropEffectPlayerId: playerId, DropEffectId: EffectOfCrate(active.Kind)));
                return null;
            }

            _events.Enqueue(new GoldBoxEvent(battleId, MessageTypes.BattleBonusTaken,
                new BonusTakenPayload(battleId, bonusId, BonusKinds.Gold, playerId, playerName, GoldCrystals),
                NoticeKind: BattleNoticeKinds.GoldTaken, NoticePlayerId: playerId, NoticePlayerName: playerName,
                CreditPlayerId: playerId, CreditCrystals: GoldCrystals));
            return null;
        }
    }

    /// <summary>
    /// The joiner's snapshot of <paramref name="battleId"/>: every gold being announced, with the time left to its drop,
    /// and every box out, with its age. Null when there is neither (nothing is sent then). A battle with Goldboxes Off has no
    /// gold to announce (owner request of 2026-09-30), so its snapshot can hold supply crates only.
    /// </summary>
    public BonusStatePayload? Snapshot(string battleId)
    {
        lock (_gate)
        {
            if (!_matches.TryGetValue(battleId, out var match)) return null;
            var revealed = match.GoldDropZones ? match.Pending.Count : 0;
            if (revealed == 0 && match.Active.Count == 0) return null;
            var now = _time.GetUtcNow();
            var pending = match.GoldDropZones ? match.Pending.Select(p => Announced(match.BattleId, p, now)).ToArray() : [];
            var bonuses = match.Active.Values.OrderBy(a => a.Inc).Select(a => Spawned(match.BattleId, a, now)).ToArray();
            return new BonusStatePayload(match.BattleId, pending, bonuses);
        }
    }

    /// <summary>
    /// Whether any battle has a match (a fund step, a supply, a command or — supplies rebuild — the clock made it for a battle
    /// with bonuses). The clock no longer skips on it: every bonus battle needs its match for the supply crates.
    /// </summary>
    public bool HasMatches
    {
        get
        {
            lock (_gate)
            {
                return _matches.Count > 0;
            }
        }
    }

    /// <summary>Whether <paramref name="battleId"/> has its match yet (supplies rebuild: the clock makes it for every bonus battle).</summary>
    public bool HasMatch(string battleId)
    {
        lock (_gate)
        {
            return battleId is not null && _matches.ContainsKey(battleId);
        }
    }

    /// <summary>Whether any event waits for <see cref="TakeEvents"/> (perf pass: the idle gold clock skips its publish step).</summary>
    public bool HasEvents
    {
        get
        {
            lock (_gate)
            {
                return _events.Count > 0;
            }
        }
    }

    /// <summary>Drops everything of a battle that no longer exists (the sweeper). Nothing is announced: nobody is left in it.</summary>
    public void ForgetBattle(string battleId)
    {
        lock (_gate)
        {
            _matches.Remove(battleId);
        }
    }

    /// <summary>Every event since the last call, in the order it happened, each exactly once.</summary>
    public GoldBoxEvent[] TakeEvents()
    {
        lock (_gate)
        {
            var result = _events.ToArray();
            _events.Clear();
            return result;
        }
    }

    // ── internals (called under the lock) ──────────────────────────────────────────────────────────────────────────────

    private GoldMatch GetOrCreate(BattleDto battle)
    {
        var match = GetOrCreate(battle.Id, battle.MapId, battle.Mode, battle.GoldDropZones);
        match.SuppliesEnabled = battle.Bonuses;
        match.EnabledKinds = battle.BonusKinds;
        return match;
    }

    /// <summary>
    /// The match of <paramref name="battleId"/>, made on first use: its gold regions and — supplies rebuild — the four crate
    /// kinds' regions (those the map uses in the battle's <paramref name="mode"/>), the first gold threshold and the first supply roll 5 s from now (ASSUMPTION: from the match, which the
    /// clock makes at most one pass after the battle, where the reference's spawner starts with the battle). Map settings:
    /// <paramref name="goldDropZones"/> is the battle's fixed "Goldboxes" choice, kept on the match.
    /// </summary>
    private GoldMatch GetOrCreate(string battleId, string mapId, BattleMode mode, bool goldDropZones)
    {
        if (_matches.TryGetValue(battleId, out var match)) return match;
        match = new GoldMatch(battleId, _regions.GoldRegions(mapId, mode), SupplyRegionsOf(mapId, mode), goldDropZones)
        {
            CrystalZones = CrystalZonesOf(mapId, mode),
            NextCrystalAt = _time.GetUtcNow().AddMilliseconds(CrystalDropIntervalMs),
            // Final fix pass: a round that finished before this match existed already moved the threshold (FinishRound).
            NextGoldFund = _finishedBeforeMatch.Remove(battleId)
                ? Threshold(NextThresholdMin, NextThresholdMax)
                : Threshold(FirstThresholdMin, FirstThresholdMax),
            NextRollAt = _time.GetUtcNow().AddMilliseconds(SupplyRollIntervalMs),
        };
        _matches.Add(battleId, match);
        return match;
    }

    private ImmutableDictionary<string, ImmutableArray<BonusRegionDefinition>> SupplyRegionsOf(string mapId, BattleMode mode)
        => BonusRegionCatalog.SupplyKinds.ToImmutableDictionary(kind => kind, kind => _regions.SupplyRegions(mapId, kind, mode), StringComparer.Ordinal);

    /// <summary>
    /// The crystal zones of the map in the battle's mode (owner request of 2026-11-04): its crystal regions grouped by name in the order
    /// each name first appears; a region without a name is a zone of its own.
    /// </summary>
    private ImmutableArray<CrystalZone> CrystalZonesOf(string mapId, BattleMode mode)
        => [.. _regions.CrystalRegions(mapId, mode)
            .GroupBy(r => r.Name ?? "#" + r.Index, StringComparer.Ordinal)
            .Select(g => new CrystalZone(g.Key, [.. g]))];

    /// <summary>The first region of <paramref name="kind"/> in document order that holds no crate of that kind, or null.</summary>
    private static BonusRegionDefinition? FirstFreeSupply(GoldMatch match, string kind)
    {
        if (!match.SupplyRegions.TryGetValue(kind, out var regions)) return null;
        foreach (var region in regions)
        {
            if (!match.UsedSupply.Contains((kind, region.Index))) return region;
        }

        return null;
    }

    /// <summary>Puts <paramref name="active"/> out and moves the match's next expiry earlier if it ends first.</summary>
    private static void AddActive(GoldMatch match, ActiveBonus active)
    {
        match.Active[active.BonusId] = active;
        var ends = active.SpawnedAt.AddMilliseconds(LifetimeOf(active.Kind));
        if (match.NextExpiryAt is not { } next || ends < next) match.NextExpiryAt = ends;
    }

    /// <summary>
    /// Takes <paramref name="active"/> out of the battle and frees its region (the gold one, a container's, or its kind's) — or, for a
    /// crystal box, its place in its zone's count.
    /// </summary>
    private static void RemoveActive(GoldMatch match, ActiveBonus active)
    {
        match.Active.Remove(active.BonusId);
        if (active.Kind == BonusKinds.Crystal)
        {
            if (active.Zone is { } zone && match.CrystalCounts.TryGetValue(zone, out var count))
            {
                if (count > 1) match.CrystalCounts[zone] = count - 1;
                else match.CrystalCounts.Remove(zone);
            }
        }
        else if (active.Kind is BonusKinds.Gold or BonusKinds.Container) match.Used.Remove(active.Region.Index);
        else match.UsedSupply.Remove((active.Kind, active.Region.Index));
        if (match.Active.Count == 0) match.NextExpiryAt = null;
    }

    private static DateTimeOffset? EarliestExpiry(GoldMatch match)
    {
        DateTimeOffset? earliest = null;
        foreach (var active in match.Active.Values)
        {
            var ends = active.SpawnedAt.AddMilliseconds(LifetimeOf(active.Kind));
            if (earliest is not { } e || ends < e) earliest = ends;
        }

        return earliest;
    }

    /// <summary><c>spawnGoldBonus</c> (BonusesSpawnService.java:199-217) from a free region picked at random; nothing without one.</summary>
    private void Announce(GoldMatch match, string source, string? playerId, string? playerName)
    {
        // Owner request of 2026-10-14: a fund trigger is ROLLED — gold 30 %, container 15 %, nothing 55 % (FundDropRoll). Asked
        // before a region is looked for, so a "nothing" holds none; the caller resets the fund's accumulator and threshold
        // whatever came out, as for a drop that finds no region. Only a fund trigger gets here: /dropgold, /dropcont and the Gold
        // Box supply go through AnnounceAt and always drop.
        var kind = source == GoldSources.Fund ? _fundDrop() : BonusKinds.Gold;
        if (kind is null) return;
        var region = FirstFree(match);
        if (region is null) return; // "Regions for gold do not exist" (:200-203) or every one in use (:204-207)
        match.Used.Add(region.Index);
        AnnounceAt(match, region, source, playerId, playerName, kind);
    }

    /// <summary>Creates the announced gold on <paramref name="region"/> (already marked in use) and queues its line and announcement.</summary>
    private void AnnounceAt(GoldMatch match, BonusRegionDefinition region, string source, string? playerId, string? playerName,
        string kind = BonusKinds.Gold)
    {
        var now = _time.GetUtcNow();
        var pending = new PendingGold(kind + "_" + match.Inc, match.Inc, region, now.AddMilliseconds(AnnounceToDropMs), source,
            playerId, playerName, kind);
        match.Inc++; // one counter per battle (BonusesSpawnService.java:31, :216)
        match.Pending.Add(pending);
        // The line first, then the icon, as the reference sends them: `gold_spawn;SYSTEM` before `create_graffiti`
        // (:208-212) for a fund gold, `user_log … dropped gold box` before `spawnInventoryGold` (InventoryController.java:90-91)
        // for the supply.
        // Broadcast is false only for a match whose Goldboxes setting is Off (the 2026-09-24 "Dropzones Off", which kept the
        // box and held back the announcement that reveals the region — the reference's `create_graffiti;droppzone_gold`,
        // BonusesSpawnService.java:231-234). Since the owner request of 2026-09-30 such a battle has no gold box, and every
        // route here (ApplyFund, SpawnGold, ReserveSupplyDrop) has returned first, so it is always true.
        var fromSupply = source == GoldSources.Supply;
        _events.Enqueue(new GoldBoxEvent(match.BattleId, MessageTypes.BattleGoldAnnounced, Announced(match.BattleId, pending, now),
            NoticeKind: fromSupply ? BattleNoticeKinds.GoldDropped
                : kind == BonusKinds.Container ? BattleNoticeKinds.ContainerSoon : BattleNoticeKinds.GoldSoon,
            NoticePlayerId: fromSupply ? playerId : null,
            NoticePlayerName: fromSupply ? playerName : null,
            Broadcast: match.GoldDropZones));
    }

    /// <summary>
    /// A gold region that is not in use, picked uniformly at random among the free ones (owner request of 2026-09-30,
    /// docs/HOTFIX_0_2_3.md: "Drops choose a free eligible zone randomly"), or null. The reference's <c>getSpawnPos</c>
    /// (BonusesSpawnService.java:130-154) takes the first free one in map order — its own random pick is commented out
    /// (:148-151) — which the name still recalls.
    /// </summary>
    private BonusRegionDefinition? FirstFree(GoldMatch match)
    {
        // Reservoir sampling: uniform among free regions, no allocation and no retry loop.
        var count = match.Regions.Count(r => !match.Used.Contains(r.Index));
        if (count == 0) return null;
        var selected = Math.Clamp((int)(_random() * count), 0, count - 1);
        foreach (var region in match.Regions)
            if (!match.Used.Contains(region.Index) && selected-- == 0) return region;
        return null;
    }

    /// <summary>
    /// Whether a tank whose body centre is <see cref="GoldTakeContext.BodyCentre"/> can be touching the box now (ASSUMPTION,
    /// DECISIONS P5). The crate is somewhere over its region's footprint — the client drops it at the region's centre, or
    /// over the first floor it finds inside the footprint (<c>BonusDropZone.GROUND_PROBE_RINGS</c>) — swinging
    /// <see cref="SwingReachMetres"/> at most; so the check is the horizontal distance from the centre to that footprint
    /// against the hull's bounding radius + half the crate's diagonal + the swing + <see cref="PickupToleranceMetres"/>.
    /// Vertically the crate cannot be lower than it would be after falling since its release — the floor stops it
    /// earlier, which the server does not know — so the tank must reach up to that height, and it must not be above the
    /// release point.
    /// </summary>
    private static bool Reaches(ActiveBonus gold, GoldTakeContext context, DateTimeOffset now)
    {
        var centre = context.BodyCentre!;
        var radius = Math.Max(0.0, context.BoundingRadius);
        var min = gold.Region.Min;
        var max = gold.Region.Max;
        var dx = Math.Max(Math.Max(min.X - centre.X, 0.0), centre.X - max.X);
        var dz = Math.Max(Math.Max(min.Z - centre.Z, 0.0), centre.Z - max.Z);
        var horizontalReach = radius + (CrateHalfSizeMetres * Math.Sqrt(2.0)) + SwingReachMetres + PickupToleranceMetres;
        if ((dx * dx) + (dz * dz) > horizontalReach * horizontalReach) return false;

        var fallen = Math.Max(0.0, (now - gold.SpawnedAt).TotalSeconds) * FallSpeedMetresPerSecond;
        var lowestCrateBottom = gold.Region.Release.Y - fallen - CrateHalfSizeMetres;
        if (lowestCrateBottom > centre.Y + radius + PickupToleranceMetres) return false;
        return centre.Y - radius - PickupToleranceMetres <= gold.Region.Release.Y + CrateHalfSizeMetres;
    }

    /// <summary><c>(int) RandomUtils.getRandom(min, max)</c> = <c>(int)(float)(min + Math.random() * (max - min + 1))</c> (RandomUtils.java:4-6).</summary>
    private int Threshold(int min, int max)
    {
        var value = Math.Clamp(_random(), 0.0, Math.BitDecrement(1.0));
        return (int)(float)(min + (value * (max - min + 1)));
    }

    private static GoldAnnouncedPayload Announced(string battleId, PendingGold pending, DateTimeOffset now)
        => new(battleId, pending.BonusId, pending.Region.Index, pending.Region.Release, pending.Region.Min, pending.Region.Max,
            (int)Math.Clamp(Math.Ceiling((pending.DropAt - now).TotalMilliseconds), 0, AnnounceToDropMs),
            pending.Source, pending.PlayerId, pending.PlayerName, pending.Kind);

    private static BonusSpawnedPayload Spawned(string battleId, ActiveBonus active, DateTimeOffset now)
        => new(battleId, active.BonusId, active.Kind, active.Region.Index, active.Region.Release, active.Region.Min,
            active.Region.Max, LifetimeOf(active.Kind), (int)Math.Clamp(Math.Floor((now - active.SpawnedAt).TotalMilliseconds), 0, LifetimeOf(active.Kind)));

    private sealed record PendingGold(string BonusId, int Inc, BonusRegionDefinition Region, DateTimeOffset DropAt, string Source,
        string? PlayerId, string? PlayerName, string Kind = BonusKinds.Gold);

    /// <summary>
    /// A bonus out in the battle — a gold box or (supplies rebuild) a supply crate of <paramref name="Kind"/>, or (owner request of
    /// 2026-11-04) a crystal box, whose <paramref name="Region"/> is its own crate-sized box and <paramref name="Zone"/> its zone's key.
    /// </summary>
    private sealed record ActiveBonus(string Kind, string BonusId, int Inc, BonusRegionDefinition Region, DateTimeOffset SpawnedAt,
        string? Zone = null);

    private sealed class GoldMatch(
        string battleId,
        ImmutableArray<BonusRegionDefinition> regions,
        ImmutableDictionary<string, ImmutableArray<BonusRegionDefinition>> supplyRegions,
        bool goldDropZones)
    {
        public readonly string BattleId = battleId;
        public readonly ImmutableArray<BonusRegionDefinition> Regions = regions;
        /// <summary>
        /// The battle's fixed Goldboxes choice (<see cref="BattleSettings.GoldDropZones"/>). Every route to an announcement checks
        /// the battle's own flag first, so a match that announces anything has it true.
        /// </summary>
        public readonly bool GoldDropZones = goldDropZones;
        public bool SuppliesEnabled = true;
        /// <summary>
        /// The supply crates the battle lets drop (<see cref="BattleDto.BonusKinds"/>; owner request of 2026-10-10); null = all four, which
        /// is every match made before the setting and every battle record that predates it.
        /// </summary>
        public IReadOnlyList<string>? EnabledKinds;
        /// <summary>Region indices holding a gold being announced, a box, or a supply reservation (<c>usedRegions</c>).</summary>
        public readonly HashSet<int> Used = [];
        public readonly List<PendingGold> Pending = [];
        public readonly Dictionary<string, ActiveBonus> Active = new(StringComparer.Ordinal);
        public readonly Dictionary<long, BonusRegionDefinition> Reservations = [];
        public int Inc;
        public int PrevFund;
        public int GoldFund;
        public int NextGoldFund;


        // ── supplies rebuild: the crates ──
        /// <summary>The regions of each crate kind, in document order (<see cref="BonusRegionCatalog.SupplyRegions"/>).</summary>
        public readonly ImmutableDictionary<string, ImmutableArray<BonusRegionDefinition>> SupplyRegions = supplyRegions;
        /// <summary>The (kind, region index) pairs holding a crate — the reference's <c>usedRegions</c> for the supply kinds.</summary>
        public readonly HashSet<(string Kind, int Index)> UsedSupply = [];
        /// <summary>When the next <c>spawnRandomBonus</c> is due.</summary>
        public DateTimeOffset NextRollAt;
        /// <summary>When the earliest bonus out expires; null with none out (the clock's fast path).</summary>
        public DateTimeOffset? NextExpiryAt;

        // ── crystal boxes (owner request of 2026-11-04) ──
        /// <summary>The map's crystal zones in the battle's mode (<see cref="CrystalZonesOf"/>); empty on a map without one.</summary>
        public ImmutableArray<CrystalZone> CrystalZones = [];
        /// <summary>Zone key → the crystal boxes out in that zone.</summary>
        public readonly Dictionary<string, int> CrystalCounts = new(StringComparer.Ordinal);
        /// <summary>When the next crystal drop is due.</summary>
        public DateTimeOffset NextCrystalAt;
    }

    /// <summary>One crystal zone: the crystal regions that share <paramref name="Key"/> (their name, or <c>#&lt;index&gt;</c> without one).</summary>
    private sealed record CrystalZone(string Key, ImmutableArray<BonusRegionDefinition> Regions);
}
