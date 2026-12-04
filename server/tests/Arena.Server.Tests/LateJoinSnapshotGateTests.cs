using System.Reflection;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;
using static Arena.Server.Tests.Support.BattleTestKit;

namespace Arena.Server.Tests;

/// <summary>
/// Supplies fix pass (rt, late-join race; docs/SUPPLIES_SPEC.md §2.5): the joiner's <c>battle.mine.state</c> and
/// <c>battle.effect.state</c> are taken and sent under the mine and effect publish gates. The joiner is already a battle member
/// when they are built, so a snapshot taken outside its gate could be overtaken by a live broadcast of a newer change, and the
/// client — which replaces its mines / effects with the snapshot wholesale — would keep the stale state. Here the gates are held
/// the way a publisher holds them while it broadcasts, the battle changes meanwhile, and the snapshots must show the change.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class LateJoinSnapshotGateTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly BattleTestKit _kit = new(factory);
    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync() => await _kit.DisposeAsync();

    [Fact]
    public async Task TheMineAndEffectSnapshots_WaitForTheirPublishGates_AndShowWhatChangedMeanwhile()
    {
        var red = await _kit.ConnectAsync("gate_r");
        await _kit.BuyAsync(red, "mine", 1);
        var id = await _kit.CreateAsync(red, "DM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.SpawnAsync(id, red);
        await _kit.PoseAsync(red, new Vector3Dto(30, 0, 30));
        Assert.Equal(MessageTypes.BattleSupplyUsed, (await _kit.UseAsync(red, "mine", 1)).Type);
        var joiner = await _kit.ConnectAsync("gate_j");

        var hub = _kit.Service<WebSocketHub>();
        var mineGate = Gate(hub, "_minePublishGate");
        var effectGate = Gate(hub, "_effectPublishGate");
        await mineGate.WaitAsync(Ct);
        await effectGate.WaitAsync(Ct);
        Task<List<WsFrame>> joining;
        try
        {
            joining = _kit.JoinAsync(joiner, id, "red");
            await Task.Delay(300, Ct); // the join handler has reached the mine snapshot by now
            Assert.False(joining.IsCompleted, "the join sequence waits for the mine gate");
            // What a publisher holding the gates would be broadcasting: red's mine goes, a crate's nitro starts on red.
            Assert.Single(hub.Mines.RemoveOwner(id, red.Id, MineRemovedReasons.Leave));
            Assert.True(_kit.Service<CombatService>().ApplyDropEffect(id, red.Id, EffectIds.Nitro));
        }
        finally
        {
            mineGate.Release();
            effectGate.Release();
        }

        var frames = await joining;
        Assert.DoesNotContain(frames, f => f.Type == MessageTypes.BattleMineState); // taken after the removal: no mine left
        var effectState = Read<BattleEffectStatePayload>(Assert.Single(frames, f => f.Type == MessageTypes.BattleEffectState));
        var nitro = Assert.Single(effectState.Effects);
        Assert.Equal((red.Id, EffectIds.Nitro), (nitro.PlayerId, nitro.Effect)); // taken after the crate's effect started
    }

    private static SemaphoreSlim Gate(WebSocketHub hub, string field)
        => (SemaphoreSlim)typeof(WebSocketHub).GetField(field, BindingFlags.Instance | BindingFlags.NonPublic)!.GetValue(hub)!;
}
