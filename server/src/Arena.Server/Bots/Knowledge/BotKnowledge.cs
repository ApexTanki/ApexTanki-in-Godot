using System.Collections.Immutable;
using System.Text.Json;
using Arena.Server.Garage;

namespace Arena.Server.Bots;

/// <summary>
/// What the bots know about every turret and hull (bot plan phase 9): the qualitative roles of bot_knowledge.json merged with
/// the garage catalog's numbers, one model per item and modification. The file must name exactly the catalog's turrets and
/// hulls — a catalog change without a role is refused here, not guessed — and carries no number of its own.
/// </summary>
public sealed class BotKnowledge
{
    private const string ResourceName = "Arena.Server.Bots.Knowledge.bot_knowledge.json";
    private const string FallbackTurret = "smoky";
    private const string FallbackHull = "hunter";

    private readonly ImmutableDictionary<string, ImmutableArray<BotWeaponModel>> _turrets;
    private readonly ImmutableDictionary<string, ImmutableArray<BotHullModel>> _hulls;

    private BotKnowledge(ImmutableDictionary<string, ImmutableArray<BotWeaponModel>> turrets,
        ImmutableDictionary<string, ImmutableArray<BotHullModel>> hulls)
    {
        _turrets = turrets;
        _hulls = hulls;
    }

    public IReadOnlyCollection<string> TurretIds => _turrets.Keys.ToArray();
    public IReadOnlyCollection<string> HullIds => _hulls.Keys.ToArray();

    /// <summary>The turret <paramref name="turretId"/> at <paramref name="modification"/> (clamped); smoky for an unknown id.</summary>
    public BotWeaponModel Turret(string? turretId, int modification)
    {
        var levels = turretId is not null && _turrets.TryGetValue(turretId, out var known) ? known : _turrets[FallbackTurret];
        return levels[Math.Clamp(modification, 0, levels.Length - 1)];
    }

    /// <summary>The hull <paramref name="hullId"/> at <paramref name="modification"/> (clamped); hunter for an unknown id.</summary>
    public BotHullModel Hull(string? hullId, int modification)
    {
        var levels = hullId is not null && _hulls.TryGetValue(hullId, out var known) ? known : _hulls[FallbackHull];
        return levels[Math.Clamp(modification, 0, levels.Length - 1)];
    }

    /// <summary>The knowledge file as shipped (an embedded resource).</summary>
    public static string ReadFile()
    {
        using var stream = typeof(BotKnowledge).Assembly.GetManifestResourceStream(ResourceName)
            ?? throw new InvalidOperationException($"Embedded resource {ResourceName} is missing.");
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }

    /// <summary>
    /// Reads the file and merges the <paramref name="catalog"/>'s numbers in. Throws when the file and the catalog do not name
    /// the same turrets and hulls, or a role is not one of the known words.
    /// </summary>
    public static BotKnowledge Load(GarageCatalog catalog)
    {
        ArgumentNullException.ThrowIfNull(catalog);
        using var document = JsonDocument.Parse(ReadFile());
        var root = document.RootElement;
        var turretRoles = root.GetProperty("turrets");
        var hullRoles = root.GetProperty("hulls");
        RequireSameIds(catalog, GarageCategories.Turret, turretRoles);
        RequireSameIds(catalog, GarageCategories.Hull, hullRoles);

        var turrets = ImmutableDictionary.CreateBuilder<string, ImmutableArray<BotWeaponModel>>(StringComparer.Ordinal);
        foreach (var item in catalog.ByCategory(GarageCategories.Turret))
        {
            var role = turretRoles.GetProperty(item.Id);
            var range = Parse<BotRangeClass>(role, "range");
            var delivery = Parse<BotDelivery>(role, "delivery");
            var rhythm = Parse<BotRhythm>(role, "rhythm");
            var traits = role.GetProperty("traits").EnumerateArray().Select(t => t.GetString()!).ToImmutableArray();
            turrets[item.Id] = item.Modifications.Select(m => new BotWeaponModel(item.Id, m.Level, range, delivery, rhythm, traits,
                m.Stats["damageMin"], m.Stats["damageMax"], m.Stats["reloadSeconds"],
                m.Stats["turnSpeed"] * Math.PI / 180, m.Stats["turnAcceleration"] * Math.PI / 180)).ToImmutableArray();
        }

        var hulls = ImmutableDictionary.CreateBuilder<string, ImmutableArray<BotHullModel>>(StringComparer.Ordinal);
        foreach (var item in catalog.ByCategory(GarageCategories.Hull))
        {
            var weight = Parse<BotHullWeight>(hullRoles.GetProperty(item.Id), "weight");
            hulls[item.Id] = item.Modifications.Select(m => new BotHullModel(item.Id, m.Level, weight, m.Stats["armor"], m.Stats["speed"]))
                .ToImmutableArray();
        }

        return new BotKnowledge(turrets.ToImmutable(), hulls.ToImmutable());
    }

    private static void RequireSameIds(GarageCatalog catalog, string category, JsonElement roles)
    {
        var expected = catalog.ByCategory(category).Select(i => i.Id).Order(StringComparer.Ordinal).ToArray();
        var named = roles.EnumerateObject().Select(p => p.Name).Order(StringComparer.Ordinal).ToArray();
        if (!expected.SequenceEqual(named, StringComparer.Ordinal))
            throw new InvalidOperationException($"bot_knowledge.json names {category}s [{string.Join(", ", named)}], the catalog has [{string.Join(", ", expected)}].");
    }

    /// <summary>A role word: "charged_beam" is <see cref="BotDelivery.ChargedBeam"/>, and so on.</summary>
    private static T Parse<T>(JsonElement role, string key) where T : struct, Enum
    {
        var word = role.GetProperty(key).GetString() ?? "";
        return Enum.TryParse<T>(word.Replace("_", "", StringComparison.Ordinal), ignoreCase: true, out var value)
            ? value
            : throw new InvalidOperationException($"bot_knowledge.json: \"{word}\" is not a {typeof(T).Name}.");
    }
}
