using System.Collections.Immutable;
using System.Collections.ObjectModel;
using Arena.Contracts.Garage;
using Arena.Server.Players;

namespace Arena.Server.Garage;

/// <summary>
/// The protection modules of Tanki Online's 2018 garage (owner request of 2026-10-25;
/// protection modules design notes; tankionline.fandom.com/wiki/Protection_Modules "2018 system"):
/// thirteen single-source modules, one per turret plus Spider against mines (Griffin, the Magnum module, is left out: the game has
/// no Magnum). Each has five modifications on the game's M4 ladder; the server takes
/// <c>damage × max(1 − protection/100, 0.2)</c> off a hit from the covered source (<c>CombatEffects.Multiplied</c>).
/// <para>
/// Protection 10 / 15 / 25 / 35 % is the wiki's M0..M3; M4 is 50 %, the 2018 M3 fully micro-upgraded (the game has no
/// micro-upgrades, so M4 stands for them as it does for turrets). Prices 5 000 / 30 500 / 100 000 / 250 000 are the wiki's; M4 is
/// M3 × 1.871383, the turret M4 factor of server/tools/progression/m4_progression.json, rounded to 100 like derive_m4.js.
/// </para>
/// <para>
/// Ranks follow the turret ladder of derive_m4.js <c>ladderOf</c>: M0 sergeant (the wiki's, every module); M1 the wiki's rank,
/// its 1-based index <c>t</c>; M2 the earlier of the wiki's M2 and <c>t + 6</c>; M3 <c>t + 12</c>; M4 <c>t + 17</c>.
/// </para>
/// <para>
/// Ids are <c>module_&lt;animal&gt;</c>: "eagle" is a retired folder paint the startup migration strips from every garage.
/// </para>
/// </summary>
public sealed partial class GarageCatalog
{
    /// <summary>Protection per modification, per cent.</summary>
    public static ImmutableArray<double> ResistancePercents => ResistanceTable.Percents;

    /// <summary>Crystal price per modification.</summary>
    public static ImmutableArray<int> ResistancePrices => ResistanceTable.Prices;

    /// <summary>The damage source of mines, as combat names it (<c>MineService.KillTurretId</c>).</summary>
    public const string MineSourceId = "mine";

    /// <summary>
    /// One module: its id, the source it covers (a turret id, or <see cref="MineSourceId"/>), the RSC garage property the
    /// modification table shows (the client SWF's <c>*_RESISTANCE</c> keys), the wiki's M1 and M2 ranks, and its texts.
    /// </summary>
    private sealed record ResistanceRow(
        string Id, string Source, string Property, string WikiM1, string WikiM2,
        string NameEn, string NameRu, string WeaponEn, string WeaponRu);

    /// <summary>
    /// The module tables in a nested class of their own: <see cref="DefaultItems"/> is built while <see cref="GarageCatalog"/>'s
    /// static fields initialise, and the order of static fields across partial files is not defined, so these must not be
    /// fields of the outer class. A nested class initialises on first use.
    /// </summary>
    private static class ResistanceTable
    {
        public static readonly ImmutableArray<double> Percents = [10, 15, 25, 35, 50];

        public static readonly ImmutableArray<int> Prices = [5_000, 30_500, 100_000, 250_000, 467_800];

        public static readonly ResistanceRow[] Rows = BuildRows();

        public static readonly ImmutableDictionary<string, string> Sources =
            Rows.ToImmutableDictionary(r => r.Id, r => r.Source, StringComparer.Ordinal);
    }

    // The 2018 wiki's table order.
    private static ResistanceRow[] BuildRows() =>
    [
        new("module_fox", "firebird", "FIREBIRD_RESISTANCE", "master_sergeant", "major", "Fox", "Лиса", "Firebird", "Огнемёта"),
        new("module_badger", "freeze", "FREEZE_RESISTANCE", "warrant_officer_1", "warrant_officer_5", "Badger", "Барсук", "Freeze", "Фриза"),
        new("module_ocelot", "isida", "ISIS_RESISTANCE", "sergeant_major", "third_lieutenant", "Ocelot", "Оцелот", "Isida", "Изиды"),
        new("module_wolf", "hammer", "SHOTGUN_RESISTANCE", "warrant_officer_2", "captain", "Wolf", "Волк", "Hammer", "Молота"),
        new("module_panther", "twins", "TWINS_RESISTANCE", "warrant_officer_4", "lieutenant_colonel", "Panther", "Пантера", "Twins", "Твинса"),
        new("module_lion", "ricochet", "RICOCHET_RESISTANCE", "warrant_officer_1", "first_lieutenant", "Lion", "Лев", "Ricochet", "Рикошета"),
        new("module_dolphin", "smoky", "SMOKY_RESISTANCE", "first_sergeant", "colonel", "Dolphin", "Дельфин", "Smoky", "Смоки"),
        new("module_orka", "striker", "ROCKET_LAUNCHER_RESISTANCE", "warrant_officer_3", "major", "Orka", "Косатка", "Striker", "Страйкера"),
        new("module_shark", "vulcan", "MACHINE_GUN_RESISTANCE", "warrant_officer_2", "second_lieutenant", "Shark", "Акула", "Vulcan", "Вулкана"),
        new("module_grizzly", "thunder", "THUNDER_RESISTANCE", "warrant_officer_4", "captain", "Grizzly", "Гризли", "Thunder", "Грома"),
        new("module_falcon", "railgun", "RAILGUN_RESISTANCE", "warrant_officer_3", "first_lieutenant", "Falcon", "Сокол", "Railgun", "Рельсы"),
        new("module_eagle", "shaft", "SHAFT_RESISTANCE", "sergeant_major", "major", "Eagle", "Орёл", "Shaft", "Шафта"),
        new("module_spider", MineSourceId, "MINE_RESISTANCE", "warrant_officer_3", "major", "Spider", "Паук", "mines", "мин"),
    ];

    /// <summary>The damage source a module covers (a turret id or <see cref="MineSourceId"/>), or null for anything else.</summary>
    public static string? SourceOfResistance(string? itemId)
        => itemId is not null && ResistanceTable.Sources.TryGetValue(itemId, out var source) ? source : null;

    /// <summary>The rank gates of a module's five modifications (the turret ladder, see the class summary).</summary>
    internal static string[] ResistanceRanks(string wikiM1, string wikiM2)
    {
        var t = Progression.RankIndex(wikiM1);
        var m2 = Math.Min(Progression.RankIndex(wikiM2), t + 6);
        return ["sergeant", wikiM1, RankAt(m2), RankAt(t + 12), RankAt(t + 17)];

        static string RankAt(int oneBased) => Progression.RankIds[Math.Clamp(oneBased, 1, Progression.RankIds.Count) - 1];
    }

    private static IEnumerable<GarageCatalogItem> ResistanceItems()
    {
        foreach (var row in ResistanceTable.Rows)
        {
            var ranks = ResistanceRanks(row.WikiM1, row.WikiM2);
            var modifications = ImmutableArray.CreateBuilder<GarageModification>(ResistancePercents.Length);
            for (var level = 0; level < ResistancePercents.Length; level++)
            {
                var percent = ResistancePercents[level];
                modifications.Add(new GarageModification(
                    level,
                    ResistancePrices[level],
                    ranks[level],
                    new ReadOnlyDictionary<string, double>(new Dictionary<string, double>(1, StringComparer.Ordinal) { ["resistance"] = percent }),
                    Properties: [new GaragePropertyDto(row.Property, percent)]));
            }

            yield return new GarageCatalogItem(
                row.Id,
                GarageCategories.Resistance,
                new LocalizedTextDto(row.NameEn, row.NameRu),
                new LocalizedTextDto(
                    $"Protection module against {row.WeaponEn}. Takes part of the damage off every hit from {row.WeaponEn}. Fits one of the three protection slots.",
                    $"Модуль защиты от {row.WeaponRu}. Снижает урон от каждого попадания {row.WeaponRu}. Занимает один из трёх слотов защиты."),
                modifications.MoveToImmutable(),
                null);
        }
    }
}
