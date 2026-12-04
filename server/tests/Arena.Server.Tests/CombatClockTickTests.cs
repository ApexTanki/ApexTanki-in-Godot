using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Perf pass S5: <see cref="CombatService.TickClocks"/> — the 50 ms combat clock's single scan — gives, pass after pass,
/// exactly what <see cref="CombatService.TickBurns"/>, <see cref="CombatService.TickRepairs"/>,
/// <see cref="CombatService.TickRespawns"/> and <see cref="CombatService.TakeDueEquipmentChanges"/> called one after another
/// gave, and leaves every tank in the same state. Two services on two fake clocks live through the same scripted battle:
/// burns to death, a repair kit, self-destructs, a first spawn, respawns and the server's activations, a garage countdown
/// that runs out on a tank on the field and one whose tank leaves the field during it.
/// </summary>
public sealed class CombatClockTickTests
{
    private const string Battle = "b-clock";
    private const string Burner = "p-burner";
    private const string Repaired = "p-repaired";
    private const string Suicide = "p-suicide";
    private const string Garage = "p-garage";
    private const string Joiner = "p-joiner";
    private static readonly string[] Players = [Burner, Repaired, Suicide, Garage, Joiner];
    private static readonly SpawnPoint Point = new(new Vector3Dto(1.0, 0.0, 2.0), 0.5);
    // Seven burn ticks of health: the burner dies on the seventh, after the other clocks have had their turn.
    private static readonly CombatLoadout Vulcan = new("vulcan", 0, "hunter", 0, 7 * CombatService.BurnDamagePerTick);
    private static readonly CombatLoadout Smoky = new("smoky", 0, "hunter", 0, 1_000.0);

    [Fact]
    public async Task OnePass_GivesWhatTheFourPassesGave_AndLeavesTheSameTanks()
    {
        var reference = await Side.CreateAsync();
        var single = await Side.CreateAsync();
        var sawBurn = false;
        var sawHeal = false;
        var sawPrepare = false;
        var sawRespawn = false;
        var sawActivation = false;
        var sawEquipment = false;

        // 24 s of 50 ms passes: long enough for the burner to die and come back, and for every countdown to run out.
        for (var step = 0; step < 480; step++)
        {
            reference.Act(step);
            single.Act(step);
            reference.Clock.AdvanceMilliseconds(50);
            single.Clock.AdvanceMilliseconds(50);

            var burns = reference.Combat.TickBurns().ToArray();
            var repairs = reference.Combat.TickRepairs().ToArray();
            var lifecycle = reference.Combat.TickRespawns((_, _) => Point);
            var equipment = reference.Combat.TakeDueEquipmentChanges().ToArray();
            var tick = single.Combat.TickClocks((_, _) => Point);

            Assert.Equal(burns, tick.Burns.ToArray());
            Assert.Equal(repairs, tick.Repairs.ToArray());
            Assert.Equal(lifecycle.Prepares.ToArray(), tick.Lifecycle.Prepares.ToArray());
            Assert.Equal(lifecycle.Respawns.ToArray(), tick.Lifecycle.Respawns.ToArray());
            Assert.Equal(lifecycle.Activations.ToArray(), tick.Lifecycle.Activations.ToArray());
            Assert.Equal(equipment, tick.EquipmentDue.ToArray());
            foreach (var player in Players)
            {
                Assert.Equal(reference.Combat.TryGetCombatant(player), single.Combat.TryGetCombatant(player));
            }

            sawBurn |= burns.Length > 0;
            sawHeal |= repairs.Length > 0;
            sawPrepare |= lifecycle.Prepares.Length > 0;
            sawRespawn |= lifecycle.Respawns.Length > 0;
            sawActivation |= lifecycle.Activations.Length > 0;
            sawEquipment |= equipment.Length > 0;
        }

        // The script really exercised every step of the clock.
        Assert.True(sawBurn && sawHeal && sawPrepare && sawRespawn && sawActivation && sawEquipment);
    }

    /// <summary>One service on its own clock, and the script both sides run.</summary>
    private sealed class Side
    {
        private Side(CombatService combat, FakeTimeProvider clock)
        {
            Combat = combat;
            Clock = clock;
        }

        public CombatService Combat { get; }

        public FakeTimeProvider Clock { get; }

        public static async Task<Side> CreateAsync()
        {
            var clock = new FakeTimeProvider();
            var combat = new CombatService(new GarageCatalog(), new Loadouts(), timeProvider: clock, damageRoll: (_, max) => max);
            combat.SeedCombatant(Battle, Burner, Vulcan);
            combat.SeedCombatant(Battle, Repaired, Vulcan);
            combat.SeedCombatant(Battle, Suicide, Smoky);
            combat.SeedCombatant(Battle, Garage, Smoky);
            combat.SeedCombatant(Battle, Joiner, Smoky);
            foreach (var player in new[] { Burner, Repaired, Suicide, Garage })
            {
                await combat.SpawnActiveForTestsAsync(Battle, player, CancellationToken.None);
            }

            combat.AwaitFirstSpawn(Battle, Joiner);
            return new Side(combat, clock);
        }

        public void Act(int step)
        {
            switch (step)
            {
                case 0:
                    Combat.SetBurning(Burner, true);
                    Combat.SetBurning(Repaired, true);
                    break;
                case 2:
                    Combat.MarkReady(Battle, Joiner);
                    break;
                case 8:
                    Combat.SetBurning(Repaired, false);
                    break;
                case 9:
                    // Supplies rebuild: a repair kit use is a reservation and a commit (CombatEffects.cs).
                    Assert.Null(Combat.ReserveSupply(Battle, Repaired, SupplyRules.RepairKitId, parkour: false, out var reservation));
                    Assert.NotNull(Combat.CommitSupply(reservation!, new Dictionary<string, int>(), parkour: false));
                    break;
                case 10:
                    Assert.NotNull(Combat.SelfDestruct(Suicide));
                    break;
                case 20:
                    Combat.OfferEquipmentChange(Battle, Garage, 2);
                    break;
                case 30:
                    // Off the field during its countdown: the change is due at once (DECISIONS G4).
                    Assert.NotNull(Combat.SelfDestruct(Garage));
                    break;
                case 150:
                    // The first-spawned tank, on the field by now: its countdown runs out 3 s later.
                    Combat.OfferEquipmentChange(Battle, Joiner, 3);
                    break;
            }
        }
    }

    private sealed class Loadouts : ICombatLoadoutSource
    {
        public Task<CombatLoadout> GetLoadoutAsync(string playerId, CancellationToken cancellationToken)
            => Task.FromResult(playerId is Burner or Repaired ? Vulcan : Smoky);
    }
}
