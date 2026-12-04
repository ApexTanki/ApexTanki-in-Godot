using Arena.Contracts.Realtime;

namespace Arena.Server.Maps;

/// <summary>
/// A control point: <paramref name="Radius"/> is the reach in metres. The map XML names none, so <see cref="MapRegistry"/>
/// gives every point 10 m (<see cref="MapRegistry.ControlPointRadiusUnits"/>); a hand-built definition may differ.
/// </summary>
public sealed record ObjectivePointDefinition(string Id, Vector3Dto Position, double Radius = 10);

/// <summary>
/// The flag bases (null on a map whose XML has no <c>&lt;ctf-flags&gt;</c>, or no flag of that team: no capture the flag there)
/// and control points of one map, in Godot metres. <paramref name="KillHeight"/> is the map's lower death zone in metres
/// (MapRegistry rule 11: its own <c>lower-death-zone</c>, else 6 m under its lowest collision point, else −10 m; −1000 only for
/// a hand-built definition that names none). <paramref name="KillBoxList"/> is the map's in-map kill boxes
/// (<c>&lt;special-geometry&gt;</c> <c>&lt;special-box&gt;</c> with action <c>kill</c>, read as the client reads them); none when null.
/// </summary>
public sealed record ObjectiveMapDefinition(string MapId, Vector3Dto? RedBase, Vector3Dto? BlueBase,
    IReadOnlyList<ObjectivePointDefinition> Points, double KillHeight = -1000, IReadOnlyList<KillBoxDefinition>? KillBoxList = null)
{
    /// <summary>The in-map kill boxes in document order, Godot metres; empty when the map names none.</summary>
    public IReadOnlyList<KillBoxDefinition> KillBoxes => KillBoxList ?? [];

    /// <summary>True when <paramref name="position"/> lies in one of <see cref="KillBoxes"/> grown by <paramref name="margin"/> metres on every side.</summary>
    public bool InKillBox(Vector3Dto position, double margin)
    {
        foreach (var box in KillBoxes)
        {
            if (position.X >= box.Min.X - margin && position.X <= box.Max.X + margin
                && position.Y >= box.Min.Y - margin && position.Y <= box.Max.Y + margin
                && position.Z >= box.Min.Z - margin && position.Z <= box.Max.Z + margin)
            {
                return true;
            }
        }

        return false;
    }
}

/// <summary>An axis-aligned in-map kill box, Godot metres (Y up), <paramref name="Min"/> below <paramref name="Max"/> on every axis.</summary>
public sealed record KillBoxDefinition(Vector3Dto Min, Vector3Dto Max);

/// <summary>Trusted map geometry, read from the same map XML the client builds the map from by <see cref="MapRegistry"/>. Never supplied by a player.</summary>
public sealed class ObjectiveMapCatalog
{
    private readonly Dictionary<string, ObjectiveMapDefinition> _maps;
    public ObjectiveMapCatalog() : this(MapRegistry.Embedded.Objectives) { }
    public ObjectiveMapCatalog(IEnumerable<ObjectiveMapDefinition> maps)
    {
        _maps = maps.ToDictionary(m => m.MapId, StringComparer.Ordinal);
        foreach (var map in _maps.Values)
        {
            if (!double.IsFinite(map.KillHeight) || map.Points.Select(p => p.Id).Distinct().Count() != map.Points.Count
                || map.Points.Any(p => string.IsNullOrWhiteSpace(p.Id) || !Finite(p.Position) || p.Radius <= 0 || !double.IsFinite(p.Radius))
                || (map.RedBase is { } r && !Finite(r)) || (map.BlueBase is { } b && !Finite(b))
                || map.KillBoxes.Any(k => !Finite(k.Min) || !Finite(k.Max) || k.Max.X <= k.Min.X || k.Max.Y <= k.Min.Y || k.Max.Z <= k.Min.Z))
                throw new InvalidOperationException($"Invalid objective geometry for {map.MapId}.");
        }
    }
    public ObjectiveMapDefinition? Find(string mapId) => _maps.GetValueOrDefault(mapId);
    private static bool Finite(Vector3Dto p) => double.IsFinite(p.X) && double.IsFinite(p.Y) && double.IsFinite(p.Z);
}
