// Generated from the user's tlvk-reload-resources-main configs; see client/game/assets/shot_effects_2019/PROVENANCE.json.
#nullable enable
using Arena.Contracts.Garage;
namespace Arena.Server.Garage;
public sealed record GarageShotEffect(string Id, string TurretId, string Variant, LocalizedTextDto Name);
public static class ShotEffectCatalog
{
    public static IReadOnlyList<GarageShotEffect> All { get; } =
    [
        new("shot_firebird_crimson", "firebird", "crimson", new("Crimson", "Багровый")),
        new("shot_firebird_magma", "firebird", "magma", new("Magma", "Магма")),
        new("shot_firebird_black", "firebird", "black", new("Black", "Чёрный")),
        new("shot_firebird_pink", "firebird", "pink", new("Pink", "Розовый")),
        new("shot_twins_sky", "twins", "sky", new("Sky", "Небесный")),
        new("shot_twins_gold", "twins", "gold", new("Gold", "Золотой")),
        new("shot_twins_darkmoon", "twins", "darkmoon", new("Dark moon", "Тёмная луна")),
        new("shot_twins_violet", "twins", "violet", new("Violet", "Лиловый")),
        new("shot_twins_coral", "twins", "coral", new("Coral reef", "Коралловый риф")),
        new("shot_railgun_gold", "railgun", "gold", new("Gold", "Золотой")),
        new("shot_railgun_blue", "railgun", "blue", new("Blue", "Синий")),
        new("shot_railgun_green", "railgun", "green", new("Green", "Зелёный")),
        new("shot_railgun_blood", "railgun", "blood", new("Blood", "Кровавый")),
        new("shot_railgun_snow", "railgun", "snow", new("Snow", "Снег")),
        new("shot_railgun_violet", "railgun", "violet", new("Violet", "Лиловый")),
        new("shot_railgun_darkness", "railgun", "darkness", new("Darkness", "Тьма")),
        new("shot_isida_heal", "isida", "heal", new("Heal", "Лечение")),
        new("shot_isida_sun", "isida", "sun", new("Sun", "Солнечный")),
        new("shot_isida_fire", "isida", "fire", new("Fire", "Пламя")),
        new("shot_hammer_aqua", "hammer", "aqua", new("Aqua", "Аква")),
        new("shot_hammer_magma", "hammer", "magma", new("Magma", "Магма")),
        new("shot_hammer_void", "hammer", "void", new("Void", "Пустота")),
        new("shot_hammer_toxic", "hammer", "toxic", new("Toxic", "Ядовитый")),
        new("shot_hammer_eclipse", "hammer", "eclipse", new("Eclipse", "Затмение")),
        new("shot_hammer_blue", "hammer", "blue", new("Blue", "Синий")),
        new("shot_hammer_blood", "hammer", "blood", new("Blood", "Кровавый")),
        new("shot_freeze_darkmoon", "freeze", "darkmoon", new("Dark moon", "Тёмная луна")),
        new("shot_freeze_toxic", "freeze", "toxic", new("Toxic", "Ядовитый")),
        new("shot_freeze_cold", "freeze", "cold", new("Cold", "Мороз")),
        new("shot_freeze_snow", "freeze", "snow", new("Snow", "Снег")),
        new("shot_ricochet_gold", "ricochet", "gold", new("Gold", "Золотой")),
        new("shot_ricochet_smoke", "ricochet", "smoke", new("Smoke", "Дымчатый")),
        new("shot_ricochet_crimson", "ricochet", "crimson", new("Crimson", "Багровый")),
        new("shot_ricochet_magma", "ricochet", "magma", new("Magma", "Магма")),
        new("shot_ricochet_toxic", "ricochet", "toxic", new("Toxic", "Ядовитый")),
        new("shot_ricochet_violet", "ricochet", "violet", new("Violet", "Лиловый")),
        new("shot_ricochet_aqua", "ricochet", "aqua", new("Aqua", "Аква")),
        new("shot_shaft_eclipse", "shaft", "eclipse", new("Eclipse", "Затмение")),
        new("shot_shaft_noon", "shaft", "noon", new("Noon", "Зенит")),
        new("shot_shaft_green", "shaft", "green", new("Green", "Зелёный")),
        new("shot_shaft_aqua", "shaft", "aqua", new("Aqua", "Аква")),
        new("shot_shaft_blue", "shaft", "blue", new("Blue", "Синий")),
        new("shot_shaft_blood", "shaft", "blood", new("Blood", "Кровавый")),
        new("shot_shaft_violet", "shaft", "violet", new("Violet", "Лиловый")),
        new("shot_shaft_void", "shaft", "void", new("Void", "Пустота")),
        new("shot_shaft_magma", "shaft", "magma", new("Magma", "Магма")),
        new("shot_striker_toxic", "striker", "toxic", new("Toxic", "Ядовитый")),
        new("shot_striker_crimson", "striker", "crimson", new("Crimson", "Багровый")),
        new("shot_striker_blue", "striker", "blue", new("Blue", "Синий")),
        new("shot_striker_violet", "striker", "violet", new("Violet", "Лиловый")),
    ];
    public static GarageShotEffect? Find(string? id) => All.FirstOrDefault(effect => effect.Id == id);
}
