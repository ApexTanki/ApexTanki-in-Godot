using System.Collections.Concurrent;
using System.Net.WebSockets;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Garage;
using Arena.Server.Maps;
using Arena.Server.Realtime;

namespace Arena.Server.Bots;

public sealed record BotReport(string Id, string Type, JsonElement Payload);
public sealed record BotFrame(IReadOnlyList<BotReport> Reports, IReadOnlyList<BotObservation> Observations,
    // Sent once, with a worker's first frame: its map's chokes, high ground and routes (bot plan phase 14).
    IReadOnlyList<BotAnnotation>? Annotations = null);

/// <summary>
/// The bots' supervisor. Every battle with bots gets a <see cref="BotBattle"/> and one loop that starts its physics worker
/// (a server-owned headless Godot process; no player runs or controls it) in the background, runs it, and replaces it
/// when it dies, stalls, writes garbage or outgrows its memory — with a doubling backoff and a breaker — while the battle
/// goes on. Nothing here ever waits on a player's socket loop.
/// </summary>
public sealed class BotRuntime(BotOptions options, IBotWorkerLauncher launcher, MapCatalog maps, GarageCatalog garage,
    TimeProvider time, IServiceProvider services, ILogger<BotRuntime> logger) : BackgroundService
{
    /// <summary>How long the worker may stay silent, and how long the write of one reply to it may take, before it is replaced.</summary>
    private static readonly TimeSpan WorkerFrameTimeout = TimeSpan.FromSeconds(10);

    /// <summary>The longest stretch of a restart wait between two checks that the battle still wants its bots.</summary>
    private static readonly TimeSpan WaitSlice = TimeSpan.FromSeconds(2);

    /// <summary>The worker's memory is read every this many frames (about 5 s at its 20 Hz).</summary>
    private const int MemoryCheckFrames = 100;

    /// <summary>A tick that fails outside every bot's own part is answered with a hold; this many in a row replace the worker.</summary>
    private const int MaxFailedTicks = 40;

    /// <summary>
    /// The answer to a frame whose tick failed: every bot stands still for one frame (zero inputs, no fire) and keeps the
    /// world as it is. Never the previous answer: that one carries one-shot knockback impacts.
    /// </summary>
    private const string HoldReply = "{\"hold\":true}";

    private readonly ConcurrentDictionary<string, BotBattle> _battles = new(StringComparer.Ordinal);
    private readonly object _ensureLock = new();
    private SemaphoreSlim? _startSlots;
    private CancellationToken _shutdown;

    public BotOptions Options => options;

    /// <summary>The server's map catalog: the one battles are created from, so a bot always loads its battle's map.</summary>
    public MapCatalog Maps => maps;

    /// <summary>The server's garage catalog: the hulls, turrets and paints a bot's loadout is drawn from.</summary>
    public GarageCatalog Garage => garage;

    /// <summary>The turrets and hulls as the bots know them (bot_knowledge.json + the catalog), read on first use.</summary>
    public BotKnowledge Knowledge => _knowledge.Value;
    private readonly Lazy<BotKnowledge> _knowledge = new(() => BotKnowledge.Load(garage));

    public bool IsBot(string id) => IsBotId(id);

    /// <summary>
    /// A bot's roster id (<c>bot:&lt;guid&gt;</c>). A bot has no account, so nothing that pays out crystals may count one: the
    /// battle fund and the prize table both leave these ids out.
    /// </summary>
    public static bool IsBotId(string? id) => id is not null && id.StartsWith("bot:", StringComparison.Ordinal);

    /// <summary>How many battles have bots (each with its supervisor and, while one runs, its worker).</summary>
    public int ActiveSimulations => _battles.Count;

    public bool TryGet(string battleId, out BotBattle battle) => _battles.TryGetValue(battleId, out battle!);

    /// <summary>
    /// A player's accepted shot (<c>battle.shot.fired</c>), for the worker's threat sensor (bot plan phase 11): the bots see
    /// its shell coming as a player's client draws it. A bot's own shot already lives in the worker and is not sent back.
    /// </summary>
    public void ObserveShot(string battleId, BattleShotFiredPayload shot)
    {
        if (!IsBot(shot.PlayerId) && _battles.TryGetValue(battleId, out var battle) && battle.Shots.Count < 256) battle.Shots.Enqueue(shot);
    }

    /// <summary>A player's railgun charge (<c>battle.charge.started</c>), for the worker's threat sensor; a bot's own is local.</summary>
    public void ObserveCharge(string battleId, BattleChargeStartedPayload charge)
    {
        if (!IsBot(charge.PlayerId) && _battles.TryGetValue(battleId, out var battle) && battle.Charges.Count < 64) battle.Charges.Enqueue(charge);
    }

    /// <summary>A tank of <paramref name="battleId"/> died (the kill line every player sees): its bots forget what they dealt it.</summary>
    public void ObserveKill(string battleId, string victimId)
    {
        if (_battles.TryGetValue(battleId, out var battle) && battle.Deaths.Count < 256) battle.Deaths.Enqueue(victimId);
    }

    /// <summary>
    /// A mine went off under <paramref name="victimId"/> (docs/MINES_SPEC.md "Mine physics"): when it is one of this battle's
    /// bots, the worker throws its body at the next frame. A human's own client does that for its own tank, so a human victim is
    /// not queued, and neither is anyone in a battle without bots.
    /// </summary>
    public void ObserveMineBlast(string battleId, string victimId, Vector3Dto anchor, double impulse)
    {
        if (IsBot(victimId) && _battles.TryGetValue(battleId, out var battle) && battle.MineBlasts.Count < 64)
            battle.MineBlasts.Enqueue(new BotMineBlast(victimId, anchor, impulse));
    }

    public void ObserveDamage(string battleId, BattleDamagedPayload damage)
    {
        // A bot's own hit, for its damage ledger (the brain sees the damage it dealt, never the victim's health). A teammate's push
        // with friendly fire off carries damage 0 (WC-3): it is no damage dealt (the hub's impacts loop skips the grudge).
        if (damage.Damage > 0 && IsBot(damage.SourcePlayerId ?? "") && _battles.TryGetValue(battleId, out var dealer)
            && dealer.Dealt.Count < 256)
            dealer.Dealt.Enqueue(damage);
        // Shots simulated by this worker already apply their normal physical impact locally.
        if (IsBot(damage.PlayerId) && !IsBot(damage.SourcePlayerId ?? "")
            && _battles.TryGetValue(battleId, out var battle) && battle.Impacts.Count < 256)
            battle.Impacts.Enqueue(damage);
    }

    /// <summary>
    /// The bots of <paramref name="battleId"/>, created with their supervisor if the battle has none yet (or only one that is
    /// closing). Returns at once: the worker starts in the background. Throws when the server already supervises
    /// <c>Bots:MaxSimulations</c> battles.
    /// </summary>
    public BotBattle Ensure(string battleId, string mapFile) => EnsureCore(battleId, mapFile, fillTarget: null);

    /// <summary>
    /// A permanent battle's bots (<see cref="Ensure"/>), kept at <paramref name="fillTarget"/> tanks: their worker is started
    /// and restarted for as long as the battle lives, and pauses whenever no human is inside.
    /// </summary>
    public BotBattle EnsurePinned(string battleId, string mapFile, int fillTarget)
        => EnsureCore(battleId, mapFile, Math.Max(0, fillTarget));

    private BotBattle EnsureCore(string battleId, string mapFile, int? fillTarget)
    {
        lock (_ensureLock)
        {
            if (_battles.TryGetValue(battleId, out var existing) && !existing.Stop.IsCancellationRequested && !existing.Closing)
            {
                if (fillTarget is not null) existing.FillTarget = fillTarget;
                return existing;
            }
            // A closing supervisor still holds its entry until it has cleaned up; the new one takes the entry over (the old
            // one removes only itself).
            if (_battles.Count - (existing is null ? 0 : 1) >= Math.Clamp(options.MaxSimulations, 1, 64))
                throw new InvalidOperationException("Bot simulation limit reached.");
            // Set before the supervisor starts: it reads Pinned at its first start.
            var battle = new BotBattle(battleId, mapFile) { FillTarget = fillTarget };
            _battles[battleId] = battle;
            battle.Loop = Task.Run(() => SuperviseAsync(battle));
            return battle;
        }
    }

    /// <summary>
    /// Whether the battle still wants its bots: it exists and, unless it is permanent, has a human. A supervisor that is
    /// waiting to restart its worker gives up as soon as this turns false.
    /// </summary>
    private bool StillWanted(BotBattle battle)
        => services.GetRequiredService<BattleService>().TryGetHeadcount(battle.BattleId, out var headcount)
           && (battle.Pinned || headcount.Humans > 0);

    private async Task SuperviseAsync(BotBattle battle)
    {
        var hub = services.GetRequiredService<WebSocketHub>();
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(_shutdown, battle.Stop.Token);
        var token = lifetime.Token;
        var backoff = BaseBackoff();
        var failures = new Queue<DateTimeOffset>();
        try
        {
            while (!token.IsCancellationRequested)
            {
                if (!StillWanted(battle))
                {
                    await hub.CloseBotsAsync(battle, "not_in_battle", "The battle is no longer available.");
                    return;
                }
                IBotWorkerLink link;
                try
                {
                    link = await StartWorkerAsync(battle, token);
                }
                catch (Exception ex) when (!token.IsCancellationRequested)
                {
                    logger.LogWarning(ex, "Could not start the bot worker of {Battle}", battle.BattleId);
                    if (!battle.EverStarted && !battle.Pinned)
                    {
                        // Nothing ever ran here: answer the waiting /addbot and give up rather than retry a broken setup.
                        await hub.CloseBotsAsync(battle, "bots_unavailable",
                            "Could not start the bot physics worker. Check the server's Bots configuration.");
                        return;
                    }
                    if (!await BackOffAsync()) return;
                    continue;
                }

                battle.EverStarted = true;
                battle.Link = link;
                var started = time.GetUtcNow();
                var ended = await RunLinkAsync(battle, link, hub, token);
                battle.Link = null;
                DisposeQuietly(link);
                // The worker is gone: its bots leave the battle (clients see them go rather than freeze) and the next worker
                // seats them again.
                await hub.DropBotSeatsAsync(battle);
                if (ended == LinkEnd.NotNeeded)
                {
                    await hub.CloseBotsAsync(battle, "not_in_battle", "The battle's bots have stopped.");
                    return;
                }
                if (ended != LinkEnd.Failed || token.IsCancellationRequested) return;
                if (time.GetUtcNow() - started >= TimeSpan.FromSeconds(Math.Max(1, options.HealthyResetSeconds)))
                {
                    backoff = BaseBackoff();
                    failures.Clear();
                }
                if (!await BackOffAsync()) return;
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            logger.LogError(ex, "The bot supervisor of {Battle} failed", battle.BattleId);
        }
        finally
        {
            // Whatever happened above, the battle's bots leave and its entry goes: a supervisor that left an entry behind
            // would hold one of Bots:MaxSimulations for good.
            battle.Closing = true;
            try { battle.Stop.Cancel(); } catch (ObjectDisposedException) { }
            try { await hub.DropBotSeatsAsync(battle); }
            catch (Exception ex) { logger.LogWarning(ex, "Dropping the bots of {Battle} failed", battle.BattleId); }
            _battles.TryRemove(new KeyValuePair<string, BotBattle>(battle.BattleId, battle));
            try { battle.Dispose(); }
            catch (Exception ex) { logger.LogWarning(ex, "Disposing the bots of {Battle} failed", battle.BattleId); }
        }

        // Counts one failure and waits before the next start: the doubling backoff, or the breaker's pause once the battle
        // has failed BreakerFailures times within BreakerWindowSeconds. False when the battle stops wanting its bots (or the
        // server stops) meanwhile.
        async Task<bool> BackOffAsync()
        {
            var now = time.GetUtcNow();
            failures.Enqueue(now);
            while (failures.Count > 0 && now - failures.Peek() > TimeSpan.FromSeconds(Math.Max(1, options.BreakerWindowSeconds)))
                failures.Dequeue();
            var wait = backoff;
            if (failures.Count >= Math.Max(1, options.BreakerFailures))
            {
                wait = TimeSpan.FromSeconds(Math.Max(1, options.BreakerPauseSeconds));
                logger.LogError("The bot worker of {Battle} failed {Count} times in {Window} s: no restart for {Pause} s",
                    battle.BattleId, failures.Count, options.BreakerWindowSeconds, wait.TotalSeconds);
                failures.Clear();
                backoff = BaseBackoff();
                battle.RestartBlockedUntil = now + wait;
            }
            else
            {
                backoff = TimeSpan.FromMilliseconds(Math.Min(backoff.TotalMilliseconds * 2, Math.Max(options.RestartBackoffMaxMs, 1)));
            }
            try
            {
                var until = now + wait;
                for (var left = wait; left > TimeSpan.Zero; left = until - time.GetUtcNow())
                {
                    await Task.Delay(left < WaitSlice ? left : WaitSlice, time, token);
                    if (!StillWanted(battle))
                    {
                        await hub.CloseBotsAsync(battle, "not_in_battle", "The battle is no longer available.");
                        return false;
                    }
                }
                return true;
            }
            catch (OperationCanceledException)
            {
                return false;
            }
            finally
            {
                battle.RestartBlockedUntil = null;
            }
        }
    }

    private TimeSpan BaseBackoff() => TimeSpan.FromMilliseconds(Math.Max(1, options.RestartBackoffMs));

    private void DisposeQuietly(IBotWorkerLink link)
    {
        try { link.Dispose(); }
        catch (Exception ex) { logger.LogWarning(ex, "Ending a bot worker failed"); }
    }

    private async Task<IBotWorkerLink> StartWorkerAsync(BotBattle battle, CancellationToken token)
    {
        var slots = LazyInitializer.EnsureInitialized(ref _startSlots,
            () => new SemaphoreSlim(Math.Clamp(options.MaxConcurrentStarts, 1, 4)));
        await slots.WaitAsync(token);
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
            timeout.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(options.StartupTimeoutSeconds, 5, 120)));
            return await launcher.StartAsync(new BotWorkerStart(battle.BattleId, battle.MapFile,
                Math.Clamp(options.Expert.PerceptionSeconds, .1, .4),
                Math.Clamp(options.Expert.GeometrySeconds, .5, 3),
                Math.Clamp(options.Expert.ReplanSeconds, .4, 3)), timeout.Token);
        }
        finally
        {
            slots.Release();
        }
    }

    /// <summary>
    /// How a worker's life ended: the battle or the server stopped; the battle no longer needs a worker (no human left in an
    /// <c>/addbot</c> battle, or no bot left in it); or the worker failed and is replaced.
    /// </summary>
    private enum LinkEnd { Stopped, NotNeeded, Failed }

    /// <summary>One worker's life: its frames answered one by one until it fails, the battle stops or no longer needs it.</summary>
    private async Task<LinkEnd> RunLinkAsync(BotBattle battle, IBotWorkerLink link, WebSocketHub hub, CancellationToken token)
    {
        var failedTicks = 0;
        var frames = 0;
        try
        {
            while (!token.IsCancellationRequested)
            {
                // The silence bound covers the wait for the worker's next frame, and the write of the reply has a bound of its
                // own: the server's pass over the frame (TickBotsAsync) may take a while behind the battle's gate, and must not
                // use up the time the reply needs.
                string? line;
                using (var silence = CancellationTokenSource.CreateLinkedTokenSource(token))
                {
                    silence.CancelAfter(WorkerFrameTimeout);
                    line = await link.ReadLineAsync(silence.Token);
                }
                if (line is null) return Failed("closed its link");
                if (line.Length > 2_000_000) return Failed("sent an oversized frame");
                BotFrame? frame;
                try
                {
                    frame = JsonSerializer.Deserialize<BotFrame>(line, ArenaJson.Options);
                }
                catch (JsonException)
                {
                    return Failed("sent a line that is not a frame");
                }
                if (frame is null) return Failed("sent an empty frame");
                if (++frames % MemoryCheckFrames == 0 && options.WorkerMemoryLimitMb > 0
                    && link.MemoryBytes is { } bytes && bytes > options.WorkerMemoryLimitMb * 1024L * 1024L)
                    return Failed($"uses {bytes / (1024 * 1024)} MB, over Bots:WorkerMemoryLimitMb");

                string reply;
                try
                {
                    var response = await hub.TickBotsAsync(battle, frame, token);
                    if (response is null) return LinkEnd.NotNeeded;
                    reply = JsonSerializer.Serialize(response, ArenaJson.Options);
                    failedTicks = 0;
                }
                catch (Exception ex) when (!token.IsCancellationRequested)
                {
                    // A fault outside every bot's own part of the tick: the bots hold still for this frame.
                    logger.LogWarning(ex, "Bot tick failed in {Battle}", battle.BattleId);
                    if (++failedTicks >= MaxFailedTicks) return Failed("keeps failing its ticks");
                    reply = HoldReply;
                }
                using var write = CancellationTokenSource.CreateLinkedTokenSource(token);
                write.CancelAfter(WorkerFrameTimeout);
                await link.WriteLineAsync(reply, write.Token);
            }
            return LinkEnd.Stopped;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
            return LinkEnd.Stopped;
        }
        catch (Exception ex) when (ex is not OutOfMemoryException)
        {
            logger.LogWarning(ex, "The bot worker of {Battle} failed", battle.BattleId);
            return LinkEnd.Failed;
        }

        LinkEnd Failed(string why)
        {
            logger.LogWarning("The bot worker of {Battle} {Why}: replacing it", battle.BattleId, why);
            return LinkEnd.Failed;
        }
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        _shutdown = stoppingToken;
        try { await Task.Delay(Timeout.Infinite, stoppingToken); } catch (OperationCanceledException) { }
        var loops = new List<Task>();
        foreach (var battle in _battles.Values)
        {
            try { battle.Stop.Cancel(); } catch (ObjectDisposedException) { }
            if (battle.Loop is { } loop) loops.Add(loop);
        }
        await Task.WhenAll(loops);
    }
}

// Reuse the exact gameplay handlers without registering fake network accounts/sockets.
// Private replies are discarded; normal broadcasts still reach the battle's real connections.
internal sealed class BotReplySink : WebSocket
{
    public override WebSocketCloseStatus? CloseStatus => null;
    public override string? CloseStatusDescription => null;
    public override WebSocketState State => WebSocketState.Open;
    public override string? SubProtocol => null;
    public override void Abort() { }
    public override void Dispose() { }
    public override Task CloseAsync(WebSocketCloseStatus status, string? description, CancellationToken ct) => Task.CompletedTask;
    public override Task CloseOutputAsync(WebSocketCloseStatus status, string? description, CancellationToken ct) => Task.CompletedTask;
    public override Task<WebSocketReceiveResult> ReceiveAsync(ArraySegment<byte> buffer, CancellationToken ct) => throw new NotSupportedException();
    public override Task SendAsync(ArraySegment<byte> buffer, WebSocketMessageType type, bool endOfMessage, CancellationToken ct) => Task.CompletedTask;
}
