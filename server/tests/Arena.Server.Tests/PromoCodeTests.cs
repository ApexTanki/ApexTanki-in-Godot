using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Arena.Server.Players;
using Arena.Server.Shop;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The shop's promo codes end to end (owner request of 2026-10-15): <c>POST /api/shop/promo</c> with the code
/// <c>UNLOCK</c> lifts any account to Legend, adds 999 999 999 crystals and 9 999 containers, once per account, in one
/// transaction; an unknown code and a second use are refused with their own codes and change nothing.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class PromoCodeTests : IDisposable
{
    private const string PromoPath = "/api/shop/promo";
    private const string MePath = "/api/garage/me";

    private readonly HttpClient _client;

    public PromoCodeTests(ArenaWebApplicationFactory factory)
    {
        _client = factory.CreateClient();
    }

    public void Dispose() => _client.Dispose();

    [Fact]
    public void Unlock_IsTheOwnersCode_AndFindsItWhateverTheCaseOrSpaces()
    {
        Assert.Equal("UNLOCK", PromoCodes.Unlock.Code);
        Assert.Equal("legend", PromoCodes.Unlock.RankId);
        Assert.Equal(999_999_999, PromoCodes.Unlock.Crystals);
        Assert.Equal(9_999, PromoCodes.Unlock.Containers);
        Assert.Equal("container_0", PromoCodes.Unlock.ContainerId);

        foreach (var typed in new[] { "UNLOCK", "unlock", "  UnLock ", "\tunlock\n" })
        {
            Assert.True(PromoCodes.TryFind(typed, out var found), typed);
            Assert.Same(PromoCodes.Unlock, found);
        }

        foreach (var typed in new string?[] { null, "", "   ", "UNLOCK2", "UN LOCK", "LOCK", new string('U', 500) })
        {
            Assert.False(PromoCodes.TryFind(typed, out _), typed ?? "null");
        }
    }

    [Fact]
    public async Task Redeem_Unlock_MakesAnyPlayerALegend_WithTheCrystalsAndTheContainers()
    {
        var token = await RegisterAsync();

        using var response = await PostAsync(token, """{"code":"UNLOCK"}""");
        var json = await response.Content.ReadAsStringAsync();
        Assert.True(response.StatusCode == HttpStatusCode.OK, json);

        using var document = JsonDocument.Parse(json);
        var root = document.RootElement;
        var player = root.GetProperty("player");
        Assert.Equal("legend", player.GetProperty("rank").GetProperty("id").GetString());
        Assert.Equal(Progression.LegendThreshold, player.GetProperty("totalXp").GetInt32());
        // 5 000 at the start, the rank-up reward of the climb to Legend, and the code's 999 999 999 crystals.
        var crystals = player.GetProperty("crystals").GetInt32();
        Assert.Equal(Progression.StartingCrystals + ScoreRules.RankUpReward(0, Progression.LegendThreshold) + 999_999_999, crystals);
        // 5 starter containers and the 9 999 of the code.
        Assert.Equal(10_004, root.GetProperty("garage").GetProperty("containers").GetProperty("container_0").GetInt32());

        var promo = root.GetProperty("promo");
        Assert.Equal("UNLOCK", promo.GetProperty("code").GetString());
        Assert.Equal(9_999, promo.GetProperty("containers").GetInt32());
        Assert.Equal("container_0", promo.GetProperty("containerId").GetString());
        Assert.Equal("legend", promo.GetProperty("rankId").GetString());
        Assert.True(promo.GetProperty("rankRaised").GetBoolean());
        Assert.Equal(crystals - Progression.StartingCrystals, promo.GetProperty("crystals").GetInt32());

        // The garage the account reads afterwards is the same: the grant is stored, not only answered.
        using var me = await _client.SendAsync(TestApi.Get(MePath, token));
        using var meDocument = JsonDocument.Parse(await me.Content.ReadAsStringAsync());
        Assert.Equal(10_004, meDocument.RootElement.GetProperty("containers").GetProperty("container_0").GetInt32());
    }

    [Fact]
    public async Task Redeem_TheSecondTime_IsRefusedWithPromoAlreadyUsed_AndGivesNothing()
    {
        var token = await RegisterAsync();
        using var first = await PostAsync(token, """{"code":"unlock"}""");
        Assert.Equal(HttpStatusCode.OK, first.StatusCode);

        using var second = await PostAsync(token, """{"code":"UNLOCK"}""");
        await TestApi.AssertErrorAsync(second, HttpStatusCode.Conflict, ErrorCodes.PromoAlreadyUsed);

        using var me = await _client.SendAsync(TestApi.Get(MePath, token));
        using var document = JsonDocument.Parse(await me.Content.ReadAsStringAsync());
        Assert.Equal(10_004, document.RootElement.GetProperty("containers").GetProperty("container_0").GetInt32());
    }

    [Fact]
    public async Task Redeem_AnUnknownCode_IsRefusedWithPromoInvalid_AndChangesNothing()
    {
        var token = await RegisterAsync();
        using var response = await PostAsync(token, """{"code":"NO-SUCH-CODE"}""");
        await TestApi.AssertErrorAsync(response, HttpStatusCode.BadRequest, ErrorCodes.PromoInvalid);

        using var empty = await PostAsync(token, """{"code":""}""");
        await TestApi.AssertErrorAsync(empty, HttpStatusCode.BadRequest, ErrorCodes.PromoInvalid);

        using var me = await _client.SendAsync(TestApi.Get(MePath, token));
        using var document = JsonDocument.Parse(await me.Content.ReadAsStringAsync());
        Assert.Equal(5, document.RootElement.GetProperty("containers").GetProperty("container_0").GetInt32());

        // A refused code is not spent: the real one still works.
        using var real = await PostAsync(token, """{"code":"UNLOCK"}""");
        Assert.Equal(HttpStatusCode.OK, real.StatusCode);
    }

    [Fact]
    public async Task Redeem_NeedsASignIn_AndAReadableBody()
    {
        using var anonymous = await _client.PostAsync(PromoPath, new StringContent("""{"code":"UNLOCK"}""", Encoding.UTF8, "application/json"));
        Assert.Equal(HttpStatusCode.Unauthorized, anonymous.StatusCode);

        var token = await RegisterAsync();
        using var broken = await PostAsync(token, "not json");
        await TestApi.AssertErrorAsync(broken, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
    }

    private async Task<string> RegisterAsync()
    {
        var auth = await TestApi.RegisterAsync(_client, TestApi.NewUsername("p"));
        return auth.AccessToken;
    }

    private async Task<HttpResponseMessage> PostAsync(string token, string json)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, PromoPath)
        {
            Content = new StringContent(json, Encoding.UTF8, "application/json"),
        };
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        return await _client.SendAsync(request);
    }
}
