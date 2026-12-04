using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Contracts.Chat;
using Arena.Server.Garage.Containers;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Xunit;
using static Arena.Server.Tests.Support.BattleTestKit;

namespace Arena.Server.Tests;

/// <summary>
/// Containers from the sky over the real hub (owner request of 2026-10-14: "like the gold box — the siren first, then it drops —
/// sometimes a gold box, sometimes a container"; docs/DROP_ZONES_SPEC.md §11, docs/PROTOCOL.md): a fund drop rolled as a container
/// goes out as <c>battle.notice</c> <c>container_soon</c> then <c>battle.gold.announced</c> with <c>kind</c> container; 28 s later
/// <c>battle.bonus.spawned</c> (kind container) falls; the first valid <c>battle.bonus.take</c> names the taker in
/// <c>battle.bonus.taken</c> (kind <c>container</c>, 0 crystals, no effect) with the "has taken the container" line, and exactly
/// one default container lands in the TAKER's garage and nobody else's. The roll is forced for these tests only
/// (<see cref="ArenaWebApplicationFactory.ContainerDrops"/>).
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class ContainerDropWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly BattleTestKit _kit = new(factory);
    private CancellationToken Ct => _kit.Ct;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        factory.ContainerDrops = static () => false;
        await _kit.DisposeAsync();
    }

    [Fact]
    public async Task AContainerFundDrop_IsAnnouncedWithTheSiren_FallsAfter28Seconds_AndAddsOneToTheTakersGarage()
    {
        var red = await _kit.ConnectAsync("cont_r");
        var blue = await _kit.ConnectAsync("cont_b");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.JoinAsync(blue, id, "blue");
        await _kit.SpawnAsync(id, red);
        await _kit.SpawnAsync(id, blue);

        // The fund reaches the gold threshold (140 in a team battle); this drop is rolled as a container.
        var gold = _kit.Service<WebSocketHub>().Gold;
        while (!gold.HasMatch(id)) await Task.Delay(20, Ct);
        factory.ContainerDrops = static () => true;
        gold.ApplyFund(_kit.Service<BattleService>().TryGet(id)!, 140);
        factory.ContainerDrops = static () => false;

        // The line (and with it the siren) first, then the announcement carrying the kind.
        var frames = await ReceiveUntilAsync(red, f => f.Type == MessageTypes.BattleGoldAnnounced);
        var soon = frames.FindIndex(f => f.Type == MessageTypes.BattleNotice && f.GetString("kind") == BattleNoticeKinds.ContainerSoon);
        Assert.True(soon >= 0 && soon < frames.Count - 1, string.Join(", ", frames.Select(f => f.Type)));
        Assert.DoesNotContain(frames, f => f.Type == MessageTypes.BattleNotice && f.GetString("kind") == BattleNoticeKinds.GoldSoon);
        var announced = Read<GoldAnnouncedPayload>(frames[^1]);
        Assert.Equal((BonusKinds.Container, TestMaps.LowGoldRegionIndex, GoldBoxService.AnnounceToDropMs, GoldSources.Fund),
            (announced.Kind, announced.RegionIndex, announced.DropInMs, announced.Source));
        Assert.StartsWith("container_", announced.BonusId);
        Assert.Equal(announced.BonusId, Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleGoldAnnounced, Ct)).BonusId);

        // 28 s later it is released from the region's release point under its parachute, for everyone.
        factory.GoldClock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        var spawned = Read<BonusSpawnedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusSpawned, Ct));
        Assert.Equal((announced.BonusId, BonusKinds.Container, GoldBoxService.LifetimeMs, 0),
            (spawned.BonusId, spawned.Kind, spawned.LifetimeMs, spawned.AgeMs));

        // Blue drives onto it (the low region's box is released 1 m up on the test maps).
        await _kit.PoseAsync(blue, TestMaps.LowGoldPosition);
        await WsTest.SendAsync(blue.Socket, MessageTypes.BattleBonusTake, new { bonusId = spawned.BonusId }, Ct);

        var taking = await ReceiveUntilAsync(red, f => f.Type == MessageTypes.BattleBonusTaken);
        var takenLine = taking.FindIndex(f => f.Type == MessageTypes.BattleNotice && f.GetString("kind") == BattleNoticeKinds.ContainerTaken);
        Assert.True(takenLine >= 0, string.Join(", ", taking.Select(f => f.Type)));
        Assert.Equal(blue.Id, taking[takenLine].GetString("playerId"));
        Assert.DoesNotContain(taking, f => f.Type == MessageTypes.BattleEffectStarted); // a container gives no effect
        var taken = Read<BonusTakenPayload>(taking[^1]);
        Assert.Equal((spawned.BonusId, BonusKinds.Container, blue.Id, 0), (taken.BonusId, taken.Kind, taken.PlayerId, taken.Crystals));

        // The garage of the taker has one more; the other tank's is as it was.
        await WaitForContainersAsync(blue, ContainerCatalog.StarterGrantCount + 1);
        Assert.Equal(ContainerCatalog.StarterGrantCount, await ContainersOfAsync(red));

        // A second take of the same box wins nothing and grants nothing.
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleBonusTake, new { bonusId = spawned.BonusId }, Ct);
        Assert.Equal(ErrorCodes.BonusNotFound,
            Read<BonusRefusedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusRefused, Ct)).Code);
        await Task.Delay(300, Ct);
        Assert.Equal(ContainerCatalog.StarterGrantCount + 1, await ContainersOfAsync(blue));
        Assert.Equal(ContainerCatalog.StarterGrantCount, await ContainersOfAsync(red));
    }

    [Fact]
    public async Task AFundDropNotRolledAsAContainer_IsTheOrdinaryGoldBox()
    {
        var red = await _kit.ConnectAsync("cont_o");
        var id = await _kit.CreateAsync(red, "TDM");
        await _kit.JoinAsync(red, id, "red");
        await _kit.SpawnAsync(id, red);
        var gold = _kit.Service<WebSocketHub>().Gold;
        while (!gold.HasMatch(id)) await Task.Delay(20, Ct);

        factory.ContainerDrops = static () => false;
        gold.ApplyFund(_kit.Service<BattleService>().TryGet(id)!, 140);
        var frames = await ReceiveUntilAsync(red, f => f.Type == MessageTypes.BattleGoldAnnounced);
        Assert.Contains(frames, f => f.Type == MessageTypes.BattleNotice && f.GetString("kind") == BattleNoticeKinds.GoldSoon);
        Assert.DoesNotContain(frames, f => f.Type == MessageTypes.BattleNotice && f.GetString("kind") == BattleNoticeKinds.ContainerSoon);
        Assert.Equal(BonusKinds.Gold, Read<GoldAnnouncedPayload>(frames[^1]).Kind);
    }

    // ── /dropcont (owner request of 2026-10-14) ────────────────────────────────────────────────────────────────────────

    [Fact]
    public async Task DropCont_IsUnknownForAPlayer_AndDropsNothing()
    {
        var player = await _kit.ConnectAsync("dcont_p");
        var id = await _kit.CreateAsync(player, "TDM");
        await _kit.JoinAsync(player, id, "red");

        await WsTest.SendAsync(player.Socket, MessageTypes.BattleChatSend, new { text = "/dropcont" }, Ct);

        var reply = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleChatSystem, Ct);
        Assert.Equal(ChatSystemCodes.UnknownCommand, reply.GetString("code"));
        Assert.Null(_kit.Service<WebSocketHub>().Gold.Snapshot(id)); // nothing announced
    }

    [Fact]
    public async Task DropCont_ByAnAdmin_AnnouncesContainersLikeGold_ForEveryone_AndTheyFall()
    {
        var admin = await _kit.ConnectAsync("dcont_a");
        var other = await _kit.ConnectAsync("dcont_o");
        Assert.NotNull(await _kit.Service<PlayerRepository>().SetRoleAsync(admin.Auth.Player.Username, PlayerRoles.Admin, Ct));
        var id = await _kit.CreateAsync(admin, "TDM");
        await _kit.JoinAsync(admin, id, "red");
        await _kit.JoinAsync(other, id, "blue");
        await _kit.SpawnAsync(id, admin);
        await _kit.SpawnAsync(id, other);

        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleChatSend, new { text = "/dropcont 2" }, Ct);

        // Both test-map gold regions: two announcements, each after its own container_soon line, source "command".
        var seen = new List<GoldAnnouncedPayload>();
        var lines = 0;
        while (seen.Count < 2)
        {
            var frame = await WsTest.ReceiveFrameAsync(other.Socket, Ct);
            if (frame.Type == MessageTypes.BattleNotice && frame.GetString("kind") == BattleNoticeKinds.ContainerSoon) lines++;
            if (frame.Type == MessageTypes.BattleGoldAnnounced) seen.Add(Read<GoldAnnouncedPayload>(frame));
        }

        Assert.Equal(2, lines);
        Assert.All(seen, p => Assert.Equal((BonusKinds.Container, GoldSources.Command, GoldBoxService.AnnounceToDropMs),
            (p.Kind, p.Source, p.DropInMs)));
        Assert.Equal(2, seen.Select(p => p.BonusId).Distinct().Count());

        factory.GoldClock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        var spawned = Read<BonusSpawnedPayload>(await WsTest.ReceiveTypeAsync(other.Socket, MessageTypes.BattleBonusSpawned, Ct));
        Assert.Equal(BonusKinds.Container, spawned.Kind);

        // A command with no free region left answers no_gold_region, and a bad count invalid_number (the chat's own 500 ms
        // window sits between two commands).
        await Task.Delay(600, Ct);
        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleChatSend, new { text = "/dropcont" }, Ct);
        Assert.Equal(ChatSystemCodes.NoGoldRegion,
            (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleChatSystem, Ct)).GetString("code"));
        await Task.Delay(600, Ct);
        await WsTest.SendAsync(admin.Socket, MessageTypes.BattleChatSend, new { text = "/dropcont x" }, Ct);
        Assert.Equal(ChatSystemCodes.InvalidNumber,
            (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.BattleChatSystem, Ct)).GetString("code"));
    }

    [Fact]
    public async Task DropCont_ByAnAdminInTheLobby_IsNotInBattle()
    {
        var admin = await _kit.ConnectAsync("dcont_l");
        Assert.NotNull(await _kit.Service<PlayerRepository>().SetRoleAsync(admin.Auth.Player.Username, PlayerRoles.Admin, Ct));

        await WsTest.SendAsync(admin.Socket, MessageTypes.ChatSend, new { text = "/dropcont" }, Ct);

        var reply = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal(ChatSystemCodes.NotInBattle, reply.GetString("code"));
    }

    // ── helpers ────────────────────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>Every frame up to and including the first one <paramref name="stop"/> accepts.</summary>
    private async Task<List<WsFrame>> ReceiveUntilAsync(TestPlayer player, Func<WsFrame, bool> stop)
    {
        var frames = new List<WsFrame>();
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(player.Socket, Ct);
            frames.Add(frame);
        }
        while (!stop(frame));
        return frames;
    }

    private async Task WaitForContainersAsync(TestPlayer player, int expected)
    {
        for (var attempt = 0; attempt < 100; attempt++)
        {
            if (await ContainersOfAsync(player) == expected) return;
            await Task.Delay(50, Ct);
        }

        Assert.Equal(expected, await ContainersOfAsync(player));
    }

    private async Task<int> ContainersOfAsync(TestPlayer player)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, "/api/garage/me");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", player.Auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(Ct));
        return document.RootElement.GetProperty("containers").TryGetProperty(ContainerCatalog.DefaultContainerId, out var stack)
            ? stack.GetInt32()
            : 0;
    }
}
