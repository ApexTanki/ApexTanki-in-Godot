using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Persistence;
using Arena.Server.Tests.Support;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The container REST routes end to end (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10,
/// docs/PROTOCOL.md "Garage containers"): the catalog and the garage state carry the containers, the open / pending / ack
/// routes answer the documented shapes and status codes, and a retried request id is answered with the stored opening.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class ContainerEndpointsTests : IDisposable
{
    private const string CatalogPath = "/api/garage/catalog";
    private const string MePath = "/api/garage/me";
    private const string OpenPath = "/api/garage/containers/open";
    private const string PendingPath = "/api/garage/containers/pending";
    private const string AckPath = "/api/garage/containers/ack";

    private readonly ArenaWebApplicationFactory _factory;
    private readonly HttpClient _client;

    public ContainerEndpointsTests(ArenaWebApplicationFactory factory)
    {
        _factory = factory;
        _client = factory.CreateClient();
    }

    public void Dispose() => _client.Dispose();

    [Fact]
    public async Task Catalog_ListsContainer0_BesideTheItems()
    {
        using var response = await _client.GetAsync(CatalogPath);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());

        var containers = document.RootElement.GetProperty("containers");
        var container = Assert.Single(containers.EnumerateArray());
        Assert.Equal("container_0", container.GetProperty("id").GetString());
        Assert.Equal("special", container.GetProperty("category").GetString());
        Assert.Equal("Container", container.GetProperty("name").GetProperty("en").GetString());
        Assert.Equal("Контейнер", container.GetProperty("name").GetProperty("ru").GetString());
        Assert.Equal("A mysterious container with rewards.", container.GetProperty("description").GetProperty("en").GetString());
        // Items keep only what can be bought: no container among them.
        Assert.DoesNotContain(document.RootElement.GetProperty("items").EnumerateArray(), i => i.GetProperty("id").GetString() == "container_0");
    }

    [Fact]
    public async Task Me_OfANewAccount_HoldsTheFiveStarterContainers()
    {
        var token = await RegisterAsync();
        using var response = await _client.SendAsync(TestApi.Get(MePath, token));
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());

        var containers = document.RootElement.GetProperty("containers");
        Assert.Equal(JsonValueKind.Object, containers.ValueKind);
        Assert.Equal(5, containers.GetProperty("container_0").GetInt32());
    }

    [Fact]
    public async Task Open_AnswersPlayerGarageOpening_AndARetryReplaysIt()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("k"));
        var token = auth.AccessToken;
        await GrantAsync(auth.Player.Id, "hammer");
        var requestId = Guid.NewGuid().ToString();

        using var first = await PostRawAsync(OpenPath, token, $$"""{"containerId":"container_0","count":1.0,"requestId":"{{requestId}}"}""");
        var firstJson = await first.Content.ReadAsStringAsync();
        Assert.True(first.StatusCode == HttpStatusCode.OK, firstJson);

        using var document = JsonDocument.Parse(firstJson);
        var root = document.RootElement;
        Assert.False(root.GetProperty("replayed").GetBoolean());
        Assert.True(root.GetProperty("player").TryGetProperty("crystals", out _));
        Assert.Equal(4, root.GetProperty("garage").GetProperty("containers").GetProperty("container_0").GetInt32());
        // The garage of an opening is the same state every other garage answer carries: here with the granted hammer M0.
        var owned = root.GetProperty("garage").GetProperty("items").EnumerateArray().Select(i => i.GetProperty("itemId").GetString()).ToArray();
        Assert.Contains("hammer", owned);
        var opening = root.GetProperty("opening");
        Assert.Equal(requestId, opening.GetProperty("requestId").GetString());
        Assert.Equal("container_0", opening.GetProperty("containerId").GetString());
        Assert.Equal(1, opening.GetProperty("count").GetInt32());
        Assert.EndsWith("Z", opening.GetProperty("createdAtUtc").GetString());
        var reward = Assert.Single(opening.GetProperty("rewards").EnumerateArray());
        foreach (var key in new[] { "kind", "itemId", "sourceItemId", "count", "rarity", "compensationCrystals", "name" })
        {
            Assert.True(reward.TryGetProperty(key, out _), $"reward.{key}");
        }

        Assert.Contains(reward.GetProperty("kind").GetString(), new[] { "crystals", "supply", "supply_set", "premium", "paint", "skin" });

        using var second = await PostRawAsync(OpenPath, token, $$"""{"containerId":"container_0","count":1,"requestId":"{{requestId}}"}""");
        var replay = JsonSerializer.Deserialize<OpenContainerResponse>(await second.Content.ReadAsStringAsync(), ArenaJson.Options)!;
        Assert.Equal(HttpStatusCode.OK, second.StatusCode);
        Assert.True(replay.Replayed);
        Assert.Equal(4, replay.Garage.Containers["container_0"]);
        Assert.Equal(
            JsonSerializer.Serialize(JsonSerializer.Deserialize<ContainerOpeningDto>(opening.GetRawText(), ArenaJson.Options), ArenaJson.Options),
            JsonSerializer.Serialize(replay.Opening, ArenaJson.Options));
    }

    [Fact]
    public async Task Open_StatusCodes()
    {
        var token = await RegisterAsync();

        using (var noToken = await PostAsync(OpenPath, null, new OpenContainerRequest("container_0", 1, "x")))
        {
            await TestApi.AssertErrorAsync(noToken, HttpStatusCode.Unauthorized, ErrorCodes.Unauthorized);
        }

        using (var empty = await PostRawAsync(OpenPath, token, ""))
        {
            await TestApi.AssertErrorAsync(empty, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
        }

        using (var two = await PostAsync(OpenPath, token, new OpenContainerRequest("container_0", 2, "two")))
        {
            await TestApi.AssertErrorAsync(two, HttpStatusCode.BadRequest, ErrorCodes.InvalidQuantity);
        }

        using (var noId = await PostAsync(OpenPath, token, new OpenContainerRequest("container_0", 1, null)))
        {
            await TestApi.AssertErrorAsync(noId, HttpStatusCode.BadRequest, ErrorCodes.InvalidPayload);
        }

        using (var weekly = await PostAsync(OpenPath, token, new OpenContainerRequest("container_1", 1, "weekly")))
        {
            await TestApi.AssertErrorAsync(weekly, HttpStatusCode.NotFound, ErrorCodes.ItemNotFound);
        }

        using (var fifteen = await PostAsync(OpenPath, token, new OpenContainerRequest("container_0", 15, "fifteen")))
        {
            await TestApi.AssertErrorAsync(fifteen, HttpStatusCode.Conflict, ErrorCodes.NotEnoughContainers);
        }

        using (var ok = await PostAsync(OpenPath, token, new OpenContainerRequest("container_0", 1, "reused")))
        {
            Assert.Equal(HttpStatusCode.OK, ok.StatusCode);
        }

        using (var conflict = await PostAsync(OpenPath, token, new OpenContainerRequest("container_0", 5, "reused")))
        {
            await TestApi.AssertErrorAsync(conflict, HttpStatusCode.Conflict, ErrorCodes.RequestConflict);
        }
    }

    [Fact]
    public async Task PendingAndAck_ReplayAnOpeningUntilItIsAcknowledged()
    {
        var token = await RegisterAsync();
        using (var opened = await PostAsync(OpenPath, token, new OpenContainerRequest("container_0", 5, "five")))
        {
            Assert.Equal(HttpStatusCode.OK, opened.StatusCode);
        }

        using (var pending = await _client.SendAsync(TestApi.Get(PendingPath, token)))
        {
            Assert.Equal(HttpStatusCode.OK, pending.StatusCode);
            var body = JsonSerializer.Deserialize<PendingContainerOpeningsDto>(await pending.Content.ReadAsStringAsync(), ArenaJson.Options)!;
            var opening = Assert.Single(body.Openings);
            Assert.Equal(("five", 5), (opening.RequestId, opening.Rewards.Count));
        }

        using (var ack = await PostAsync(AckPath, token, new ContainerAckRequest("five")))
        {
            Assert.Equal(HttpStatusCode.OK, ack.StatusCode);
            using var document = JsonDocument.Parse(await ack.Content.ReadAsStringAsync());
            Assert.True(document.RootElement.GetProperty("ok").GetBoolean());
        }

        using (var again = await PostAsync(AckPath, token, new ContainerAckRequest("five")))
        {
            Assert.Equal(HttpStatusCode.OK, again.StatusCode);
        }

        using (var bad = await PostAsync(AckPath, token, new ContainerAckRequest("not valid")))
        {
            await TestApi.AssertErrorAsync(bad, HttpStatusCode.BadRequest, ErrorCodes.InvalidPayload);
        }

        using (var empty = await _client.SendAsync(TestApi.Get(PendingPath, token)))
        {
            using var document = JsonDocument.Parse(await empty.Content.ReadAsStringAsync());
            Assert.Equal(0, document.RootElement.GetProperty("openings").GetArrayLength());
        }

        using (var noToken = await _client.SendAsync(TestApi.Get(PendingPath)))
        {
            await TestApi.AssertErrorAsync(noToken, HttpStatusCode.Unauthorized, ErrorCodes.Unauthorized);
        }
    }

    private async Task<string> RegisterAsync()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("k"));
        return auth.AccessToken;
    }

    /// <summary>Grants <paramref name="itemId"/> M0 straight into the shared database.</summary>
    private async Task GrantAsync(string playerId, string itemId)
    {
        var repository = _factory.Services.GetRequiredService<GarageRepository>();
        var outcome = await repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await tx.UpsertItemAsync(itemId, 0, ct);
                return null;
            },
            CancellationToken.None);
        Assert.True(outcome.IsSuccess, outcome.ErrorCode);
    }

    private async Task<HttpResponseMessage> PostAsync(string path, string? token, object body)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = JsonContent.Create(body, body.GetType(), options: ArenaJson.Options),
        };
        if (token is not null)
        {
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        }

        return await _client.SendAsync(request);
    }

    private async Task<HttpResponseMessage> PostRawAsync(string path, string token, string json)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, path)
        {
            Content = new StringContent(json, Encoding.UTF8, "application/json"),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        return await _client.SendAsync(request);
    }
}
