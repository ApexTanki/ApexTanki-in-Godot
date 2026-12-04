using Arena.Contracts.Battles;
using Arena.Contracts.Garage;

namespace Arena.Contracts.Maps;

/// <summary>
/// MapInfo (PROTOCOL.md, BATTLE_SPEC.md §1.1). One entry per map XML file in <c>server/maps</c> (docs/MAP_XML.md: a map and a theme).
/// <see cref="Id"/> is <c>&lt;key&gt;_&lt;summer|winter|night|space|halloween&gt;</c> (<see cref="MapKey"/> without its <c>map_</c> prefix; a
/// key that already ends in its theme word, <c>madness_space</c>, keeps its id);
/// <see cref="Name"/> is the English name; <see cref="MapFile"/> is the map's XML relative to <c>maps</c>
/// (<c>Garadoki/map_garadoki.xml</c>) and <see cref="Preview"/> the picture beside it, relative to the same root
/// (<c>Garadoki/map_garadoki.jpg</c>; "" when there is none).
/// <see cref="MinRank"/> / <see cref="MaxRank"/> are rank indices (1..31). Since 2026-09-24 they are ENFORCED (owner
/// request of 2026-09-24: TankiVerse parity, BATTLE_SPEC.md §8): a battle's rank range must lie inside them, the create
/// form hides a map whose maximum is below the player's rank and locks one whose minimum is above it
/// (client-main/src/forms/battlelist/CreateBattleForm.as:131-154).
/// <see cref="NightOnly"/> is <c>&lt;map-settings night="always"&gt;</c> (docs/MAP_XML.md rule 7): every battle on the map is a
/// night battle, so the create form offers no look to pick.
/// </summary>
public sealed record MapInfoDto(
    string Id,
    string MapKey,
    string Theme,
    string Name,
    LocalizedTextDto Names,
    IReadOnlyList<BattleMode> Modes,
    int MaxPlayers,
    int MinRank,
    int MaxRank,
    string MapFile,
    string Preview,
    bool NightOnly = false);
