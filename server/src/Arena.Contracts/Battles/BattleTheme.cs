namespace Arena.Contracts.Battles;

/// <summary>
/// The theme a battle was created with (BATTLE_SPEC.md §1.4). Serialised as its upper-case name
/// ("SUMMER", "AUTUMN", "WINTER", "STORM"), which is exactly what the client's create-battle dialog sends.
/// </summary>
/// <remarks>
/// This is a property of the BATTLE, not of the map. It is distinct from <c>MapInfoDto.Theme</c>, which
/// says which map FILE a catalog entry loads and is never shown to the player: the client resolves the
/// chosen theme (and the night flag) to an entry — winter takes a map's winter variant, night takes its
/// night variant — and sends that entry's id as the mapId, plus the theme itself in this field. The
/// theme then decides the lighting, and the battle list prints it next to the map's name —
/// "Sandbox Autumn". <see cref="WINTER"/> exists only on a map's winter variant: the server creates a WINTER
/// request on any other entry as <see cref="SUMMER"/> (a map with no winter textures has no winter and no winter night).
/// <para>
/// <see cref="STORM"/> is a theme, not a weather effect: it darkens the map and thickens its fog and
/// that is all. The client has no rain and no snow system, by the owner's instruction, and a battle
/// asking for STORM must never be taken as a reason to add one. It is also the one theme that does not
/// allow night mode — see <c>BattleDto.Night</c>.
/// </para>
/// </remarks>
public enum BattleTheme
{
    SUMMER = 0,
    AUTUMN = 1,
    WINTER = 2,
    STORM = 3,
    HALLOWEEN = 4,
}
