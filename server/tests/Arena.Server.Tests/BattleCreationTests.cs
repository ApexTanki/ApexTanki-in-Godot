using Arena.Contracts.Battles;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// BATTLE_SPEC.md §8 — the battle settings of the create form (owner request of 2026-09-24: TankiVerse parity): how
/// <see cref="BattleService.Create(string, CreateBattleRequest, int)"/> normalises and clamps them the way the reference
/// server does (server-main/.../lobby/LobbyManager.java), the Recruit ban and the flood limit, the 20 s empty-battle TTL,
/// and how the settings gate <see cref="BattleService.Join"/> (rank range, autobalance, format, DM capacity). The clock is
/// a <see cref="FakeTimeProvider"/>, so nothing sleeps.
/// </summary>
public sealed class BattleCreationTests
{
    private const string HostId = "p-host";
    private const string Polygon = TestMaps.Default; // four modes, 16 players, ranks 1..31
    private const string Zone = "zone_winter";       // four modes, 12 players, ranks 11..30

    /// <summary>A Sergeant: rank index 4 — above Recruit, inside every default range on Polygon.</summary>
    private const int Sergeant = 4;

    /// <summary>Rank index 20: inside the rank range of every test map, the ones a Sergeant cannot create on included.</summary>
    private const int HighRank = 20;

    private static readonly TankLoadoutDto HornetRailgun = new("hornet", 0, "railgun", 0, "green");
    private static readonly TankLoadoutDto WaspRailgun = new("wasp", 0, "railgun", 0, "green");
    private static readonly TankLoadoutDto WaspSmoky = new("wasp", 0, "smoky", 0, "green");

    private readonly FakeTimeProvider _clock = new();

    private BattleService NewService(bool allowRecruitCreate = false, int emptyTtlSeconds = 20)
        => new(TestMaps.Catalog(), new BattlesOptions { EmptyTtlSeconds = emptyTtlSeconds, AllowRecruitCreate = allowRecruitCreate }, _clock);

    private static CreateBattleRequest Request(string mode = "TDM", int? maxPlayers = 8, string map = Polygon) =>
        new(map, mode, maxPlayers, null, null);

    // ── defaults and round trip ──────────────────────────────────────────────────

    [Fact]
    public void Create_WithNoSettings_TakesTheReferenceFormsDefaults()
    {
        var battle = NewService().Create(HostId, Request("TDM"), Sergeant).Battle!;

        Assert.Equal(900, battle.TimeLimitSeconds);          // 15 minutes, CreateBattleForm.as:422
        Assert.Equal(0, battle.ScoreLimit);
        Assert.Equal(1, battle.MinRank);                     // the map's own range, capped to 1..31
        Assert.Equal(31, battle.MaxRank);
        Assert.True(battle.AutoBalance);                     // CreateBattleForm.as:453
        Assert.False(battle.FriendlyFire);                   // :454
        Assert.False(battle.PrivateBattle);
        Assert.False(battle.ProBattle);
        Assert.True(battle.Bonuses);
        Assert.True(battle.EquipmentChange);                 // :389-390
        Assert.Equal(BattleFormat.NONE, battle.Format);
        // Map settings (owner request of 2026-09-24): the create form's defaults.
        Assert.True(battle.GoldDropZones);
        Assert.True(battle.Protection);                      // protection modules count by default (2026-10-25)
        Assert.False(battle.DominationMode);
    }

    [Fact]
    public void Create_DeathmatchWithNoSettings_TakesTheFormDefaults()
    {
        var battle = NewService().Create(HostId, Request("DM"), Sergeant).Battle!;

        Assert.True(battle.GoldDropZones);
        Assert.True(battle.Protection);
        Assert.False(battle.DominationMode);
    }

    [Fact]
    public void Create_Winter_IsKeptOnAWinterVariant_AndIsSummerOnAnyOtherEntry()
    {
        var service = NewService();
        // camp_winter is a winter map file (Theme WINTER); polygon_summer and madness_space are not.
        var onWinter = service.Create(HostId, new CreateBattleRequest("camp_winter", "DM", 8, "WINTER", true, "w"), HighRank).Battle!;
        Assert.Equal(BattleTheme.WINTER, onWinter.Theme);
        Assert.True(onWinter.Night);

        var onSummer = service.Create(HostId, new CreateBattleRequest(Polygon, "DM", 8, "WINTER", true, "s"), HighRank).Battle!;
        Assert.Equal(BattleTheme.SUMMER, onSummer.Theme);
        Assert.True(onSummer.Night);

        var onSpace = service.Create(HostId, new CreateBattleRequest("madness_space", "DM", 8, "WINTER", false, "x"), HighRank).Battle!;
        Assert.Equal(BattleTheme.SUMMER, onSpace.Theme);

        // The other themes are light over whichever file is loaded and stay as asked.
        var autumn = service.Create("p-other", new CreateBattleRequest(Polygon, "DM", 8, "AUTUMN", false, "a"), HighRank).Battle!;
        Assert.Equal(BattleTheme.AUTUMN, autumn.Theme);
    }

    [Fact]
    public void Create_OnAMapThatShipsOnlyAWinterVariant_IsAlwaysWinter_AndANightFlagIsWinterNight()
    {
        // camp_winter and zone_winter have no summer sibling in the test catalog (map_camp / map_zone have one file each, WINTER):
        // a summer, autumn or storm battle over their snow would stand under the wrong sky (owner request of 2026-10-14).
        var service = NewService();
        var catalog = TestMaps.Catalog();
        foreach (var id in new[] { "camp_winter", "zone_winter" })
        {
            Assert.True(catalog.TryGet(id, out var map));
            Assert.True(catalog.IsWinterOnly(map), id);
            foreach (var asked in new[] { "SUMMER", "AUTUMN", "STORM", "WINTER" })
            {
                var battle = service.Create(HostId + id + asked, new CreateBattleRequest(id, "DM", 8, asked, true, "w"), HighRank).Battle!;
                Assert.Equal(BattleTheme.WINTER, battle.Theme);
                Assert.True(battle.Night);
            }
        }

        // A map with a summer sibling is not winter-only: the embedded Garadoki winter variant keeps the theme asked.
        var embedded = new Arena.Server.Maps.MapCatalog();
        Assert.True(embedded.TryGet("garadoki_winter", out var garadokiWinter));
        Assert.False(embedded.IsWinterOnly(garadokiWinter));
        var real = new BattleService(embedded, new BattlesOptions { EmptyTtlSeconds = 20 }, _clock);
        var autumn = real.Create("p-garadoki", new CreateBattleRequest("garadoki_winter", "DM", 8, "AUTUMN", false, "a"), HighRank).Battle!;
        Assert.Equal(BattleTheme.AUTUMN, autumn.Theme);
    }

    [Fact]
    public void Create_OnANightOnlyWinterMap_IsAlwaysWinterNight_WhateverIsAsked()
    {
        // The Christmas map (map-settings night="always", one winter file): no look to pick, owner request of 2026-11-02.
        var christmas = new Arena.Contracts.Maps.MapInfoDto("christmas_winter", "map_christmas", "WINTER", "Christmas",
            new Arena.Contracts.Garage.LocalizedTextDto("Christmas", "Christmas"), [BattleMode.DM, BattleMode.TDM], 20, 1, 31,
            "Christmas/map_christmas_winter.xml", "", NightOnly: true);
        var service = new BattleService(new Arena.Server.Maps.MapCatalog([christmas]), new BattlesOptions { EmptyTtlSeconds = 20 }, _clock);
        var index = 0;
        foreach (var asked in new[] { "SUMMER", "AUTUMN", "STORM", "WINTER" })
        {
            foreach (var night in new bool?[] { false, true, null })
            {
                var battle = service.Create(HostId + index++, new CreateBattleRequest("christmas_winter", "DM", 8, asked, night, "c"), HighRank).Battle!;
                Assert.Equal(BattleTheme.WINTER, battle.Theme);
                Assert.True(battle.Night, $"{asked} {night}");
            }
        }
    }

    [Fact]
    public void Create_OnAHalloweenEntry_TakesItsOwnLook_AndItsNightIsTheNightFlag()
    {
        // A HALLOWEEN catalog entry (a map XML whose <map-settings> says theme="halloween"; none ships today, so a synthetic
        // catalog): two modes only, no flags and no control points.
        var halloween = new Arena.Contracts.Maps.MapInfoDto("halloween_2016_halloween", "map_halloween_2016", "HALLOWEEN", "Halloween 2016",
            new Arena.Contracts.Garage.LocalizedTextDto("Halloween 2016", "Хэллоуин 2016"), [BattleMode.DM, BattleMode.TDM], 16, 1, 31,
            "Halloween2016/map_halloween_2016.xml", "");
        var service = new BattleService(new Arena.Server.Maps.MapCatalog([halloween]), new BattlesOptions { EmptyTtlSeconds = 20 }, _clock);

        // Any theme a client asks for on the HALLOWEEN entry becomes its one look; the night flag is the player's (the
        // ash of the map falls on the night only: owner request of 2026-10-15).
        var night = service.Create(HostId, new CreateBattleRequest("halloween_2016_halloween", "DM", 8, "SUMMER", true, "h"), HighRank).Battle!;
        Assert.Equal(BattleTheme.HALLOWEEN, night.Theme);
        Assert.True(night.Night);
        var day = service.Create("p-other", new CreateBattleRequest("halloween_2016_halloween", "TDM", 8, "WINTER", false, "d"), HighRank).Battle!;
        Assert.Equal(BattleTheme.HALLOWEEN, day.Theme);
        Assert.False(day.Night);

        // The entry has no capture-the-flag mode.
        Assert.Equal(ErrorCodes.InvalidMode,
            service.Create(HostId, new CreateBattleRequest("halloween_2016_halloween", "CTF", 8, null, null), HighRank).ErrorCode);
    }

    [Fact]
    public void Create_WithEverySetting_PublishesThemOnTheBattle()
    {
        var request = new CreateBattleRequest(Polygon, "CTF", 10, "WINTER", false, "Flags",
            TimeLimitSeconds: 1200, ScoreLimit: 7, MinRank: 2, MaxRank: 9, AutoBalance: false, FriendlyFire: true,
            PrivateBattle: true, ProBattle: true, Bonuses: true, EquipmentChange: false,
            Format: "parkour", GoldDropZones: false, Protection: true, DominationMode: true);

        var service = NewService();
        var battle = service.Create(HostId, request, Sergeant).Battle!;

        Assert.Equal(10, battle.MaxPlayers);
        Assert.Equal(1200, battle.TimeLimitSeconds);
        Assert.Equal(7, battle.ScoreLimit);
        Assert.Equal(2, battle.MinRank);
        Assert.Equal(9, battle.MaxRank);
        Assert.False(battle.AutoBalance);
        Assert.True(battle.FriendlyFire);
        Assert.True(battle.PrivateBattle);
        Assert.True(battle.ProBattle);
        Assert.True(battle.Bonuses);
        Assert.False(battle.EquipmentChange);
        Assert.Equal(BattleFormat.PARKOUR, battle.Format);
        Assert.False(battle.GoldDropZones);
        Assert.True(battle.Protection);
        Assert.True(battle.DominationMode);                  // CTF: stored only, NOT IMPLEMENTED

        // Every later snapshot carries the same settings.
        PlayerRefDto[] none = [];
        Assert.Equal(battle with { Red = none, Blue = none }, service.TryGet(battle.Id)! with { Red = none, Blue = none });
        Assert.Equal(1200, Assert.Single(service.Snapshot()).TimeLimitSeconds);
    }

    [Fact]
    public void Create_Deathmatch_HasNoTeamOptions()
    {
        var battle = NewService().Create(HostId,
            new CreateBattleRequest(Polygon, "DM", 8, null, null, AutoBalance: true, FriendlyFire: true), Sergeant).Battle!;

        Assert.False(battle.AutoBalance);
        Assert.False(battle.FriendlyFire);
    }

    // ── limits (LobbyManager.java:618-636, :808-811, :1052-1055) ─────────────────

    [Theory]
    [InlineData(0, 0, 900, 0)]          // neither limit → the default time, for EVERY mode (CTF/CP unit bug fixed)
    [InlineData(-60, 0, 900, 0)]
    [InlineData(0, 5, 0, 5)]            // a score limit alone is a valid battle with no time limit
    [InlineData(60, 0, 60, 0)]
    [InlineData(60_000, 0, 59_940, 0)]  // 999 minutes at most
    [InlineData(600, 5_000, 600, 999)]  // 999 at most
    public void Create_ClampsTheLimitsLikeTheReference(int time, int score, int expectedTime, int expectedScore)
    {
        foreach (var mode in new[] { "DM", "TDM", "CTF", "CP" })
        {
            var battle = NewService().Create(HostId,
                Request(mode) with { TimeLimitSeconds = time, ScoreLimit = score }, Sergeant).Battle!;

            Assert.Equal(expectedTime, battle.TimeLimitSeconds);
            Assert.Equal(expectedScore, battle.ScoreLimit);
        }
    }

    // ── player count (LobbyManager.java:615-624, :1049-1058) ─────────────────────

    [Theory]
    [InlineData("DM", 5, 5)]      // odd is fine in a DM
    [InlineData("DM", 1, 2)]
    [InlineData("DM", 99, 16)]
    [InlineData("TDM", 7, 6)]     // team size 3
    [InlineData("TDM", 1, 2)]     // team size at least 1
    [InlineData("TDM", 0, 2)]
    [InlineData("CTF", 99, 16)]   // team size at most map / 2 — the reference's 2x bug is not copied
    [InlineData("CP", 16, 16)]
    public void Create_ClampsThePlayerCount(string mode, int requested, int expected)
    {
        var battle = NewService().Create(HostId, Request(mode, requested), Sergeant).Battle!;

        Assert.Equal(expected, battle.MaxPlayers);
    }

    // ── rank range (LobbyManager.java:612-614, :628-639) ─────────────────────────

    [Fact]
    public void Create_WithMaxRankBelowMinRank_RaisesMaxToMin()
    {
        var battle = NewService().Create(HostId, Request() with { MinRank = 3, MaxRank = 1 }, 3).Battle!;

        Assert.Equal(3, battle.MinRank);
        Assert.Equal(3, battle.MaxRank);
    }

    [Theory]
    [InlineData(1, 40)]  // above 31
    [InlineData(0, 5)]   // below rank 1
    [InlineData(5, 9)]   // does not contain the creator (a Sergeant, 4)
    [InlineData(1, 3)]   // nor this
    public void Create_WithARangeTheServerRefuses_ReturnsInvalidRankRange(int min, int max)
    {
        var service = NewService();

        var result = service.Create(HostId, Request() with { MinRank = min, MaxRank = max }, Sergeant);

        Assert.Equal(ErrorCodes.InvalidRankRange, result.ErrorCode);
        Assert.Equal(0, service.Count);
    }

    [Fact]
    public void Create_WithARangeAboveTheMapsMaximum_ReturnsInvalidRankRange()
    {
        // Zone allows ranks 11..30.
        var result = NewService().Create(HostId, Request(map: Zone) with { MinRank = 11, MaxRank = 31 }, 20);

        Assert.Equal(ErrorCodes.InvalidRankRange, result.ErrorCode);
    }

    [Fact]
    public void Create_OnAMapAboveTheCreatorsRank_IsRefused()
    {
        // Zone starts at rank 11: a Sergeant cannot even ask for its default range.
        var result = NewService().Create(HostId, Request(map: Zone), Sergeant);

        Assert.Equal(ErrorCodes.InvalidRankRange, result.ErrorCode);
        Assert.True(NewService().Create(HostId, Request(map: Zone), 11).IsSuccess);
    }

    // ── format (LobbyManager.java:608-610; CreateBattleForm.as:648-673) ──────────

    [Theory]
    [InlineData("XP_BP", BattleFormat.XP_BP, false)]
    [InlineData("xp", BattleFormat.XP, false)]
    [InlineData(" BP ", BattleFormat.BP, false)]
    [InlineData("PARKOUR", BattleFormat.PARKOUR, true)]
    [InlineData("NONE", BattleFormat.NONE, true)]
    [InlineData("hr", BattleFormat.NONE, true)]  // not a format: falls back like the theme
    [InlineData("1", BattleFormat.NONE, true)]   // numbers are not names
    [InlineData(null, BattleFormat.NONE, true)]
    public void Create_Format_DecidesEquipmentChange(string? raw, BattleFormat expected, bool optionKept)
    {
        var battle = NewService().Create(HostId,
            Request() with { Format = raw, EquipmentChange = true }, Sergeant).Battle!;

        Assert.Equal(expected, battle.Format);
        Assert.Equal(optionKept, battle.EquipmentChange);
    }

    // ── PRO and bonuses (CreateBattleForm.as:534-545; BattlefieldModel.java:112-115) ──
    // Since the map settings of 2026-09-24 "Bonus boxes" and "Supplies" (PRO) are independent; only a request that does
    // not name bonuses keeps the reference coupling (bonuses = !PRO).

    [Theory]
    [InlineData(null, null, false, true)]
    [InlineData(false, null, false, true)]   // not PRO, bonuses not named: they drop
    [InlineData(false, false, false, false)] // Bonus boxes: Off in a normal battle — no crates, no gold
    [InlineData(false, true, false, true)]
    [InlineData(true, null, true, false)]    // an old request ticking PRO unticks Bonuses
    [InlineData(true, false, true, false)]
    [InlineData(true, true, true, true)]     // Supplies Off, Bonus boxes On
    public void Create_ProAndBonuses(bool? pro, bool? bonuses, bool expectedPro, bool expectedBonuses)
    {
        var service = NewService();
        var battle = service.Create(HostId, Request() with { ProBattle = pro, Bonuses = bonuses }, Sergeant).Battle!;

        Assert.Equal(expectedPro, battle.ProBattle);
        Assert.Equal(expectedBonuses, battle.Bonuses);
        Assert.Equal(expectedBonuses, service.SettingsOf(battle.Id)!.BonusesEnabled);
        Assert.Equal(expectedBonuses, GoldBoxService.BonusesEnabled(battle));
    }

    // ── map settings per mode (owner request of 2026-09-24; BATTLE_SPEC.md §8.1) ──
    // A setting a mode does not offer takes its "outside" value whatever the request says, so a value picked under another
    // mode is never applied: domination mode is CTF-only, autobalance and friendly fire team-only.

    [Theory]
    [InlineData("DM", true, false, false, false)]
    [InlineData("DM", false, false, false, false)]
    [InlineData("TDM", true, false, true, true)]
    [InlineData("CP", true, false, true, true)]
    [InlineData("CTF", true, true, true, true)]
    [InlineData("CTF", false, false, false, false)]
    public void Create_MapSettings_AreNormalisedPerMode(string mode, bool sent, bool domination, bool autoBalance, bool friendlyFire)
    {
        var request = Request(mode, maxPlayers: 8) with
        {
            DominationMode = sent, AutoBalance = sent, FriendlyFire = sent, GoldDropZones = sent, Protection = sent,
        };
        var battle = NewService().Create(HostId, request, Sergeant).Battle!;

        Assert.Equal(domination, battle.DominationMode);
        Assert.Equal(autoBalance, battle.AutoBalance);
        Assert.Equal(friendlyFire, battle.FriendlyFire);
        // Goldboxes and Protection are offered in every mode: what was sent is kept.
        Assert.Equal(sent, battle.GoldDropZones);
        Assert.Equal(sent, battle.Protection);
    }

    [Fact]
    public void Create_MapSettings_AreStoredWithTheBattle_ForTheGameplayGatesToRead()
    {
        var service = NewService();
        var dm = service.Create(HostId, Request("DM") with { GoldDropZones = false, Bonuses = false }, Sergeant).Battle!;
        var settings = service.SettingsOf(dm.Id)!;

        Assert.False(settings.GoldDropZones);
        Assert.False(settings.BonusesEnabled);
        Assert.False(settings.ProBattle);
        var clock = Assert.Single(service.RoundClocks());
        Assert.False(clock.GoldDropZones);
        Assert.False(clock.BonusesEnabled);
    }

    // ── the Recruit ban (LobbyManager.java:570-575) ──────────────────────────────

    [Fact]
    public void Create_ByARecruit_IsRefused_UnlessTheServerAllowsIt()
    {
        var strict = NewService();
        var refused = strict.Create(HostId, Request(), BattleService.RecruitRank);
        Assert.Equal(ErrorCodes.CreateRankTooLow, refused.ErrorCode);
        Assert.Equal(0, strict.Count);

        var lenient = NewService(allowRecruitCreate: true);
        Assert.True(lenient.Create(HostId, Request(), BattleService.RecruitRank).IsSuccess);
        Assert.True(NewService().Create(HostId, Request(), 2).IsSuccess); // a Private may
    }

    // ── the flood limit (LobbyManager.java:576-589) ──────────────────────────────

    [Fact]
    public void Create_AFourthBattleWithinFiveMinutesOfTheLast_IsRefused_ThenAllowedOnceFiveMinutesPass()
    {
        var service = NewService();
        for (var i = 0; i < BattleService.CreateFloodLimit; i++)
        {
            Assert.True(service.Create(HostId, Request(), Sergeant).IsSuccess);
            _clock.Advance(TimeSpan.FromMinutes(4)); // every creation is within five minutes of the previous one
        }

        // Four minutes after the third: still inside the window of the LAST creation.
        Assert.Equal(ErrorCodes.CreateFlood, service.Create(HostId, Request(), Sergeant).ErrorCode);

        // Exactly five minutes after the last is still inside (`<= 300000L`); a millisecond later the chain starts over.
        _clock.Advance(TimeSpan.FromMinutes(1));
        Assert.Equal(ErrorCodes.CreateFlood, service.Create(HostId, Request(), Sergeant).ErrorCode);
        _clock.Advance(TimeSpan.FromMilliseconds(1));
        Assert.True(service.Create(HostId, Request(), Sergeant).IsSuccess);
        Assert.Equal(4, service.Count);
    }

    [Fact]
    public void Create_TheFloodLimitIsPerPlayer_AndARefusedCreateDoesNotCount()
    {
        var service = NewService();

        // Three refused creates (unknown map) count for nothing…
        for (var i = 0; i < 3; i++)
        {
            Assert.Equal(ErrorCodes.MapNotFound, service.Create(HostId, Request(map: "nope"), Sergeant).ErrorCode);
        }

        // …so three real ones still go through, and another player is not affected by them.
        for (var i = 0; i < BattleService.CreateFloodLimit; i++)
        {
            Assert.True(service.Create(HostId, Request(), Sergeant).IsSuccess);
        }

        Assert.Equal(ErrorCodes.CreateFlood, service.Create(HostId, Request(), Sergeant).ErrorCode);
        Assert.True(service.Create("p-other", Request(), Sergeant).IsSuccess);
    }

    [Fact]
    public void Create_FloodMemory_IsPrunedOnceTheWindowHasPassed()
    {
        var service = NewService();
        service.Create(HostId, Request(), Sergeant);
        service.Create("p-other", Request(), Sergeant);
        Assert.Equal(2, service.CreateFloodEntryCount);

        _clock.Advance(BattleService.CreateFloodWindow + TimeSpan.FromSeconds(1));
        service.Create("p-third", Request(), Sergeant);

        Assert.Equal(1, service.CreateFloodEntryCount); // only the new chain is remembered
    }

    [Fact]
    public void Create_WithoutACreator_AppliesNoCreatorRules()
    {
        // The positional overload (tests, tools): no Recruit ban, no flood limit.
        var service = NewService();
        for (var i = 0; i < 5; i++)
        {
            Assert.True(service.Create(HostId, Polygon, "DM", 4).IsSuccess);
        }
    }

    // ── the empty-battle TTL (BattlesGC.java:17) ─────────────────────────────────

    [Fact]
    public void EmptyBattles_AreRemovedAfterTwentySeconds_ByDefault()
    {
        Assert.Equal(20, new BattlesOptions().EmptyTtlSeconds);
        var service = new BattleService(TestMaps.Catalog(), new BattlesOptions(), _clock);
        var battle = service.Create(HostId, Request(), Sergeant).Battle!;

        _clock.Advance(TimeSpan.FromSeconds(19));
        Assert.Empty(service.RemoveExpired());
        _clock.Advance(TimeSpan.FromSeconds(1));
        Assert.Equal(new[] { battle.Id }, service.RemoveExpired().ToArray());
        Assert.Equal(TimeSpan.FromSeconds(1), BattleSweeper.Interval);
    }

    // ── join gating ──────────────────────────────────────────────────────────────

    [Theory]
    [InlineData(1, false)]
    [InlineData(2, true)]
    [InlineData(6, true)]
    [InlineData(7, false)]
    [InlineData(31, false)]
    public void Join_OutsideTheRankRange_IsRefused(int rank, bool allowed)
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("DM") with { MinRank = 2, MaxRank = 6 }, Sergeant).Battle!;

        var result = service.Join(new PlayerRefDto("p-joiner", "Joiner"), battle.Id, Team.Red, rank);

        Assert.Equal(allowed, result.IsSuccess);
        if (!allowed)
        {
            Assert.Equal(ErrorCodes.RankOutOfRange, result.ErrorCode);
        }
    }

    [Fact]
    public void Join_WithoutARank_SkipsTheRankRule()
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("DM") with { MinRank = 2, MaxRank = 6 }, Sergeant).Battle!;

        Assert.True(service.Join(new PlayerRefDto("p-joiner", "Joiner"), battle.Id, Team.Red).IsSuccess);
    }

    [Fact]
    public void Join_Autobalance_RefusesTheLargerTeam_AsTheReferencesPlayButtonsDo()
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("TDM"), Sergeant).Battle!;
        Assert.True(battle.AutoBalance);

        Assert.True(service.Join(Ref("a"), battle.Id, Team.Red, Sergeant).IsSuccess);                    // 0 <= 0
        Assert.Equal(ErrorCodes.TeamUnbalanced, service.Join(Ref("b"), battle.Id, Team.Red, Sergeant).ErrorCode); // 1 > 0
        Assert.True(service.Join(Ref("b"), battle.Id, Team.Blue, Sergeant).IsSuccess);                   // 0 <= 1
        Assert.True(service.Join(Ref("c"), battle.Id, Team.Red, Sergeant).IsSuccess);                    // 1 <= 1
    }

    [Fact]
    public void Join_WithoutAutobalance_FillsOneTeam()
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("TDM") with { AutoBalance = false }, Sergeant).Battle!;

        Assert.True(service.Join(Ref("a"), battle.Id, Team.Red, Sergeant).IsSuccess);
        Assert.True(service.Join(Ref("b"), battle.Id, Team.Red, Sergeant).IsSuccess);
    }

    [Theory]
    [InlineData("XP_BP", "hornet", true)]
    [InlineData("XP_BP", "wasp", true)]
    [InlineData("XP", "hornet", true)]
    [InlineData("XP", "wasp", false)]
    [InlineData("BP", "wasp", true)]
    [InlineData("BP", "hornet", false)]
    public void Join_Format_ChecksTheEquipment(string format, string hull, bool allowed)
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("TDM") with { Format = format }, Sergeant).Battle!;
        var loadout = hull == "hornet" ? HornetRailgun : WaspRailgun;

        var result = service.Join(Ref("a") with { Loadout = loadout }, battle.Id, Team.Red, Sergeant);

        Assert.Equal(allowed, result.IsSuccess);
        if (!allowed)
        {
            Assert.Equal(ErrorCodes.EquipmentMismatch, result.ErrorCode);
        }
    }

    [Fact]
    public void Join_Format_RefusesAnyTurretButRailgun_AndAnUnknownLoadout_InDeathmatchToo()
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("DM") with { Format = "XP_BP" }, Sergeant).Battle!;

        Assert.Equal(ErrorCodes.EquipmentMismatch, service.Join(Ref("a") with { Loadout = WaspSmoky }, battle.Id, Team.Red, Sergeant).ErrorCode);
        Assert.Equal(ErrorCodes.EquipmentMismatch, service.Join(Ref("b"), battle.Id, Team.Red, Sergeant).ErrorCode);
        Assert.True(service.Join(Ref("c") with { Loadout = WaspRailgun }, battle.Id, Team.Red, Sergeant).IsSuccess);
    }

    [Fact]
    public void Join_WithoutAFormat_TakesAnyLoadout()
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("TDM"), Sergeant).Battle!;

        Assert.True(service.Join(Ref("a") with { Loadout = WaspSmoky }, battle.Id, Team.Red, Sergeant).IsSuccess);
        Assert.True(service.Join(Ref("b"), battle.Id, Team.Blue, Sergeant).IsSuccess);
    }

    [Fact]
    public void Join_Deathmatch_HasOneCapacity_SharedByBothBuckets_AndMayBeOdd()
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("DM", 3), Sergeant).Battle!;
        Assert.Equal(3, battle.MaxPlayers);

        Assert.True(service.Join(Ref("a"), battle.Id, Team.Red).IsSuccess);
        Assert.True(service.Join(Ref("b"), battle.Id, Team.Red).IsSuccess); // a DM bucket is not half the battle
        Assert.True(service.Join(Ref("c"), battle.Id, Team.Blue).IsSuccess);
        Assert.Equal(ErrorCodes.TeamFull, service.Join(Ref("d"), battle.Id, Team.Blue).ErrorCode);
        Assert.Equal(ErrorCodes.TeamFull, service.Join(Ref("d"), battle.Id, Team.Red).ErrorCode);
    }

    [Fact]
    public void SettingsOfPlayer_FollowsTheSeat()
    {
        var service = NewService();
        var battle = service.Create(HostId, Request("TDM") with { ProBattle = true }, Sergeant).Battle!;
        Assert.Null(service.SettingsOfPlayer("p-a"));

        service.Join(Ref("a"), battle.Id, Team.Red, Sergeant);
        Assert.True(service.SettingsOfPlayer("p-a")!.ProBattle);

        service.Leave("p-a");
        Assert.Null(service.SettingsOfPlayer("p-a"));
        Assert.Null(service.SettingsOf("no-such-battle"));
    }

    private static PlayerRefDto Ref(string id) => new("p-" + id, id);
}
