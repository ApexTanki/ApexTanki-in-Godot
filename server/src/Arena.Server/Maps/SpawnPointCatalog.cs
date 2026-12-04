using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;

namespace Arena.Server.Maps;

/// <summary>
/// One spawn point of a map in Godot space: <paramref name="Position"/> in metres (the marker on the ground) and
/// <paramref name="Yaw"/>, the Tanki Z rotation in radians, which is a rotation about Godot +Y by the same angle
/// (client/game/scenes/battle/map/tanki_space.gd:31-35). <paramref name="Mode"/> (null or <see cref="BattleMode.DM"/>),
/// <paramref name="Team"/> (null, red or blue) and <paramref name="PointId"/> (the control point a spawn belongs to; the map XML
/// names none, so <see cref="MapRegistry"/> leaves it null) are the three tags of a point; a null tag means "any". A map XML's
/// <c>type="dm"</c> point is (DM, no team), a <c>red</c> or <c>blue</c> one (no mode, that team).
/// </summary>
public sealed record SpawnPoint(Vector3Dto Position, double Yaw, BattleMode? Mode = null, Team? Team = null, string? PointId = null);

/// <summary>All the spawn points of one map variant, in the order of the map XML's <c>&lt;spawn-points&gt;</c>.</summary>
public sealed record MapSpawnDefinition(string MapId, IReadOnlyList<SpawnPoint> Points);

/// <summary>
/// The spawn points the server picks from (docs/BATTLE_LIFECYCLE.md "Respawn"), read from the map XML files by
/// <see cref="MapRegistry"/>; never supplied by a player.
/// <para>
/// <see cref="Choose"/> is FlashTanki's <c>BattleTank.updateSpawnPosition</c>: the candidates are the points whose mode tag
/// is empty or the battle's mode AND whose team tag is empty or the player's team, and one of them is picked uniformly at
/// random. A map XML's points are DM-tagged (a deathmatch gets exactly those) or team-tagged and without a mode (a team
/// deathmatch, a capture-the-flag or a control-point battle gets the red or the blue ones). FlashTanki throws when no point
/// qualifies; the port picks any point of the map instead, so a map with a gap in its data still spawns the tank (a map whose
/// XML has no point for a mode does not offer that mode anyway: MapRegistry rule 6). No distance rule, no occupancy check and
/// no memory of the last point: the reference has none.
/// </para>
/// </summary>
public sealed class SpawnPointCatalog
{
    private readonly Dictionary<string, MapSpawnDefinition> _maps;

    /// <summary>The spawn points of the embedded map files (<see cref="MapRegistry.Embedded"/>).</summary>
    public SpawnPointCatalog() : this(MapRegistry.Embedded.Spawns) { }

    public SpawnPointCatalog(IEnumerable<MapSpawnDefinition> maps)
    {
        ArgumentNullException.ThrowIfNull(maps);
        _maps = new Dictionary<string, MapSpawnDefinition>(StringComparer.Ordinal);
        foreach (var map in maps)
        {
            if (map is null || string.IsNullOrWhiteSpace(map.MapId) || map.Points is null)
                throw new InvalidOperationException("Invalid spawn catalog entry.");
            // Every team and mode falls back to the whole list, so a map without a point could not spawn anybody.
            if (map.Points.Count == 0)
                throw new InvalidOperationException($"Spawn catalog entry {map.MapId} has no spawn point.");
            if (map.Points.Any(p => p is null || !Finite(p)))
                throw new InvalidOperationException($"Spawn catalog entry {map.MapId} has a non-finite spawn point.");
            if (!_maps.TryAdd(map.MapId, map))
                throw new InvalidOperationException($"Spawn catalog lists {map.MapId} twice.");
        }
    }

    /// <summary>The map ids the catalog has points for.</summary>
    public IReadOnlyCollection<string> MapIds => _maps.Keys;

    /// <summary>The points of <paramref name="mapId"/>, or null for a map the catalog does not know.</summary>
    public MapSpawnDefinition? Find(string? mapId)
        => mapId is not null && _maps.TryGetValue(mapId, out var map) ? map : null;

    /// <summary>
    /// The points a tank of <paramref name="team"/> (null = no team, a deathmatch) may spawn on in a battle of
    /// <paramref name="mode"/>: <c>point.mode == null || point.mode == mode</c> and
    /// <c>point.team == null || point.team == team</c>. Empty when nothing qualifies; <see cref="Choose"/> then falls back
    /// to every point of the map.
    /// </summary>
    public static IReadOnlyList<SpawnPoint> Candidates(MapSpawnDefinition map, BattleMode mode, Team? team)
    {
        ArgumentNullException.ThrowIfNull(map);
        return [.. map.Points.Where(p => (p.Mode is null || p.Mode == mode) && (p.Team is null || p.Team == team))];
    }

    /// <summary>
    /// <c>updateSpawnPosition()</c> for a tank of <paramref name="team"/> (null = no team, a deathmatch) in a battle of
    /// <paramref name="mode"/> on <paramref name="mapId"/>. Null only for a map the catalog does not know — the caller then
    /// sends no position and the client places the tank on a marker of its own map (an ASSUMPTION for maps without spawn
    /// data, which the embedded catalog has none of: <c>SpawnPointCatalogTests</c> pins that every catalog map is covered).
    /// </summary>
    public SpawnPoint? Choose(string? mapId, BattleMode mode, Team? team, Random random)
    {
        ArgumentNullException.ThrowIfNull(random);
        var map = Find(mapId);
        if (map is null) return null;
        var list = Candidates(map, mode, team);
        if (list.Count == 0) list = map.Points;
        return list[random.Next(list.Count)];
    }

    private static bool Finite(SpawnPoint point)
        => point.Position is { } p && double.IsFinite(p.X) && double.IsFinite(p.Y) && double.IsFinite(p.Z)
           && double.IsFinite(point.Yaw);
}
