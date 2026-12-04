using System.Collections.Concurrent;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using Arena.Contracts;
using Arena.Server.Maps;
using Arena.Server.Realtime;
using Arena.Server.Tests.Support;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Hosting;
using Xunit;
using Xunit.Abstractions;

namespace Arena.Server.Tests.Perf;

/// <summary>
/// The server perf tests (research perf.md §3.3 S1 / S3 / S4): measurement harnesses, not functional tests. Each one
/// PRINTS what it measured and asserts only that the harness itself ran (the reference sets no server budget, perf.md
/// §5 item 1). They carry <c>[Trait("Category", "Perf")]</c> and are left out of every ordinary run by the test project's
/// <c>default.runsettings</c> (<c>TestCaseFilter Category!=Perf</c>); run them with
/// <c>dotnet test -c Release --settings tests/Arena.Server.Tests/Perf/perf.runsettings</c> (server/README.md "Perf tests").
/// Sequential, so one measurement never shares the machine with another.
/// </summary>
[CollectionDefinition(Name, DisableParallelization = true)]
public sealed class PerfCollection
{
    public const string Name = "Perf";
    public const string Category = "Perf";
}

/// <summary>Prints a measurement to the test output and, when <c>ARENA_PERF_OUT</c> names a folder, writes it there as JSON.</summary>
internal static class PerfReport
{
    public const string OutputFolderVariable = "ARENA_PERF_OUT";

    private static readonly JsonSerializerOptions Json = new(ArenaJson.Options) { WriteIndented = true };

    public static void Publish(ITestOutputHelper output, string name, object measurement)
    {
        var text = JsonSerializer.Serialize(measurement, Json);
        output.WriteLine($"PERF {name} {text}");
        var folder = Environment.GetEnvironmentVariable(OutputFolderVariable);
        if (string.IsNullOrWhiteSpace(folder)) return;
        Directory.CreateDirectory(folder);
        File.WriteAllText(Path.Combine(folder, name + ".json"), text);
    }

    /// <summary>What the numbers were measured on: the build configuration and the runtime.</summary>
    public static object RunEnvironment() => new
    {
        configuration = typeof(Program).Assembly.GetCustomAttribute<DebuggableAttribute>()?.IsJITOptimizerDisabled == true
            ? "Debug" : "Release",
        runtime = System.Runtime.InteropServices.RuntimeInformation.FrameworkDescription,
        processors = Environment.ProcessorCount,
        serverGc = System.Runtime.GCSettings.IsServerGC,
    };

    public static object Percentiles(IReadOnlyList<double> samples)
    {
        if (samples.Count == 0) return new { count = 0 };
        var sorted = samples.OrderBy(v => v).ToArray();
        double At(double q) => sorted[Math.Min((int)(sorted.Length * q), sorted.Length - 1)];
        return new
        {
            count = sorted.Length,
            mean = Math.Round(sorted.Average(), 3),
            p50 = Math.Round(At(0.50), 3),
            p95 = Math.Round(At(0.95), 3),
            p99 = Math.Round(At(0.99), 3),
            max = Math.Round(sorted[^1], 3),
        };
    }
}

/// <summary>
/// A WebSocket that accepts every frame at once and counts it: the fan-out of an in-process measurement (S1) costs what
/// the server's own code costs — serialisation, locks, the registry — and nothing of a transport.
/// </summary>
internal sealed class NullWebSocket : WebSocket
{
    private long _frames;
    private long _bytes;
    private WebSocketState _state = WebSocketState.Open;

    public long Frames => Interlocked.Read(ref _frames);
    public long Bytes => Interlocked.Read(ref _bytes);
    public override WebSocketCloseStatus? CloseStatus => null;
    public override string? CloseStatusDescription => null;
    public override WebSocketState State => _state;
    public override string? SubProtocol => null;

    public override void Abort() => _state = WebSocketState.Aborted;

    public override Task CloseAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
    {
        _state = WebSocketState.Closed;
        return Task.CompletedTask;
    }

    public override Task CloseOutputAsync(WebSocketCloseStatus closeStatus, string? statusDescription, CancellationToken cancellationToken)
    {
        _state = WebSocketState.CloseSent;
        return Task.CompletedTask;
    }

    public override void Dispose() => _state = WebSocketState.Closed;

    public override async Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken cancellationToken)
    {
        await Task.Delay(Timeout.Infinite, cancellationToken).ConfigureAwait(false);
        throw new OperationCanceledException(cancellationToken);
    }

    public override Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType messageType, bool endOfMessage, CancellationToken cancellationToken)
    {
        Count(buffer.Count);
        return Task.CompletedTask;
    }

    public override ValueTask SendAsync(ReadOnlyMemory<byte> buffer, WebSocketMessageType messageType, bool endOfMessage, CancellationToken cancellationToken)
    {
        Count(buffer.Length);
        return ValueTask.CompletedTask;
    }

    private void Count(int bytes)
    {
        Interlocked.Increment(ref _frames);
        Interlocked.Add(ref _bytes, bytes);
    }
}

/// <summary>
/// The real composition root for a measurement: a private SQLite file, the fixed JWT secret, the test map catalogs of
/// <see cref="ArenaWebApplicationFactory"/> (TestMaps and a synthetic objective catalog with one point "A" at the origin
/// and flag bases at x = ±100), the Recruit ban lifted. <see cref="UseKestrelHost"/> puts it on a real loopback socket
/// (never the dev server's port 5000), as <c>StalledPeerTests</c> does; <see cref="WithoutHostedServices"/> removes every
/// hosted service (the tickers, the heartbeat, the sweeper) so a test drives the clocks itself.
/// </summary>
internal sealed class PerfHost : WebApplicationFactory<Program>
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"arena-perf-{Guid.NewGuid():N}.db");
    private readonly bool _kestrel;
    private readonly bool _withoutHostedServices;

    private PerfHost(bool kestrel, bool withoutHostedServices)
    {
        _kestrel = kestrel;
        _withoutHostedServices = withoutHostedServices;
        if (kestrel)
        {
            UseKestrel(options => options.Listen(IPAddress.Loopback, 0));
        }
    }

    /// <summary>In-memory TestServer, every hosted service removed (the caller runs the clocks).</summary>
    public static PerfHost WithoutHostedServices() => new(kestrel: false, withoutHostedServices: true);

    /// <summary>Kestrel on a loopback port the OS picks, the production registry (10 s send bound) and every ticker running.</summary>
    public static PerfHost UseKestrelHost()
    {
        var host = new PerfHost(kestrel: true, withoutHostedServices: false);
        host.StartServer();
        Assert.NotEqual(5000, host.ServerAddress().Port);
        return host;
    }

    public Uri ServerAddress()
    {
        var addresses = Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>();
        Assert.NotNull(addresses);
        return new Uri(Assert.Single(addresses.Addresses));
    }

    protected override void ConfigureWebHost(IWebHostBuilder builder)
    {
        builder.UseSetting("environment", "Development");
        if (_kestrel) builder.UseSetting("urls", "http://127.0.0.1:0");
        builder.UseSetting("Database:Path", _databasePath);
        builder.UseSetting("Jwt:Secret", ArenaWebApplicationFactory.JwtSecret);
        builder.UseSetting("Battles:AllowRecruitCreate", "true");
        builder.UseSetting("Battles:EmptyTtlSeconds", "600");
        // No client-version gate: the load clients send no X-Arena-Client-Version, as in the shared factory.
        builder.UseSetting("Client:MinimumVersion", "");
        // The per-request and per-message logs of a load test would measure the console, not the server (these settings win
        // over appsettings.Development.json's Debug, as every UseSetting above does).
        builder.UseSetting("Logging:LogLevel:Default", "Warning");
        builder.UseSetting("Logging:LogLevel:Microsoft.AspNetCore", "Warning");
        builder.UseSetting("Logging:LogLevel:Microsoft.AspNetCore.Hosting.Diagnostics", "Warning");
        builder.ConfigureTestServices(services =>
        {
            services.RemoveAll<MapCatalog>();
            services.AddSingleton(TestMaps.Catalog());
            services.RemoveAll<ObjectiveMapCatalog>();
            services.AddSingleton(new ObjectiveMapCatalog(TestMaps.All.Select(m => new ObjectiveMapDefinition(m.Id,
                new Arena.Contracts.Realtime.Vector3Dto(-100, 0, 0), new Arena.Contracts.Realtime.Vector3Dto(100, 0, 0),
                new[] { new ObjectivePointDefinition("A", new Arena.Contracts.Realtime.Vector3Dto(0, 0, 0)) }))));
            if (_withoutHostedServices)
            {
                services.RemoveAll<IHostedService>();
            }
        });
    }

    public override async ValueTask DisposeAsync()
    {
        await base.DisposeAsync();
        try
        {
            SqliteConnection.ClearAllPools();
        }
        catch (Exception)
        {
            // best effort
        }

        foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
        {
            try
            {
                File.Delete(_databasePath + suffix);
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }
}

/// <summary>
/// A well-behaved client on a real socket (the pattern of <c>StalledPeerTests.Player</c>): a <see cref="ClientWebSocket"/>
/// whose every frame a background pump reads at once and stamps with <see cref="PerfClock"/>.
/// </summary>
internal sealed class PerfClient : IAsyncDisposable
{
    private readonly Channel<(WsFrame Frame, double AtMs)> _inbox = Channel.CreateUnbounded<(WsFrame, double)>();
    private readonly CancellationTokenSource _stop = new();
    private readonly Task _pump;
    private readonly SemaphoreSlim _sendLock = new(1, 1);

    private PerfClient(ClientWebSocket socket, string id, Action<PerfClient, WsFrame, double>? onFrame)
    {
        Socket = socket;
        Id = id;
        OnFrame = onFrame;
        _pump = PumpAsync();
    }

    public ClientWebSocket Socket { get; }
    public string Id { get; }

    /// <summary>Called on the pump for every frame, before it is queued (the S4 latency sampler).</summary>
    public Action<PerfClient, WsFrame, double>? OnFrame { get; }

    public static async Task<PerfClient> ConnectAsync(HttpClient http, Uri baseUri, string prefix, CancellationToken ct,
        Action<PerfClient, WsFrame, double>? onFrame = null)
    {
        var auth = await TestApi.RegisterAsync(http, TestApi.NewUsername(prefix), ct: ct);
        var socket = new ClientWebSocket();
        socket.Options.SetRequestHeader("Authorization", "Bearer " + auth.AccessToken);
        await socket.ConnectAsync(new Uri($"ws://127.0.0.1:{baseUri.Port}/ws"), ct);
        await WsTest.ReceiveWelcomeSequenceAsync(socket, ct);
        return new PerfClient(socket, auth.Player.Id, onFrame);
    }

    /// <summary>A client that completes the handshake over a socket with the smallest receive buffer and then never reads.</summary>
    public static async Task<(WebSocket Socket, string Id)> ConnectStalledAsync(HttpClient http, Uri baseUri, string prefix, CancellationToken ct)
    {
        var auth = await TestApi.RegisterAsync(http, TestApi.NewUsername(prefix), ct: ct);
        var tcp = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp) { ReceiveBufferSize = 1024, NoDelay = true };
        await tcp.ConnectAsync(new IPEndPoint(IPAddress.Loopback, baseUri.Port), ct);
        var stream = new NetworkStream(tcp, ownsSocket: true);
        var key = Convert.ToBase64String(RandomNumberGenerator.GetBytes(16));
        var upgrade = "GET /ws HTTP/1.1\r\n"
                      + $"Host: 127.0.0.1:{baseUri.Port}\r\n"
                      + "Upgrade: websocket\r\n"
                      + "Connection: Upgrade\r\n"
                      + $"Sec-WebSocket-Key: {key}\r\n"
                      + "Sec-WebSocket-Version: 13\r\n"
                      + $"Authorization: Bearer {auth.AccessToken}\r\n\r\n";
        await stream.WriteAsync(Encoding.ASCII.GetBytes(upgrade), ct);
        var head = new StringBuilder();
        var one = new byte[1];
        while (!head.ToString().EndsWith("\r\n\r\n", StringComparison.Ordinal))
        {
            if (await stream.ReadAsync(one, ct) == 0)
            {
                throw new InvalidOperationException("The server closed the connection during the upgrade: " + head);
            }

            head.Append((char)one[0]);
        }

        Assert.StartsWith("HTTP/1.1 101", head.ToString(), StringComparison.Ordinal);
        var socket = WebSocket.CreateFromStream(stream, new WebSocketCreationOptions { IsServer = false, KeepAliveInterval = TimeSpan.Zero });
        await WsTest.ReceiveWelcomeSequenceAsync(socket, ct);
        return (socket, auth.Player.Id);
    }

    public async Task SendAsync(string type, object payload, CancellationToken ct)
    {
        await _sendLock.WaitAsync(ct);
        try
        {
            await WsTest.SendAsync(Socket, type, payload, ct);
        }
        finally
        {
            _sendLock.Release();
        }
    }

    /// <summary>The next frame that satisfies <paramref name="predicate"/>, with the <see cref="PerfClock"/> time it arrived.</summary>
    public async Task<(WsFrame Frame, double AtMs)> NextAsync(Func<WsFrame, bool> predicate, CancellationToken ct)
    {
        while (true)
        {
            var entry = await _inbox.Reader.ReadAsync(ct);
            if (predicate(entry.Frame)) return entry;
        }
    }

    public async ValueTask DisposeAsync()
    {
        _stop.Cancel();
        try
        {
            await _pump;
        }
        catch (Exception)
        {
            // teardown only
        }

        await WsTest.CloseQuietlyAsync(Socket);
        _stop.Dispose();
        _sendLock.Dispose();
    }

    private async Task PumpAsync()
    {
        try
        {
            while (true)
            {
                var frame = await WsTest.ReceiveFrameAsync(Socket, _stop.Token);
                var at = PerfClock.NowMs;
                OnFrame?.Invoke(this, frame, at);
                _inbox.Writer.TryWrite((frame, at));
            }
        }
        catch (Exception)
        {
            // closed, aborted or stopped
        }
        finally
        {
            _inbox.Writer.TryComplete();
        }
    }
}

/// <summary>One monotonic clock for every client of a test, so a relayed <c>sentMs</c> can be compared with an arrival.</summary>
internal static class PerfClock
{
    private static readonly Stopwatch Clock = Stopwatch.StartNew();

    public static double NowMs => Clock.Elapsed.TotalMilliseconds;
}

/// <summary>The request of one <c>battle.tank.state</c>, as the client sends it (docs/PROTOCOL.md).</summary>
internal static class PerfPose
{
    public static object Request(int seq, int incarnation, bool snap, double sentMs, double x, double z, double yaw) => new
    {
        seq,
        incarnation,
        snap,
        sentMs = (int)sentMs,
        position = new { x, y = 0.0, z },
        rotation = new { x = 0.0, y = Math.Sin(yaw / 2), z = 0.0, w = Math.Cos(yaw / 2) },
        linearVelocity = new { x = 4.0 * Math.Cos(yaw), y = 0.0, z = 4.0 * Math.Sin(yaw) },
        angularVelocity = new { x = 0.0, y = 0.8, z = 0.0 },
        turretYaw = 0.0,
        turretRate = 0.0,
        throttle = 1,
        steer = 1,
    };
}

/// <summary>Counters of the whole process over a measured window: CPU, allocations, lock contention, collections.</summary>
internal sealed class ProcessCounters
{
    private readonly TimeSpan _cpu;
    private readonly long _allocated;
    private readonly long _contention;
    private readonly int[] _collections;
    private readonly Stopwatch _wall = Stopwatch.StartNew();

    private ProcessCounters()
    {
        using var process = Process.GetCurrentProcess();
        _cpu = process.TotalProcessorTime;
        _allocated = GC.GetTotalAllocatedBytes(precise: true);
        _contention = Monitor.LockContentionCount;
        _collections = [GC.CollectionCount(0), GC.CollectionCount(1), GC.CollectionCount(2)];
    }

    public static ProcessCounters Start() => new();

    public object Stop()
    {
        using var process = Process.GetCurrentProcess();
        var wall = _wall.Elapsed.TotalSeconds;
        var cpuMs = (process.TotalProcessorTime - _cpu).TotalMilliseconds;
        var allocated = GC.GetTotalAllocatedBytes(precise: true) - _allocated;
        var contention = Monitor.LockContentionCount - _contention;
        return new
        {
            wallSeconds = Math.Round(wall, 3),
            cpuMs = Math.Round(cpuMs, 1),
            cpuMsPerSecond = Math.Round(cpuMs / wall, 1),
            allocatedMb = Math.Round(allocated / 1048576.0, 2),
            allocatedMbPerSecond = Math.Round(allocated / 1048576.0 / wall, 2),
            lockContentions = contention,
            lockContentionsPerSecond = Math.Round(contention / wall, 1),
            gen0 = GC.CollectionCount(0) - _collections[0],
            gen1 = GC.CollectionCount(1) - _collections[1],
            gen2 = GC.CollectionCount(2) - _collections[2],
        };
    }
}

/// <summary>Arrival times of one frame type at one client, and the gaps between them.</summary>
internal sealed class ArrivalLog
{
    private readonly ConcurrentQueue<double> _times = new();

    public void Add(double atMs) => _times.Enqueue(atMs);

    public double[] Times => _times.ToArray();

    public static double[] Gaps(IReadOnlyList<double> times)
    {
        var gaps = new double[Math.Max(times.Count - 1, 0)];
        for (var i = 1; i < times.Count; i++) gaps[i - 1] = times[i] - times[i - 1];
        return gaps;
    }
}
