using System.Net;
using System.Net.Http.Headers;
using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts.Auth;
using Arena.Contracts.Chat;
using Arena.Contracts.Realtime;
using Arena.Server.Garage;
using Arena.Server.Garage.Containers;
using Arena.Server.Persistence;
using Arena.Server.Players;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The chat commands in the LOBBY chat over the real hub (docs/CHAT_COMMANDS_SPEC.md §3, §4.3, §5.4): <c>/addcry</c> and
/// <c>/addscore</c> for every player, <c>/dropgold</c> for admins, the system replies to the sender alone, the shared
/// rate window, and no role on the wire.
/// <para>
/// The hub's chat runs on the real clock with the 500 ms window, so every frame that takes the window comes from a
/// FRESHLY registered player, and absence is shown with a sentinel: after the tested sender's own answer, a different
/// player sends a normal line, and the observer's next frame of that type must be it — a leaked frame would have been
/// queued before the sentinel was even sent (ConnectionRegistry.SendToAllAsync starts every peer's send before it awaits).
/// </para>
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class ChatCommandWebSocketTests(ArenaWebApplicationFactory factory) : IAsyncLifetime
{
    private readonly List<WebSocket> _sockets = [];
    private readonly CancellationTokenSource _timeout = new(TimeSpan.FromSeconds(40));
    private CancellationToken Ct => _timeout.Token;

    public Task InitializeAsync() => Task.CompletedTask;

    public async Task DisposeAsync()
    {
        foreach (var socket in _sockets) await WsTest.CloseQuietlyAsync(socket);
        _timeout.Dispose();
    }

    [Fact]
    public async Task AddCry_CreditsTheSender_IsPersisted_NeverBroadcast_AndNeverInTheHistory()
    {
        var observer = await Connect("cmdc_o");
        var sender = await Connect("cmdc_p");
        var sentinel = await Connect("cmdc_s");

        await Send(sender, "/addcry 250");

        var profile = await WsTest.ReceiveTypeAsync(sender.Socket, MessageTypes.ProfileUpdated, Ct);
        Assert.Equal(Progression.StartingCrystals + 250, Player(profile).GetProperty("crystals").GetInt32());
        Assert.Equal(Progression.StartingCrystals + 250, (await Me(sender.Auth)).GetProperty("crystals").GetInt32());

        var line = "sentinel " + Guid.NewGuid().ToString("N");
        await Send(sentinel, line);
        Assert.Equal(line, ChatText(await WsTest.ReceiveTypeAsync(observer.Socket, MessageTypes.ChatMessage, Ct)));
        // The sender saw no chat line of its own command and no system line either.
        var next = await WsTest.ReceiveUntilAsync(sender.Socket, f => f.Type is MessageTypes.ChatMessage or MessageTypes.ChatSystem, Ct);
        Assert.Equal((MessageTypes.ChatMessage, line), (next.Type, ChatText(next)));

        var late = await Connect("cmdc_l");
        var history = late.Welcome.Single(f => f.Type == MessageTypes.ChatHistory).Payload.GetProperty("messages")
            .EnumerateArray().Select(m => m.GetProperty("text").GetString()).ToArray();
        Assert.Contains(line, history);
        Assert.DoesNotContain(history, text => text is not null && text.StartsWith("/addcry", StringComparison.Ordinal));
    }

    [Fact]
    public async Task ACommandPastedBehindAZeroWidthSpace_IsStillACommand_AndNeverBroadcast()
    {
        var observer = await Connect("cmdz_o");
        var sender = await Connect("cmdz_p");
        var sentinel = await Connect("cmdz_s");

        await Send(sender, "​/addcry 7"); // ASSUMPTION A50

        var profile = await WsTest.ReceiveTypeAsync(sender.Socket, MessageTypes.ProfileUpdated, Ct);
        Assert.Equal(Progression.StartingCrystals + 7, Player(profile).GetProperty("crystals").GetInt32());
        var line = "sentinel " + Guid.NewGuid().ToString("N");
        await Send(sentinel, line);
        foreach (var member in new[] { observer, sender })
        {
            var next = await WsTest.ReceiveUntilAsync(member.Socket, f => f.Type is MessageTypes.ChatMessage or MessageTypes.ChatSystem, Ct);
            Assert.Equal((MessageTypes.ChatMessage, line), (next.Type, ChatText(next)));
        }
    }

    [Fact]
    public async Task AddScore_AddsExactlyN_AndPaysTheRankUpReward()
    {
        var rankUp = await Connect("cmds_up");
        await Send(rankUp, "/addscore 100");
        var up = Player(await WsTest.ReceiveTypeAsync(rankUp.Socket, MessageTypes.ProfileUpdated, Ct));
        Assert.Equal((100, 2, Progression.StartingCrystals + 10),
            (up.GetProperty("totalXp").GetInt32(), up.GetProperty("level").GetInt32(), up.GetProperty("crystals").GetInt32()));
        var stored = await Me(rankUp.Auth);
        Assert.Equal((100, Progression.StartingCrystals + 10), (stored.GetProperty("totalXp").GetInt32(), stored.GetProperty("crystals").GetInt32()));

        var same = await Connect("cmds_same");
        await Send(same, "/addscore 50");
        var flat = Player(await WsTest.ReceiveTypeAsync(same.Socket, MessageTypes.ProfileUpdated, Ct));
        Assert.Equal((50, 1, Progression.StartingCrystals),
            (flat.GetProperty("totalXp").GetInt32(), flat.GetProperty("level").GetInt32(), flat.GetProperty("crystals").GetInt32()));
    }

    [Fact]
    public async Task AddScore_BelowZero_IsRefusedWithASystemLine_AndChangesNothing()
    {
        var player = await Connect("cmds_neg");

        await Send(player, "/addscore -1000");

        var reply = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal((ChatSystemCodes.NegativeExperience, "[SERVER]: Your experience points must not be negative!"),
            (reply.GetString("code"), reply.GetString("text")));
        var stored = await Me(player.Auth);
        Assert.Equal((0, Progression.StartingCrystals), (stored.GetProperty("totalXp").GetInt32(), stored.GetProperty("crystals").GetInt32()));
    }

    [Theory]
    [InlineData("/addcry", ChatSystemCodes.NotEnoughArguments, "Not enough arguments")]
    [InlineData("/addscore", ChatSystemCodes.NotEnoughArguments, "Not enough arguments")]
    [InlineData("/addcry x", ChatSystemCodes.InvalidNumber, "Invalid number")]
    [InlineData("/addcry 1.5", ChatSystemCodes.InvalidNumber, "Invalid number")]
    [InlineData("/foo", ChatSystemCodes.UnknownCommand, "Unknown command")]
    [InlineData("/AddCry 5", ChatSystemCodes.UnknownCommand, "Unknown command")]
    [InlineData("/", ChatSystemCodes.UnknownCommand, "Unknown command")]
    public async Task ABadCommand_AnswersTheSenderWithOneSystemLine(string text, string code, string expectedText)
    {
        var player = await Connect("cmdb");

        await Send(player, text);

        var reply = await WsTest.ReceiveUntilAsync(player.Socket,
            f => f.Type is MessageTypes.ChatSystem or MessageTypes.ChatMessage or MessageTypes.ProfileUpdated or MessageTypes.Error, Ct);
        Assert.Equal((MessageTypes.ChatSystem, code, expectedText), (reply.Type, reply.GetString("code"), reply.GetString("text")));
        Assert.Equal(Progression.StartingCrystals, (await Me(player.Auth)).GetProperty("crystals").GetInt32());
    }

    [Fact]
    public async Task DropGold_IsUnknownForAPlayer_AndNotInBattleForAnAdminInTheLobby_WithoutAReconnect()
    {
        var player = await Connect("cmdd_p");
        await Send(player, "/dropgold");
        var unknown = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal((ChatSystemCodes.UnknownCommand, "Unknown command"), (unknown.GetString("code"), unknown.GetString("text")));

        // Made an admin while connected: the role is read on every command (A39).
        var admin = await Connect("cmdd_a");
        await MakeAdmin(admin.Auth);
        await Send(admin, "/dropgold 3");
        var notInBattle = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal((ChatSystemCodes.NotInBattle, "You are not in a battle"), (notInBattle.GetString("code"), notInBattle.GetString("text")));
    }

    // ── /addpaint <player> <paint> (admin only; owner request of 2026-10-06) ────────────────────────────────────────

    [Fact]
    public async Task AddPaint_IsUnknownForAPlayer_AndGrantsNothing()
    {
        var player = await Connect("cmdp_p");
        var target = await Connect("cmdp_t");

        await Send(player, "/addpaint " + target.Auth.Player.Username + " jade");

        var reply = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal((ChatSystemCodes.UnknownCommand, "Unknown command"), (reply.GetString("code"), reply.GetString("text")));
        Assert.DoesNotContain(await OwnedItemsAsync(target.Auth), id => id == "jade");
    }

    [Fact]
    public async Task AddPaint_GivesAGaragePaintTheTargetLacksToTheNamedPlayer_ByIdOrRussianName_AndTellsTheAdmin()
    {
        // Since 2026-10-15 every paint is a garage paint (the container-only ones left with the paints folder); /addpaint still
        // gives one without rank, price or sale. jade needs a field marshal and costs 370 000: a new player owns only green.
        var admin = await Connect("cmdp_a");
        await MakeAdmin(admin.Auth);
        var target = await Connect("cmdp_t2");
        var targetName = target.Auth.Player.Username;
        Assert.True(new GarageCatalog().TryGet("jade", out var jade));
        Assert.DoesNotContain("jade", await OwnedItemsAsync(target.Auth));

        // By id, with the other player's name typed in capitals.
        await Send(admin, "/addpaint " + targetName.ToUpperInvariant() + " jade");
        var done = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal("paint_added", done.GetString("code"));
        Assert.Contains(jade.Name.En, done.GetString("text"));
        Assert.Contains(targetName, done.GetString("text"), StringComparison.OrdinalIgnoreCase);
        Assert.Contains("jade", await OwnedItemsAsync(target.Auth));
        Assert.DoesNotContain("jade", await OwnedItemsAsync(admin.Auth));

        // Spelled with a space and capitals ("SAND STONE" is sandstone: case, spaces and punctuation are ignored), a second paint.
        await Task.Delay(600, Ct); // the chat window is 500 ms
        await Send(admin, "/addpaint " + targetName + " SAND STONE");
        Assert.Equal("paint_added", (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));
        Assert.Contains("sandstone", await OwnedItemsAsync(target.Auth));

        // By the Russian name, and an admin can give one to themselves.
        await Task.Delay(600, Ct);
        await Send(admin, "/addpaint " + admin.Auth.Player.Username + " " + jade.Name.Ru);
        Assert.Equal("paint_added", (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));
        Assert.Contains("jade", await OwnedItemsAsync(admin.Auth));
    }

    [Theory]
    [InlineData("/addpaint", ChatSystemCodes.NotEnoughArguments)]
    [InlineData("/addpaint someone", ChatSystemCodes.NotEnoughArguments)]
    [InlineData("/addpaint no_such_player_zz jade", ChatSystemCodes.PlayerNotFound)]
    public async Task AddPaint_WithBadArguments_AnswersOneSystemLine(string text, string code)
    {
        var admin = await Connect("cmdp_b");
        await MakeAdmin(admin.Auth);

        await Send(admin, text);

        var reply = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal(code, reply.GetString("code"));
    }

    [Fact]
    public async Task AddPaint_UnknownPaint_ARemovedFolderPaint_AndADuplicate_AreRefused_AndNothingIsGrantedTwice()
    {
        var admin = await Connect("cmdp_c");
        await MakeAdmin(admin.Auth);
        var target = await Connect("cmdp_t3");
        var targetName = target.Auth.Player.Username;

        await Send(admin, "/addpaint " + targetName + " definitely not a paint");
        Assert.Equal(ChatSystemCodes.PaintNotFound, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));

        // aero was a paints-folder paint: it left the game on 2026-10-15 (the owner's list of 2026-10-25 did not bring it back), so it
        // is as unknown as a made-up name.
        Assert.Contains("aero", GarageCatalog.RemovedFolderPaintIds);
        await Task.Delay(600, Ct);
        await Send(admin, "/addpaint " + targetName + " aero");
        Assert.Equal(ChatSystemCodes.PaintNotFound, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));
        Assert.DoesNotContain("aero", await OwnedItemsAsync(target.Auth));

        await Task.Delay(600, Ct);
        await Send(admin, "/addpaint " + targetName + " zeus");
        Assert.Equal("paint_added", (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));

        await Task.Delay(600, Ct);
        await Send(admin, "/addpaint " + targetName + " zeus");
        Assert.Equal(ChatSystemCodes.PaintAlreadyOwned, (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));
        Assert.Single(await OwnedItemsAsync(target.Auth), id => id == "zeus");
    }

    // ── /unlockgarage (every player; owner request of 2026-10-07) ────────────────────────────────────────────────────

    [Fact]
    public async Task UnlockGarage_GivesEveryPaintToAPlainPlayer_AndTellsThemHowMany()
    {
        var player = await Connect("cmdu_p");
        var other = await Connect("cmdu_o");
        var paints = new GarageCatalog().ByCategory(GarageCategories.Paint);

        await Send(player, "/unlockgarage");

        var done = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal(ChatSystemCodes.GarageUnlocked, done.GetString("code"));
        Assert.Contains(paints.Length.ToString(System.Globalization.CultureInfo.InvariantCulture), done.GetString("text"));
        var owned = await OwnedItemsAsync(player.Auth);
        foreach (var paint in paints)
        {
            Assert.Contains(paint.Id, owned);
        }

        // The garage paints and the container-only ones (Claude, the folder paints of the owner's list of 2026-10-25).
        Assert.All(paints, paint => Assert.Equal(paint.Id != "claude" && paint.Id != PremiumService.PaintId && !ContainerPrizes.LineageLegendaryPaints.Contains(paint.Id) && !GarageCatalog.IsFolderPaint(paint.Id), paint.Purchasable));
        Assert.DoesNotContain(owned, id => GarageCatalog.RemovedFolderPaintIds.Contains(id));
        Assert.DoesNotContain("jade", await OwnedItemsAsync(other.Auth)); // and only the sender's garage

        // Asking again changes nothing and says so.
        await Task.Delay(600, Ct); // the chat window is 500 ms
        await Send(player, "/unlockgarage");
        var again = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal(ChatSystemCodes.GarageUnlocked, again.GetString("code"));
        Assert.Contains("already", again.GetString("text"), StringComparison.OrdinalIgnoreCase);
        Assert.Equal(owned.Length, (await OwnedItemsAsync(player.Auth)).Length);
    }

    // ── /addcont <player> <count> (admin only; owner request of 2026-10-06) ─────────────────────────────────────────

    [Fact]
    public async Task AddCont_IsUnknownForAPlayer_AndGivesNothing()
    {
        var player = await Connect("cmdc_p");
        var target = await Connect("cmdc_t");

        await Send(player, "/addcont " + target.Auth.Player.Username + " 3");

        var reply = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal((ChatSystemCodes.UnknownCommand, "Unknown command"), (reply.GetString("code"), reply.GetString("text")));
        Assert.Equal(ContainerCatalog.StarterGrantCount, await ContainersOfAsync(target.Auth));
    }

    [Fact]
    public async Task AddCont_AddsContainersToTheNamedPlayer_AndTellsTheAdmin()
    {
        var admin = await Connect("cmdc_a");
        await MakeAdmin(admin.Auth);
        var target = await Connect("cmdc_t2");
        var targetName = target.Auth.Player.Username;

        // The other player's name typed in capitals; the starter stack of 5 grows by 3.
        await Send(admin, "/addcont " + targetName.ToUpperInvariant() + " 3");
        var done = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal("containers_added", done.GetString("code"));
        Assert.Contains("3", done.GetString("text"));
        Assert.Contains(targetName, done.GetString("text"), StringComparison.OrdinalIgnoreCase);
        Assert.Equal(ContainerCatalog.StarterGrantCount + 3, await ContainersOfAsync(target.Auth));
        Assert.Equal(ContainerCatalog.StarterGrantCount, await ContainersOfAsync(admin.Auth));

        // An admin can give to themselves.
        await Task.Delay(600, Ct); // the chat window is 500 ms
        await Send(admin, "/addcont " + admin.Auth.Player.Username + " 10");
        Assert.Equal("containers_added", (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));
        Assert.Equal(ContainerCatalog.StarterGrantCount + 10, await ContainersOfAsync(admin.Auth));
    }

    [Fact]
    public async Task AddCont_StopsAtTheStackCap()
    {
        var admin = await Connect("cmdc_s");
        await MakeAdmin(admin.Auth);
        var target = await Connect("cmdc_t3");

        await Send(admin, "/addcont " + target.Auth.Player.Username + " 2000000000");

        Assert.Equal("containers_added", (await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct)).GetString("code"));
        Assert.Equal(ContainerCatalog.MaxContainerStack, await ContainersOfAsync(target.Auth));
    }

    [Theory]
    [InlineData("/addcont", ChatSystemCodes.NotEnoughArguments)]
    [InlineData("/addcont someone", ChatSystemCodes.NotEnoughArguments)]
    [InlineData("/addcont someone abc", ChatSystemCodes.InvalidNumber)]
    [InlineData("/addcont someone 0", ChatSystemCodes.InvalidNumber)]
    [InlineData("/addcont someone -2", ChatSystemCodes.InvalidNumber)]
    [InlineData("/addcont no_such_player_zz 3", ChatSystemCodes.PlayerNotFound)]
    public async Task AddCont_WithBadArguments_AnswersOneSystemLine(string text, string code)
    {
        var admin = await Connect("cmdc_b");
        await MakeAdmin(admin.Auth);

        await Send(admin, text);

        var reply = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ChatSystem, Ct);
        Assert.Equal(code, reply.GetString("code"));
    }

    [Fact]
    public async Task ACommandRightAfterALine_IsRateLimited_AndChangesNothing()
    {
        var player = await Connect("cmdr");

        await Send(player, "hello " + Guid.NewGuid().ToString("N"));
        await Send(player, "/addcry 1");

        var error = await WsTest.ReceiveTypeAsync(player.Socket, MessageTypes.Error, Ct);
        Assert.Equal((ErrorCodes.RateLimited, MessageTypes.ChatSend), (error.GetString("code"), error.GetString("requestType")));
        Assert.Equal(Progression.StartingCrystals, (await Me(player.Auth)).GetProperty("crystals").GetInt32());
    }

    [Fact]
    public async Task TheRole_NeverReachesTheWire()
    {
        var admin = await Connect("cmdw");
        await MakeAdmin(admin.Auth);

        Assert.False(HasProperty(await Me(admin.Auth), "role"));
        await Send(admin, "/addcry 1");
        var profile = await WsTest.ReceiveTypeAsync(admin.Socket, MessageTypes.ProfileUpdated, Ct);
        Assert.False(HasProperty(profile.Payload, "role"));
        Assert.Equal(Progression.StartingCrystals + 1, Player(profile).GetProperty("crystals").GetInt32());
    }

    // ── helpers ────────────────────────────────────────────────────────────────────────────────────────────────────────

    private sealed record Session(WebSocket Socket, AuthResponse Auth, List<WsFrame> Welcome);

    private async Task<Session> Connect(string prefix)
    {
        using var client = factory.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername(prefix), ct: Ct);
        var ws = factory.Server.CreateWebSocketClient();
        ws.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        var socket = await ws.ConnectAsync(new Uri(factory.Server.BaseAddress, "/ws"), Ct);
        _sockets.Add(socket);
        var welcome = await WsTest.ReceiveWelcomeSequenceAsync(socket, Ct);
        return new Session(socket, auth, welcome);
    }

    private Task Send(Session session, string text) => WsTest.SendAsync(session.Socket, MessageTypes.ChatSend, new { text }, Ct);

    private async Task MakeAdmin(AuthResponse auth)
        => Assert.NotNull(await factory.Services.GetRequiredService<PlayerRepository>().SetRoleAsync(auth.Player.Username, PlayerRoles.Admin, Ct));

    /// <summary>The raw JSON of <c>GET /api/players/me</c>.</summary>
    private async Task<JsonElement> Me(AuthResponse auth)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, TestApi.MePath);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(Ct));
        return document.RootElement.Clone();
    }

    /// <summary>The item ids in <c>GET /api/garage/me</c> of this account.</summary>
    private async Task<string[]> OwnedItemsAsync(AuthResponse auth)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, "/api/garage/me");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(Ct));
        return [.. document.RootElement.GetProperty("items").EnumerateArray().Select(item => item.GetProperty("itemId").GetString()!)];
    }

    /// <summary>The default container's stack in <c>GET /api/garage/me</c> of this account.</summary>
    private async Task<int> ContainersOfAsync(AuthResponse auth)
    {
        using var client = factory.CreateClient();
        using var request = new HttpRequestMessage(HttpMethod.Get, "/api/garage/me");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", auth.AccessToken);
        using var response = await client.SendAsync(request, Ct);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(Ct));
        return document.RootElement.GetProperty("containers").TryGetProperty(ContainerCatalog.DefaultContainerId, out var stack)
            ? stack.GetInt32()
            : 0;
    }

    private static JsonElement Player(WsFrame profileUpdated) => profileUpdated.Payload.GetProperty("player");

    private static string? ChatText(WsFrame chatMessage) => chatMessage.Payload.GetProperty("message").GetProperty("text").GetString();

    /// <summary>Whether any object at any depth of <paramref name="element"/> has a property named <paramref name="name"/> (any case).</summary>
    private static bool HasProperty(JsonElement element, string name) => element.ValueKind switch
    {
        JsonValueKind.Object => element.EnumerateObject()
            .Any(p => string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase) || HasProperty(p.Value, name)),
        JsonValueKind.Array => element.EnumerateArray().Any(e => HasProperty(e, name)),
        _ => false,
    };
}
