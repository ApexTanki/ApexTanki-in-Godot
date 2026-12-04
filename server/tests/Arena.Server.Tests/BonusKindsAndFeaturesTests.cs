using Arena.Contracts.Battles;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Maps;
using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The create form's Bonus boxes and Features groups (owner request of 2026-10-10): which supply crates a battle lets drop
/// (<see cref="BattleSettings.BonusKinds"/>, the form's four boxes: repair kit, double armor, double damage, double speed),
/// the "all unticked switches Bonus boxes off" rule the server keeps as the form does, Flashbang and Overdrive,
/// and the crate roll that draws only from the allowed kinds.
/// </summary>
public sealed class BonusKindsAndFeaturesTests
{
    private const string HostId = "p-host";
    private const int Sergeant = 4;

    private readonly FakeTimeProvider _clock = new();

    private BattleService NewService() => new(TestMaps.Catalog(), new BattlesOptions(), _clock);

    private static CreateBattleRequest Request(string mode = "DM") => new(TestMaps.Default, mode, 8, null, null);

    private BattleDto Create(CreateBattleRequest request) => NewService().Create(HostId, request, Sergeant).Battle!;

    // ── the settings ─────────────────────────────────────────────────────────

    [Fact]
    public void Create_WithoutTheNewFields_AllowsEveryCrateAndEveryFeature()
    {
        var battle = Create(Request());

        Assert.True(battle.Bonuses);
        Assert.Equal(["health", "double_armor", "double_damage", "nitro"], battle.BonusKinds);
        Assert.True(battle.Flashbang);
        Assert.True(battle.Overdrive);
    }

    [Fact]
    public void Create_KeepsTheKnownKinds_OnceEach_InTheFormsOrder_AndDropsTheRest()
    {
        var battle = Create(Request() with { BonusKinds = ["nitro", "HEALTH", "nitro", "gold", "bogus", ""] });

        Assert.True(battle.Bonuses);
        Assert.Equal(["health", "nitro"], battle.BonusKinds);
    }

    [Fact]
    public void Create_WithEveryBoxUnticked_SwitchesBonusBoxesOff()
    {
        var battle = Create(Request() with { Bonuses = true, BonusKinds = [] });

        Assert.False(battle.Bonuses);
        Assert.Empty(battle.BonusKinds!);
    }

    [Fact]
    public void Create_WithOnlyUnknownKinds_SwitchesBonusBoxesOff()
    {
        // "gold" is the Goldboxes setting's, not a bonus box.
        var battle = Create(Request() with { BonusKinds = ["gold", "crystal"] });

        Assert.False(battle.Bonuses);
        Assert.Empty(battle.BonusKinds!);
    }

    [Fact]
    public void Create_WithBonusBoxesOff_HasNoKinds_WhateverWasSent()
    {
        var battle = Create(Request() with { Bonuses = false, BonusKinds = ["health", "nitro"] });

        Assert.False(battle.Bonuses);
        Assert.Empty(battle.BonusKinds!);
    }

    [Fact]
    public void Create_ProBattleWithoutAnExplicitBonusFlag_KeepsTheReferenceCoupling_AndNoKinds()
    {
        // PRO unticks Bonuses when the request says nothing about them (CreateBattleForm.as:543); the kinds follow.
        var battle = Create(Request() with { ProBattle = true });

        Assert.False(battle.Bonuses);
        Assert.Empty(battle.BonusKinds!);
    }

    [Theory]
    [InlineData("DM")]
    [InlineData("TDM")]
    [InlineData("CTF")]
    [InlineData("CP")]
    public void Create_TheFeatures_AreTheCreatorsChoice_InEveryMode(string mode)
    {
        var battle = Create(Request(mode) with { Flashbang = false, Overdrive = true });

        Assert.False(battle.Flashbang);
        Assert.True(battle.Overdrive);

        var other = Create(Request(mode) with { Flashbang = true, Overdrive = false });

        Assert.True(other.Flashbang);
        Assert.False(other.Overdrive);
    }

    [Fact]
    public void TheSettingsRecord_BuiltWithoutTheList_AllowsEveryKind()
    {
        // A BattleSettings value that predates the list (default) must behave like every battle did before the setting.
        var settings = BattleSettings.Default with { BonusKinds = default };

        Assert.Equal(BattleSettings.AllBonusKinds, settings.EnabledBonusKinds);
        Assert.Empty((settings with { Bonuses = false }).EnabledBonusKinds);
    }

    // ── the crate roll ───────────────────────────────────────────────────────

    /// <summary>The roll harness of SupplyCrateTests: scripted RNG, regions of every kind, one battle on a manual clock.</summary>
    public sealed class Roll
    {
        private const string MapId = "kindsmap";
        private const string BattleId = "b-kinds";
        private readonly ManualClock _clock = new();
        private readonly Queue<int> _ints = new();
        private readonly GoldBoxService _service;

        public Roll()
        {
            BonusRegionDefinition[] regions =
            [
                Region(0, "health"), Region(1, "nitro"), Region(2, "double_armor"), Region(3, "double_damage"),
            ];
            _service = new GoldBoxService(new BonusRegionCatalog([new MapBonusRegions(MapId, regions)]), _clock,
                random: () => 0.0, nextInt: _ => _ints.Count > 0 ? _ints.Dequeue() : 0, nextBool: () => true);
        }

        /// <summary>Makes the battle's match with <paramref name="kinds"/> (null = a record without the field) and rolls once.</summary>
        private string[] RollOnce(IReadOnlyList<string>? kinds, int draw)
        {
            var dto = new BattleDto(BattleId, MapId, "Kinds", BattleMode.CTF, 8, "host", DateTime.UtcNow,
                [new("p0", "P0")], [], Bonuses: true, BonusKinds: kinds);
            _service.TickLive([BattleClockInfo.Of(dto)], _ => 1);
            _service.TakeEvents();
            _ints.Enqueue(draw);
            _ints.Enqueue(1); // one crate
            _service.RollSupplies(BattleId, memberCount: 1);
            return [.. _service.TakeEvents().Select(e => ((BonusSpawnedPayload)e.Payload).Kind)];
        }

        [Fact]
        public void WithEveryKindAllowed_TheDrawIsTheReferences()
        {
            // RollKinds is [nitro, double_armor, health, double_damage, nitro]: draw 2 is health, as before the setting.
            Assert.Equal([BonusKinds.Health], RollOnce(null, 2));
        }

        [Fact]
        public void AnExplicitFullList_IsTheSameAsNoList()
        {
            Assert.Equal([BonusKinds.DoubleArmor], RollOnce(BattleSettings.AllBonusKinds, 1));
        }

        [Fact]
        public void WithOneKindAllowed_OnlyThatKindDrops()
        {
            Assert.Equal([BonusKinds.DoubleDamage], RollOnce([BonusKinds.DoubleDamage], 0));
        }

        [Theory]
        [InlineData(0, BonusKinds.Nitro)]
        [InlineData(1, BonusKinds.Health)]
        [InlineData(2, BonusKinds.Nitro)] // nitro keeps its double weight
        public void WithTwoKindsAllowed_TheDrawIsMadeAmongThem(int draw, string expected)
        {
            Assert.Equal([expected], RollOnce([BonusKinds.Health, BonusKinds.Nitro], draw));
        }

        [Fact]
        public void WithNoKindAllowed_NothingDrops()
        {
            Assert.Empty(RollOnce([], 0));
        }

        private static BonusRegionDefinition Region(int index, params string[] types)
            => new(index, types, ["CTF"], new Vector3Dto(index * 10, 0, 0), new Vector3Dto((index * 10) + 5, 1, 5),
                new Vector3Dto((index * 10) + 2.5, 3, 2.5));
    }
}
