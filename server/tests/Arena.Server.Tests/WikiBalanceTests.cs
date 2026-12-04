using Arena.Server.Battles;
using Arena.Server.Garage;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The 2018-10-15 balance, the day before Patch 529 (server/tools/balance/balance_2018/BUILD_REPORT.md): the catalog the garage
/// shows and combat reads, held against the profile <c>balance_2018_pre_oct16.json</c> (the wiki's turret and hull pages of that
/// day, copied beside the tests by the csproj). Since 2026-10-18 (D6, docs/RSC_PORT_SPEC.md) the profile governs hammer, vulcan
/// and striker only: the nine RSC turrets and the seven hulls run on the RSC data again, and <see cref="GarageServiceTests"/> pins
/// them to the RSC files. The profile's fifth column (the wiki's fully upgraded M3, M3+) is these three turrets' M4 since the owner's
/// 2026-10-25 progression (server/tools/progression/m4_progression.json): the catalog is held to M0, M1, M2, M3 and M4.
/// <para>
/// Everything is proved from the PUBLISHED catalog and never from the generated catalogs, so a generator slip or a stale
/// generated file cannot hide behind the profile: for hammer, vulcan and striker at M0, M1, M2, M3 and M4 —
/// </para>
/// <list type="number">
/// <item>every published garage stat is the page's number with the unit conversion the catalog applies
/// (<see cref="Balance2018Profile"/>);</item>
/// <item>the combat-only numbers beside the stats (falloff, impact and recoil in points, the striker's salvo and splash) are the
/// page's too;</item>
/// <item>a handful of typed spot checks (Hammer M0 540, Striker M0 390-480 ...) so a drifting profile fails.</item>
/// </list>
/// Not mapped, on purpose: Smart cooldowns, supplies and the rows no project field exists for (the vulcan's heat).
/// </summary>
public sealed class WikiBalanceTests
{
    private static readonly GarageCatalog Catalog = new();

    public static TheoryData<string> Turrets => [.. Balance2018Profile.TurretIds];

    private static GarageCatalogItem Item(string id) => Balance2018Profile.Item(Catalog, id);

    private static GarageModification At(string id, int level) => Balance2018Profile.At(Item(id), level);

    private static double[] T(string id, string key) => Balance2018Profile.Values(Balance2018Profile.Turrets, id, key);

    private static string Where(string id, int level) => $"{id} {Balance2018Profile.LevelNames[level]}";

    private static void Close(double actual, double expected, string where, double? absolute = null)
        => Balance2018Profile.AssertClose(actual, expected, where, absolute);

    // ── the profile itself ───────────────────────────────────────────────────────

    [Fact]
    public void TheProfile_CoversTheTwelveTurretsAndSevenHulls_OnFiveLevels()
    {
        var document = Balance2018Profile.Document;
        Assert.Equal("2018-10-15", document.GetProperty("cutoff").GetString());
        Assert.Equal(Balance2018Profile.LevelNames, document.GetProperty("levels").EnumerateArray().Select(e => e.GetString()).ToArray());

        // The file still holds the twelve turrets and seven hulls of 2018-10-15; since 2026-10-18 (D6) it governs three of them.
        string[] turrets = ["smoky", "firebird", "twins", "railgun", "isida", "thunder", "hammer", "freeze", "ricochet", "shaft", "vulcan", "striker"];
        string[] hulls = ["wasp", "hornet", "hunter", "viking", "dictator", "titan", "mammoth"];
        Assert.Equal(turrets.Order(), document.GetProperty("turrets").EnumerateObject().Select(p => p.Name).Order());
        Assert.Equal(hulls.Order(), document.GetProperty("hulls").EnumerateObject().Select(p => p.Name).Order());
        Assert.Equal(["hammer", "vulcan", "striker"], Balance2018Profile.TurretIds);
        Assert.Empty(Balance2018Profile.HullIds);

        // Every parameter has one value and one status per level.
        foreach (var cell in Balance2018Profile.AllCells().GroupBy(c => (c.Kind, c.Id, c.Key)))
        {
            Assert.Equal(5, cell.Count());
        }

        // The catalog has hammer, vulcan and striker in the garage's order, each with its five modifications, M0..M4.
        var garageTurrets = Catalog.ByCategory(GarageCategories.Turret).Select(i => i.Id).ToArray();
        Assert.Equal(Balance2018Profile.TurretIds, garageTurrets.Where(id => Balance2018Profile.TurretIds.Contains(id)).ToArray());
        foreach (var id in Balance2018Profile.TurretIds)
        {
            Assert.Equal(5, Item(id).Modifications.Length);
        }
    }

    // ── turrets: the published stats ─────────────────────────────────────────────

    [Theory]
    [MemberData(nameof(Turrets))]
    public void Turret_PublishedStats_AreTheProfilesAtEveryModification(string id)
    {
        var item = Item(id);
        var expected = Balance2018Profile.TurretStats(id);
        for (var level = 0; level < 5; level++)
        {
            var modification = Balance2018Profile.At(item, level);
            Assert.Equal(level, modification.Level);
            foreach (var stat in expected)
            {
                Assert.True(modification.Stats.TryGetValue(stat.Stat, out var actual), $"{Where(id, level)}: no '{stat.Stat}' published");
                Close(actual, stat.At(level), $"{Where(id, level)} {stat.Stat}", stat.AbsoluteTolerance);
            }

            // Nothing else is published (a stat the page has no row for is absent rather than invented).
            Assert.Equal(expected.Select(e => e.Stat).Order(), modification.Stats.Keys.Order());
        }
    }

    // ── turrets: what combat reads beside the stats ─────────────────────────────

    /// <summary>
    /// The distance falloff: the page's "range of max damage" starts it, "range of min damage" ends it, "weak damage" is what is
    /// left there (Hammer and Vulcan, on <see cref="GarageModification.Weakening"/>). The Striker has none: its page lists no such
    /// rows.
    /// </summary>
    [Fact]
    public void Turret_Falloff_IsThePagesRangeOfMaxToRangeOfMinDamageWithTheWeakDamageFloor()
    {
        for (var level = 0; level < 5; level++)
        {
            // Hammer and vulcan have no RSC mechanics: the falloff rides on the modification itself.
            foreach (var id in new[] { "hammer", "vulcan" })
            {
                var modification = At(id, level);
                Assert.Null(modification.Mechanics);
                var weakening = modification.Weakening;
                Assert.NotNull(weakening);
                Close(weakening!.FromM, T(id, "range_of_max_damage_m")[level], $"{Where(id, level)} falloff start");
                Close(weakening.ToM, T(id, "range_of_min_damage_m")[level], $"{Where(id, level)} falloff end");
                Close(weakening.MinFraction, T(id, "weak_damage")[level] / 100.0, $"{Where(id, level)} falloff floor");
            }

            Assert.Null(At("striker", level).Mechanics!.Weakening);
            Assert.False(Balance2018Profile.Has(Balance2018Profile.Turrets, "striker", "weak_damage"), "striker: the page has a weak damage row");
        }
    }

    /// <summary>
    /// The push on the victim and the kick on the shooter, in coefficient points: the page's number / 100 (RSC points,
    /// 1 650 N·s each), on the striker's mechanics; hammer and vulcan carry the impact only.
    /// </summary>
    [Fact]
    public void Turret_ImpactAndRecoil_AreThePagesNumbersOverOneHundred()
    {
        for (var level = 0; level < 5; level++)
        {
            var striker = At("striker", level);
            var impact = T("striker", "impact_force")[level] / 100.0;
            Close(striker.ImpactCoeff, impact, $"{Where("striker", level)} impact coefficient");
            Close(striker.Mechanics!.ImpactForce, impact, $"{Where("striker", level)} mechanics impact");
            Close(striker.Mechanics.Kickback, T("striker", "recoil")[level] / 100.0, $"{Where("striker", level)} kickback");
            Assert.Equal(1650.0, striker.Mechanics.ImpulsePerPointNs);

            // Hammer and vulcan: the impact only (their rows carry no kickback; the impulse scale of their rows is the catalog's 1 500).
            foreach (var id in new[] { "hammer", "vulcan" })
            {
                Close(At(id, level).ImpactCoeff, T(id, "impact_force")[level] / 100.0, $"{Where(id, level)} impact coefficient");
            }
        }
    }

    /// <summary>
    /// The striker's salvo and lock: aiming time, four rockets 0.25 s apart, a second of grace after the lock is lost, the
    /// laser's reach, and per modification the rocket's launch and top speed and its homing turn rate (carried by
    /// <see cref="StrikerProfileData"/>, whose rows ride beside the catalog).
    /// </summary>
    [Fact]
    public void Striker_LockSalvoAndRocket_AreThePages()
    {
        for (var level = 0; level < 5; level++)
        {
            var mechanics = At("striker", level).Mechanics!;
            var striker = mechanics.Striker!;
            Assert.Equal((int)Math.Round(T("striker", "aiming_time_sec")[level] * 1000.0, MidpointRounding.AwayFromZero), striker.AcquisitionMs);
            Assert.Equal((int)Math.Round(T("striker", "shells_per_salvo")[level]), striker.SalvoRockets);
            Assert.Equal((int)Math.Round(T("striker", "pause_between_salvo_rockets_sec")[level] * 1000.0), striker.SalvoIntervalMs);
            Assert.Equal((int)Math.Round(T("striker", "aiming_recovery_time_sec")[level] * 1000.0), striker.LockGraceMs);
            Close(mechanics.RangeM!.Value, T("striker", "range_m")[level], $"{Where("striker", level)} lock range");

            var splash = mechanics.Splash!;
            Close(splash.MaxDamageRadiusM, T("striker", "radius_of_max_splash_damage_m")[level], $"{Where("striker", level)} splash full radius");
            Close(splash.AvgRadiusM!.Value, T("striker", "radius_of_average_splash_damage_m")[level], $"{Where("striker", level)} splash average radius");
            Close(splash.AvgPercent!.Value, T("striker", "average_splash_damage")[level], $"{Where("striker", level)} splash average per cent");
            Close(splash.RadiusM, T("striker", "radius_of_min_splash_damage_m")[level], $"{Where("striker", level)} splash outer radius");
            Close(splash.MinPercent, T("striker", "weak_splash_damage")[level], $"{Where("striker", level)} splash outer per cent");
            Close(splash.ImpactForce, T("striker", "explosion_impact")[level] / 100.0, $"{Where("striker", level)} splash impact");

            var data = StrikerProfileData.Modifications[level];
            Close(data.RocketInitialSpeedMps, T("striker", "min_projectile_speed_m_sec")[level], $"{Where("striker", level)} launch speed");
            Close(data.RocketMaxSpeedMps, T("striker", "max_projectile_speed_m_sec")[level], $"{Where("striker", level)} top speed");
            Close(data.HomingTurnLimitDegPerSecond, T("striker", "shell_angular_velocity_deg_sec")[level], $"{Where("striker", level)} homing turn rate");
            Close(data.LockRangeM, T("striker", "range_m")[level], $"{Where("striker", level)} StrikerProfileData lock range");
        }
    }

    /// <summary>
    /// The hammer's "damage per shot" is the whole nine-pellet shot (not one pellet, and not the three-round clip): the page's
    /// pellet damage x 9 and clip damage / 3 say the same number, to the page's own rounding.
    /// </summary>
    [Fact]
    public void Hammer_DamagePerShot_IsTheWholeNinePelletShot()
    {
        for (var level = 0; level < 5; level++)
        {
            var shot = At("hammer", level).Stats["damageMin"];
            Assert.Equal(9.0, T("hammer", "number_of_pellets")[level]);
            Assert.Equal(3.0, T("hammer", "shots_per_clip")[level]);
            Close(shot, T("hammer", "damage_per_pellet_hp")[level] * 9.0, $"{Where("hammer", level)} nine pellets", 0.05);
            Close(shot, T("hammer", "damage_per_clip_hp")[level] / 3.0, $"{Where("hammer", level)} a third of the clip", 0.05);
            Assert.Equal(shot, At("hammer", level).Stats["damageMax"]);   // no roll: one number per shot
        }
    }

    // ── typed spot checks ────────────────────────────────────────────────────────

    /// <summary>
    /// Numbers typed from the pages (en.tankiwiki.com turret pages as of 2018-10-15; the profile's "verified" cells), held in the
    /// profile AND in the catalog, so a profile or a catalog that drifts fails here by name. Columns: item, level (0-3 = M0-M3),
    /// profile parameter, the page's number, the garage stat that shows it, the number the garage shows (the vulcan's damage per
    /// second x 0.25 s). The RSC items' rows left on 2026-10-18 (D6): their numbers are RSC's again.
    /// </summary>
    [Theory]
    // Hammer page: "Damage per shot (HP)" 540 on M0, 952.94 on M3; "Reload between shots (sec)" 2.5 -> 1.96; "Impact force" 315.
    [InlineData("hammer", 0, "damage_per_shot_hp", 540.0, "damageMin", 540.0)]
    [InlineData("hammer", 3, "damage_per_shot_hp", 952.94, "damageMax", 952.94)]
    [InlineData("hammer", 0, "reload_between_shots_sec", 2.5, "reloadSeconds", 2.5)]
    [InlineData("hammer", 3, "reload_between_shots_sec", 1.96, "reloadSeconds", 1.96)]
    [InlineData("hammer", 0, "impact_force", 315.0, "impact", 315.0)]
    // Vulcan page: "Damage (HP/sec)" 345 on M0, 608.82 on M3 (x 0.25 s per report); "Impact force" 50; "Rotation speed" 70.
    [InlineData("vulcan", 0, "damage_hp_sec", 345.0, "damageMin", 86.25)]
    [InlineData("vulcan", 3, "damage_hp_sec", 608.82, "damageMax", 152.205)]
    [InlineData("vulcan", 0, "impact_force", 50.0, "impact", 50.0)]
    [InlineData("vulcan", 0, "rotation_speed_deg_sec", 70.0, "turnSpeed", 70.0)]
    // Striker page: "Min / Max damage (HP)" 390-480 on M0, 695.88-854.71 on M3; "Range (m)" 400 -> 522.35.
    [InlineData("striker", 0, "min_damage_hp", 390.0, "damageMin", 390.0)]
    [InlineData("striker", 0, "max_damage_hp", 480.0, "damageMax", 480.0)]
    [InlineData("striker", 3, "min_damage_hp", 695.88, "damageMin", 695.88)]
    [InlineData("striker", 3, "max_damage_hp", 854.71, "damageMax", 854.71)]
    [InlineData("striker", 0, "range_m", 400.0, "range", 400.0)]
    [InlineData("striker", 3, "range_m", 522.35, "range", 522.35)]
    public void SpotCheck_NumbersTypedFromThePages_HoldInTheProfileAndTheCatalog(
        string id, int level, string key, double page, string stat, double shown)
    {
        Assert.Equal(page, Balance2018Profile.Values(Balance2018Profile.Turrets, id, key)[level]);

        var published = At(id, level).Stats[stat];
        Close(published, shown, $"{Where(id, level)} {stat}");
    }
}
