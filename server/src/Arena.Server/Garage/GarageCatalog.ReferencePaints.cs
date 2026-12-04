using System.Collections.Immutable;
using Arena.Contracts.Garage;

namespace Arena.Server.Garage;

/// <summary>
/// The TankiVerse paints the container pool needs (owner request of 2026-09-24: TankiVerse parity, DECISIONS C2,
/// docs/GARAGE_SPEC.md §10). <c>server-main/container/Container.json</c> names 64 distinct paints. A paint is ported into the
/// garage only when its art already resolves through the client's own paint pipeline — <c>TankParts.get_colormap</c>, which
/// reads <c>[game] tanks/data_folder</c>/<c>colormaps.json</c> — so every one below is drawn from a real colormap file,
/// never from a colour:
/// <list type="bullet">
///   <item>31 pool ids are ids of that data as they stand (zeus, rock, red, …);</item>
///   <item>15 pool ids are the reference's Russian-transliterated ids of the same paints: the reference's own English
///   <c>name_en</c> (server-main/colormaps.json) is the data's id (nefrit "Jade" → <c>jade</c>, standstone "Sandstone" →
///   <c>sandstone</c>, …). The pairing was checked on the pictures themselves: every reference
///   <c>resourceserver-main/colormaps/&lt;id&gt;/image.jpg</c> has the same size as the data's file and matches it to within
///   re-encoding noise (16×16 mean absolute difference ≤ 10.3 of 255). <c>withlove</c> "In love" does NOT match (the data's
///   In-Love.jpg is a different colour variant, difference 46.9) and is left out;</item>
///   <item>4 of the 46 are the catalog's own paints (inferno, carbon, sandstone, emerald), which stay exactly as they were.</item>
/// </list>
/// The other 42 are listed here in the reference garage's own order (colormaps.json file order, which is the order
/// <c>GarageItemsLoader.java</c> indexes them in), with the reference's names, descriptions, <c>price_m0</c> and rank:
/// <c>rang_m0</c> is 1-based (<c>LobbyManager.java:1134</c> compares it with <c>getRang() + 1</c>), so rank id =
/// <c>RANKS.md</c> §1 index <c>rang_m0 − 1</c>. The 18 pool paints left out are skipped by the container's in-rarity reroll
/// (<see cref="Containers.ContainerCatalog"/>).
/// <para>
/// <c>paint.color</c> / <c>paint.accent</c>: the reference has no colour for a paint, only its colormap. The client uses the
/// colour solely as the fallback for a paint that has no colormap file, and all 42 have one, so both carry the original's
/// own fallback, <c>Tank3D.getDefaultColorMap()</c>'s 0.4 grey (client <c>TankParts.DEFAULT_PAINT_COLOR</c>) — ASSUMPTION
/// for a field the reference does not define.
/// </para>
/// </summary>
public sealed partial class GarageCatalog
{
    /// <summary>Tank3D.getDefaultColorMap()'s grey (0.4, 0.4, 0.4) as <c>#rrggbb</c>; see the class summary.</summary>
    private const string ReferencePaintFallbackColor = "#666666";

    private static ImmutableArray<GarageCatalogItem> ReferencePaints() =>
        [
            // colormaps.json:32 "red": price_m0 100, rang_m0 1
            ReferencePaint("red",
                "Red", "Красный",
                "The color of fury and courage has also native practicalness, hiding blood drops on armor plates.",
                "Красный цвет — воплощение ярости и отваги, обладает также природной практичностью, позволяя деликатно скрывать пятна вражеской крови, неизбежно появляющиеся на корпусе, как бы вы ни аккуратничали.",
                100, "recruit"),
            // colormaps.json:43 "blue": price_m0 100, rang_m0 1
            ReferencePaint("blue",
                "Blue", "Синий",
                "This scheme was left in a memory of canceled diving ''Sheatfish'' tank development. It was supposed to use small rivers to get close to the enemy unsighted.",
                "Эту расцветку оставили в официальном перечне, как память о провалившемся проекте разработки танка-амфибии «Сом». По задумке конструкторов, он должен был передвигаться по руслам неглубоких рек, и, благодаря синей расцветке, беспрепятственно проникать в глубокий вражеский тыл, оставаясь незамеченным.",
                100, "recruit"),
            // colormaps.json:54 "black": price_m0 100, rang_m0 1
            ReferencePaint("black",
                "Black", "Чёрный",
                "This color skin became non-official standard for subversive divisions, main goals of which is hidden enemy territory infiltration during dark nights. Army people named them ''black barrels of death'' covertly.",
                "Данная расцветка стала негласным стандартом для диверсионных танковых дивизий, основной задачей которых является скрытное проникновение на территорию врага в темное время суток. В армейских кругах танки из таких элитных дивизий за глаза с завистью называют «чёрные пятна смерти».",
                100, "recruit"),
            // colormaps.json:65 "white": price_m0 100, rang_m0 1
            ReferencePaint("white",
                "White", "Белый",
                "Special skin for winter operations in cold climate. Makes tanks almost invisible when snowing. Warm sheepskin coat and felt boot are induded it the package.",
                "Специальная разработка для проведения наземных операций в странах с холодным климатом. В заснеженной местности такая расцветка способна значительно снизить вероятность обнаружения. Ради увеличения объёмов продаж производитель включил в комплект поставки теплый тулуп и валенки.",
                100, "recruit"),
            // colormaps.json:76 "orange": price_m0 100, rang_m0 1
            ReferencePaint("orange",
                "Orange", "Оранж",
                "We didn't plan to include this color in the official list, since it didn't represent any practical value, probably, except for non-remarkable camouflage in desolate areas. But army experts proved that orange color positively influences the ''cannon fodder'' psyche.",
                "Данную расцветку не планировалось включать в официальный перечень, так как она не представляла особой практической ценности, кроме, быть может, посредственной маскировки в пустынной местности. Но армейские мозгоправы доказали, что оранжевый цвет положительно влияет на психологическое здоровье «пушечного мяса».",
                100, "recruit"),
            // colormaps.json:87 "flora": price_m0 500, rang_m0 2
            ReferencePaint("flora",
                "Flora", "Флора",
                "One of two skins developed specially for middle latitude climate zones. Very effective in woods and other mixed green areas.",
                "Одна из двух расцветок, специально разработанных для наземных операций в средних климатических широтах. Судя по отчетам независимой организации «Верный камуфляж», такая комбинация жёлтых, зелёных и коричневых пятен снижает вероятность обнаружения танка в «родной стихии».",
                500, "private"),
            // colormaps.json:109 "metallic": price_m0 1000, rang_m0 4
            ReferencePaint("metallic",
                "Metallic", "Металлик",
                "There's a wrong opinion on this scheme, people think that it was created in a lack paint. To be honest, this is a special covering, reflecting the light in a special manner. In a sunny weather it may cause false readings for same horning fire systems.",
                "Существует ошибочное мнение, что данной расцветкой пользуются в условиях дефицита лакокрасочных материалов. На самом деле — это специальное покрытие, особым образом отражающее свет. Бликовый шум, создаваемый таким покрытием, вносит помехи в работу некоторых систем наведения.",
                1_000, "corporal"),
            // colormaps.json:120 "forester": price_m0 500, rang_m0 3
            ReferencePaint("forester",
                "Forester", "Лесник",
                "One of two skins developed specially for middle latitude climate zones. Dramatically decreases tank visibility in green areas.",
                "Одна из двух расцветок, специально разработанных для наземных операций в средних климатических широтах. По результатам исследования независимой организации «Верный камуфляж», такая комбинация светло- и тёмно-зелёных пятен снижает вероятность обнаружения танка в кустах.",
                500, "gefreiter"),
            // colormaps.json:153 "lava": price_m0 1500, rang_m0 5
            ReferencePaint("lava",
                "Lava", "Лава",
                "An experimental skin, first seen during local conflicts with backward tribals. Psychologists say it can chock religious people and cause ''inferno fear'' by itself.",
                "Экспериментальный цвет, впервые опробованный во время локальных конфликтов в восточной Африке. По мнению армейских психологов, такая расцветка способна повергнуть в шок представителей некоторых радикальных религиозных организаций, вызвав у них панический страх перед инферно.",
                1_500, "master_corporal"),
            // colormaps.json:164 "marine": price_m0 500, rang_m0 2
            ReferencePaint("marine",
                "Marine", "Морпех",
                "Special coloring for battles near water.",
                "Это покрытие прекрасно держится на танке даже после продолжительного контакта с солёной водой. Хитрые танкисты покрывают танк этой краской изнутри, после чего используют его как большую бочку для засаливания огурцов на зиму.",
                500, "private"),
            // colormaps.json:175 "savanna": price_m0 129000, rang_m0 23
            ReferencePaint("savanna",
                "Savanna", "Саванна",
                "This camouflage may hide you between palm-trees.",
                "Этот камуфляж скроет вас среди пальм. Пляж тоже подойдёт, но, пожалуйста, не оставляйте гильзы от танковых снарядов на песке, это доставляет неудобства отдыхающим.",
                129_000, "brigadier"),
            // colormaps.json:186 "urban": price_m0 115000, rang_m0 22
            ReferencePaint("urban",
                "Urban", "Урбан",
                "Best coloring for urban battles.",
                "Лучшая краска для сражений в городе. Особенно хорошо работает в придорожных кустах, за что любима инспекцией танкового движения.",
                115_000, "colonel"),
            // colormaps.json:197 "barkhan" (the owner's colormap "desert"): price_m0 33300, rang_m0 13
            ReferencePaint("desert",
                "Desert", "Бархан",
                "Special camouflage for desert operations.",
                "Это специальное покрытие с названием бархан поможет Вам прекрасно замаскироваться в песчаной и пустынной местности.",
                33_300, "warrant_officer_3"),
            // colormaps.json:208 "dirt" (the owner's colormap "dirty"): price_m0 17500, rang_m0 11
            ReferencePaint("dirty",
                "Dirty", "Грязь",
                "The penopolysterol layer (one of the best heat insulators) provides high degree of protection against the weapon of ''flame thrower'' type. And the special camouflage does your tank hard to appreciable.",
                "Эта краска должна была быть третьей краской, специально разработанной для наземных операций в средних климатических широтах. По решению военных покрытие не было включено в стандартный военный пакет из-за нескольких несчастных случаев на испытаниях, связанных с попыткой отчистить это покрытие от нарисованной грязи.",
                17_500, "warrant_officer_1"),
            // colormaps.json:219 "marsh" (the owner's colormap "swamp"): price_m0 500, rang_m0 2
            ReferencePaint("swamp",
                "Swamp", "Болотный",
                "Special combination of colours of which the given structure consists, in a combination with high technologies, give to your tank protection against some types of the weapon of near fight.",
                "Случайно заснувший ведущий танкового батальона завёл своих товарищей в болото, где проводилась тайная операция по подготовке жаб-диверсантов, и около десяти тысяч экземпляров превратились в прототип этой окраски.",
                500, "private"),
            // colormaps.json:241 "blizzard" (the owner's colormap "winter"): price_m0 102500, rang_m0 21
            ReferencePaint("winter",
                "Winter", "Метель",
                "This paint has been developed specially for fights on snow-covered maps and in conditions of the high visibility.",
                "Эта краска разработана специально для боёв на заснеженных картах и в условиях повышенной видимости. Лопата для самооткапывания танка из снега в комплект не входит по экономическим причинам.",
                102_500, "lieutenant_colonel"),
            // colormaps.json:252 "safari": price_m0 3000, rang_m0 6
            ReferencePaint("safari",
                "Safari", "Сафари",
                "Very stylish paint which will give to your tank unique appearance.",
                "Любители пощекотать себе нервы на сафари придумали весьма эффективный способ привлекать к себе хищников. Маскировка танка под невинную зебру отлично подходит для охоты с противотанковым вооружением как на африканских хищников, так и на не очень умных танкистов.",
                3_000, "sergeant"),
            // colormaps.json:263 "foreign" (the owner's colormap "alien"): price_m0 24000, rang_m0 7
            ReferencePaint("alien",
                "Alien", "Чужой",
                "This paint was developed for making your enemies scared when they see your tank. After that run away.",
                "Существует легенда, что этот камуфляж копирует окраску летающей тарелки, в прошлом веке сбитой ПВО сами-знаете-кого сами-знаете-где.",
                24_000, "staff_sergeant"),
            // colormaps.json:285 "tundra": price_m0 35500, rang_m0 13
            ReferencePaint("tundra",
                "Tundra", "Тундра",
                "Is one of realy unitary paints. This paint have special structure, therefore your tank will be hard appreciable on open place and in the city jungle.",
                "Одна из немногих по-настоящему стильных камуфляжных красок. Текстура сурова и по-мужски проста. Делает танк менее заметным на поле боя.",
                35_500, "warrant_officer_3"),
            // colormaps.json:296 "dragon": price_m0 3000, rang_m0 7
            ReferencePaint("dragon",
                "Dragon", "Дракон",
                "Prototype of this difficult texture was scales of dragon, every scales in it is hand painted on strengthened armour.",
                "Прототипом при создании этой сложной композитной окраски послужила чешуя драконов, каждая чешуйка рисуется вручную на усиленной титановыми пластинами броне.",
                3_000, "staff_sergeant"),
            // colormaps.json:307 "roger": price_m0 42500, rang_m0 15
            ReferencePaint("roger",
                "Roger", "Роджер",
                "The main piracy symbol of all times, now for the first time and your tank.",
                "Главный пиратский символ всех времён, теперь впервые и на твоём танке.",
                42_500, "warrant_officer_5"),
            // colormaps.json:351 "digital": price_m0 79500, rang_m0 19
            ReferencePaint("digital",
                "Digital", "Диджитал",
                "It's not just paint, it's a real protection complex. It includes the paint with high wear resistance, which has improved camouflage properties, end special nanobots. Tank covered with Digital is well protected from Smoky and Railgun shots.",
                "Это не просто краска, это настоящий защитный комплекс. В его состав входят покраска особой стойкости, имеющая повышенные камуфлирующие свойства, и специальные наноботы для автоматической самоочистки краски в любых условиях боя.",
                79_500, "captain"),
            // colormaps.json:362 "jaguar": price_m0 23000, rang_m0 12
            ReferencePaint("jaguar",
                "Jaguar", "Ягуар",
                "This protection system has a codename ''Jaguar''. It has spotty texture of this noble predator.",
                "Вручную подогнанная под ваш танк шкура благородного хищника. Окрас истинного охотника.",
                23_000, "warrant_officer_2"),
            // colormaps.json:373 "electra": price_m0 59500, rang_m0 17
            ReferencePaint("electra",
                "Electra", "Электра",
                "One of the most beautiful paints. Electra haves good camouflaging characteristics, aesthetically beautiful original appearance, and similarly gives to your tank good protecting from the weapon of infighting.",
                "Одна из самых красивых красок, разработанная при участии модельных домов Франции. «Электра» имеет хорошие камуфлирующие свойства и эстетичный внешний вид. К сожалению, не все способны по достоинству оценить изящество линий и глубину работы французских мастеров.",
                59_500, "second_lieutenant"),
            // colormaps.json:384 "surf" (the owner's colormap "swash"): price_m0 27500, rang_m0 12
            ReferencePaint("swash",
                "Swash", "Прибой",
                "Formula of «Swash» coat was stolen from the secret lab code name «Aqua». This lab specializes on genetic experiments with fish. Due to special heat reflecting capabilities «Swash» coat gives sea fresh to the air inside tank.",
                "Формула покрытия «Прибой» была похищена из секретной лаборатории под кодовым названием «Аква», специализирующейся на генетических экспериментах над рыбами. Благодаря особым теплоотражающим свойствам краска придаёт воздуху внутри танка морскую свежесть",
                27_500, "warrant_officer_2"),
            // colormaps.json:406 "mary": price_m0 6500, rang_m0 8
            ReferencePaint("mary",
                "Mary", "Мэри",
                "Tank covered with bloody-red spots must strike terror into the enemy. But wise veterans know that is not a blood but just a tomato juice. The coat is called «Mary» for a reason!",
                "Покрытый кроваво-красными пятнами танк должен нагонять жути на противника, вселяя в него первобытный ужас. Хотя умудрённые опытом танкисты знают, что на корпусе вовсе не кровь, а брызги томатного сока. Недаром же краска называется «Мэри».",
                6_500, "master_sergeant"),
            // colormaps.json:417 "khokhloma" (the owner's colormap "hohloma"): price_m0 108500, rang_m0 20
            ReferencePaint("hohloma",
                "Hohloma", "Хохлома",
                "«Hohloma» was created for export only. It used to underline national color of tanks in foreign countries. But now it is possible to buy «Hohloma» in the home market. Meantime that engineers already work on Matryoshka-tank project.",
                "Изначально краска «Хохлома» создавалась исключительно для экспорта. Ею покрывались танки, продававшиеся за рубеж, дабы подчеркнуть исконно русское происхождение боевой техники. Теперь «Хохлому» можно достать и на внутреннем рынке, а в конструкторских бюро, по слухам, уже создаётся проект танка-матрёшки.",
                108_500, "major"),
            // colormaps.json:439 "rust" (the owner's colormap "corrosion"): price_m0 34500, rang_m0 10
            ReferencePaint("corrosion",
                "Corrosion", "Ржавчина",
                "Antipathos, antiglamour and defiance to fashion. Blood corrosion is the choice of rugged tankmen who scorn gloss and shine. This coat is produced of metal chips oxidizen in bath with blood. «Corrosion» shows brutality and determined character of a tankman.",
                "Антипафос, антигламур и вызов моде! Кровавая ржавчина — выбор суровых танкистов, презирающих лоск и блеск. Полученная путём окисления металлической стружки в ванночках с кровью, эта краска говорит о брутальности и твёрдости характера танкиста.",
                34_500, "sergeant_major"),
            // colormaps.json:450 "storm": price_m0 9000, rang_m0 9
            ReferencePaint("storm",
                "Storm", "Буря",
                "«Storm» was born in unusual circumstances. To increase cultural level of the staff administration of paint laboratory organized Pushkin evenings for the personnel. Chemists got insights from the famous «Storm has set the leavens scowling» and created «Storm» coat.",
                "Отличная маскировка для секретных ночных операций. В условиях слабой освещённости эта текстура делает танк совершенно неразличимым в сумраке.",
                9_000, "first_sergeant"),
            // colormaps.json:483 "rustle": price_m0 90500, rang_m0 20
            ReferencePaint("rustle",
                "Rustle", "Шелест",
                "Tanks are ready to fight in the heat and in the frost, that's why battles continue all the year long. It means tankmen need camouflage not only for every terrain but also for every season. This coat helps to hide in a leaf litter and among the mushrooms in an autumn forest. Only if you can enter the forest on the tank, of course.",
                "Танки не боятся ни жары, ни мороза, поэтому сражения бушуют круглый год. А значит, танкистам требуется маскировка не только для разной местности, но и для всех сезонов. Этот окрас поможет слиться с палой листвой и подосиновиками в осеннем лесу. При условии, что вам удастся заехать на танке в лес...",
                90_500, "major"),
            // colormaps.json:494 "python": price_m0 50500, rang_m0 16
            ReferencePaint("python",
                "Python", "Питон",
                "«Python» coat is not a color stylized to snake skin but a solid skin of a real python. There is a tricky technology of covering tank with this coat. Giant Cambodian python is starved almost to death. Then he gets tank smeared with the hog fat. Snake swallows the tank and after that all unnecessary parts of the python are cut off.",
                "Покрытие «Питон» — это не стилизация под змеиную шкуру, а цельная кожа настоящего питона. Покрытие ею танка производится по хитроумной технологии: камбоджийского гигантского питона морят голодом, а затем подсовывают ему обмазанный свиным жиром танк. Змея глотает его целиком, всё лишнее отрезается.",
                50_500, "third_lieutenant"),
            // colormaps.json:685 "spark": price_m0 79500, rang_m0 19
            ReferencePaint("spark",
                "Spark", "Искра",
                "Light extravaganza, fire cascade, music of the spheres.. This unique coat can be characterized with different words but not one of them is deep enough to reflect its depth. «Spark» is the choice of tankmen who see the tank not only as a war machine but also as a mean of self-expression.",
                "Феерия света, каскад огней, музыка сфер — это уникальное покрытие можно описывать разными словами, но ни одно из них не отразит полностью его глубину. «Искру» выбирают танкисты, для которых танк — не просто боевая машина, но средство самовыражения.",
                79_500, "captain"),
            // colormaps.json:696 "taiga": price_m0 210000, rang_m0 26
            ReferencePaint("taiga",
                "Taiga", "Тайга",
                "Camouflage coat «Taiga» masks tank in greenery so well that you can even hunt on elks. Timid animal doesn't see the danger and comes very close to war machine. By the way it can be other tanknan instead of elk.",
                "Камуфляжное покрытие «Тайга» так хорошо маскирует танк в густой растительности, что на нём даже можно охотиться на лосей. Пугливое животное не замечает угрозу и подходит к боевой машине вплотную. Впрочем, на месте лося может оказаться и другой танкист...",
                210_000, "general"),
            // colormaps.json:718 "kedr" (the owner's colormap "cedar"): price_m0 42500, rang_m0 15
            ReferencePaint("cedar",
                "Cedar", "Кедр",
                "To create masking coat «Cedar» scientists use complex composition based on pounded cedar snags. Its main advantage is full ecological compatibility and two bags of pine nuts as a bonus for every second canister of paint.",
                "Для создания маскирующего покрытия «Кедр» используется сложный состав на основе толчёных чешуек кедровых шишек. Его неоспоримое достоинство — стопроцентная экологичность производства и два мешка очищенных кедровых орешков в подарок за каждую вторую канистру краски.",
                42_500, "warrant_officer_5"),
            // colormaps.json:729 "lead": price_m0 2000, rang_m0 6
            ReferencePaint("lead",
                "Lead", "Свинец",
                "Lead - the most reliable protection from radiation, it was known even in the twentieth century. This paint is a lead-plated armor which effectively protects the reproductive system of tankmen from radiation, allowing you to maintain good spirits, even in the ''hot'' dangerous situations!",
                "Свинец — самая надёжная защита от излучения, это знали ещё в двадцатом веке. Покрытая свинцовым напылением броня эффективно защищает репродуктивную систему танкиста от радиации, позволяя сохранять бодрость духа даже в самых «горячих» переделках!",
                2_000, "sergeant"),
            // colormaps.json:740 "prodigy" (the owner's colormap "prodigi"): price_m0 192000, rang_m0 27
            ReferencePaint("prodigi",
                "Prodigi", "Продиджи",
                "This advanced version of ''Digital'' coat is produced by secret technology «Ripples in the eyes». It not only masks a tank but also annoys enemy making it to act amiss.",
                "Усовершенствованная версия стандартного «Диджитала» выполнена по секретной технологии «Рябь в глазах». Она не только надёжно маскирует танк, но и раздражает противника, заставляя его чаще ошибаться.",
                192_000, "marshal"),
            // colormaps.json:751 "rock": price_m0 210000, rang_m0 28
            ReferencePaint("rock",
                "Rock", "Скала",
                "Armor plates for coat «Rock» are extracted from rock masses by the anclent Egyptian technology. Dry wooden sticks are punched into the rock and moistened with water. Wet sticks swell and split off flat stone blocks «Rock» coat is a real handicraft!",
                "Броневые пластины для покрытия «Скала» добываются в скальных массивах по древнеегипетской технологии. Сухие колышки вбиваются в скалу, смачиваются водой, разбухают и откалывают ровные каменные блоки. Этот камуфляж — настоящая ручная работа!",
                210_000, "field_marshal"),
            // colormaps.json:762 "needles" (the owner's colormap "needle"): price_m0 210000, rang_m0 28
            ReferencePaint("needle",
                "Needle", "Хвоя",
                "One jar of the 'Needle' paint contains the needles from 25 square metres of pine forest. However, all snipers know that pine needles are the best camouflage!",
                "Для производства одной банки краски «Хвоя», изготовленной на основе иголочек хвойных деревьев, вырубается 25 квадратных метров молодого ельника. Но каждый снайпер знает, что хвойная присыпка — лучший способ маскировки!",
                210_000, "field_marshal"),
            // colormaps.json:773 "tina" (the owner's colormap "clay"): price_m0 102500, rang_m0 21
            ReferencePaint("clay",
                "Clay", "Тина",
                "Paint codenamed «Clay» was invented for diversionary units acting in the marshlands. Tanks were masked so well that even leeches didn't notice them and bumped into the hull on full speed. Now «Clay» coat is been testing in new conditions - in the arid lands.",
                "Краска под кодовым названием «Тина» разрабатывалась для диверсионных танковых бригад, действующих в болотистой местности. Танки маскировались настолько хорошо, что даже пиявки не замечали их и на полном ходу врезались в бронированный корпус.",
                102_500, "lieutenant_colonel"),
            // colormaps.json:784 "irbis": price_m0 143500, rang_m0 24
            ReferencePaint("irbis",
                "Irbis", "Ирбис",
                "One of the most mysterious cat family member - ibris, also known as the snow leopard. Reseachers in many countries are trying unsuccessfully to catch a live snow leopard for a detailed study, but so far it was only our engineers-biologies. After a series of risky experiments, and the fifteen accidents reported they presented paint ''Irbis''. The coating contains the DNA of the snow leopard, which makes it absolutely unique and, to some extend, even ecologically green.",
                "Одно из самых загадочных животных семейства кошачьих — ирбис, он же снежный барс. Исследователи многих стран безуспешно пытаются поймать живого ирбиса для детального изучения, но пока это удалось лишь нашим инженерам-биологам. После серии рискованных экспериментов и пятнадцати несчастных случаев они представили краску «Ирбис». Покрытие содержит ДНК снежного барса, что делает его абсолютно уникальным и в какой-то степени даже экологичным.",
                143_500, "major_general"),
            // colormaps.json:837 "zeus": price_m0 250000, rang_m0 30
            ReferencePaint("zeus",
                "Zeus", "Зевс",
                "With Zeus paint you look like a god. Tank, covered with deadly lightings, smashes ambitions of the enemy. Also this paint attracts attention to its owner, so less spectacular comrades can use their chance and sneak unnoticed to the enemy base.",
                "Краска «Зевс» названа так за свою необычную текстуру. Яркие вспышки молний на вашем танке ослабят бдительность вражеских танков и позволят вам выглядеть круто в любой битве. ",
                250_000, "generalissimo"),
            // colormaps.json:859 "nefrit" (the owner's colormap "jade"): price_m0 370000, rang_m0 28
            ReferencePaint("jade",
                "Jade", "Нефрит",
                "Dusting with rare brown jade makes this coating as strong as good steel. And unlike metal coating, which pollute oceans and kill low-flying birds, this stone-based coating it as ecologically clean as wheatgerm juice!",
                "Напыление из редкого коричневого нефрита обеспечивает этому покрытию прочность хорошей стали. Но если производство металлсодержащих покрытий загрязняет океаны и приводит к вымиранию низколетающих птиц, то краска «Нефрит» с каменной пудрой экологически чиста, как берёзовый сок!",
                370_000, "field_marshal"),
        ];

    /// <summary>One TankiVerse paint: a single level-0 modification at the reference price and rank, no stats.</summary>
    private static GarageCatalogItem ReferencePaint(
        string id,
        string nameEn, string nameRu,
        string descriptionEn, string descriptionRu,
        int price, string minRankId)
        => new(
            id,
            GarageCategories.Paint,
            new LocalizedTextDto(nameEn, nameRu),
            new LocalizedTextDto(descriptionEn, descriptionRu),
            [new GarageModification(0, price, minRankId, NoStats)],
            new PaintDto(ReferencePaintFallbackColor, ReferencePaintFallbackColor));
}
