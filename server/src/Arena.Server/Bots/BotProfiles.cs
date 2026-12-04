using Arena.Server.Garage;
using Arena.Server.Players;
using Arena.Server.Realtime;

namespace Arena.Server.Bots;

/// <summary>
/// Bot display names (owner decision of 2026-10-01: a visible marker, e.g. <c>[BOT] Viper</c>). The pool is this project's
/// own list of call signs; a battle never shows the same name twice.
/// </summary>
public static class BotNames
{
    public static readonly string[] Pool =
    [
        "Viper", "Raven", "Kobra", "Nika", "Titan", "Luka", "Falcon", "Atlas", "Orion", "Vega", "Lynx", "Bison", "Comet",
        "Drago", "Ember", "Flint", "Ghost", "Hawk", "Iris", "Jet", "Kestrel", "Lancer", "Mamba", "Nova", "Onyx", "Pike",
        "Quill", "Rogue", "Saber", "Talon", "Ursa", "Vandal", "Wolf", "Zephyr", "Gia", "Sandro", "Dato", "Tamar", "Levan", "Irakli",
    ];

    /// <summary><paramref name="prefix"/> + a pool name nobody in <paramref name="taken"/> wears (numbered once the pool runs out).</summary>
    public static string Pick(string prefix, IReadOnlySet<string> taken, Random rng)
    {
        var start = rng.Next(Pool.Length);
        for (var round = 1; ; round++)
            for (var i = 0; i < Pool.Length; i++)
            {
                var name = prefix + Pool[(start + i) % Pool.Length] + (round > 1 ? round.ToString(System.Globalization.CultureInfo.InvariantCulture) : "");
                if (!taken.Contains(name)) return name;
            }
    }
}

/// <summary>
/// A bot's rank (owner decision of 2026-10-01: the battles are open to every rank, and bot ranks follow the humans inside):
/// the median rank of the humans ±3; with nobody inside, the idle band (<c>Bots:IdleRankMin..IdleRankMax</c>); always inside
/// the battle's own range.
/// </summary>
public static class BotRankPolicy
{
    public const int Spread = 3;

    public static int Choose(IReadOnlyList<int> humanRanks, int battleMinRank, int battleMaxRank, int idleMin, int idleMax, Random rng)
    {
        var (low, high) = Band(humanRanks, battleMinRank, battleMaxRank, idleMin, idleMax);
        return rng.Next(low, high + 1);
    }

    /// <summary>The ranks a bot may have now (inclusive): the humans' median ±<see cref="Spread"/>, else the idle band; inside the battle's range.</summary>
    public static (int Low, int High) Band(IReadOnlyList<int> humanRanks, int battleMinRank, int battleMaxRank, int idleMin, int idleMax)
    {
        int low, high;
        if (humanRanks.Count > 0)
        {
            var sorted = humanRanks.Order().ToArray();
            var median = sorted[sorted.Length / 2];
            (low, high) = (median - Spread, median + Spread);
        }
        else (low, high) = (Math.Min(idleMin, idleMax), Math.Max(idleMin, idleMax));
        var min = Math.Clamp(battleMinRank, 1, Progression.RankCount);
        var max = Math.Clamp(battleMaxRank, min, Progression.RankCount);
        low = Math.Clamp(low, min, max);
        return (low, Math.Clamp(high, low, max));
    }
}

/// <summary>A bot's loadout and the health its hull modification gives it.</summary>
public sealed record BotLoadoutChoice(string TurretId, int TurretModification, string HullId, int HullModification,
    string PaintId, double MaxHealth);

/// <summary>
/// A bot's loadout (owner decision of 2026-10-01): a random turret and hull its rank may buy, each at the highest
/// modification the rank allows, and a paint the rank allows that nobody else in the battle wears. Every number is the
/// garage catalog's own; a paint the garage never sells (<c>Purchasable</c> false) is never handed out.
/// </summary>
public static class BotLoadoutPolicy
{
    public static BotLoadoutChoice Choose(GarageCatalog catalog, int rank, IReadOnlyCollection<string> usedPaints,
        IReadOnlyList<string>? turretPool, Random rng)
    {
        var turrets = Allowed(catalog, GarageCategories.Turret, rank, turretPool);
        var hulls = Allowed(catalog, GarageCategories.Hull, rank, null);
        var turret = turrets.Length > 0 ? turrets[rng.Next(turrets.Length)] : catalog.TryGet("smoky", out var smoky) ? smoky : throw new InvalidOperationException("no turret");
        var hull = hulls.Length > 0 ? hulls[rng.Next(hulls.Length)] : catalog.TryGet("hunter", out var hunter) ? hunter : throw new InvalidOperationException("no hull");
        var hullModification = HighestModification(hull, rank);
        var paints = Allowed(catalog, GarageCategories.Paint, rank, null).Where(p => p.Purchasable).ToArray();
        var fresh = paints.Where(p => !usedPaints.Contains(p.Id)).ToArray();
        var pool = fresh.Length > 0 ? fresh : paints;
        var paint = pool.Length > 0 ? pool[rng.Next(pool.Length)].Id : "green";
        return new BotLoadoutChoice(turret.Id, HighestModification(turret, rank), hull.Id, hullModification, paint,
            hull.Modifications[hullModification].Stats["armor"]);
    }

    /// <summary>
    /// A turret for a bot's next life when its gun fits the enemies it has seen badly (bot plan phase 16; a player in the
    /// garage counters what they face): mostly long-range guns against a melee or short one → a medium or long gun; mostly
    /// close fighters against a long one → a short or medium gun. Rank-legal, at the highest modification the rank allows,
    /// from the server's turret list; null when the gun fits, the bot has seen fewer than <see cref="MinSightings"/>
    /// enemies, or nothing better is allowed. ASSUMPTION (AI tuning): the share and the count.
    /// </summary>
    public static (string TurretId, int Modification)? Reconsider(GarageCatalog catalog, BotKnowledge knowledge, int rank,
        string currentTurret, IReadOnlyCollection<string> seenEnemyTurrets, IReadOnlyList<string>? turretPool, Random rng)
    {
        if (seenEnemyTurrets.Count < MinSightings) return null;
        var seen = seenEnemyTurrets.Select(t => knowledge.Turret(t, 0).Range).ToArray();
        var longShare = seen.Count(c => c == BotRangeClass.Long) / (double)seen.Length;
        var closeShare = seen.Count(c => c is BotRangeClass.Melee or BotRangeClass.Short) / (double)seen.Length;
        var mine = knowledge.Turret(currentTurret, 0).Range;
        BotRangeClass[] wanted = longShare >= LopsidedShare && mine is BotRangeClass.Melee or BotRangeClass.Short
            ? [BotRangeClass.Medium, BotRangeClass.Long]
            : closeShare >= LopsidedShare && mine == BotRangeClass.Long ? [BotRangeClass.Short, BotRangeClass.Medium] : [];
        if (wanted.Length == 0) return null;
        var choices = Allowed(catalog, GarageCategories.Turret, rank, turretPool)
            .Where(t => t.Id != currentTurret && wanted.Contains(knowledge.Turret(t.Id, 0).Range)).ToArray();
        if (choices.Length == 0) return null;
        var pick = choices[rng.Next(choices.Length)];
        return (pick.Id, HighestModification(pick, rank));
    }

    private const int MinSightings = 3;
    private const double LopsidedShare = .6;

    /// <summary>The highest modification of <paramref name="item"/> whose rank <paramref name="rank"/> has reached.</summary>
    public static int HighestModification(GarageCatalogItem item, int rank)
    {
        var level = 0;
        for (var next = 1; next <= item.MaxLevel; next++)
            if (Progression.RankIndex(item.MinRankId(next)) <= rank) level = next;
        return level;
    }

    /// <summary>
    /// What a bot may take at <paramref name="rank"/>. With no explicit pool a bot draws from the turrets the worker can fly
    /// (<see cref="BotOptions.AllTurrets"/>): the striker (docs/STRIKER_SPEC.md section 7) is a human weapon until the worker
    /// learns its laser and salvo, so the catalog's twelfth turret is not "every turret of the game" for a bot.
    /// </summary>
    private static GarageCatalogItem[] Allowed(GarageCatalog catalog, string category, int rank, IReadOnlyList<string>? only)
        => catalog.ByCategory(category)
            .Where(item => Progression.RankIndex(item.MinRankId(0)) <= rank
                && (only is null
                    ? category != GarageCategories.Turret || BotOptions.AllTurrets.Contains(item.Id)
                    : only.Contains(item.Id)))
            .ToArray();
}

/// <summary>
/// A bot's skill from its rank (owner decision of 2026-10-01: difficulty scales with rank, one server-wide cap or boost):
/// the existing presets easy, normal, hard and the expert tuning, spread evenly from rank 1 to the top rank and blended
/// between them; <c>Bots:SkillScale</c> multiplies the position on that curve (below 1 caps, above 1 boosts).
/// </summary>
public static class BotRankProfile
{
    public static BotSkill SkillFor(int rank, double skillScale, BotTuning expert)
    {
        BotSkill[] anchors = [BotSkill.Find("easy")!, BotSkill.Find("normal")!, BotSkill.Find("hard")!, expert.Skill()];
        var level = Math.Clamp((rank - 1) / (double)(Progression.RankCount - 1) * Math.Max(0, skillScale), 0, 1) * (anchors.Length - 1);
        var lower = (int)Math.Floor(level);
        if (lower >= anchors.Length - 1) return anchors[^1];
        var t = level - lower;
        var (a, b) = (anchors[lower], anchors[lower + 1]);
        return t == 0 ? a : new BotSkill(
            a.ReactionSeconds + (b.ReactionSeconds - a.ReactionSeconds) * t,
            a.AimErrorRadians + (b.AimErrorRadians - a.AimErrorRadians) * t,
            a.MemorySeconds + (b.MemorySeconds - a.MemorySeconds) * t);
    }
}

/// <summary>
/// The roster's ping (<see cref="IPingSource"/>): a player's measured one, and for a bot a believable one — a steady base
/// of 45 to 100 ms from its id, drifting by up to ±5 ms every 20 s (so 40 to 105 ms) — so the scoreboard shows no gap.
/// ASSUMPTION: these numbers are chosen, not measured (no source gives a bot a ping); owner decision of 2026-10-01 asks
/// only that bots look like players apart from their marked name.
/// </summary>
public sealed class BotAwarePingSource(IPingSource players, TimeProvider time) : IPingSource
{
    public int? TryGetPingMs(string playerId)
    {
        if (!BotRuntime.IsBotId(playerId)) return players.TryGetPingMs(playerId);
        var hash = (uint)StringComparer.Ordinal.GetHashCode(playerId);
        var drift = (int)((hash >> 8) + (uint)(time.GetUtcNow().ToUnixTimeSeconds() / 20)) % 11 - 5;
        return 45 + (int)(hash % 56) + drift;
    }
}
