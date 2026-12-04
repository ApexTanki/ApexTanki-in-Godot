using System.Net.WebSockets;
using Arena.Contracts.Realtime;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.AspNetCore.Hosting;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The per-connection frame budget (<see cref="InboundBudget"/>, <c>Realtime:MaxInboundFramesPerSecond</c>): a token bucket that
/// drops the frames of a client sending past it and closes one that keeps doing so.
/// </summary>
[Collection(ServerCollection.Name)]
public sealed class InboundBudgetTests(ArenaWebApplicationFactory factory)
{
    private static InboundBudget Budget(FakeTimeProvider clock, int perSecond = 10, int burst = 20, int abuseSeconds = 3)
        => new(perSecond, burst, abuseSeconds, clock);

    [Fact]
    public void ABurstUpToTheBucketSize_IsAllowed_AndTheNextFrameIsDropped()
    {
        var clock = new FakeTimeProvider();
        var budget = Budget(clock);

        for (var frame = 0; frame < 20; frame++)
        {
            Assert.Equal(InboundBudget.Verdict.Allowed, budget.Take());
        }

        Assert.Equal(InboundBudget.Verdict.Dropped, budget.Take());
    }

    [Fact]
    public void TheBucketRefillsAtTheConfiguredRate()
    {
        var clock = new FakeTimeProvider();
        var budget = Budget(clock);
        for (var frame = 0; frame < 20; frame++)
        {
            budget.Take();
        }

        clock.AdvanceMilliseconds(500); // 10 a second: five frames' worth

        for (var frame = 0; frame < 5; frame++)
        {
            Assert.Equal(InboundBudget.Verdict.Allowed, budget.Take());
        }

        Assert.Equal(InboundBudget.Verdict.Dropped, budget.Take());
    }

    [Fact]
    public void AnHonestClient_SendingAtItsRate_IsNeverDropped()
    {
        var clock = new FakeTimeProvider();
        var budget = Budget(clock, perSecond: 60, burst: 120);

        for (var frame = 0; frame < 600; frame++) // 30 frames a second for 20 s, with a burst of 50 every five seconds
        {
            clock.AdvanceMilliseconds(33);
            Assert.Equal(InboundBudget.Verdict.Allowed, budget.Take());
            if (frame % 150 == 149)
            {
                for (var extra = 0; extra < 50; extra++)
                {
                    Assert.Equal(InboundBudget.Verdict.Allowed, budget.Take());
                }
            }
        }
    }

    [Fact]
    public void AClientThatKeepsTheBucketDrainedForTheAbuseWindow_IsAbusive_ButABriefFloodIsNot()
    {
        var clock = new FakeTimeProvider();
        var budget = Budget(clock, abuseSeconds: 3);
        for (var frame = 0; frame < 20; frame++)
        {
            budget.Take();
        }

        // A flood of one second: dropped, not yet abusive.
        for (var step = 0; step < 100; step++)
        {
            clock.AdvanceMilliseconds(10);
            Assert.NotEqual(InboundBudget.Verdict.Abusive, budget.Take());
        }

        // The client lets up: the bucket refills past half and the drained clock restarts.
        clock.AdvanceSeconds(3);
        Assert.Equal(InboundBudget.Verdict.Allowed, budget.Take());

        // A flood that never lets up is abusive once the window has passed.
        var verdict = InboundBudget.Verdict.Allowed;
        for (var step = 0; step < 600 && verdict != InboundBudget.Verdict.Abusive; step++)
        {
            clock.AdvanceMilliseconds(10);
            verdict = budget.Take();
        }

        Assert.Equal(InboundBudget.Verdict.Abusive, verdict);
    }

    [Fact]
    public async Task AConnectionThatFloodsPastItsBudget_IsClosedWith1008()
    {
        await using var limited = factory.WithWebHostBuilder(builder =>
        {
            builder.UseSetting("Realtime:MaxInboundFramesPerSecond", "5");
            builder.UseSetting("Realtime:InboundBurstFrames", "10");
            builder.UseSetting("Realtime:InboundAbuseSeconds", "1");
        });
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        var ct = timeout.Token;
        using var client = limited.CreateClient();
        var auth = await TestApi.RegisterAsync(client, TestApi.NewUsername("flood"), ct: ct);
        var wsClient = limited.Server.CreateWebSocketClient();
        wsClient.ConfigureRequest = request => request.Headers.Authorization = "Bearer " + auth.AccessToken;
        using var socket = await wsClient.ConnectAsync(new Uri(limited.Server.BaseAddress, "/ws"), ct);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, ct);

        // Frames with nothing to answer, sent without pause for longer than the abuse window.
        var flood = Task.Run(
            async () =>
            {
                var until = DateTime.UtcNow.AddSeconds(5);
                while (DateTime.UtcNow < until && socket.State == WebSocketState.Open)
                {
                    try
                    {
                        await WsTest.SendAsync(socket, MessageTypes.Ping, new { }, ct);
                    }
                    catch (WebSocketException)
                    {
                        return;
                    }
                }
            },
            ct);

        var closeCode = await WsTest.ReceiveCloseAsync(socket, ct);
        await flood;

        Assert.Equal(1008, closeCode);
    }
}
