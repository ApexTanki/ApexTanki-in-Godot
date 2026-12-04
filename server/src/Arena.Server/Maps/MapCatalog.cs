using System.Collections.Immutable;
using Arena.Contracts.Battles;
using Arena.Contracts.Maps;

namespace Arena.Server.Maps;

/// <summary>
/// Map catalog (BATTLE_SPEC.md §1). The default catalog is one entry per map XML file in <c>server/maps</c>, as
/// <see cref="MapRegistry"/> derives it (docs/MAP_XML.md; the files are compiled into the assembly as embedded resources).
/// Loading fails fast (exception) when the data is invalid: ids must be unique, maxPlayers even
/// and at least 2, every map needs at least one mode (defined and distinct), a mapKey, a known theme, a mapFile, both
/// names and non-null preview fields ("" when a preview is missing).
/// <para>
/// An empty list is legal for an explicitly built catalog (<c>new MapCatalog([])</c>): <c>/api/maps</c> then answers with an
/// empty array, <c>TryGet</c> misses every id so <c>battle.create</c> answers <c>MapNotFound</c>, and the client's
/// CreateBattleDialog takes its own "no maps" branch.
/// </para>
/// </summary>
public sealed class MapCatalog
{
    /// <summary>The map themes of BATTLE_SPEC.md §1.1 (ordinal, upper case).</summary>
    private static readonly ImmutableHashSet<string> Themes =
        ImmutableHashSet.Create(StringComparer.Ordinal, "SUMMER", "WINTER", "SUMMER_NIGHT", "SPACE", "HALLOWEEN");

    private readonly ImmutableArray<MapInfoDto> _maps;
    private readonly ImmutableDictionary<string, MapInfoDto> _byId;

    /// <summary>The catalog of the embedded map files (<see cref="MapRegistry.Embedded"/>).</summary>
    public MapCatalog() : this(MapRegistry.Embedded.Maps)
    {
    }

    /// <summary>Custom catalog (tests). The same validation as for the embedded catalog applies.</summary>
    public MapCatalog(IEnumerable<MapInfoDto> maps)
    {
        ArgumentNullException.ThrowIfNull(maps);
        _maps = [.. maps];
        Validate(_maps);
        _byId = _maps.ToImmutableDictionary(m => m.Id, m => m, StringComparer.Ordinal);
    }

    public ImmutableArray<MapInfoDto> All => _maps;

    /// <summary>
    /// A map whose only variants are winter ones (no summer file ships for it: every file of its key has the WINTER theme).
    /// Every look of such a map is a winter look: a summer, autumn, storm or plain-night battle over its snow would stand
    /// under the wrong sky (owner request of 2026-10-14: every map's skybox matches its theme).
    /// </summary>
    public bool IsWinterOnly(MapInfoDto map)
    {
        ArgumentNullException.ThrowIfNull(map);
        if (!string.Equals(map.Theme, "WINTER", StringComparison.Ordinal))
        {
            return false;
        }

        foreach (var other in _maps)
        {
            if (string.Equals(other.MapKey, map.MapKey, StringComparison.Ordinal)
                && !string.Equals(other.Theme, "WINTER", StringComparison.Ordinal))
            {
                return false;
            }
        }

        return true;
    }

    public bool TryGet(string? mapId, out MapInfoDto map)
    {
        if (mapId is not null && _byId.TryGetValue(mapId, out var found))
        {
            map = found;
            return true;
        }

        map = null!;
        return false;
    }

    private static void Validate(ImmutableArray<MapInfoDto> maps)
    {
        var ids = new HashSet<string>(StringComparer.Ordinal);
        for (var i = 0; i < maps.Length; i++)
        {
            var map = maps[i] ?? throw new InvalidOperationException($"Map catalog entry {i} is null.");
            if (string.IsNullOrWhiteSpace(map.Id))
            {
                throw new InvalidOperationException($"Map catalog entry {i} has no id.");
            }

            if (!ids.Add(map.Id))
            {
                throw new InvalidOperationException($"Map catalog id '{map.Id}' is not unique.");
            }

            if (map.MaxPlayers < 2 || map.MaxPlayers % 2 != 0)
            {
                throw new InvalidOperationException($"Map '{map.Id}': maxPlayers {map.MaxPlayers} must be even and at least 2.");
            }

            if (map.Modes is null || map.Modes.Count == 0)
            {
                throw new InvalidOperationException($"Map '{map.Id}' has no battle mode.");
            }

            var modes = new HashSet<BattleMode>();
            foreach (var mode in map.Modes)
            {
                if (!Enum.IsDefined(mode))
                {
                    throw new InvalidOperationException($"Map '{map.Id}' has an undefined battle mode '{(int)mode}'.");
                }

                if (!modes.Add(mode))
                {
                    throw new InvalidOperationException($"Map '{map.Id}' lists the battle mode {mode} more than once.");
                }
            }

            if (map.Name is null || map.Names is null || map.Names.En is null || map.Names.Ru is null)
            {
                throw new InvalidOperationException($"Map '{map.Id}' has no name.");
            }

            if (string.IsNullOrWhiteSpace(map.MapKey))
            {
                throw new InvalidOperationException($"Map '{map.Id}' has no mapKey.");
            }

            if (map.Theme is null || !Themes.Contains(map.Theme))
            {
                throw new InvalidOperationException($"Map '{map.Id}' has an unknown theme '{map.Theme}'.");
            }

            if (string.IsNullOrWhiteSpace(map.MapFile))
            {
                throw new InvalidOperationException($"Map '{map.Id}' has no mapFile.");
            }

            if (map.Preview is null)
            {
                throw new InvalidOperationException($"Map '{map.Id}': preview must be present (\"\" when missing).");
            }
        }
    }
}
