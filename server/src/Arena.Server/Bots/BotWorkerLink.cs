using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Arena.Contracts;

namespace Arena.Server.Bots;

/// <summary>What a physics worker is started with: the battle, its map and the sensing intervals it runs at.</summary>
public sealed record BotWorkerStart(string BattleId, string MapFile, double PerceptionSeconds, double GeometrySeconds, double ReplanSeconds);

/// <summary>
/// One live link to a physics worker: newline-delimited JSON both ways, one worker frame answered by one server reply.
/// Disposing it ends the worker.
/// </summary>
public interface IBotWorkerLink : IDisposable
{
    /// <summary>The worker's next frame, or null once the worker is gone.</summary>
    Task<string?> ReadLineAsync(CancellationToken ct);

    Task WriteLineAsync(string line, CancellationToken ct);

    /// <summary>The worker process's working set in bytes, or null when it cannot be read.</summary>
    long? MemoryBytes { get; }
}

/// <summary>
/// Starts physics workers. The task completes once the worker has authenticated, loaded the battle's map and said READY;
/// the caller bounds the wait with <paramref name="ct"/>.
/// </summary>
public interface IBotWorkerLauncher
{
    Task<IBotWorkerLink> StartAsync(BotWorkerStart start, CancellationToken ct);
}

/// <summary>
/// The server's own worker: a headless Godot process running <c>res://server_sim/bot_world.tscn</c>, which connects back
/// over loopback TCP, proves the per-start key and answers READY once its map and navigation are built.
/// </summary>
public sealed class GodotBotWorkerLauncher(BotOptions options, ILogger<GodotBotWorkerLauncher> logger) : IBotWorkerLauncher
{
    /// <summary>
    /// The version of the server ↔ worker line protocol. The config carries it and the worker must answer <c>READY 2</c>:
    /// a worker built for another version (an old deploy beside a new server) is refused at once instead of misreading
    /// frames.
    /// </summary>
    public const int Protocol = 2;

    private const string WorkerLogPrefix = "bot-worker-";
    private const int MaxWorkerLogs = 40;

    public async Task<IBotWorkerLink> StartAsync(BotWorkerStart start, CancellationToken ct)
    {
        var packaged = !string.IsNullOrWhiteSpace(options.WorkerExecutable);
        var project = packaged ? null : FindProject();
        var executable = packaged ? Path.GetFullPath(options.WorkerExecutable)
            : string.IsNullOrWhiteSpace(options.GodotExecutable)
                ? OperatingSystem.IsWindows() ? "Godot_v4.7.2-stable_win64_console.exe" : "godot"
                : options.GodotExecutable;
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start(1);
        Process? child = null;
        TcpBotWorkerLink? link = null;
        try
        {
            var secret = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
            var info = new ProcessStartInfo(executable) { UseShellExecute = false, CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden, RedirectStandardOutput = true, RedirectStandardError = true,
                WorkingDirectory = project ?? Path.GetDirectoryName(executable) };
            var logDirectory = PrepareLogDirectory();
            foreach (var arg in Arguments(project, Path.Combine(logDirectory,
                $"{WorkerLogPrefix}{DateTime.UtcNow:yyyyMMdd-HHmmss}-{Guid.NewGuid():N}.log"))) info.ArgumentList.Add(arg);
            PrepareEnvironment(info.Environment, options, ((IPEndPoint)listener.LocalEndpoint).Port, secret);
            child = Process.Start(info) ?? throw new InvalidOperationException("Godot did not start.");
            LowerPriority(child);
            _ = DrainAsync(child.StandardOutput, start.BattleId);
            _ = DrainAsync(child.StandardError, start.BattleId);
            var peer = await listener.AcceptTcpClientAsync(ct);
            peer.NoDelay = true;
            link = new TcpBotWorkerLink(child, peer);
            var hello = await link.ReadLineAsync(ct);
            if (hello is null || !CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(hello), Encoding.UTF8.GetBytes(secret)))
                throw new InvalidOperationException("Physics worker authentication failed.");
            await link.WriteLineAsync(JsonSerializer.Serialize(new { protocol = Protocol, mapFile = start.MapFile,
                perceptionSeconds = start.PerceptionSeconds, geometrySeconds = start.GeometrySeconds,
                replanSeconds = start.ReplanSeconds }, ArenaJson.Options), ct);
            var ready = await link.ReadLineAsync(ct);
            if (ready == "READY") throw new InvalidOperationException("Physics worker speaks an older protocol than " + Protocol + ".");
            if (ready is null || !ready.StartsWith("READY", StringComparison.Ordinal))
                throw new InvalidOperationException("Physics worker did not load the map.");
            if (ready != "READY " + Protocol)
                throw new InvalidOperationException("Physics worker speaks protocol " + ready[5..].Trim() + ", this server " + Protocol + ".");
            return link;
        }
        catch
        {
            if (link is not null) link.Dispose();
            else if (child is not null) { try { if (!child.HasExited) child.Kill(true); } finally { child.Dispose(); } }
            throw;
        }
        finally { listener.Stop(); }
    }

    /// <summary>
    /// The folder of the workers' Godot logs (<c>Bots:LogDirectory</c>, else <c>arena-bot-worker</c> under the system temp
    /// directory), created if need be. One log is written per worker start, so the oldest of this feature's own files
    /// (<c>bot-worker-*.log</c>, nothing else in the folder) go once there are more than <see cref="MaxWorkerLogs"/>.
    /// </summary>
    private string PrepareLogDirectory()
    {
        var directory = string.IsNullOrWhiteSpace(options.LogDirectory)
            ? Path.Combine(Path.GetTempPath(), "arena-bot-worker")
            : Path.GetFullPath(options.LogDirectory);
        Directory.CreateDirectory(directory);
        try
        {
            foreach (var stale in new DirectoryInfo(directory).GetFiles(WorkerLogPrefix + "*.log")
                         .OrderByDescending(f => f.LastWriteTimeUtc).Skip(MaxWorkerLogs))
                stale.Delete();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            logger.LogDebug(ex, "Could not prune the bot worker logs in {Directory}", directory);
        }
        return directory;
    }

    /// <summary>
    /// The physics worker yields to the server's own threads when the machine is busy: a bot that is late costs a tick of
    /// play, a server that is late costs every player's.
    /// </summary>
    private void LowerPriority(Process worker)
    {
        try { worker.PriorityClass = ProcessPriorityClass.BelowNormal; }
        catch (Exception ex) when (ex is InvalidOperationException or System.ComponentModel.Win32Exception or PlatformNotSupportedException)
        {
            logger.LogDebug(ex, "Could not lower the priority of the bot physics worker");
        }
    }

    /// <summary>
    /// The worker's command line: headless at 60 fps with its own log, running the bot world — from the Godot project at
    /// <paramref name="project"/>, or, with none, from the packaged worker's own pack, which has no scene argument: an exported
    /// binary refuses one, so its main scene is the bot world (project.godot, <c>run/main_scene.arena_bot_worker</c>).
    /// </summary>
    internal static string[] Arguments(string? project, string logFile) => project is null
        ? ["--headless", "--max-fps", "60", "--log-file", logFile]
        : ["--headless", "--path", project, "--max-fps", "60", "--log-file", logFile, "res://server_sim/bot_world.tscn"];

    /// <summary>
    /// The worker's environment. It inherits the server's, and the server's holds its secrets (ARENA_Jwt__Secret signs every
    /// session): every ARENA_ value goes, and the worker gets only its ARENA_BOT_ ones — the link's port and key, whether to
    /// log its diagnostics, and the folders <paramref name="options"/> names for its files.
    /// </summary>
    internal static void PrepareEnvironment(IDictionary<string, string?> environment, BotOptions options, int port, string secret)
    {
        foreach (var name in environment.Keys.Where(k => k.StartsWith("ARENA_", StringComparison.OrdinalIgnoreCase)).ToArray())
            environment.Remove(name);
        environment["ARENA_BOT_PORT"] = port.ToString(System.Globalization.CultureInfo.InvariantCulture);
        environment["ARENA_BOT_KEY"] = secret;
        environment["ARENA_BOT_DIAGNOSTICS"] = options.Diagnostics ? "1" : "0";
        // A packaged worker's unconfigured folders are the ones build_bot_worker.ps1 puts beside it: in an exported build the
        // worker's own development defaults (res://../) do not exist, and missing tank models would give fallback hulls.
        var beside = string.IsNullOrWhiteSpace(options.WorkerExecutable) ? null : Path.GetDirectoryName(Path.GetFullPath(options.WorkerExecutable));
        foreach (var (name, folder, packaged) in new[] { ("ARENA_BOT_MAPS", options.MapsPath, "maps"),
            ("ARENA_BOT_TANK_GLTF", options.TankModelsPath, "tanks_gltf"), ("ARENA_BOT_TANK_DATA", options.TankDataPath, "") })
        {
            var path = !string.IsNullOrWhiteSpace(folder) ? folder : beside is not null && packaged.Length > 0 ? Path.Combine(beside, packaged) : null;
            if (path is not null) environment[name] = Path.GetFullPath(path);
        }
    }

    private string FindProject()
    {
        if (!string.IsNullOrWhiteSpace(options.ProjectPath))
        {
            var configured = Path.GetFullPath(options.ProjectPath);
            if (File.Exists(Path.Combine(configured, "server_sim", "bot_world.tscn"))) return configured;
            throw new InvalidOperationException("Bots:ProjectPath does not contain the physics worker.");
        }
        foreach (var start in new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory })
            for (DirectoryInfo? folder = new(start); folder is not null; folder = folder.Parent)
            {
                var candidate = Path.Combine(folder.FullName, "client", "game");
                if (File.Exists(Path.Combine(candidate, "server_sim", "bot_world.tscn"))) return candidate;
            }
        throw new InvalidOperationException("Set Bots:ProjectPath to the deployed Godot physics project.");
    }

    private async Task DrainAsync(StreamReader reader, string battleId)
    {
        try
        {
            while (await reader.ReadLineAsync() is { } line)
                if (line.Contains("SCRIPT ERROR:", StringComparison.Ordinal) || line.Contains("BOT_WORLD", StringComparison.Ordinal))
                    logger.LogInformation("Physics worker {Battle}: {Message}", battleId, line[..Math.Min(1000, line.Length)]);
        }
        catch (Exception ex) when (ex is IOException or ObjectDisposedException) { }
    }
}

/// <summary>The loopback TCP link to a Godot worker process; disposing it closes the socket and ends the process tree.</summary>
public sealed class TcpBotWorkerLink(Process process, TcpClient transport) : IBotWorkerLink
{
    private readonly StreamReader _reader = new(transport.GetStream(), Encoding.UTF8);
    private readonly StreamWriter _writer = new(transport.GetStream(), new UTF8Encoding(false)) { AutoFlush = true };

    public Task<string?> ReadLineAsync(CancellationToken ct) => _reader.ReadLineAsync(ct).AsTask();

    public Task WriteLineAsync(string line, CancellationToken ct) => _writer.WriteLineAsync(line.AsMemory(), ct);

    public long? MemoryBytes
    {
        get
        {
            try
            {
                process.Refresh();
                return process.HasExited ? null : process.WorkingSet64;
            }
            catch (InvalidOperationException)
            {
                return null;
            }
        }
    }

    public void Dispose()
    {
        transport.Dispose();
        // Kill can also fail with Win32Exception or AggregateException (a child already gone, access denied): the link is
        // being given up either way, and a throw here would end the supervisor that is about to restart the worker.
        try { if (!process.HasExited) process.Kill(entireProcessTree: true); } catch (Exception) { }
        process.Dispose();
    }
}
