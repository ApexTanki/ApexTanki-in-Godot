using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Auth;
using Arena.Contracts.Garage;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The server-driven gold box over the real hub (goldbox port, owner request of 2026-09-24: TankiVerse parity, DECISIONS
/// X2-X3; docs/PROTOCOL.md "Gold box"): fund → "soon" line → announcement → 28 s → drop → one validated pickup → +1000
/// crystals in the database with <c>profile.updated</c>; late joiners during the announcement and after the drop; every
/// refusal; the Gold Box supply; the round finish; and the supply refusals of a tank that is not an active one. The gold
/// box runs on the shared server's <see cref="ArenaWebApplicationFactory.GoldClock"/>, which only the tests move; its
/// 100 ms <see cref="GoldTicker"/> runs on the real clock.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class GoldBoxWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private const string UseSupplyPath = "/api/garage/supplies/use";
    private const string BuySupplyPath = "/api/garage/supplies/buy";

    private readonly List<WebSocket> _sockets = [];
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(40));
    private int _poseSeq;
    private CancellationToken Ct => _timeout.Token;
    private WebSocketHub Hub => factory.Services.GetRequiredService<WebSocketHub>();

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets) await WsTest.CloseQuietlyAsync(socket);
        _timeout.Dispose();
    }

    [Fact]
    public async Task FundGold_IsAnnouncedWithItsLine_DropsAfter28s_LateJoinersSeeIt_AndOneTakeWinsTheCrystals()
    {
        var red = await Connect("gold_r");
        var blue = await Connect("gold_b");
        var id = await Create(red.Socket, "TDM");
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "blue");
        await Spawn(id, red);
        await Spawn(id, blue);

        // 4 × 42 = 168 fund, past any first team threshold (at most 730 / 5 = 146).
        Hub.Rounds.AddFund(id, 4.0);
        var first = await WsTest.ReceiveUntilAsync(red.Socket,
            f => f.Type is MessageTypes.BattleNotice or MessageTypes.BattleGoldAnnounced, Ct);
        Assert.Equal(MessageTypes.BattleNotice, first.Type); // the line before the icon, as the reference sends them
        Assert.Equal(BattleNoticeKinds.GoldSoon, first.GetString("kind"));
        var announced = Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleGoldAnnounced, Ct));
        Assert.Equal((id, TestMaps.LowGoldRegionIndex, 28_000, GoldSources.Fund), (announced.BattleId, announced.RegionIndex, announced.DropInMs, announced.Source));
        Assert.Null(announced.PlayerId);
        Assert.Equal(announced.BonusId, Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleGoldAnnounced, Ct)).BonusId);

        // A player who joins during the 28 s sees the gold being announced, with the time it has left.
        factory.GoldClock.Advance(TimeSpan.FromSeconds(10));
        var early = await Connect("gold_e");
        var earlyJoin = await Join(early.Socket, id, "red");
        var earlyState = Read<BonusStatePayload>(earlyJoin.Single(f => f.Type == MessageTypes.BattleBonusState));
        var pending = Assert.Single(earlyState.Pending);
        Assert.Equal(announced.BonusId, pending.BonusId);
        Assert.Equal(18_000, pending.DropInMs);
        Assert.Empty(earlyState.Bonuses);

        factory.GoldClock.Advance(TimeSpan.FromSeconds(18));
        var spawned = Read<BonusSpawnedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusSpawned, Ct));
        Assert.Equal((announced.BonusId, BonusKinds.Gold, GoldBoxService.LifetimeMs), (spawned.BonusId, spawned.Kind, spawned.LifetimeMs));
        Assert.Equal(TestMaps.LowGoldRegionIndex, spawned.RegionIndex);

        // …and one who joins after the drop sees the box with its age.
        factory.GoldClock.Advance(TimeSpan.FromSeconds(4));
        var late = await Connect("gold_l");
        var lateJoin = await Join(late.Socket, id, "blue");
        var lateState = Read<BonusStatePayload>(lateJoin.Single(f => f.Type == MessageTypes.BattleBonusState));
        Assert.Empty(lateState.Pending);
        Assert.Equal(4_000, Assert.Single(lateState.Bonuses).AgeMs);

        // Blue drives onto it: one take wins, everybody sees the line and the pickup, blue alone gets its crystals.
        var blueBefore = (await Profile(blue.Auth)).Crystals;
        var redBefore = (await Profile(red.Auth)).Crystals;
        await Pose(blue.Socket, TestMaps.LowGoldPosition);
        await Take(blue.Socket, spawned.BonusId);
        var line = await WsTest.ReceiveUntilAsync(red.Socket, f => f.Type is MessageTypes.BattleNotice or MessageTypes.BattleBonusTaken, Ct);
        Assert.Equal(MessageTypes.BattleNotice, line.Type);
        Assert.Equal((BattleNoticeKinds.GoldTaken, blue.Auth.Player.Id), (line.GetString("kind"), line.GetString("playerId")));
        var taken = Read<BonusTakenPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusTaken, Ct));
        Assert.Equal((spawned.BonusId, blue.Auth.Player.Id, 1000), (taken.BonusId, taken.PlayerId, taken.Crystals));
        var profile = await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.ProfileUpdated, Ct);
        Assert.Equal(blueBefore + 1000, profile.Payload.GetProperty("player").GetProperty("crystals").GetInt32());
        Assert.Equal(blueBefore + 1000, (await Profile(blue.Auth)).Crystals); // persisted

        // A second take of the same box finds nothing; red earns nothing.
        await Pose(red.Socket, TestMaps.LowGoldPosition);
        await Take(red.Socket, spawned.BonusId);
        var refused = Read<BonusRefusedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusRefused, Ct));
        Assert.Equal((spawned.BonusId, ErrorCodes.BonusNotFound), (refused.BonusId, refused.Code));
        Assert.Equal(redBefore, (await Profile(red.Auth)).Crystals);
        Assert.Equal(blueBefore + 1000, (await Profile(blue.Auth)).Crystals);
        Assert.Null(Hub.Gold.Snapshot(id));
    }

    /// <summary>
    /// Map settings, "Goldboxes Off" (the owner request of 2026-09-24 as "Dropzones Off", where the gold box still came and
    /// only its <c>battle.gold.announced</c> was held back; a plain On / Off since the owner request of 2026-09-30): the
    /// battle is published with <c>goldDropZones</c> false and has no gold box at all — no gold can be spawned, the Gold Box
    /// supply is refused <c>no_gold_region</c>, and a joiner's snapshot holds nothing.
    /// </summary>
    [Fact]
    public async Task GoldOff_IsPublishedAndRefusesGoldCreation()
    {
        var red = await Connect("goldoff");
        var id = await Create(red.Socket, "TDM", goldDropZones: false);
        await Join(red.Socket, id, "red");
        var battle = factory.Services.GetRequiredService<BattleService>().TryGet(id)!;
        Assert.False(battle.GoldDropZones);
        var gold = factory.Services.GetRequiredService<GoldBoxService>();
        Assert.Equal(0, gold.SpawnGold(battle, 1));
        Assert.Equal(ErrorCodes.NoGoldRegion, gold.ReserveSupplyDrop(battle, red.Auth.Player.Id, out _));
        Assert.Null(gold.Snapshot(id));
    }

    [Fact]
    public async Task Take_IsRefused_ToTheSenderAlone_ForEveryInvalidCase()
    {
        var red = await Connect("goldref_r");
        var blue = await Connect("goldref_b");
        var id = await Create(red.Socket, "DM");
        await Join(red.Socket, id, "red");
        await Join(blue.Socket, id, "red");
        await Spawn(id, red);
        var bonusId = await DropFundGoldAsync(id, red.Socket);

        // Blue is still joining (not an active tank): not_alive (decision R6).
        await Pose(blue.Socket, TestMaps.LowGoldPosition);
        await Take(blue.Socket, bonusId);
        Assert.Equal(ErrorCodes.NotAlive, Read<BonusRefusedPayload>(await WsTest.ReceiveTypeAsync(blue.Socket, MessageTypes.BattleBonusRefused, Ct)).Code);

        // Red is active but has sent no pose: stale_pose. Then a pose far away: too_far.
        await Take(red.Socket, bonusId);
        Assert.Equal(ErrorCodes.StalePose, Read<BonusRefusedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusRefused, Ct)).Code);
        await Pose(red.Socket, new Vector3Dto(60, 0, 60));
        await Take(red.Socket, bonusId);
        Assert.Equal(ErrorCodes.TooFar, Read<BonusRefusedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusRefused, Ct)).Code);
        await Take(red.Socket, "gold_999");
        Assert.Equal(ErrorCodes.BonusNotFound, Read<BonusRefusedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusRefused, Ct)).Code);

        // A malformed take and a take from outside any battle are errors (the house rule for a one-off request).
        await WsTest.SendAsync(red.Socket, MessageTypes.BattleBonusTake, new { }, Ct);
        var malformed = await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.InvalidPayload, MessageTypes.BattleBonusTake), (malformed.GetString("code"), malformed.GetString("requestType")));
        var outside = await Connect("goldref_o");
        await Take(outside.Socket, bonusId);
        Assert.Equal(ErrorCodes.NotInBattle, (await WsTest.ReceiveTypeAsync(outside.Socket, MessageTypes.Error, Ct)).GetString("code"));

        // Nothing of that took it.
        Assert.Single(Hub.Gold.Snapshot(id)!.Bonuses);
    }

    [Fact]
    public async Task GoldSupply_DropsAGoldWithTheDroppedLine_NotTheSoonLine_AndIsNotSpentWithoutAFreeRegionOrAnActiveTank()
    {
        var user = await Connect("goldsup_u");
        var watcher = await Connect("goldsup_w");
        await Buy(user.Auth, "gold", 2);
        // Supplies rebuild: a PARKOUR battle starts no supply cooldown (ServerInventoryModel.as:82-84), so the gold slot's own
        // 1 000 ms (:116) does not stand between the uses this test makes back to back.
        var id = await Create(user.Socket, "TDM", format: "PARKOUR");
        await Join(user.Socket, id, "red");
        await Join(watcher.Socket, id, "blue");

        // Still joining: refused, nothing spent (the reference's client locks the slot, InventoryModel.as:64-73).
        await AssertUseRefusedAsync(user.Auth, "gold", ErrorCodes.NotAlive, 2);

        await Spawn(id, user);
        using (var used = await Post(user.Auth, UseSupplyPath, new GarageItemRequest("gold")))
        {
            Assert.Equal(HttpStatusCode.OK, used.StatusCode);
            var body = (await used.Content.ReadFromJsonAsync<GarageActionResponse>(ArenaJson.Options))!;
            Assert.Equal(1, body.Garage.Supplies["gold"]);
        }

        var line = await WsTest.ReceiveUntilAsync(watcher.Socket, f => f.Type is MessageTypes.BattleNotice or MessageTypes.BattleGoldAnnounced, Ct);
        Assert.Equal(MessageTypes.BattleNotice, line.Type);
        Assert.Equal((BattleNoticeKinds.GoldDropped, user.Auth.Player.Id), (line.GetString("kind"), line.GetString("playerId")));
        var announced = Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleGoldAnnounced, Ct));
        Assert.Equal((GoldSources.Supply, user.Auth.Player.Id, 28_000), (announced.Source, announced.PlayerId, announced.DropInMs));
        Assert.Equal(TestMaps.LowGoldRegionIndex, announced.RegionIndex);

        // A second use takes the second gold region; a third finds none free and is refused unspent (DECISIONS X3).
        await Buy(user.Auth, "gold", 1);
        using (var second = await Post(user.Auth, UseSupplyPath, new GarageItemRequest("gold")))
            Assert.Equal(HttpStatusCode.OK, second.StatusCode);
        Assert.Equal(TestMaps.HighGoldRegionIndex,
            Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(watcher.Socket, MessageTypes.BattleGoldAnnounced, Ct)).RegionIndex);
        await AssertUseRefusedAsync(user.Auth, "gold", ErrorCodes.NoGoldRegion, 1);

        // On a map with no gold region at all: refused, nothing spent.
        var other = await Connect("goldsup_n");
        await Buy(other.Auth, "gold", 1);
        var noGold = await Create(other.Socket, "TDM", TestMaps.NoGoldMap);
        await Join(other.Socket, noGold, "red");
        await Spawn(noGold, other);
        await AssertUseRefusedAsync(other.Auth, "gold", ErrorCodes.NoGoldRegion, 1);
    }

    [Fact]
    public async Task EverySupply_IsRefusedNotAlive_WhileJoiningDeadOrInTheFinishWindow()
    {
        var player = await Connect("goldna");
        await Buy(player.Auth, "nitro", 3);
        var id = await Create(player.Socket, "TDM");
        await Join(player.Socket, id, "red");
        await AssertUseRefusedAsync(player.Auth, "nitro", ErrorCodes.NotAlive, 3);   // joining / phantom: not active

        await Spawn(id, player);
        using (var used = await Post(player.Auth, UseSupplyPath, new GarageItemRequest("nitro")))
            Assert.Equal(HttpStatusCode.OK, used.StatusCode);

        await WsTest.SendAsync(player.Socket, MessageTypes.BattleSelfDestruct, new { }, Ct);
        await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.BattleKilled, Ct);
        await AssertUseRefusedAsync(player.Auth, "nitro", ErrorCodes.NotAlive, 2);   // dead

        await Spawn(id, player);
        Assert.True(Hub.Rounds.RequestFinish(id));
        await AssertUseRefusedAsync(player.Auth, "nitro", ErrorCodes.NotAlive, 2);   // the round is over
    }

    [Fact]
    public async Task RoundFinish_RemovesTheDroppedAndTheAnnouncedGold_AndAJoinerThenGetsNoGoldSnapshot()
    {
        var red = await Connect("goldfin_r");
        var id = await Create(red.Socket, "DM");
        await Join(red.Socket, id, "red");
        await Spawn(id, red);
        var dropped = await DropFundGoldAsync(id, red.Socket);
        Hub.Rounds.AddFund(id, 40.0); // 1680 more: past the next DM threshold (at most 7300 / 20 = 365)
        var announced = Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleGoldAnnounced, Ct));

        Assert.True(Hub.Rounds.RequestFinish(id));
        var removed = new List<BonusRemovedPayload>();
        while (removed.Count < 2)
            removed.Add(Read<BonusRemovedPayload>(await WsTest.ReceiveTypeAsync(red.Socket, MessageTypes.BattleBonusRemoved, Ct)));
        Assert.Equal([announced.BonusId, dropped], removed.Select(r => r.BonusId).ToArray());
        Assert.All(removed, r => Assert.Equal(BonusRemovedReasons.Finish, r.Reason));
        Assert.Null(Hub.Gold.Snapshot(id));

        var joiner = await Connect("goldfin_j");
        var joinFrames = await Join(joiner.Socket, id, "red");
        Assert.DoesNotContain(joinFrames, f => f.Type == MessageTypes.BattleBonusState);
    }

    // ── helpers ────────────────────────────────────────────────────────────────────────────────────────────────────────

    /// <summary>Pushes the fund of <paramref name="battleId"/> past its first gold threshold and drops that gold; returns its id.</summary>
    private async Task<string> DropFundGoldAsync(string battleId, WebSocket watcher)
    {
        Hub.Rounds.AddFund(battleId, 4.0); // 168 ≥ any first threshold (DM at most 36, team at most 146)
        var announced = Read<GoldAnnouncedPayload>(await WsTest.ReceiveTypeAsync(watcher, MessageTypes.BattleGoldAnnounced, Ct));
        factory.GoldClock.Advance(TimeSpan.FromMilliseconds(GoldBoxService.AnnounceToDropMs));
        var spawned = Read<BonusSpawnedPayload>(await WsTest.ReceiveTypeAsync(watcher, MessageTypes.BattleBonusSpawned, Ct));
        Assert.Equal(announced.BonusId, spawned.BonusId);
        return spawned.BonusId;
    }

    private async Task AssertUseRefusedAsync(AuthResponse auth, string itemId, string code, int countAfter)
    {
        using (var refused = await Post(auth, UseSupplyPath, new GarageItemRequest(itemId)))
            await TestApi.AssertErrorAsync(refused, HttpStatusCode.Conflict, code);
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, "/api/garage/me");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        var garage = (await response.Content.ReadFromJsonAsync<GarageStateDto>(ArenaJson.Options, Ct))!;
        Assert.Equal(countAfter, garage.Supplies.GetValueOrDefault(itemId));
    }

    private async Task Buy(AuthResponse auth, string itemId, int quantity)
    {
        // Supplies rebuild: a supply is bought from its reference rank up (inventory.json rang_m0), so the account is raised
        // to it first — a fresh account is a Recruit, who can buy only the Gold Box.
        var catalog = factory.Services.GetRequiredService<Arena.Server.Garage.GarageCatalog>();
        Assert.True(catalog.TryGet(itemId, out var item));
        var threshold = Arena.Server.Players.Progression.ThresholdForRank(item.MinRankId(0));
        var profile = await Profile(auth);
        if (profile.TotalXp < threshold)
        {
            Assert.True(await factory.Services.GetRequiredService<Arena.Server.Persistence.PlayerRepository>()
                .UpdateProgressAsync(auth.Player.Id, threshold, profile.Crystals, profile.Stars, Ct));
        }

        using var bought = await Post(auth, BuySupplyPath, new BuySupplyRequest(itemId, quantity));
        Assert.Equal(HttpStatusCode.OK, bought.StatusCode);
    }

    private async Task<HttpResponseMessage> Post(AuthResponse auth, string path, object body)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = JsonContent.Create(body, body.GetType(), options: ArenaJson.Options),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        return await client.SendAsync(request, Ct);
    }

    private async Task<PlayerProfileDto> Profile(AuthResponse auth)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, "/api/players/me");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        return (await response.Content.ReadFromJsonAsync<PlayerProfileDto>(ArenaJson.Options, Ct))!;
    }

    private Task Spawn(string battleId, (WebSocket Socket, AuthResponse Auth) player)
        => factory.Services.GetRequiredService<CombatService>().SpawnActiveForTestsAsync(battleId, player.Auth.Player.Id, Ct);

    private async Task<(WebSocket Socket, AuthResponse Auth)> Connect(string prefix)
    {
        using var client = factory.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername(prefix), ct: Ct);
        var ws = factory.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return (socket, auth);
    }

    private async Task<string> Create(WebSocket socket, string mode, string mapId = TestMaps.Default, string format = "NONE",
        bool? goldDropZones = null)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleCreate, new { mapId, mode, maxPlayers = 8, format, goldDropZones }, Ct);
        var created = await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleCreated, Ct);
        return created.Payload.GetProperty("battle").GetProperty("id").GetString()!;
    }

    /// <summary>
    /// Joins and waits for the WHOLE join sequence to have run on the server — <c>battle.combat.states</c> is its last
    /// frame — so the battle's round exists (it is created inside the sequence) before the test adds to its fund.
    /// </summary>
    private async Task<List<WsFrame>> Join(WebSocket socket, string battleId, string team)
    {
        await WsTest.SendAsync(socket, MessageTypes.BattleJoin, new { battleId, team }, Ct);
        await WsTest.ReceiveTypeAsync(socket, MessageTypes.BattleJoined, Ct);
        var frames = new List<WsFrame>();
        WsFrame frame;
        do
        {
            frame = await WsTest.ReceiveFrameAsync(socket, Ct);
            frames.Add(frame);
        }
        while (frame.Type != MessageTypes.BattleCombatStates);
        return frames;
    }

    private Task Take(WebSocket socket, string bonusId) => WsTest.SendAsync(socket, MessageTypes.BattleBonusTake, new { bonusId }, Ct);

    /// <summary>A resting pose whose origin (the hull's bottom) is <paramref name="at"/>.</summary>
    private Task Pose(WebSocket socket, Vector3Dto at)
    {
        var seq = Interlocked.Increment(ref _poseSeq);
        return WsTest.SendAsync(socket, MessageTypes.BattleTankState, new
        {
            seq, incarnation = 1, snap = true, sentMs = seq * 100,
            position = new { x = at.X, y = at.Y, z = at.Z }, rotation = new { x = 0, y = 0, z = 0, w = 1 },
            linearVelocity = new { x = 0, y = 0, z = 0 }, angularVelocity = new { x = 0, y = 0, z = 0 },
            turretYaw = 0, turretRate = 0, throttle = 0, steer = 0,
        }, Ct);
    }

    private static T Read<T>(WsFrame frame) => frame.Payload.Deserialize<T>(ArenaJson.Options)!;
}
