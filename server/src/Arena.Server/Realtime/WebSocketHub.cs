using System.Collections.Immutable;
using System.Net.WebSockets;
using System.Text;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Battles;
using Arena.Contracts.Chat;
using Arena.Contracts.Players;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Battles;
using Arena.Server.Chat;
using Arena.Server.Http;
using Arena.Server.Options;
using Arena.Server.Persistence;

namespace Arena.Server.Realtime;

/// <summary>
/// Owns the lifetime of one WebSocket per request: handshake authentication, welcome sequence, receive loop with
/// fragmentation handling and a 16 KB cap, dispatch by envelope type, and disconnect cleanup.
/// <para>
/// Partial: the objectives, round clock, battle fund and prizes half lives in WebSocketHub.Objectives.cs (objectives
/// port, owner request of 2026-09-24: TankiVerse parity).
/// </para>
/// </summary>
public sealed partial class WebSocketHub
{
    public const int ReceiveBufferSize = 4 * 1024;
    public const int MaxMessageBytes = 16 * 1024;
    public const string AccessTokenQueryKey = "access_token";

    private static readonly TimeSpan PeerCloseGrace = TimeSpan.FromSeconds(2);
    private static readonly TimeSpan CleanupTimeout = TimeSpan.FromSeconds(5);
    private static readonly TimeSpan MaxExpiryWaitStep = TimeSpan.FromHours(6);

    private readonly TokenService _tokens;
    private readonly PlayerRepository _players;
    private readonly ConnectionRegistry _registry;
    private readonly ChatService _chat;
    private readonly BattleService _battles;
    private readonly CombatService _combat;
    private readonly ICombatLoadoutSource _loadouts;
    private readonly TankStateService _tankStates;
    private readonly ILogger<WebSocketHub> _logger;
    private readonly TimeProvider _timeProvider;
    private readonly JsonSerializerOptions _json;
    private readonly RealtimeOptions _realtime;
    private readonly ObjectiveService _objectives;
    // ── respawn port: spawn catalog and the RNG SpawnManager.getSpawnState draws from (SpawnManager.java:11) ──
    private readonly Arena.Server.Maps.SpawnPointCatalog _spawns;
    private readonly Random _spawnRandom = new();
    private readonly object _spawnRandomGate = new();

    /// <param name="loadouts">
    /// The same garage read <see cref="CombatService"/> keeps its loadout from: the hub calls it once per join to stamp the
    /// <c>loadout</c> on the roster row, and seeds the combat layer with what it returned.
    /// </param>
    /// <param name="tankStates">The latest pose of every tank, for the late-join snapshot and the sequence and rate rules.</param>
    public WebSocketHub(
        TokenService tokens,
        PlayerRepository players,
        ConnectionRegistry registry,
        ChatService chat,
        BattleService battles,
        CombatService combat,
        ICombatLoadoutSource loadouts,
        TankStateService tankStates,
        ILogger<WebSocketHub> logger,
        TimeProvider? timeProvider = null,
        JsonSerializerOptions? jsonOptions = null,
        RealtimeOptions? realtimeOptions = null,
        ObjectiveService? objectives = null,
        Arena.Server.Maps.SpawnPointCatalog? spawns = null,
        BattleRoundService? rounds = null,
        GoldBoxService? gold = null,
        MineService? mines = null,
        BattleSupplyService? supplies = null,
        TankOverlapMonitor? overlaps = null,
        Arena.Server.Bots.BotRuntime? bots = null,
        Arena.Server.Garage.GarageService? garage = null,
        Arena.Server.Garage.Containers.ContainerService? containers = null,
        Arena.Server.Players.ExperienceService? experience = null,
        Arena.Server.Players.PremiumService? premium = null,
        Arena.Server.Options.ExperienceOptions? experienceOptions = null)
    {
        // Premium account (owner request of 2026-10-25, WebSocketHub.Premium.cs): the join stamp, the ×2 battle crystals and
        // /addprem. Optional like the ones below; the server registers both, and a hand-built hub knows no premium.
        _premium = premium;
        _premiumCrystalMultiplier = Math.Max(1, (experienceOptions ?? new Arena.Server.Options.ExperienceOptions()).PremiumCrystalMultiplier);
        // 2015 experience (WebSocketHub.Experience.cs): writes the ledger into the accounts. Optional like the ones below;
        // the server registers one, and a hand-built hub writes no battle experience.
        _experienceService = experience;
        _bots = bots;
        _garage = garage;
        _containers = containers;
        // Tank-versus-tank contact (WebSocketHub.TankOverlap.cs; docs/PROTOCOL.md "battle.tank.separate"): the monitor of the
        // stored poses of every battle's active tanks. Optional like the ones below; the server registers one.
        _overlaps = overlaps ?? new TankOverlapMonitor(timeProvider ?? TimeProvider.System);
        // Supplies rebuild (WebSocketHub.Supplies.cs, WebSocketHub.Mines.cs; docs/SUPPLIES_SPEC.md): the mines of every battle
        // and the one supply activation path. Optional like the ones below; the server registers both. Without a mine service
        // the hub keeps its own; without the supply service (a hand-built hub) battle.supply.use uses nothing.
        _mines = mines ?? new MineService(timeProvider ?? TimeProvider.System);
        _supplies = supplies;
        // Goldbox port (WebSocketHub.GoldBox.cs): the server-driven gold box of every battle. Optional like the ones below;
        // the server registers one, and without it the hub builds its own over the embedded region catalog.
        _gold = gold ?? new GoldBoxService(new Arena.Server.Maps.BonusRegionCatalog(), timeProvider ?? TimeProvider.System);
        // Objectives port (WebSocketHub.Objectives.cs): the round clock, the fund and the finish of every battle. Optional
        // like the ones above; the server registers one.
        _rounds = rounds ?? new BattleRoundService(timeProvider ?? TimeProvider.System);
        // Respawn port (docs/BATTLE_LIFECYCLE.md "Respawn"): the server-picked spawn points. Optional like the two above;
        // without one the hub loads the embedded catalog itself.
        _spawns = spawns ?? new Arena.Server.Maps.SpawnPointCatalog();
        _tokens = tokens;
        _players = players;
        _registry = registry;
        _chat = chat;
        _battles = battles;
        _combat = combat;
        _loadouts = loadouts;
        _tankStates = tankStates;
        _logger = logger;
        _timeProvider = timeProvider ?? TimeProvider.System;
        _activity = new BattleActivity(_timeProvider);
        _json = jsonOptions ?? ArenaJson.Options;
        _realtime = realtimeOptions ?? new RealtimeOptions();
        _objectives = objectives ?? new ObjectiveService(new Arena.Server.Maps.ObjectiveMapCatalog(), _timeProvider);
    }

    /// <summary>Entry point for GET /ws.</summary>
    public async Task HandleAsync(HttpContext context)
    {
        var requestAborted = context.RequestAborted;

        if (!context.WebSockets.IsWebSocketRequest)
        {
            await ApiResults.WriteErrorAsync(
                context,
                StatusCodes.Status400BadRequest,
                ErrorCodes.ValidationFailed,
                "Expected a WebSocket upgrade request.").ConfigureAwait(false);
            return;
        }

        var token = ExtractToken(context.Request);
        var identity = await _tokens.ValidateAsync(token, requestAborted).ConfigureAwait(false);
        if (identity is null || identity.ExpiresAtUtc <= _timeProvider.GetUtcNow().UtcDateTime)
        {
            // Invalid, or valid only thanks to clock skew: reject before the upgrade instead of closing with 4401 right away.
            await WriteUnauthorizedAsync(context).ConfigureAwait(false);
            return;
        }

        var record = await _players.GetByIdAsync(identity.PlayerId, requestAborted).ConfigureAwait(false);
        if (record is null)
        {
            await WriteUnauthorizedAsync(context).ConfigureAwait(false);
            return;
        }

        var socket = await context.WebSockets.AcceptWebSocketAsync().ConfigureAwait(false);
        using var connection = new PlayerConnection(
            socket, record.Id, record.Username, identity.ExpiresAtUtc, _realtime.PingStaleWindow, _timeProvider);
        using var loopCts = CancellationTokenSource.CreateLinkedTokenSource(requestAborted, connection.Lifetime);
        var loopToken = loopCts.Token;

        PlayerConnection? replaced = null;
        LeaveBattleResult? replacedSeat = null;
        var expiryWatch = Task.CompletedTask;

        try
        {
            // Register and send welcome / chat.history / battles.snapshot while holding this connection's send lock once:
            // no broadcast can reach the socket before it is registered, and none can be written between taking the
            // snapshots and sending them, so the client's first three frames are always this sequence and never stale.
            bool welcomed;
            try
            {
                welcomed = await connection.SendBatchAsync(
                    () =>
                    {
                        replaced = _registry.Register(connection);
                        if (replaced is not null)
                        {
                            // Before the snapshots are taken, so this session's battles.snapshot already shows the
                            // roster without the seat the replaced connection held.
                            replacedSeat = DropSeatOfReplaced(record.Id);
                        }

                        return new[]
                        {
                            _registry.Serialize(
                                MessageTypes.Welcome,
                                new WelcomePayload(record.ToProfile(_timeProvider.GetUtcNow().UtcDateTime), _timeProvider.GetUtcNow().UtcDateTime)),
                            _registry.Serialize(MessageTypes.ChatHistory, new ChatHistoryPayload(_chat.GetHistory())),
                            _registry.Serialize(MessageTypes.BattlesSnapshot, new BattlesSnapshotPayload(_battles.Snapshot())),
                        };
                    },
                    loopToken).ConfigureAwait(false);
            }
            finally
            {
                // Whatever became of this socket's welcome, the old one is closed and everyone is told its seat is empty.
                if (replaced is not null)
                {
                    await RetireReplacedAsync(replaced, replacedSeat).ConfigureAwait(false);
                }
            }

            if (!welcomed)
            {
                _logger.LogDebug("Socket of {PlayerId} was not writable after the upgrade", record.Id);
                return;
            }

            _logger.LogInformation("Player {Username} ({PlayerId}) connected [{ConnectionId}]", record.Username, record.Id, connection.Id);

            expiryWatch = WatchTokenExpiryAsync(connection, loopToken);
            await ReceiveLoopAsync(connection, loopToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            // client went away, connection replaced, or server shutting down
        }
        catch (WebSocketException ex)
        {
            _logger.LogDebug(ex, "WebSocket fault for {PlayerId}", record.Id);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Unhandled realtime failure for {PlayerId}", record.Id);
        }
        finally
        {
            CancelQuietly(loopCts);
            await CleanupAsync(connection).ConfigureAwait(false);
            await expiryWatch.ConfigureAwait(false); // never faults: WatchTokenExpiryAsync swallows everything
        }
    }

    private async Task CleanupAsync(PlayerConnection connection)
    {
        var offline = _registry.Unregister(connection);
        using var timeout = new CancellationTokenSource(CleanupTimeout);

        try
        {
            await connection.CloseAsync(1000, "", timeout.Token).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogDebug(ex, "Close during cleanup failed for {PlayerId}", connection.PlayerId);
        }

        if (!offline)
        {
            // Replaced by a newer connection of the same player: its battle seat was already given up when that one
            // registered (DropSeatOfReplaced), and anything the player holds now belongs to the newer session.
            _logger.LogInformation("Connection {ConnectionId} of {PlayerId} closed (player still online)", connection.Id, connection.PlayerId);
            return;
        }

        _logger.LogInformation("Player {Username} ({PlayerId}) disconnected", connection.Username, connection.PlayerId);
        _chat.ForgetPlayer(connection.PlayerId);

        try
        {
            var left = DropSeat(connection.PlayerId);
            // Supplies rebuild: the leaver's mines (removed "leave" by DropSeat) go out before the roster without them.
            await PublishMineEventsAsync().ConfigureAwait(false);
            if (left is not null)
            {
                // Bounded by ConnectionRegistry.SendTimeout per peer; must not depend on this (dead) request.
                await PublishBattleUpsertedAsync(left.Battle).ConfigureAwait(false);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Disconnect cleanup failed for {PlayerId}", connection.PlayerId);
        }
    }

    /// <summary>
    /// The battle half of a player going away: combat state and stored pose first — so that by the time anyone sees the
    /// roster without this player, no pose is left to hand a later joiner as a ghost tank — then the seat itself.
    /// Returns the seat that was given up, or null when the player sat in no battle.
    /// </summary>
    private LeaveBattleResult? DropSeat(string playerId)
    {
        _activity.Forget(playerId);
        _objectives.RemovePlayer(playerId);
        // Supplies rebuild: removeUser → playerDied (BattlefieldModel.java:382-386): the leaver's mines go ("leave"); the
        // event is queued here (this runs inside the welcome batch, which cannot await) and published by the caller or the
        // mines' clock. Effects are dropped silently with the combat state.
        _mines.RemoveOwner(_battles.GetBattleIdOf(playerId), playerId, MineRemovedReasons.Leave);
        _combat.Forget(playerId);
        _tankStates.Forget(playerId);
        _overlaps.Forget(playerId);
        // Spectator mode: a disconnect or a 4409 replacement ends the spectator's stay too — the reference calls
        // spectatorController.onDisconnect() on every exit path (LobbyManager.java:870-872, :1201-1203). Nothing to
        // publish: the roster did not change. A spectator holds no seat, so the result below is then null.
        _battles.StopSpectating(playerId);
        return _battles.RemovePlayer(playerId);
    }

    /// <summary>
    /// A newer connection of <paramref name="playerId"/> has just replaced the current one (it will be closed with 4409):
    /// the seat the old one held is given up as if it had disconnected. The client never carries a battle across
    /// sockets — <c>net_client.gd</c> forgets its battle membership the moment any socket closes, and on 4409 hands the
    /// player back to the launcher — so a seat left in place would have no driver: every other client would keep a frozen
    /// tank that can still be shot for score, every later joiner would be handed its last pose, and the new session would
    /// sit in the lobby listed in a battle it is not in (and be refused <c>already_in_team</c> trying to rejoin it).
    /// Runs inside the new connection's welcome batch, before its snapshots are taken; never throws.
    /// </summary>
    private LeaveBattleResult? DropSeatOfReplaced(string playerId)
    {
        try
        {
            return DropSeat(playerId);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Dropping the battle seat of the replaced connection of {PlayerId} failed", playerId);
            return null;
        }
    }

    /// <summary>
    /// Closes a replaced connection with 4409 (its receive loop then stops within <see cref="PeerCloseGrace"/>) and, when
    /// it held a seat, tells everyone the roster that no longer lists it. The roster is re-read at this moment rather
    /// than taken from <paramref name="seat"/>, so a change made in between is not overwritten by an older picture; a
    /// battle that no longer exists is left to the sweeper's <c>battle.removed</c>. Never throws.
    /// </summary>
    private async Task RetireReplacedAsync(PlayerConnection replaced, LeaveBattleResult? seat)
    {
        _logger.LogInformation("Replacing previous connection {OldConnectionId} of {PlayerId}", replaced.Id, replaced.PlayerId);
        await replaced.CloseAsync(PlayerConnection.CloseReplaced, "replaced by a newer connection", CancellationToken.None)
            .ConfigureAwait(false);
        replaced.RequestStop(PeerCloseGrace);

        if (seat is null)
        {
            return;
        }

        try
        {
            await PublishMineEventsAsync().ConfigureAwait(false); // supplies rebuild: the seat's mines, removed by DropSeat
            var battle = _battles.TryGet(seat.BattleId);
            if (battle is not null)
            {
                await PublishBattleUpsertedAsync(battle).ConfigureAwait(false);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Publishing the seat the replaced connection of {PlayerId} gave up failed", replaced.PlayerId);
        }
    }

    /// <summary>
    /// Closes the socket with 4401 the moment the access token expires, even if the client stays silent. Sends the close
    /// frame only; the receive loop observes the peer's echo (or the grace period ends it) and runs the normal cleanup.
    /// Never throws.
    /// </summary>
    private async Task WatchTokenExpiryAsync(PlayerConnection connection, CancellationToken cancellationToken)
    {
        try
        {
            while (true)
            {
                var remaining = connection.TokenExpiresAtUtc - _timeProvider.GetUtcNow().UtcDateTime;
                if (remaining <= TimeSpan.Zero)
                {
                    break;
                }

                await Task.Delay(remaining < MaxExpiryWaitStep ? remaining : MaxExpiryWaitStep, _timeProvider, cancellationToken)
                    .ConfigureAwait(false);
            }

            if (cancellationToken.IsCancellationRequested)
            {
                return;
            }

            _logger.LogInformation("Token of {PlayerId} expired; closing with 4401", connection.PlayerId);
            await connection.CloseAsync(PlayerConnection.CloseTokenExpired, "token expired", CancellationToken.None).ConfigureAwait(false);
            connection.RequestStop(PeerCloseGrace);
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            _logger.LogDebug(ex, "Token expiry watch failed for {PlayerId}", connection.PlayerId);
        }
    }

    private static void CancelQuietly(CancellationTokenSource source)
    {
        try
        {
            source.Cancel();
        }
        catch (ObjectDisposedException)
        {
        }
        catch (AggregateException)
        {
        }
    }

    // ── receive loop ─────────────────────────────────────────────────────────────

    private async Task ReceiveLoopAsync(PlayerConnection connection, CancellationToken cancellationToken)
    {
        var socket = connection.Socket;
        var buffer = new byte[ReceiveBufferSize];
        using var message = new MemoryStream();
        // The connection's frame budget (null = unlimited): only chat and poses meter themselves, and a handler can be a
        // database read, the whole battle list or a broadcast to a battle, so an unbounded stream of frames is an amplifier.
        var budget = _realtime.MaxInboundFramesPerSecond is int framesPerSecond and > 0
            ? new InboundBudget(framesPerSecond, _realtime.InboundBurstFrames, _realtime.InboundAbuseSeconds, _timeProvider)
            : null;

        while (!cancellationToken.IsCancellationRequested && socket.State == WebSocketState.Open)
        {
            message.SetLength(0);
            ValueWebSocketReceiveResult result;
            do
            {
                result = await socket.ReceiveAsync(buffer.AsMemory(), cancellationToken).ConfigureAwait(false);

                if (result.MessageType == WebSocketMessageType.Close)
                {
                    await connection.CloseAsync(1000, "", CancellationToken.None).ConfigureAwait(false);
                    return;
                }

                if (message.Length + result.Count > MaxMessageBytes)
                {
                    await CloseFromServerAsync(connection, 1009, "message too large", cancellationToken).ConfigureAwait(false);
                    return;
                }

                message.Write(buffer, 0, result.Count);
            }
            while (!result.EndOfMessage);

            switch (budget?.Take())
            {
                case InboundBudget.Verdict.Dropped:
                    continue;
                case InboundBudget.Verdict.Abusive:
                    _logger.LogWarning("Connection {ConnectionId} of {PlayerId} kept sending past its frame budget; closing with 1008",
                        connection.Id, connection.PlayerId);
                    await CloseFromServerAsync(connection, 1008, "rate limit", cancellationToken).ConfigureAwait(false);
                    return;
            }

            if (_timeProvider.GetUtcNow().UtcDateTime >= connection.TokenExpiresAtUtc)
            {
                _logger.LogInformation("Token of {PlayerId} expired; closing with 4401", connection.PlayerId);
                await CloseFromServerAsync(connection, PlayerConnection.CloseTokenExpired, "token expired", cancellationToken)
                    .ConfigureAwait(false);
                return;
            }

            if (result.MessageType != WebSocketMessageType.Text)
            {
                await SendErrorAsync(connection, ErrorCodes.InvalidPayload, "", cancellationToken).ConfigureAwait(false);
                continue;
            }

            // Perf pass S4: the envelope is decoded straight from the frame's UTF-8 bytes. Only a frame that is not valid
            // UTF-8 still goes through a string first, whose decoder replaces the bad sequences as it always did, so such a
            // frame is read exactly as before. The buffer is not reused until the dispatch is over (this loop awaits it),
            // and the envelope's payload is its own copy.
            var frame = new ReadOnlyMemory<byte>(message.GetBuffer(), 0, (int)message.Length);
            if (!System.Text.Unicode.Utf8.IsValid(frame.Span))
            {
                try
                {
                    frame = Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(frame.Span));
                }
                catch (ArgumentException)
                {
                    await SendErrorAsync(connection, ErrorCodes.InvalidPayload, "", cancellationToken).ConfigureAwait(false);
                    continue;
                }
            }

            await DispatchAsync(connection, frame, cancellationToken).ConfigureAwait(false);
        }
    }

    /// <summary>Server-initiated close: send the close frame, then give the peer a moment to echo it so the code is delivered.</summary>
    private static async Task CloseFromServerAsync(PlayerConnection connection, int closeCode, string description, CancellationToken cancellationToken)
    {
        await connection.CloseAsync(closeCode, description, CancellationToken.None).ConfigureAwait(false);

        var socket = connection.Socket;
        if (socket.State != WebSocketState.CloseSent)
        {
            return;
        }

        using var grace = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        grace.CancelAfter(PeerCloseGrace);
        var scratch = new byte[ReceiveBufferSize];
        try
        {
            while (socket.State == WebSocketState.CloseSent)
            {
                var result = await socket.ReceiveAsync(scratch.AsMemory(), grace.Token).ConfigureAwait(false);
                if (result.MessageType == WebSocketMessageType.Close)
                {
                    break;
                }
            }
        }
        catch (OperationCanceledException)
        {
        }
        catch (WebSocketException)
        {
        }
        catch (ObjectDisposedException)
        {
        }
    }

    // ── dispatch ─────────────────────────────────────────────────────────────────

    /// <summary>
    /// One received text frame (its UTF-8 bytes), decoded and handled. Internal only as a TEST SEAM: the server-side pose
    /// path perf test (tests/…/Perf/PoseServerPathPerfTests.cs) times it without a transport; the server calls it from
    /// <see cref="ReceiveLoopAsync"/> alone.
    /// </summary>
    internal async Task DispatchAsync(PlayerConnection connection, ReadOnlyMemory<byte> utf8, CancellationToken cancellationToken)
    {
        // A connection a newer one of the same player has replaced is on its way out (closed with 4409; its loop stops
        // within PeerCloseGrace). Nothing it still sends is acted on: a battle.join from it would seat the player behind
        // the back of the session that replaced it, a pose would be relayed for a seat that was just given up.
        if (!_registry.IsCurrent(connection))
        {
            _logger.LogDebug("Ignoring a frame from the replaced connection {ConnectionId} of {PlayerId}", connection.Id, connection.PlayerId);
            return;
        }

        WsEnvelope? envelope;
        try
        {
            envelope = JsonSerializer.Deserialize<WsEnvelope>(utf8.Span, _json);
        }
        catch (JsonException)
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, "", cancellationToken).ConfigureAwait(false);
            return;
        }

        if (envelope is null || string.IsNullOrWhiteSpace(envelope.Type))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, "", cancellationToken).ConfigureAwait(false);
            return;
        }

        var type = envelope.Type.Trim();
        // The type is tested first (perf pass S4): the round lookup takes two locks, and every other frame — the 20 Hz
        // poses, pings, acks — has no business with it.
        if (IsDroppedInFinishWindow(type) && _rounds.IsFinished(_battles.GetBattleIdOf(connection.PlayerId)))
            return;
        try
        {
            switch (type)
            {
                case MessageTypes.Ping:
                    await SendAsync(connection, MessageTypes.Pong, EmptyPayload.Instance, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.HeartbeatAck:
                    await HandleHeartbeatAckAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.ChatSend:
                    await HandleChatSendAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleCreate:
                    await HandleBattleCreateAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleJoin:
                    await HandleBattleJoinAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleLeave:
                    await HandleBattleLeaveAsync(connection, cancellationToken).ConfigureAwait(false);
                    break;
                // ── spectator mode (WebSocketHub.Spectator.cs; docs/BATTLE_SPEC.md §8.9). Not in the finish-window gate. ──
                case MessageTypes.BattleSpectate:
                    await HandleBattleSpectateAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleShot:
                    await HandleBattleShotAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleShotStop:
                    await HandleBattleShotStopAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleCharge:
                    await HandleBattleChargeAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleLock:
                    await HandleBattleLockAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleHit:
                    await HandleBattleHitAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleAim:
                    await HandleBattleAimAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleTankState:
                    await HandleBattleTankStateAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleHeat:
                    await HandleBattleHeatAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleSelfDestruct:
                    await HandleBattleSelfDestructAsync(connection, cancellationToken).ConfigureAwait(false);
                    break;
                // ── objectives (WebSocketHub.Objectives.cs) ──
                case MessageTypes.BattleFlagDrop:
                    await HandleBattleFlagDropAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleFlagTouch:
                    await HandleBattleFlagTouchAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                // ── respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn") ──
                case "battle.overdrive":
                    await HandleOverdriveAsync(connection, cancellationToken).ConfigureAwait(false);
                    break;
                case "battle.activity":
                    RecordActivity(connection);
                    break;
                case MessageTypes.BattleReady:
                    await HandleBattleReadyAsync(connection, cancellationToken).ConfigureAwait(false);
                    break;
                // ── garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle") ──
                // Neither is in the intermission gate above: a close is always answered, and an apply during a finished
                // round still takes the tank off the field for the restart (CombatEquipment.cs).
                case MessageTypes.BattleGarageClose:
                    await HandleBattleGarageCloseAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleEquipmentApply:
                    await HandleBattleEquipmentApplyAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                // ── gold box (WebSocketHub.GoldBox.cs; docs/PROTOCOL.md "Gold box") ──
                case MessageTypes.BattleBonusTake:
                    await HandleBattleBonusTakeAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                // ── supplies rebuild (WebSocketHub.Supplies.cs, WebSocketHub.Mines.cs; docs/SUPPLIES_SPEC.md) ──
                case MessageTypes.BattleSupplyUse:
                    await HandleBattleSupplyUseAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                case MessageTypes.BattleMineTouch:
                    await HandleBattleMineTouchAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                // ── battle chat + chat commands (WebSocketHub.BattleChat.cs, WebSocketHub.Commands.cs; docs/CHAT_COMMANDS_SPEC.md) ──
                case MessageTypes.BattleChatSend:
                    await HandleBattleChatSendAsync(connection, envelope.Payload, cancellationToken).ConfigureAwait(false);
                    break;
                default:
                    await SendErrorAsync(connection, ErrorCodes.UnknownType, type, cancellationToken).ConfigureAwait(false);
                    break;
            }
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Handler for {Type} failed for {PlayerId}", type, connection.PlayerId);
            await SendErrorAsync(connection, ErrorCodes.InternalError, type, cancellationToken).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// <c>heartbeat.ack</c> (BATTLE_HUD_SPEC.md §3): closes the round trip of the heartbeat with that id on this
    /// session's <see cref="PingTracker"/>. A well-formed ack that matches no outstanding heartbeat — a duplicate, or
    /// one overtaken by <see cref="PingTracker.MaxOutstanding"/> newer beats, or an id this session never sent — is
    /// dropped silently and changes nothing: a late reply is not the client's fault and an error frame per one would
    /// be noise. A malformed payload is answered like any other.
    /// </summary>
    private async Task HandleHeartbeatAckAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<HeartbeatAckRequest>(payload, out var request) || request.Id is not int id || id <= 0)
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.HeartbeatAck, cancellationToken).ConfigureAwait(false);
            return;
        }

        if (!connection.Ping.TryCompleteHeartbeat(id))
        {
            _logger.LogTrace("Stale heartbeat ack {HeartbeatId} from {PlayerId}", id, connection.PlayerId);
        }
    }

    private async Task HandleChatSendAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<SendChatRequest>(payload, out var request))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.ChatSend, cancellationToken).ConfigureAwait(false);
            return;
        }

        // A text starting with "/" is a chat command (docs/CHAT_COMMANDS_SPEC.md §3): never broadcast, never in history.
        if (ChatCommandParser.IsCommand(ChatService.Sanitize(request.Text)))
        {
            await HandleChatCommandAsync(connection, request.Text, ChatChannel.Lobby, null, cancellationToken).ConfigureAwait(false);
            return;
        }

        var result = _chat.TrySend(connection.PlayerId, connection.Username, request.Text);
        if (!result.IsSuccess)
        {
            await SendErrorAsync(connection, result.ErrorCode ?? ErrorCodes.InternalError, MessageTypes.ChatSend, cancellationToken)
                .ConfigureAwait(false);
            return;
        }

        // State already changed (history + rate window): broadcast regardless of what happens to the sender's socket.
        await _registry.BroadcastAsync(MessageTypes.ChatMessage, new ChatMessagePayload(result.Message!), CancellationToken.None)
            .ConfigureAwait(false);
    }

    private async Task HandleBattleCreateAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<CreateBattleRequest>(payload, out var request))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleCreate, cancellationToken).ConfigureAwait(false);
            return;
        }

        // battle_create (BATTLE_SPEC.md §8.2): the creator's rank decides the Recruit ban and the "creator fits the range"
        // rule, and BattleService keeps the flood limit per player. Read from the account on every create, because a
        // rank can change during a session and creating is rare.
        var creatorRank = await ReadRankAsync(connection.PlayerId, cancellationToken).ConfigureAwait(false);
        var result = _battles.Create(connection.PlayerId, request, creatorRank);
        if (!result.IsSuccess)
        {
            await SendErrorAsync(connection, result.ErrorCode ?? ErrorCodes.InternalError, MessageTypes.BattleCreate, cancellationToken)
                .ConfigureAwait(false);
            return;
        }

        var battle = result.Battle!;
        _logger.LogInformation("Battle {BattleId} created by {PlayerId} on {MapId} ({Mode}, {MaxPlayers})",
            battle.Id, connection.PlayerId, battle.MapId, battle.Mode, battle.MaxPlayers);

        await PublishBattleUpsertedAsync(battle).ConfigureAwait(false);
        await SendAsync(connection, MessageTypes.BattleCreated, new BattleCreatedPayload(battle), cancellationToken).ConfigureAwait(false);
    }

    private async Task HandleBattleJoinAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<JoinBattleRequest>(payload, out var request)
            || string.IsNullOrWhiteSpace(request.BattleId)
            || !TeamNames.TryParse(request.Team, out var team))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleJoin, cancellationToken).ConfigureAwait(false);
            return;
        }

        // The look every other client builds this tank from: the hull, turret and paint the player joins with, fixed for
        // the battle. A team switch inside a battle the player already holds combat state in reuses that state's loadout,
        // so a garage edit made since the join cannot make the roster row and the wrong_turret check disagree; every
        // other join reads the garage, which is the very read CombatService would have made on the first shot.
        // Best-effort: a garage that cannot be read publishes no loadout and the player still joins.
        var battleId = request.BattleId.Trim();
        var startsNewLife = _combat.TryGetLoadout(connection.PlayerId, battleId) is null;
        var loadout = _combat.TryGetLoadout(connection.PlayerId, battleId)
                      ?? await ReadLoadoutAsync(connection.PlayerId, battleId, cancellationToken).ConfigureAwait(false);
        var player = new PlayerRefDto(connection.PlayerId, connection.Username, Loadout: loadout?.ToWire());
        // battle_create (BATTLE_SPEC.md §8.3): the battle's rank range, autobalance and format gate the join.
        var (joinerRank, joinerPremium) = await ReadRankAndPremiumAsync(connection.PlayerId, cancellationToken).ConfigureAwait(false);
        // Notifications port: the rank rides on the roster row for the battle log's rank icon (PlayerRefDto.Rank); the premium
        // (owner request of 2026-10-25) beside it, for the premium rank icon (PlayerRefDto.Premium, absent when not premium).
        player = player with { Rank = joinerRank, Premium = joinerPremium ? true : null };
        var result = _battles.Join(player, battleId, team, joinerRank);
        // A side full of bots is never full for a human: one bot makes room (owner decision of 2026-10-01, fill to target).
        if (result.ErrorCode == ErrorCodes.TeamFull && await MakeRoomForHumanAsync(battleId, team, cancellationToken).ConfigureAwait(false))
            result = _battles.Join(player, battleId, team, joinerRank);
        if (!result.IsSuccess)
        {
            await SendErrorAsync(connection, result.ErrorCode ?? ErrorCodes.InternalError, MessageTypes.BattleJoin, cancellationToken)
                .ConfigureAwait(false);
            return;
        }

        var joined = result.Joined!;

        // Only after the join succeeded: a refused join (full team, unknown battle) must not touch the state the player
        // still has where they are. The combat layer is seeded with the very snapshot just published, and the pose of the
        // battle being left (or of an earlier stay in this one) is dropped, so the player starts from a fresh baseline.
        // Combat state held for any other battle is dropped too — a direct switch from another battle, with no
        // battle.leave in between — even when there is no loadout to seed in its place: left behind, it would keep the
        // old battle's kills and deaths on this roster, keep a tank that died there dead here, and make every battle.hit
        // naming the player here unknown_target until their own first combat message.
        _objectives.RemovePlayer(connection.PlayerId);
        // Supplies rebuild: a switch from another battle takes the player's mines out of it ("leave", the reference's
        // removeUser, BattlefieldModel.java:382-386); a team switch inside this battle takes them out of this one ("team",
        // ASSUMPTION: the reference has no in-battle team switch). Its effects stay with the tank (it keeps its life).
        if (result.LeftBattle is not null)
        {
            _mines.RemoveOwner(result.LeftBattle.Id, connection.PlayerId, MineRemovedReasons.Leave);
        }
        else if (!startsNewLife)
        {
            _mines.RemoveOwner(joined.Id, connection.PlayerId, MineRemovedReasons.Team);
        }

        await PublishMineEventsAsync().ConfigureAwait(false);
        if (startsNewLife)
        {
            _tankStates.Forget(connection.PlayerId);
        }
        else
        {
            // Final fix pass (pose plausibility): a team switch keeps the tank's life, so it keeps its plausible position too
            // — a fresh baseline would let the next pose jump anywhere.
            _tankStates.ForgetKeepingPlausible(joined.Id, connection.PlayerId);
        }
        _overlaps.Forget(connection.PlayerId);

        if (_combat.TryGetLoadout(connection.PlayerId, joined.Id) is null)
        {
            _combat.Forget(connection.PlayerId);
        }

        if (loadout is not null)
        {
            _combat.SeedCombatant(joined.Id, connection.PlayerId, loadout);
        }

        // Respawn port: a new stay starts off the field ("joining") until the client has loaded the map and sent
        // battle.ready, which starts the reference's first spawn (docs/BATTLE_LIFECYCLE.md "Respawn"). Also when the
        // garage could not be read: the combat state that is created later starts joining too. A team switch inside the
        // same battle keeps the tank's life as it is.
        if (startsNewLife) _combat.AwaitFirstSpawn(joined.Id, connection.PlayerId);

        if (result.LeftBattle is not null)
        {
            await PublishBattleUpsertedAsync(result.LeftBattle, alsoTo: connection).ConfigureAwait(false);
            await SendAsync(connection, MessageTypes.BattleLeft, new BattleLeftPayload(result.LeftBattle.Id), cancellationToken)
                .ConfigureAwait(false);
        }

        await SendAsync(connection, MessageTypes.BattleJoined, new BattleJoinedPayload(joined.Id, result.Team), cancellationToken)
            .ConfigureAwait(false);

        // Re-read after the combat layer was reset and seeded: `joined` was stamped inside BattleService.Join, before
        // either, so it could still carry the counters of the battle the player came from.
        await PublishBattleUpsertedAsync(_battles.TryGet(joined.Id) ?? joined).ConfigureAwait(false);

        await SendBattleSnapshotsAsync(connection, joined, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// The late-join snapshot sequence, sent to one connection after its <c>battle.joined</c> and the <c>battle.upserted</c>
    /// that publishes the roster: <c>battle.tank.states</c>, the round / objectives / results snapshot,
    /// <c>battle.bonus.state</c>, <c>battle.mine.state</c>, <c>battle.effect.state</c> (each only when there is something in
    /// it) and <c>battle.combat.states</c> last. Extracted from <see cref="HandleBattleJoinAsync"/> unchanged (spectator
    /// mode, 0.2.1) so a spectator gets exactly what a joiner gets — the reference's <c>SpectatorController.initUser</c>
    /// sends the same gui model, mines, tanks, bonuses and effects as a player's init (SpectatorController.java:52-76).
    /// Every per-player read (<c>_tankStates.Snapshot</c>'s exclusion, the effect cooldowns) tolerates
    /// an id that is not on the roster: a spectator has no pose and no cooldowns.
    /// </summary>
    private async Task SendBattleSnapshotsAsync(PlayerConnection connection, BattleDto joined, CancellationToken cancellationToken)
    {
        // The late-join snapshot: where every other tank is right now, sent after the roster that publishes this player so
        // the client has the rows to attach the poses to. Only when somebody has sent one — an empty snapshot is noise —
        // and only for players the roster still lists, so a pose stored by a message that raced its sender's leaving is
        // never handed out as a tank nobody drives.
        var states = _tankStates.Snapshot(joined.Id, connection.PlayerId, _battles.MemberIds(joined.Id));
        if (!states.IsDefaultOrEmpty)
        {
            await SendAsync(connection, MessageTypes.BattleTankStates, new BattleTankStatesPayload(states), cancellationToken)
                .ConfigureAwait(false);
        }

        // Objectives port (WebSocketHub.Objectives.cs): the round clock, fund and scores of every mode, the CTF / CP state,
        // and the results table when the joiner arrives during the finish window — the true state, never an empty HUD.
        await SendRoundSnapshotAsync(connection, joined, cancellationToken).ConfigureAwait(false);

        // Goldbox port (WebSocketHub.GoldBox.cs): every gold being announced and every box out (supply crates included), only
        // when there is one.
        await SendGoldSnapshotAsync(connection, joined, cancellationToken).ConfigureAwait(false);

        // Supplies rebuild (docs/SUPPLIES_SPEC.md §2.5): every mine with its arming state, then every running effect with the
        // time it has left and the joiner's own cooldowns — each only when there is something in it.
        await SendMineSnapshotAsync(connection, joined, cancellationToken).ConfigureAwait(false);
        await SendEffectSnapshotAsync(connection, joined, cancellationToken).ConfigureAwait(false);

        await SendAsync(connection, MessageTypes.BattleCombatStates,
            new BattleCombatStatesPayload(_combat.SnapshotBattle(joined.Id, _battles.MemberIds(joined.Id))), cancellationToken)
            .ConfigureAwait(false);
    }

    /// <summary>
    /// Reads the player's equipped loadout for the roster row; null when that fails for any reason but the connection
    /// going away. A broken garage must not keep a player out of a battle, and a null loadout is legal on the wire.
    /// <para>
    /// Used by the join, by <see cref="PendingEquipmentAsync"/> and by the spawn refresh
    /// (<see cref="RefreshLoadoutForSpawnAsync"/>), so all three see the same tank.
    /// </para>
    /// </summary>
    private async Task<CombatLoadout?> ReadLoadoutAsync(string playerId, string battleId, CancellationToken cancellationToken)
    {
        try
        {
            // A battle whose Protection setting is off ignores the modules: no reduction and no nameplate icons.
            return (await _loadouts.GetLoadoutAsync(playerId, cancellationToken).ConfigureAwait(false))
                .ForProtection(_battles.SettingsOf(battleId)?.Protection ?? true);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "Could not read the loadout of {PlayerId}; joining without one", playerId);
            return null;
        }
    }

    // ── battle_create: the account rank the create and join rules read (BATTLE_SPEC.md §8) ──────────────────────

    /// <summary>
    /// The player's rank index (1 = Recruit … 31 = Legend) from their account's total XP, for the Recruit ban, the
    /// "creator fits the range" rule and the join rank gate. An account that cannot be found reads as a Recruit — the
    /// lowest rank, so a failed read can only refuse, never let somebody past a gate. A failing database is not caught:
    /// the dispatcher answers it with <c>internal_error</c>, as it does for every handler.
    /// </summary>
    private async Task<int> ReadRankAsync(string playerId, CancellationToken cancellationToken)
    {
        var record = await _players.GetByIdAsync(playerId, cancellationToken).ConfigureAwait(false);
        return record is null ? BattleService.RecruitRank : Arena.Server.Players.Progression.RankIndexForTotalXp(record.TotalXp);
    }

    private async Task HandleBattleLeaveAsync(PlayerConnection connection, CancellationToken cancellationToken, string? reason = null)
    {
        _activity.Forget(connection.PlayerId);
        var left = _battles.Leave(connection.PlayerId);
        if (left is null)
        {
            // Spectator mode (docs/BATTLE_SPEC.md §8.9): a spectator leaves the way the reference's `i_exit_from_battle`
            // ends a SpectatorController (SpectatorController.java:38-40 → onExitFromBattle → onDisconnect,
            // LobbyManager.java:870-873): battle.left, then the battle list. No battle.upserted — the roster is unchanged —
            // and no combat, mine or pose cleanup, because a spectator has none.
            var watched = _battles.StopSpectating(connection.PlayerId);
            if (watched is not null)
            {
                _logger.LogInformation("Player {PlayerId} stops spectating battle {BattleId}", connection.PlayerId, watched.BattleId);
                await SendAsync(connection, MessageTypes.BattleLeft, new BattleLeftPayload(watched.BattleId), cancellationToken)
                    .ConfigureAwait(false);
                await SendBattleListAsync(connection, cancellationToken).ConfigureAwait(false);
                return;
            }

            var staleBattleId = _combat.TryGetCombatant(connection.PlayerId)?.BattleId ?? string.Empty;
            _objectives.RemovePlayer(connection.PlayerId);
            await RemoveMinesAsync(staleBattleId, connection.PlayerId, MineRemovedReasons.Leave).ConfigureAwait(false); // supplies rebuild
            _combat.Forget(connection.PlayerId);
            _tankStates.Forget(connection.PlayerId);
            _overlaps.Forget(connection.PlayerId);
            await SendAsync(connection, MessageTypes.BattleLeft, new BattleLeftPayload(staleBattleId), cancellationToken)
                .ConfigureAwait(false);
            await SendBattleListAsync(connection, cancellationToken).ConfigureAwait(false);
            return;
        }

        // Combat state belongs to the battle, not to the account: leaving drops health, clocks and counters. So does the
        // stored pose: a later joiner must not be handed the tank of somebody who is no longer there.
        _objectives.RemovePlayer(connection.PlayerId);
        // Supplies rebuild: removeUser → playerDied (BattlefieldModel.java:382-386) — the leaver's mines go ("leave"); its
        // effects go silently with the combat state (the clients drop the tank).
        await RemoveMinesAsync(left.BattleId, connection.PlayerId, MineRemovedReasons.Leave).ConfigureAwait(false);
        _combat.Forget(connection.PlayerId);
        _tankStates.Forget(connection.PlayerId);
        _overlaps.Forget(connection.PlayerId);

        await SendAsync(connection, MessageTypes.BattleLeft, new BattleLeftPayload(left.BattleId, reason), cancellationToken).ConfigureAwait(false);
        await PublishBattleUpsertedAsync(left.Battle).ConfigureAwait(false);
        await SendBattleListAsync(connection, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// The whole battle list to a player who is back on the battle-select screen (perf pass S2): while they sat in a battle
    /// they were not told about the others (<see cref="PublishBattleUpsertedAsync"/>), so the lobby they return to gets the
    /// list as it is now — the reference sends the battle list to a user entering the battle-select screen. Sent after
    /// <c>battle.left</c> and the roster that no longer lists them; the client replaces its cached list with it
    /// (net_client.gd <c>battles.snapshot</c> → AppState.replace_battles), as it does after a reconnect.
    /// </summary>
    private Task<bool> SendBattleListAsync(PlayerConnection connection, CancellationToken cancellationToken)
        => SendAsync(connection, MessageTypes.BattlesSnapshot, new BattlesSnapshotPayload(_battles.Snapshot()), cancellationToken);

    // ── combat (WEAPONS_SPEC.md §5.3) ────────────────────────────────────────────

    // Which refusals reach the client, and why. `invalid_payload` is always answered: it names a malformed frame, not a
    // refused shot, and every other handler here answers it. `not_in_battle` is answered too: it means this client and
    // the lobby disagree about where the player is, which is worth telling it once. Everything else — `too_soon`,
    // `not_alive`, `wrong_turret`, `unknown_target` — is a per-shot combat refusal, and §5.3 is explicit that a refused
    // shot "is not answered with an error the HUD would flash, only logged". So those are logged and nothing is sent.
    //
    // Not in this phase, and deliberately absent below: the tank explosion VFX, critical hits and any SFX bus work. Mines
    // and the supply effects are the supplies rebuild's (WebSocketHub.Mines.cs, WebSocketHub.Supplies.cs); every kill site
    // here hands the victim to OnTankOffFieldAsync. The combat messages carry no tank position — only the shot's own origin,
    // direction and hit points; where a tank is travels on its own stream, `battle.tank.state` (HandleBattleTankStateAsync).

    /// <summary>
    /// <c>battle.shot</c>: validate, run the server's reload clock, then relay <c>battle.shot.fired</c> to the whole
    /// battle, the sender included, so one code path draws every muzzle flash.
    /// </summary>
    private async Task HandleBattleShotAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleShotRequest>(payload, out var request)
            || string.IsNullOrWhiteSpace(request.TurretId)
            || request.Modification is not int modification || modification < 0
            || request.Muzzle is not int muzzle || muzzle < 0
            || !IsWithinWorld(request.Origin)
            || !TryNormalize(request.Direction, out var shotDirection)
            // The striker's optional rocket fields: an id is positive, a salvo index is 0..MaxSalvoIndex and a target id is a
            // player id's length (the combat layer checks that they belong together and to this turret).
            || (request.RocketId is int rocketIdValue && rocketIdValue <= 0)
            || (request.SalvoIndex is int salvoIndexValue && (salvoIndexValue < 0 || salvoIndexValue > MaxSalvoIndex))
            || (request.TargetId is not null && (request.TargetId.Length == 0 || request.TargetId.Length > MaxPlayerIdLength)))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleShot, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleShot, cancellationToken).ConfigureAwait(false);
            return;
        }

        var turretId = request.TurretId.Trim();
        var dummy = request.Dummy == true; // RSC port: fire_dummy (docs/RSC_PORT_SPEC.md §4.10)
        var result = await _combat
            .TryShootAsync(battleId, connection.PlayerId, turretId, modification, request.Origin!, shotDirection, cancellationToken,
                shooterCentre: TankCentreOf(battleId, connection.PlayerId), // RSC port: the pose the A-10 distance check reads
                dummy: dummy,
                aimed: request.Aimed, // shaft: false = a quick shot whatever the aim clock says (spec §4.9)
                rocketId: request.RocketId, // striker: the rocket's own id, the hit that spends it names it
                targetId: request.TargetId, // striker: the tank a salvo rocket homes on
                salvoIndex: request.SalvoIndex) // striker: 0..3 in a guided salvo, absent for a tap's single rocket
            .ConfigureAwait(false);
        if (!result.IsSuccess)
        {
            // `invalid_payload` names a malformed frame (a striker's shot without its rocket id, a target without a salvo
            // index or the reverse, an index past the salvo): answered, like every handler here answers it. The per-shot refusals
            // (too_soon, not_alive, wrong_turret) are only logged.
            if (result.ErrorCode == ErrorCodes.InvalidPayload)
            {
                await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleShot, cancellationToken).ConfigureAwait(false);
            }

            LogRefusal(MessageTypes.BattleShot, result.ErrorCode!, connection.PlayerId, turretId);
            return;
        }

        await BroadcastToBattleAsync(
            battleId,
            MessageTypes.BattleShotFired,
            new BattleShotFiredPayload(connection.PlayerId, turretId, modification, muzzle, request.Origin!, shotDirection,
                dummy ? true : null, request.RocketId, request.TargetId, request.SalvoIndex))
            .ConfigureAwait(false);
    }

    /// <summary>
    /// <c>battle.lock</c>: the striker's laser acquired a target or let go of it (docs/STRIKER_SPEC.md section 6). Validated
    /// by <see cref="CombatService.TrySetLockAsync"/> against the sender's state and the two tanks' server poses, then relayed
    /// as <c>battle.lock.changed</c> to the whole battle, the sender included — only when the lock really changed, so a
    /// repeated message is not an amplifier. Only a turret that has a laser (the striker) is a valid sender.
    /// </summary>
    private async Task HandleBattleLockAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleLockRequest>(payload, out var request)
            || string.IsNullOrWhiteSpace(request.TurretId)
            || request.TurretId.Length > MaxTurretIdLength
            || request.Modification is not int modification || modification < 0
            || (request.TargetId is not null && (request.TargetId.Length == 0 || request.TargetId.Length > MaxPlayerIdLength)))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleLock, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null || _battles.ModeOf(battleId) is not BattleMode mode)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleLock, cancellationToken).ConfigureAwait(false);
            return;
        }

        var turretId = request.TurretId.Trim();
        var targetSameTeam = false;
        Vector3Dto? targetCentre = null;
        var targetSpeed = 0.0;
        if (request.TargetId is { } targetId)
        {
            if (!_battles.TryGetTeam(battleId, targetId, out var targetTeam))
            {
                LogRefusal(MessageTypes.BattleLock, ErrorCodes.UnknownTarget, connection.PlayerId, turretId);
                return;
            }

            _battles.TryGetTeam(battleId, connection.PlayerId, out var shooterTeam);
            targetSameTeam = BattleService.IsTeamMode(mode) && targetTeam == shooterTeam;
            (targetCentre, targetSpeed) = TankPoseOf(battleId, targetId);
        }

        var (shooterCentre, shooterSpeed) = TankPoseOf(battleId, connection.PlayerId);
        var result = await _combat
            .TrySetLockAsync(battleId, connection.PlayerId, turretId, modification, request.TargetId, targetSameTeam,
                shooterCentre, shooterSpeed, targetCentre, targetSpeed, cancellationToken)
            .ConfigureAwait(false);
        if (!result.IsSuccess)
        {
            if (result.ErrorCode == ErrorCodes.InvalidPayload)
            {
                await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleLock, cancellationToken).ConfigureAwait(false);
                return;
            }

            LogRefusal(MessageTypes.BattleLock, result.ErrorCode!, connection.PlayerId, turretId);
            return;
        }

        if (!result.Changed)
        {
            return;
        }

        await BroadcastToBattleAsync(
            battleId,
            MessageTypes.BattleLockChanged,
            new BattleLockChangedPayload(connection.PlayerId, turretId, request.TargetId))
            .ConfigureAwait(false);
    }

    /// <summary><c>battle.shot.stop</c>: the release edge of the four held-fire weapons. A duplicate release is a no-op.</summary>
    private async Task HandleBattleShotStopAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleShotStopRequest>(payload, out var request)
            || string.IsNullOrWhiteSpace(request.TurretId)
            || request.TurretId.Length > MaxTurretIdLength)
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleShotStop, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleShotStop, cancellationToken).ConfigureAwait(false);
            return;
        }

        var turretId = request.TurretId.Trim();
        // Stop is false for a player with no combat state, which is its own cue that there is nothing to relay: a release
        // is shown to the whole battle, so an unchecked one is a free amplifier (one frame to every member and spectator).
        if (!_combat.Stop(connection.PlayerId, turretId))
        {
            return;
        }

        await BroadcastToBattleAsync(
            battleId,
            MessageTypes.BattleShotStopped,
            new BattleShotStoppedPayload(connection.PlayerId, turretId)).ConfigureAwait(false);
    }

    /// <summary>
    /// <c>battle.charge</c>: the railgun's press edge, the reference's <c>battle;start_fire</c> (client-main
    /// RailgunModel.as:288, :292-295). Validated and gated by <see cref="CombatService.TryChargeAsync"/>, then relayed as
    /// <c>battle.charge.started</c> to the whole battle, the sender included (the reference skips the sender,
    /// BattlefieldModel.java:520-528; here the client skips its own id, as for every combat relay). A turret with no charge
    /// phase is <c>invalid_payload</c>: an honest client never sends one. The relay is awaited in this receive loop, so the
    /// shooter's <c>battle.shot</c> 1 200 ms later always reaches every member after it.
    /// </summary>
    private async Task HandleBattleChargeAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleChargeRequest>(payload, out var request)
            || string.IsNullOrWhiteSpace(request.TurretId)
            || request.Modification is not int modification || modification < 0
            || !CombatService.HasCharge(request.TurretId.Trim()))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleCharge, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleCharge, cancellationToken).ConfigureAwait(false);
            return;
        }

        var turretId = request.TurretId.Trim();
        var result = await _combat
            .TryChargeAsync(battleId, connection.PlayerId, turretId, modification, cancellationToken)
            .ConfigureAwait(false);
        if (!result.IsSuccess)
        {
            LogRefusal(MessageTypes.BattleCharge, result.ErrorCode!, connection.PlayerId, turretId);
            return;
        }

        await BroadcastToBattleAsync(
            battleId,
            MessageTypes.BattleChargeStarted,
            new BattleChargeStartedPayload(connection.PlayerId, turretId, modification))
            .ConfigureAwait(false);
    }

    /// <summary>
    /// <c>battle.hit</c>: one message for every weapon. Membership and teams are resolved here, because this is where
    /// the roster lives; damage, heals, kills and the clocks are <see cref="CombatService"/>'s.
    /// </summary>
    private async Task HandleBattleHitAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleHitRequest>(payload, out var request)
            || string.IsNullOrWhiteSpace(request.TurretId)
            || request.Modification is not int modification || modification < 0
            || request.Targets is null
            || (request.StaticPoint is not null && !IsWithinWorld(request.StaticPoint))
            || (request.TickPeriod is int period && period <= 0)
            || !TryReadTargets(request.Targets, out var rawTargets))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleHit, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null || _battles.ModeOf(battleId) is not BattleMode mode)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleHit, cancellationToken).ConfigureAwait(false);
            return;
        }

        var turretId = request.TurretId.Trim();
        var teamMode = BattleService.IsTeamMode(mode);
        _battles.TryGetTeam(battleId, connection.PlayerId, out var shooterTeam);

        var targets = new List<CombatHitTarget>(rawTargets.Count);
        foreach (var (playerId, point, distance, pierceIndex, direction, localPoint, pellets) in rawTargets)
        {
            if (!_battles.TryGetTeam(battleId, playerId, out var victimTeam))
            {
                LogRefusal(MessageTypes.BattleHit, ErrorCodes.UnknownTarget, connection.PlayerId, turretId);
                return;
            }

            // RSC port: the victim's centre and speed on the server pose, for the reported-distance check (docs/RSC_PORT_SPEC.md
            // §4.1.2, A-10) and thunder's radial splash push (§4.5).
            var (victimCentre, victimSpeed) = TankPoseOf(battleId, playerId);
            targets.Add(new CombatHitTarget(playerId, point, distance, pierceIndex, teamMode && victimTeam == shooterTeam,
                victimCentre, direction, victimSpeed, localPoint, pellets)); // WC-1: the push point in the victim's own frame; hammer: its pellets
        }

        var (shooterCentre, shooterSpeed) = TankPoseOf(battleId, connection.PlayerId);
        var result = await _combat
            .ResolveHitAsync(
                new CombatHitRequest(battleId, connection.PlayerId, turretId, modification, targets, request.TickPeriod,
                    FriendlyFire: _battles.SettingsOf(battleId)?.FriendlyFire ?? false, // battle_create, BATTLE_SPEC.md §8.5
                    RequireShot: true, // final fix pass: a gun's hit spends an accepted battle.shot (hit authority)
                    EndedOnMap: request.StaticPoint is not null, // a shell that ended on the map has no main target
                    StaticPoint: request.StaticPoint, // RSC port: thunder's explosion on a map hit (spec §4.5)
                    ShooterCentre: shooterCentre, // RSC port: A-10
                    Aimed: request.Aimed, // RSC port: shaft's optional word (spec §4.9)
                    ShooterSpeed: shooterSpeed, // A-10: the pose lag (CombatService.PoseLagSeconds)
                    RocketId: request.RocketId), // striker: the rocket whose explosion this is (CombatStriker.cs)
                cancellationToken)
            .ConfigureAwait(false);

        if (!result.IsSuccess)
        {
            if (result.ErrorCode == ErrorCodes.InvalidPayload)
            {
                await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleHit, cancellationToken).ConfigureAwait(false);
                return;
            }

            LogRefusal(MessageTypes.BattleHit, result.ErrorCode!, connection.PlayerId, turretId);
            return;
        }

        await PublishHitResultAsync(battleId, result).ConfigureAwait(false);
    }

    /// <summary>
    /// What a resolved hit changed, to the battle: every <c>battle.damaged</c> (to its <see cref="HealthAudience"/>, then a smoky
    /// critical's <c>battle.critical</c> to everyone but the shooter), then every <c>battle.healed</c>, then each kill — its round
    /// bookkeeping and points (<see cref="RecordRoundKill"/>), <c>battle.killed</c> to the whole battle, the victim's mines and
    /// effects and the roster.
    /// </summary>
    private async Task PublishHitResultAsync(string battleId, CombatHitResult result)
    {
        // State already changed: broadcast regardless of what happens to the sender's socket, the way chat.send does.
        foreach (var damage in result.Damaged)
        {
            await PublishHealthAsync(
                battleId,
                MessageTypes.BattleDamaged,
                new BattleDamagedPayload(
                    damage.PlayerId, damage.Health, damage.MaxHealth, damage.SourcePlayerId,
                    damage.Damage, damage.Impulse, damage.Point, damage.Direction,
                    damage.Critical ? true : null, // RSC port: smoky's critical (spec §4.2), the shooter's yellow number
                    damage.LocalPoint, damage.AtCentre ? true : null), // WC-2: where the push lands
                damage.PlayerId, damage.SourcePlayerId).ConfigureAwait(false);
            if (damage.Critical)
            {
                await PublishCriticalAsync(battleId, damage.PlayerId, damage.SourcePlayerId).ConfigureAwait(false);
            }
        }

        foreach (var heal in result.Healed)
        {
            await PublishHealthAsync(
                battleId,
                MessageTypes.BattleHealed,
                new BattleHealedPayload(heal.PlayerId, heal.Health, heal.MaxHealth, heal.SourcePlayerId, heal.Amount),
                heal.PlayerId, heal.SourcePlayerId).ConfigureAwait(false);
        }

        foreach (var kill in result.Killed)
        {
            // objectives port: fund, TDM score, DM/TDM kill limit; 2015 ruleset: the kill's points (a flag carrier's 20).
            RecordRoundKill(battleId, kill, DropKilledObjectives(battleId, kill.VictimId));
            await BroadcastToBattleAsync(
                battleId,
                MessageTypes.BattleKilled,
                new BattleKilledPayload(kill.VictimId, kill.KillerId, kill.TurretId, kill.RespawnInMs)).ConfigureAwait(false);
            // Supplies rebuild: the victim's mines and effects (docs/SUPPLIES_SPEC.md §2.4 rule 4).
            await OnTankOffFieldAsync(battleId, kill.VictimId, MineRemovedReasons.Death).ConfigureAwait(false);

            // The roster carries kills / deaths / score, so a kill changes what every scoreboard shows.
            var battle = _battles.TryGet(battleId);
            if (battle is not null)
            {
                await PublishBattleUpsertedAsync(battle).ConfigureAwait(false);
            }
        }
    }

    /// <summary>
    /// <c>battle.selfdestruct</c>: the player blew up their own tank. The original's <c>battle;suicide</c> carries no
    /// payload and is accepted with no state check (BattlefieldPlayerController.java:111-114); the only guard is
    /// <see cref="CombatService.SelfDestruct"/> refusing a tank that is already dead.
    /// <para>
    /// The client runs its own 3 000 ms countdown before sending this (<c>TankModel.SUICIDE_DELAY</c>,
    /// TankModel.as:134), so the server sees only the moment it expires. The kill that comes back is a normal death
    /// with a null killer, and the client's existing <c>battle.killed</c> arm plays the explosion and starts the
    /// respawn clock from it — there is no second message and no new inbound type.
    /// </para>
    /// </summary>
    private async Task HandleBattleSelfDestructAsync(PlayerConnection connection, CancellationToken cancellationToken)
    {
        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleSelfDestruct, cancellationToken).ConfigureAwait(false);
            return;
        }

        // 2015 ruleset (docs/EXPERIENCE_2015.md §4): a self-destruction costs a kill in every mode and 5 battle points in the
        // team modes; experience is never taken back.
        var selfDestructBattle = _battles.TryGet(battleId);
        var teamPenalty = selfDestructBattle is not null && BattleService.IsTeamMode(selfDestructBattle.Mode);
        var experience = _combat.Experience;
        // Death zones are disabled (owner request of 2026-10-16, "disable deathzones"; answer "fall = no penalty"), and so are the
        // map's in-map kill boxes (owner request of 2026-10-24): the client detects the fall under the map or the entry into a
        // <special-box action="kill"> and sends this very message, so a tank whose last pose is under the map's lower death zone
        // or inside one of its kill boxes is respawned like any self-destruct but counts no death and loses no kill or score.
        var fellUnderMap = FellOffTheMap(battleId, selfDestructBattle?.MapId, connection.PlayerId);
        var kill = _combat.SelfDestruct(
            connection.PlayerId,
            killPenalty: fellUnderMap ? 0 : experience.SelfDestructKillPenalty,
            scorePenalty: teamPenalty && !fellUnderMap ? experience.SelfDestructScorePenalty : 0,
            countDeath: !fellUnderMap);
        if (kill is null)
        {
            // Already dead, or no combat state. The original does not answer this either; a refusal line is enough.
            LogRefusal(MessageTypes.BattleSelfDestruct, ErrorCodes.NotInBattle, connection.PlayerId, string.Empty);
            return;
        }

        // State already changed: broadcast regardless of what happens to the sender's socket, as battle.hit does.
        DropKilledObjectives(battleId, kill.VictimId);
        RecordRoundKill(battleId, kill); // objectives port: a self-destruct has no killer and adds nothing
        if (selfDestructBattle is not null && experience.SelfDestructTeamPenalty && !fellUnderMap
            && !Arena.Server.Bots.BotRuntime.IsBotId(kill.VictimId))
        {
            _rounds.RecordSelfDestruct(selfDestructBattle, kill.VictimId); // TDM: the team loses the kill too
        }
        await BroadcastToBattleAsync(
            battleId,
            MessageTypes.BattleKilled,
            new BattleKilledPayload(kill.VictimId, kill.KillerId, kill.TurretId, kill.RespawnInMs)).ConfigureAwait(false);
        // Supplies rebuild: respawnPlayer(kill) → playerDied + clearEffects (BattlefieldModel.java:298-325).
        await OnTankOffFieldAsync(battleId, kill.VictimId, MineRemovedReasons.Death).ConfigureAwait(false);

        // The roster carries deaths, so a suicide changes what every scoreboard shows.
        var battle = _battles.TryGet(battleId);
        if (battle is not null)
        {
            await PublishBattleUpsertedAsync(battle).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// How far above the map's lower death zone, metres, a tank's last pose may still be and count as a fall: the client sends
    /// <c>battle.selfdestruct</c> once it is under the zone and the pose that reached the server lags it by a pose interval
    /// (a falling tank covers a few metres in that time). The zone lies 6 m under the lowest collision point of a map
    /// (MapRegistry rule 11), so a tank standing on the lowest floor and blowing itself up by hand is 6 m clear of this.
    /// </summary>
    private const double DeathZoneFallToleranceMetres = 4.0;

    /// <summary>
    /// How far outside one of a map's kill boxes, metres on every side, a tank's last pose may still be and count as having
    /// entered it. ASSUMPTION: the client sends <c>battle.selfdestruct</c> on the first physics step its position is inside a box
    /// (<c>PlayerTank._physics_process</c>, <c>is_in_map_kill_zone</c>), and the pose the server holds is at most one pose
    /// interval older (the 20 Hz stream, 50 ms): a hull at its 13 m/s top speed falling at the 15 m/s the rise clamp allows covers
    /// under 1 m in that time, and 2 m doubles it. A self-destruct by hand within 2 m of a kill box is penalty-free too (accepted).
    /// </summary>
    private const double KillBoxToleranceMetres = 2.0;

    /// <summary>
    /// True when <paramref name="playerId"/>'s latest plausible pose in <paramref name="battleId"/> is under the lower death zone of
    /// <paramref name="mapId"/> (plus <see cref="DeathZoneFallToleranceMetres"/>) or inside one of its kill boxes (grown by
    /// <see cref="KillBoxToleranceMetres"/>) — a fall, not a button. False with no map geometry or no pose of the tank's current
    /// life, so those self-destructs keep their penalty.
    /// </summary>
    private bool FellOffTheMap(string battleId, string? mapId, string playerId)
    {
        if (string.IsNullOrEmpty(mapId) || _objectives.Map(mapId) is not { } map)
        {
            return false;
        }

        if (_tankStates.Latest(battleId, playerId) is not { } pose)
        {
            return false;
        }

        var position = pose.Position;
        if (!double.IsFinite(position.X) || !double.IsFinite(position.Y) || !double.IsFinite(position.Z))
        {
            return false;
        }

        return (double.IsFinite(map.KillHeight) && position.Y < map.KillHeight + DeathZoneFallToleranceMetres)
            || map.InKillBox(position, KillBoxToleranceMetres);
    }

    /// <summary>
    /// <c>battle.heat</c>: the vulcan's gauge ran dry with the trigger held, or the trigger came up
    /// (<c>battle;start_heat_effect</c> / <c>stop_heat_effect</c>, BattlefieldPlayerController.java:230-235).
    /// Sets the burn on or off in <see cref="CombatService.SetBurning"/> and, when that changed anything, tells the
    /// whole battle so every client paints that tank red. The health it costs is not sent from here:
    /// <see cref="PublishBurnTicksAsync"/> ticks it and broadcasts each tick as <c>battle.damaged</c>.
    /// </summary>
    private async Task HandleBattleHeatAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleHeatRequest>(payload, out var request) || request.Burning is not bool burning)
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleHeat, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleHeat, cancellationToken).ConfigureAwait(false);
            return;
        }

        await _combat.EnsureCombatantAsync(battleId, connection.PlayerId, cancellationToken).ConfigureAwait(false);
        if (!_combat.SetBurning(connection.PlayerId, burning))
        {
            // Not a vulcan, dead, or already in that state: the original answers none of these.
            LogRefusal(MessageTypes.BattleHeat, ErrorCodes.NotInBattle, connection.PlayerId, request.TurretId ?? string.Empty);
            return;
        }

        await BroadcastToBattleAsync(
            battleId,
            MessageTypes.BattleHeatChanged,
            new BattleHeatChangedPayload(connection.PlayerId, burning)).ConfigureAwait(false);
    }

    /// <summary>
    /// One pass of the burn clock, called by <see cref="Arena.Server.Battles.BurnTicker"/>: ticks every burning tank
    /// and broadcasts what it cost — each tick as <c>battle.damaged</c> with no shooter's impulse (the client applies
    /// the health and no knockback), a death as <c>battle.killed</c> plus the roster the kill changed.
    /// </summary>
    public async Task PublishBurnTicksAsync()
    {
        BeginClockPass();
        await PublishBurnsAsync(_combat.TickBurns()).ConfigureAwait(false);
    }

    /// <summary>
    /// One pass of the whole 50 ms combat clock, what <see cref="Arena.Server.Battles.BurnTicker"/> runs: the burn, the repair
    /// and respawn, and the garage countdown passes of <see cref="PublishBurnTicksAsync"/>, <see cref="PublishLifecycleTicksAsync"/>
    /// and <see cref="PublishEquipmentTicksAsync"/>, published in that order, from one <see cref="CombatService.TickClocks"/>
    /// (perf pass S5: one scan of the combatants instead of four to five).
    /// </summary>
    public async Task PublishCombatClocksAsync()
    {
        BeginClockPass();
        await KickInactiveAsync().ConfigureAwait(false);
        var tick = _combat.TickClocks(_chooseSpawn ??= ChooseSpawn);
        await PublishBurnsAsync(tick.Burns).ConfigureAwait(false);
        // 2015 ruleset: a heal session paid on this pass changed a battle score the roster shows.
        foreach (var scored in _combat.TakeScoreChangedBattles())
        {
            if (_battles.TryGet(scored) is { } scoredBattle)
                await PublishBattleUpsertedAsync(scoredBattle).ConfigureAwait(false);
        }

        foreach (var temperature in _combat.TakeTemperatureEvents())
            await BroadcastToBattleAsync(temperature.BattleId, "battle.temperature", temperature).ConfigureAwait(false);
        await PublishRepairsAsync(tick.Repairs).ConfigureAwait(false);
        await PublishOverdriveAsync().ConfigureAwait(false);
        await PublishRespawnsAsync(tick.Lifecycle).ConfigureAwait(false);
        await PublishEquipmentDueAsync(tick.EquipmentDue).ConfigureAwait(false);
        // Supplies rebuild: the effects that expired this pass (and anything a REST use or a clock kill queued).
        await PublishEffectEventsAsync().ConfigureAwait(false);
    }

    /// <summary><see cref="ChooseSpawn"/> as the delegate the combat clock takes, made once instead of every 50 ms pass.</summary>
    private CombatSpawnChooser? _chooseSpawn;

    /// <summary>The broadcasts of <see cref="PublishBurnTicksAsync"/> for the ticks one pass produced.</summary>
    private async Task PublishBurnsAsync(ImmutableArray<CombatBurnTick> ticks)
    {
        foreach (var tick in ticks)
        {
            var damage = tick.Damage;
            await PublishHealthAsync(
                tick.BattleId,
                MessageTypes.BattleDamaged,
                new BattleDamagedPayload(
                    damage.PlayerId, damage.Health, damage.MaxHealth, damage.SourcePlayerId, damage.Damage,
                    damage.Impulse, damage.Point, damage.Direction),
                damage.PlayerId, damage.SourcePlayerId).ConfigureAwait(false);
            if (tick.Kill is not { } kill)
            {
                continue;
            }

            // objectives port: fund, TDM score, DM/TDM kill limit; 2015 ruleset: the kill's points.
            RecordRoundKill(tick.BattleId, kill, DropKilledObjectives(tick.BattleId, kill.VictimId));
            await BroadcastToBattleAsync(
                tick.BattleId,
                MessageTypes.BattleKilled,
                new BattleKilledPayload(kill.VictimId, kill.KillerId, kill.TurretId, kill.RespawnInMs)).ConfigureAwait(false);
            // Supplies rebuild: the burnt tank's mines and effects (VulcanModel.java:80 → respawnPlayer → playerDied).
            await OnTankOffFieldAsync(tick.BattleId, kill.VictimId, MineRemovedReasons.Death).ConfigureAwait(false);
            var battle = _battles.TryGet(tick.BattleId);
            if (battle is not null)
            {
                await PublishBattleUpsertedAsync(battle).ConfigureAwait(false);
            }
        }
    }

    /// <summary><c>battle.aim</c>: shaft's zoom mode.</summary>
    private async Task HandleBattleAimAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleAimRequest>(payload, out var request)
            || string.IsNullOrWhiteSpace(request.TurretId)
            || request.Aiming is not bool aiming
            || request.Energy is not double energy
            || !double.IsFinite(energy)
            || energy < 0.0)
        {
            // A negative scope charge is invalid_payload; the Java server kicks for it (ShaftModel.java:99-110).
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleAim, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleAim, cancellationToken).ConfigureAwait(false);
            return;
        }

        // Clamped to 0..1 per §5.3 and then kept nowhere: battle.aim.changed carries only `aiming`, and the scope
        // charge is the shooter's own HUD state. Validating it is the point; storing it would be inventing a field.
        var charge = Math.Clamp(energy, 0.0, 1.0);
        _logger.LogTrace("{PlayerId} aim={Aiming} charge={Charge}", connection.PlayerId, aiming, charge);

        await _combat.EnsureCombatantAsync(battleId, connection.PlayerId, cancellationToken).ConfigureAwait(false);
        var combatant = _combat.TryGetCombatant(connection.PlayerId);
        if (combatant is null || combatant.TurretId != "shaft" || (aiming && !combatant.IsAlive)) return;
        _combat.SetAiming(connection.PlayerId, aiming);
        RecordActivity(connection);

        await BroadcastToBattleAsync(
            battleId,
            MessageTypes.BattleAimChanged,
            new BattleAimChangedPayload(connection.PlayerId, aiming)).ConfigureAwait(false);
    }

    // ── respawn lifecycle (docs/BATTLE_LIFECYCLE.md "Respawn"; owner decision r11 of 2026-10-18: RSC's timeline) ─────────

    /// <summary>
    /// <c>battle.ready</c>: the client has loaded the map — <c>battle;get_init_data_local_tank</c>
    /// (BattlefieldModel.as:606-609 → BattlefieldModel.java:436-463 → <c>startRespawn(player, onlySpawn = true)</c>,
    /// :354-363). A joining tank's first spawn is scheduled 1 ms from now; the prepare and the spawn come from the hosted
    /// clock (<see cref="PublishLifecycleTicksAsync"/>). A repeat, or a ready from a tank already on the field, changes
    /// nothing and is not answered. A sender in no battle is <c>not_in_battle</c>, the house rule for a one-off request.
    /// </summary>
    private async Task HandleBattleReadyAsync(PlayerConnection connection, CancellationToken cancellationToken)
    {
        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleReady, cancellationToken).ConfigureAwait(false);
            return;
        }

        // A join whose garage read failed has no combat state yet: this is where it is created (as joining).
        await _combat.EnsureCombatantAsync(battleId, connection.PlayerId, cancellationToken).ConfigureAwait(false);
        // The AFK seat starts at the player's ready, whether or not it also schedules a first spawn. MarkReady refuses to
        // schedule one in a battle's finish window, yet that player is in the battle and idle all the same: without a seat
        // they would never be kicked and would respawn after every death and round restart.
        _activity.Join(connection.PlayerId, battleId);
        if (!_combat.MarkReady(battleId, connection.PlayerId))
        {
            LogRefusal(MessageTypes.BattleReady, "not_joining", connection.PlayerId, string.Empty);
        }
    }

    /// <summary>
    /// One pass of the server's lifecycle clock, called by <see cref="Arena.Server.Battles.BurnTicker"/> every 50 ms:
    /// the repair kit's heal ticks (<c>battle.healed</c>), then the respawn clock — each due prepare to its dead owner
    /// ALONE as <c>battle.spawn.prepare</c> (the reference sends <c>prepare_to_spawn</c> to that player only,
    /// TankRespawnScheduler.java:96, :102), each due spawn to the whole battle as <c>battle.respawned</c> (<c>spawn</c>
    /// to all, :136), each phantom whose 3 000 ms are over to the whole battle as <c>battle.activated</c> (RSC
    /// <c>activate_tank</c> to the battle, <c>K/battles/BattleTank.kt:64-77</c>). A respawn forgets the corpse's stored pose,
    /// so a later joiner is never handed the previous life. Nothing is sent about a player who has left the battle meanwhile.
    /// </summary>
    public async Task PublishLifecycleTicksAsync()
    {
        BeginClockPass();
        await PublishRepairsAsync(_combat.TickRepairs()).ConfigureAwait(false);
        await PublishRespawnsAsync(_combat.TickRespawns(ChooseSpawn)).ConfigureAwait(false);
        await PublishEffectEventsAsync().ConfigureAwait(false); // supplies rebuild: a repair whose heal ended
    }

    /// <summary>The repair kit's <c>battle.healed</c> of one pass (<see cref="PublishLifecycleTicksAsync"/>).</summary>
    private async Task PublishRepairsAsync(ImmutableArray<CombatRepairTick> ticks)
    {
        foreach (var tick in ticks)
        {
            if (_battles.GetBattleIdOf(tick.Heal.PlayerId) != tick.BattleId) continue;
            var heal = tick.Heal;
            await PublishHealthAsync(tick.BattleId, MessageTypes.BattleHealed,
                new BattleHealedPayload(heal.PlayerId, heal.Health, heal.MaxHealth, heal.SourcePlayerId, heal.Amount),
                heal.PlayerId, heal.SourcePlayerId).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// The prepares, spawns and activations of one pass of the respawn clock (<see cref="PublishLifecycleTicksAsync"/>). The
    /// activations go last: a tank spawned in this pass is activated no earlier than 3 000 ms later.
    /// </summary>
    private async Task PublishRespawnsAsync(CombatLifecycleTick lifecycle)
    {
        foreach (var prepare in lifecycle.Prepares)
        {
            if (_battles.GetBattleIdOf(prepare.PlayerId) != prepare.BattleId
                || !_registry.TryGetByPlayer(prepare.PlayerId, out var owner))
            {
                continue;
            }

            await FanOutAsync([owner], _registry.Serialize(MessageTypes.BattleSpawnPrepare, prepare.Payload)).ConfigureAwait(false);
            // Only for a player with a socket: a server bot has no garage (its loadout never changes here, §6.7.5).
            // Off the clock (review of 2026-10-04): the read is a write-locking garage transaction (the lazy completion of
            // §6.6) that waits on any other garage writer, and Microsoft.Data.Sqlite runs it synchronously — awaited here it
            // held up this pass, the burn ticks, the thaws and the other respawns behind it. Its result is not needed
            // before the spawn, RespawnSpawnDelayMs from now, and a read that comes later than that changes nothing
            // (CombatService.RefreshLoadoutForSpawn leaves a tank on the field alone).
            var (refreshBattleId, refreshPlayerId) = (prepare.BattleId, prepare.PlayerId);
            _ = Task.Run(() => RefreshLoadoutForSpawnAsync(refreshBattleId, refreshPlayerId));
        }

        foreach (var respawn in lifecycle.Respawns)
        {
            if (_battles.GetBattleIdOf(respawn.State.PlayerId) != respawn.BattleId) continue;
            // Final fix pass (pose plausibility): the corpse's pose goes, and the server's own spawn point is the one free
            // jump the pose checks allow (TankStateService.Respawned).
            _tankStates.Respawned(respawn.BattleId, respawn.State.PlayerId, respawn.State.Incarnation, respawn.State.Position);
            _overlaps.Forget(respawn.State.PlayerId);
            await BroadcastToBattleAsync(respawn.BattleId, MessageTypes.BattleRespawned, respawn.State)
                .ConfigureAwait(false);
            // The tank came back with skins it did not have (RefreshLoadoutForSpawnAsync): the
            // roster row follows, after the spawn that every client already rebuilt the tank from, for later joiners.
            if (respawn.LoadoutChanged && respawn.State.Loadout is { } loadout
                && _battles.UpdateLoadout(respawn.State.PlayerId, loadout) is { } roster)
            {
                await PublishBattleUpsertedAsync(roster).ConfigureAwait(false);
            }
        }

        // Owner decision r11 (WC-8): the server activates the phantom on its own clock — no client asks any more.
        foreach (var activation in lifecycle.Activations)
        {
            if (_battles.GetBattleIdOf(activation.Payload.PlayerId) != activation.BattleId) continue;
            await BroadcastToBattleAsync(activation.BattleId, MessageTypes.BattleActivated, activation.Payload).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// docs/GARAGE_2017_2019_SPEC.md §6.7.4: at every spawn of a player the garage loadout is read again and the tank
    /// takes the skin ids from it — a skin mounted while the item was in use applies "from the next respawn", with no
    /// self-destruct and no cooldown (§2.6). The read happens when the spawn is PREPARED,
    /// <see cref="CombatService.RespawnSpawnDelayMs"/> before the tank appears (the spawn itself runs inside the combat
    /// lock, where no database read can be awaited). The equipment is not touched
    /// (<see cref="CombatService.RefreshLoadoutForSpawn"/>); a failed read changes nothing. It runs on the thread pool, not
    /// on the combat clock (<see cref="PublishRespawnsAsync"/>), so it never throws: nobody observes its task.
    /// </summary>
    private async Task RefreshLoadoutForSpawnAsync(string battleId, string playerId)
    {
        try
        {
            if (await ReadLoadoutAsync(playerId, battleId, CancellationToken.None).ConfigureAwait(false) is { } garage)
            {
                _combat.RefreshLoadoutForSpawn(battleId, playerId, garage);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Spawn loadout refresh of {PlayerId} in {BattleId} failed", playerId, battleId);
        }
    }

    /// <summary>
    /// A new round of <paramref name="battleId"/>, the way the reference restarts one (decision R2): every tank in the
    /// game is taken off the field with no explosion and no death counted and comes back by the ordinary 3 000 + 4 000 ms
    /// sequence (<see cref="CombatService.RestartBattle"/>, TankKillModel.java:142-200), the stored poses are dropped,
    /// every member is told the new combat states — the clients remove the tanks, as the reference client's
    /// <c>battleRestart</c> does (BattlefieldModel.as:550-567) — and everyone is told the zeroed roster. The objective
    /// round restart calls this; it is also the API for any other match end (a time or kill limit) to restart with.
    /// </summary>
    public async Task RestartBattleRoundAsync(string battleId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        var states = _combat.RestartBattle(battleId);
        _tankStates.ForgetBattle(battleId);
        _overlaps.ForgetBattle(battleId);
        // Supplies rebuild: no mine survives into a new round (the finish cleared them; this also covers a restart without
        // one), silently — the clients clear theirs at the restart.
        _mines.ClearBattle(battleId);
        var members = _battles.MemberIds(battleId);
        var visible = states.Where(s => members.Contains(s.PlayerId)).ToArray();
        if (visible.Length > 0)
        {
            await BroadcastToBattleAsync(battleId, MessageTypes.BattleCombatStates, new BattleCombatStatesPayload(visible))
                .ConfigureAwait(false);
        }

        // Supplies rebuild: battleRestart's clearEffects (BattlefieldModel.java:142-155) — every running effect's
        // battle.effect.ended "cleared", after the combat states (docs/SUPPLIES_SPEC.md §2.4 rule 6).
        await PublishEffectEventsAsync().ConfigureAwait(false);

        var fresh = _battles.TryGet(battleId);
        if (fresh is not null)
        {
            await PublishBattleUpsertedAsync(fresh).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// The round of <paramref name="battleId"/> is over (<c>battleFinish</c>, BattlefieldModel.java:206-234): pending
    /// respawns are cancelled and no new one is scheduled until <see cref="RestartBattleRoundAsync"/>. Idempotent.
    /// Supplies rebuild: every mine goes silently (the clients drop theirs at <c>battle.finished</c>; P3 fix D7); the effects
    /// run on (the reference's finish clears none, design D23). Fix pass (review finding 5): the combat state is finished
    /// FIRST, so a supply use committing in the same moment either laid its mine before the clear below or is refused by
    /// the placement's guard after it (<see cref="MineService.TryCommitPlacement"/>, <see cref="CombatService.IsOnFieldInLife"/>).
    /// </summary>
    public bool FinishBattleRound(string battleId)
    {
        var finished = _combat.FinishBattle(battleId);
        _mines.ClearBattle(battleId);
        return finished;
    }

    // ── garage in battle + equipment change (docs/BATTLE_LIFECYCLE.md "Garage in battle"; owner request of 2026-09-24:
    // TankiVerse parity, DECISIONS G1-G5) ───────────────────────────────────────────────────────────────────────────

    /// <summary>
    /// <c>battle.garage.close</c> — the reference's <c>battle;request_suicide</c> (BattlefieldPlayerController.java:127-148):
    /// the in-battle garage was closed, and the player is told whether the garage now differs from the tank
    /// (<c>battle.garage.closed</c>, to the sender only: <c>close_garage</c> + <c>init_suicide_garage</c>). Nothing changes
    /// here; the change itself waits for the client's countdown and <c>battle.equipment.apply</c>. The reference's
    /// <c>inventory.refresh()</c> needs no counterpart: supply counts come from the garage's own REST answers.
    /// </summary>
    private async Task HandleBattleGarageCloseAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleGarageCloseRequest>(payload, out var request) || request.Seq is not int seq || seq < 0)
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleGarageClose, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleGarageClose, cancellationToken).ConfigureAwait(false);
            return;
        }

        var pending = await PendingEquipmentAsync(battleId, connection.PlayerId, cancellationToken).ConfigureAwait(false);
        // DECISIONS P5: "changed" starts the garage countdown on the server's clock for a tank on the field
        // (CombatService.OfferEquipmentChange); "unchanged" ends one that was running.
        if (pending is not null)
        {
            _combat.OfferEquipmentChange(battleId, connection.PlayerId, seq);
        }
        else
        {
            _combat.CancelEquipmentChange(battleId, connection.PlayerId);
        }

        await SendAsync(connection, MessageTypes.BattleGarageClosed, new BattleGarageClosedPayload(battleId, seq, pending is not null),
            cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// <c>battle.equipment.apply</c> — <c>battle;before_garage_change</c> + <c>battle;suicide1</c>
    /// (BattlefieldPlayerController.java:123-126, :149-171): the garage's loadout becomes the tank's
    /// (<see cref="CombatService.ChangeLoadout"/>: off the field with no death, the ordinary respawn). Then, in this order,
    /// to the battle: <c>battle.equipment.changed</c> (<c>kill_tank1</c> + <c>res_user</c> + <c>res1_user</c>), the roster
    /// with the new <c>loadout</c> (<c>update_player_statistic</c>; kills, deaths and score unchanged) and the
    /// <c>battle.notice</c> "has changed equipment" (client-main BattleController.as:1212). A carried flag is dropped and a
    /// point left, as for any tank leaving the field (<c>test(ctrl)</c>, BattlefieldModel.java:290-292, :412-434). An
    /// apply that changes nothing — no difference any more, the battle does not allow it, the player is not on its
    /// roster — is answered <c>battle.garage.closed</c> with <c>changed</c> false to the sender alone, so a client never
    /// waits for an answer that is not coming.
    /// <para>
    /// DECISIONS P5 (ASSUMPTION, hardening): a tank on the field is taken off it no sooner than
    /// <see cref="CombatService.GarageSuicideDelayMs"/> after the server answered "changed" (or, with no such answer, after
    /// this request), on the server's clock (<see cref="CombatService.RequestEquipmentApply"/>). An apply that comes earlier
    /// gets no answer now: the change is applied, and announced, by <see cref="PublishEquipmentTicksAsync"/> when it is due.
    /// </para>
    /// </summary>
    private async Task HandleBattleEquipmentApplyAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleEquipmentApplyRequest>(payload, out var request) || request.Seq is not int seq || seq < 0)
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleEquipmentApply, cancellationToken).ConfigureAwait(false);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            await SendErrorAsync(connection, ErrorCodes.NotInBattle, MessageTypes.BattleEquipmentApply, cancellationToken).ConfigureAwait(false);
            return;
        }

        var pending = await PendingEquipmentAsync(battleId, connection.PlayerId, cancellationToken).ConfigureAwait(false);
        if (pending is not null
            && _combat.RequestEquipmentApply(battleId, connection.PlayerId, seq) == EquipmentApplyVerdict.Deferred)
        {
            LogRefusal(MessageTypes.BattleEquipmentApply, "deferred", connection.PlayerId, string.Empty);
            return;
        }

        var change = pending is null ? null : _combat.ChangeLoadout(battleId, connection.PlayerId, pending);
        if (change is null)
        {
            _combat.CancelEquipmentChange(battleId, connection.PlayerId);
            LogRefusal(MessageTypes.BattleEquipmentApply, "unchanged", connection.PlayerId, string.Empty);
            await SendAsync(connection, MessageTypes.BattleGarageClosed, new BattleGarageClosedPayload(battleId, seq, false),
                cancellationToken).ConfigureAwait(false);
            return;
        }

        await PublishEquipmentChangeAsync(change).ConfigureAwait(false);
    }

    /// <summary>
    /// The garage countdown clock, on the 50 ms lifecycle clock (<see cref="Arena.Server.Battles.BurnTicker"/>): every garage
    /// change the server's countdown has made due — its <see cref="CombatService.GarageSuicideDelayMs"/> ran out, or the
    /// tank left the field another way meanwhile (DECISIONS G4) — is applied and announced exactly as a timely
    /// <c>battle.equipment.apply</c> would be (<see cref="PublishEquipmentChangeAsync"/>). One that finds nothing to change
    /// any more is answered <c>battle.garage.closed</c> "changed: false" to its player, so their countdown ends. Nothing is
    /// sent about a player who has left that battle meanwhile.
    /// </summary>
    public async Task PublishEquipmentTicksAsync()
    {
        BeginClockPass();
        await PublishEquipmentDueAsync(_combat.TakeDueEquipmentChanges()).ConfigureAwait(false);
    }

    /// <summary>Applies and announces the garage changes one pass made due (<see cref="PublishEquipmentTicksAsync"/>).</summary>
    private async Task PublishEquipmentDueAsync(ImmutableArray<CombatEquipmentDue> dueChanges)
    {
        foreach (var due in dueChanges)
        {
            if (_battles.GetBattleIdOf(due.PlayerId) != due.BattleId) continue;
            try
            {
                var pending = await PendingEquipmentAsync(due.BattleId, due.PlayerId, CancellationToken.None).ConfigureAwait(false);
                var change = pending is null ? null : _combat.ChangeLoadout(due.BattleId, due.PlayerId, pending);
                if (change is null)
                {
                    // Bounded like every other send of a clock (it was an unbounded wait on the player's send lock).
                    if (_registry.TryGetByPlayer(due.PlayerId, out var owner))
                    {
                        await FanOutAsync([owner], _registry.Serialize(MessageTypes.BattleGarageClosed,
                            new BattleGarageClosedPayload(due.BattleId, due.Seq, false))).ConfigureAwait(false);
                    }

                    continue;
                }

                await PublishEquipmentChangeAsync(change).ConfigureAwait(false);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                _logger.LogError(ex, "Garage change of {PlayerId} in {BattleId} failed", due.PlayerId, due.BattleId);
            }
        }
    }

    /// <summary>
    /// Announces an applied change (<see cref="CombatService.ChangeLoadout"/>) to the battle: a carried flag dropped and a
    /// point left when the tank was on the field, <c>battle.equipment.changed</c>, the roster with the new
    /// <c>loadout</c>, and the "has changed equipment" <c>battle.notice</c>. The state has already changed, so it is
    /// broadcast whatever happens to the player's own socket, as a kill is.
    /// </summary>
    private async Task PublishEquipmentChangeAsync(CombatEquipmentChange change)
    {
        var battleId = change.BattleId;
        var playerId = change.PlayerId;
        if (change.Destroyed)
        {
            DropKilledObjectives(battleId, playerId);
        }

        var state = change.State;
        await BroadcastToBattleAsync(battleId, MessageTypes.BattleEquipmentChanged, new BattleEquipmentChangedPayload(
            playerId, change.Loadout.ToWire(), change.Destroyed, state.Health, state.MaxHealth, state.Alive,
            state.State, state.Incarnation, state.RespawnInMs)).ConfigureAwait(false);
        if (change.Destroyed)
        {
            // Supplies rebuild: kPlayer → playerDied + clearEffects (BattlefieldModel.java:283-296): the tank's mines
            // ("equipment") and its effects, after the change (docs/SUPPLIES_SPEC.md §2.4 rule 7).
            await OnTankOffFieldAsync(battleId, playerId, MineRemovedReasons.Equipment).ConfigureAwait(false);
        }

        var roster = _battles.UpdateLoadout(playerId, change.Loadout.ToWire());
        if (roster is not null)
        {
            await PublishBattleUpsertedAsync(roster).ConfigureAwait(false);
        }

        await PublishBattleNoticeAsync(battleId, BattleNoticeKinds.EquipmentChanged, playerId).ConfigureAwait(false);
    }

    /// <summary>
    /// The garage's loadout when it differs from the tank's combat loadout in <paramref name="battleId"/> AND the battle
    /// allows equipment change; null otherwise (no change due). The flag is the battle's <c>equipmentChange</c>
    /// (JSONUtils.java:708; forced off by the restricted formats, LobbyManager.java:608-610) — enforced here on the
    /// server, where the reference only locks its client's Equip button (GarageModel.as:404-419): DECISIONS G3, hardening.
    /// A garage that cannot be read, or a player with no combat state there, is "no change".
    /// <para>
    /// "Differs" means the equipment (<see cref="CombatLoadout.SameEquipmentAs"/>, docs/GARAGE_2017_2019_SPEC.md §6.7.4):
    /// hull, turret, their modifications and the paint. A skin
    /// that was mounted while the garage was open is NOT a change — with record equality it would self-destruct the tank
    /// when the in-battle garage closes — and reaches the tank at its next spawn instead.
    /// </para>
    /// </summary>
    private async Task<CombatLoadout?> PendingEquipmentAsync(string battleId, string playerId, CancellationToken cancellationToken)
    {
        if (_battles.SettingsOf(battleId) is not { EquipmentChange: true })
        {
            return null;
        }

        var current = _combat.TryGetLoadout(playerId, battleId);
        if (current is null)
        {
            return null;
        }

        var garage = await ReadLoadoutAsync(playerId, battleId, cancellationToken).ConfigureAwait(false);
        return garage is null || garage.SameEquipmentAs(current) ? null : garage;
    }

    /// <summary>
    /// FlashTanki's <c>BattleTank.updateSpawnPosition</c> for the hosted clock (<see cref="Arena.Server.Maps.SpawnPointCatalog.Choose"/>):
    /// the battle's map and mode and the player's team (none in deathmatch). Runs outside <see cref="CombatService"/>'s lock.
    /// </summary>
    private Arena.Server.Maps.SpawnPoint? ChooseSpawn(string battleId, string playerId)
    {
        var battle = _battles.TryGet(battleId);
        if (battle is null) return null;
        Team? team = null;
        if (BattleService.IsTeamMode(battle.Mode) && _battles.TryGetTeam(battleId, playerId, out var side)) team = side;
        lock (_spawnRandomGate)
            return _spawns.Choose(battle.MapId, battle.Mode, team, _spawnRandom);
    }

    /// <summary>
    /// <c>battle.tank.state</c>: the owner's own pose, about 20 Hz, relayed to every <em>other</em> member of the battle.
    /// Client-authoritative like the original's <c>move</c> (BattlefieldPlayerController.java:308-349 stores what it is
    /// given, BattlefieldModel.java:349-352 relays it), with the checks a relay needs and the original lacks. In order:
    /// <list type="number">
    /// <item>A payload that does not decode, misses a member, carries a non-finite number, a <c>throttle</c> or
    /// <c>steer</c> outside −1..1 or a quaternion that is not roughly unit length is <c>invalid_payload</c> — the only
    /// answer this message ever gets.</item>
    /// <item>Out-of-range values are dropped silently (<see cref="TankStateService.IsWithinBounds"/>).</item>
    /// <item>A sender who is in no battle is dropped silently. <b>Never</b> <c>not_in_battle</c>: this runs at ~20 Hz, and
    /// every error envelope becomes a toast on the client.</item>
    /// <item>The per-player token bucket and the sequence rule, both silent
    /// (<see cref="TankStateService.TryStore(string, BattleTankStatePayload, out TimeSpan?)"/>), which also stores a
    /// newer state as the player's latest — on an empty bucket too, in which case it is relayed by a flush as soon as a
    /// token is back (<see cref="FlushDeferredStateAsync"/>) instead of now.</item>
    /// <item>The fan-out: to every other member (<see cref="RelayTankState"/>).</item>
    /// </list>
    /// There is no liveness gate, on purpose: see <see cref="TankStateService"/>. Nothing here awaits a peer. A pose no
    /// longer starts or confirms anything about the tank's life: the respawn and the activation are the server's own clock
    /// (<see cref="PublishLifecycleTicksAsync"/>; owner decision r11, WC-8).
    /// <para>
    /// The optional <c>carrier</c> of a state (<see cref="TankCarrierDto"/>, docs/RSC_PORT_SPEC.md §6.2 R6: a tank riding
    /// another, and its pose in that tank's frame) goes through the same steps as part of the state — malformed is
    /// <c>invalid_payload</c>, out of range is dropped silently — and is stored and relayed unchanged; the absolute pose
    /// beside it is still the one every server check reads. A bot's pose report takes the same path.
    /// </para>
    /// </summary>
    /// <summary>
    /// The finish window of ANY mode (objectives port: BattleRoundService; the reference disables every control at
    /// battle_finish, client-main BattlefieldModel.as:519-549): combat and objective actions are dropped silently. The one
    /// rule for every sender — a human's socket and a bot's worker report (<see cref="IsBotReportDroppedInFinishWindow"/>).
    /// </summary>
    internal static bool IsDroppedInFinishWindow(string type)
        => type is MessageTypes.BattleShot or MessageTypes.BattleCharge or MessageTypes.BattleHit or MessageTypes.BattleSelfDestruct
            or MessageTypes.BattleHeat or MessageTypes.BattleAim or MessageTypes.BattleLock
            or MessageTypes.BattleFlagTouch or MessageTypes.BattleFlagDrop
            // goldbox port: the finish removes every gold box (battleFinish, BattlefieldModel.java:212-214), and the
            // reference client destroys its bonuses then (BattlefieldModel.as:519-540), so a take is not answered.
            or MessageTypes.BattleBonusTake
            // supplies rebuild: the finish clears the mines (MineService.ClearBattle), so a touch is not answered either.
            // battle.supply.use is NOT here: its service answers not_alive, which releases the client's in-flight guard.
            or MessageTypes.BattleMineTouch;

    private async Task HandleBattleTankStateAsync(PlayerConnection connection, JsonElement payload, CancellationToken cancellationToken)
    {
        if (!TryReadPayload<BattleTankStateRequest>(payload, out var request)
            || !TankStateService.TryCreate(connection.PlayerId, request, out var state))
        {
            await SendErrorAsync(connection, ErrorCodes.InvalidPayload, MessageTypes.BattleTankState, cancellationToken).ConfigureAwait(false);
            return;
        }

        if (!TankStateService.IsWithinBounds(state))
        {
            LogRefusal(MessageTypes.BattleTankState, "out_of_range", connection.PlayerId, string.Empty);
            return;
        }

        var battleId = _battles.GetBattleIdOf(connection.PlayerId);
        if (battleId is null)
        {
            LogRefusal(MessageTypes.BattleTankState, ErrorCodes.NotInBattle, connection.PlayerId, string.Empty);
            return;
        }

        // Riding (docs/RSC_PORT_SPEC.md §6.2 R6): a carrier frame that disagrees with the server's own pose of the carrier is
        // not stored or relayed; the world pose is.
        state = _tankStates.WithCheckedCarrier(battleId, state);
        var verdict = _tankStates.TryStore(battleId, state, out var flushAfter);
        if (verdict is TankStateVerdict.Accepted or TankStateVerdict.Deferred
            && (state.Throttle != 0 || state.Steer != 0 || Math.Abs(state.TurretRate) > 0.01))
            RecordActivity(connection);
        switch (verdict)
        {
            case TankStateVerdict.Accepted:
                RelayTankState(battleId, state);
                break;
            case TankStateVerdict.Deferred:
                if (flushAfter is { } delay)
                {
                    _ = FlushDeferredStateAsync(battleId, connection.PlayerId, delay);
                }

                break;
            case TankStateVerdict.RateLimited:
                LogRefusal(MessageTypes.BattleTankState, ErrorCodes.RateLimited, connection.PlayerId, string.Empty);
                break;
            default:
                LogRefusal(MessageTypes.BattleTankState, "stale", connection.PlayerId, string.Empty);
                break;
        }
    }

    /// <summary>
    /// The deferred half of the token bucket: once the bucket holds a token again, relays the state that was stored on
    /// an empty bucket, unless a newer one has been relayed meanwhile or the player has left
    /// (<see cref="TankStateService.TakeDeferred"/>). At most one runs per player at a time — the service hands out a
    /// delay only when none is pending — and each pass waits at most one refill interval, so it ends as soon as the state
    /// is relayed or superseded. Runs off the sender's receive loop; never throws.
    /// </summary>
    private async Task FlushDeferredStateAsync(string battleId, string playerId, TimeSpan delay)
    {
        try
        {
            while (true)
            {
                await Task.Delay(delay, _timeProvider).ConfigureAwait(false);
                var state = _tankStates.TakeDeferred(battleId, playerId, out var retryAfter);
                if (state is not null)
                {
                    RelayTankState(battleId, state);
                    return;
                }

                if (retryAfter is not { } again)
                {
                    return;
                }

                delay = again;
            }
        }
        catch (Exception ex)
        {
            _logger.LogDebug(ex, "Flushing the deferred tank state of {PlayerId} failed", playerId);
        }
    }

    /// <summary>
    /// Serialises the envelope once and delivers it to every member of the battle, the sender included — the audience
    /// every in-battle message has (WEAPONS_SPEC.md §5.3/§5.4) but a tank's health (<see cref="PublishHealthAsync"/>) and smoky's
    /// critical (<see cref="PublishCriticalAsync"/>). Uses <see cref="CancellationToken.None"/> like the
    /// other state-change broadcasts: the requester's socket dying must not suppress everyone else's update.
    /// <para>
    /// Delivered through <see cref="ConnectionRegistry.SendToAllAsync"/>, the policy of every other broadcast: no peer is
    /// skipped — a combat message is not superseded by the next one the way a pose is, so a healthy peer gets every one,
    /// in order — and a peer that has not accepted the frame within <see cref="ConnectionRegistry.SendTimeout"/> is
    /// aborted. The caller awaits this inside the sender's receive loop, so that bound is what keeps one client that
    /// stops reading from freezing everyone who shoots: without it the write that met the full buffer held the sender's
    /// loop (its pings, its poses, its next shot) and that peer's send lock indefinitely.
    /// </para>
    /// <para>
    /// Inside a clock pass the delivery is not awaited (<see cref="FanOutAsync"/>, perf pass S3).
    /// </para>
    /// </summary>
    private async Task BroadcastToBattleAsync(string battleId, string type, object payload)
    {
        // battle.damaged goes through PublishHealthAsync, which feeds the bots itself.
        if (payload is BattleKilledPayload killed) _bots?.ObserveKill(battleId, killed.VictimId);
        else if (payload is BattleShotFiredPayload shot) _bots?.ObserveShot(battleId, shot);
        else if (payload is BattleChargeStartedPayload charge) _bots?.ObserveCharge(battleId, charge);
        var targets = BattleTargets(battleId);
        if (targets is null)
        {
            return;
        }

        await FanOutAsync(targets, _registry.Serialize(type, payload)).ConfigureAwait(false);
    }

    /// <summary>
    /// <c>battle.damaged</c> / <c>battle.healed</c> to the tank's <see cref="HealthAudience"/> (WC-5). The bots still observe
    /// every damage: their brains and the worker's impacts are server-side, whoever the frame reaches.
    /// </summary>
    private async Task PublishHealthAsync(string battleId, string type, object payload, string playerId, string? sourcePlayerId)
    {
        if (payload is BattleDamagedPayload damage) _bots?.ObserveDamage(battleId, damage);
        if (HealthAudience(battleId, playerId, sourcePlayerId) is { Count: > 0 } targets)
        {
            await FanOutAsync(targets, _registry.Serialize(type, payload)).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// Who learns a tank's health (SD-38, WC-5): the tank itself, the source of the change, every spectator and, in a team mode,
    /// every member of the tank's team — RSC's <c>change_health</c> goes to the tank, the spectators and its teammates
    /// (<c>K/battles/BattleTank.kt:340-357</c>) and <c>damage_tank</c> to the source (<c>K/battles/DamageProcessor.kt:92-94</c>).
    /// Any other member gets nothing; null when the battle has no audience.
    /// </summary>
    private List<PlayerConnection>? HealthAudience(string battleId, string playerId, string? sourcePlayerId)
    {
        var audience = _battles.AudienceIds(battleId);
        if (audience.IsDefaultOrEmpty)
        {
            return null;
        }

        var members = _battles.MemberIds(battleId);
        Team? team = _battles.ModeOf(battleId) is { } mode && BattleService.IsTeamMode(mode)
                     && _battles.TryGetTeam(battleId, playerId, out var own) ? own : null;
        var targets = new List<PlayerConnection>(audience.Length);
        foreach (var id in audience)
        {
            var entitled = id == playerId || id == sourcePlayerId || !members.Contains(id) // a spectator is no member
                           || (team is { } side && _battles.TryGetTeam(battleId, id, out var other) && other == side);
            if (entitled && _registry.TryGetByPlayer(id, out var peer))
            {
                targets.Add(peer);
            }
        }

        return targets;
    }

    /// <summary>
    /// Smoky's critical (WC-6): <c>battle.critical</c> to every audience member but the shooter, who draw it at the victim — RSC
    /// relays the <c>ShotTarget</c> with <c>isCritical</c> to everyone but the shooter (<c>K/battles/weapons/SmokyWeaponHandler.kt:59-60</c>)
    /// and the remote smoky draws it (<c>AS/alternativa/tanks/models/weapon/smoky/Tujepeku.as:83-86</c>). The shooter's own number
    /// reads <c>battle.damaged.critical</c>.
    /// </summary>
    private async Task PublishCriticalAsync(string battleId, string victimId, string sourcePlayerId)
    {
        if (BattleTargets(battleId) is not { } targets)
        {
            return;
        }

        targets.RemoveAll(peer => peer.PlayerId == sourcePlayerId);
        if (targets.Count > 0)
        {
            await FanOutAsync(targets, _registry.Serialize(MessageTypes.BattleCritical,
                new BattleCriticalPayload(victimId, sourcePlayerId))).ConfigureAwait(false);
        }
    }

    /// <summary>
    /// The connected audience of <paramref name="battleId"/> — its members and, spectator mode (0.2.1), its spectators
    /// (<see cref="BattleService.AudienceIds"/>; the reference's <c>sendToAllPlayers</c> also sends to every spectator,
    /// BattlefieldModel.java:508-528) — or null when it has nobody. Every <see cref="BroadcastToBattleAsync"/> and the
    /// <c>battle.notice</c> line go through here.
    /// </summary>
    private List<PlayerConnection>? BattleTargets(string battleId)
    {
        var members = _battles.AudienceIds(battleId);
        if (members.IsDefaultOrEmpty)
        {
            return null;
        }

        var targets = new List<PlayerConnection>(members.Length);
        foreach (var playerId in members)
        {
            if (_registry.TryGetByPlayer(playerId, out var peer))
            {
                targets.Add(peer);
            }
        }

        return targets;
    }

    // ── fan-out (performance pass, research perf.md S2 / S3) ──────────────────────────────────────────────────────────

    /// <summary>
    /// True for the duration of one pass of a server clock (<see cref="BeginClockPass"/>): the objective / round clock, the
    /// burn / lifecycle / garage clock and the gold clock. It flows into every helper the pass calls and ends with the pass:
    /// what an async method writes to an <see cref="AsyncLocal{T}"/> never reaches its caller, so a request handler that
    /// shares a helper with a clock (a notice, an equipment change, a gold pickup) still awaits its own deliveries.
    /// </summary>
    private readonly AsyncLocal<bool> _inClockPass = new();

    /// <summary>
    /// Marks the calling clock pass: every fan-out it makes from here on (<see cref="FanOutAsync"/>) is queued on each peer
    /// instead of awaited. Perf pass S3: the clocks awaited each battle's broadcast in turn, so one peer that stopped reading
    /// held the objective clock of EVERY battle silent for the 10 s send bound (measured 10 104 ms, and a respawn in another
    /// battle 2 020 ms late; perf/before/SUMMARY.md, TickerStallCouplingPerfTests). The hosted clocks call it once before
    /// their loop, so their passes inherit the mark and setting it (a new execution context) costs nothing per pass.
    /// </summary>
    internal void BeginClockPass()
    {
        if (!_inClockPass.Value)
        {
            _inClockPass.Value = true;
        }
    }

    /// <summary>
    /// Final fix pass (publish gates): what <see cref="BeginClockPass"/> does, for the async method that calls it — every
    /// fan-out it makes from here on, and every helper it calls makes, is queued on each peer instead of awaited. The three
    /// publish gates (<see cref="_effectPublishGate"/>, <see cref="_minePublishGate"/>, <see cref="_goldPublishGate"/>) call it
    /// right after they are taken: a request handler used to await a battle broadcast — up to the 10 s per-peer send bound —
    /// while holding one, and the 50 ms combat clock, the mine clock and the gold clock wait on the same gates, so one peer
    /// that stopped reading froze the respawns, the effect expiries and the gold of EVERY battle again (the S3 coupling). The
    /// order is kept: <see cref="ConnectionRegistry.SendToAllAsync"/> has taken or queued every peer's send lock before it
    /// returns. What an async method writes to the <see cref="AsyncLocal{T}"/> never reaches its caller, so the handler's own
    /// later sends (its answers) are awaited as before.
    /// </summary>
    private void QueueFanOutsHere() => BeginClockPass();

    /// <summary>
    /// Delivers one serialised frame to <paramref name="targets"/> through <see cref="ConnectionRegistry.SendToAllAsync"/>:
    /// every peer concurrently, none skipped, each bounded by <see cref="ConnectionRegistry.SendTimeout"/> and aborted when
    /// it has not accepted the frame by then. A request handler awaits the delivery, as it always did. A clock pass does
    /// not: by the time <see cref="ConnectionRegistry.SendToAllAsync"/> hands back its task, every peer's write has taken or
    /// queued for that peer's send lock — which hands itself to waiters in arrival order, so each peer still gets the
    /// clock's frames in the order the clock sent them, behind whatever it was already being sent — and the delivery
    /// carries on in the background under the same bound and the same abort. That task never faults (every peer's send is
    /// guarded), so it is not observed.
    /// </summary>
    private Task FanOutAsync(IReadOnlyList<PlayerConnection> targets, byte[] frame)
    {
        var delivery = _registry.SendToAllAsync(targets, frame, CancellationToken.None);
        return _inClockPass.Value ? Task.CompletedTask : delivery;
    }

    /// <summary>
    /// <c>battle.upserted</c> for <paramref name="battle"/> (perf pass S2; research perf.md §3.5-B), to every connection whose
    /// player sits in no battle — the lobby and the garage: the reference sends its battle-list updates to the users on the
    /// battle-select screen only (<c>sendCommandToAllUsers(LOBBY, BATTLESELECT, …)</c>, BattlefieldPlayerController.java:373-385,
    /// BattlesList.java:38, :47) — and to the battle's own members, whose roster, scoreboard and loadouts it carries.
    /// Players in OTHER battles no longer get it: every kill, award, restart, join and leave used to send the full roster to
    /// every connection on the server, and their clients only dropped it (battle.gd reads the current battle's record
    /// alone). A player who leaves a battle gets the whole list instead (<see cref="SendBattleListAsync"/>). The audience is
    /// read after the record: anybody it leaves out sits in another battle at that moment, and the list they are handed when
    /// they leave it is taken later, so it is at least as fresh as this record.
    /// <para>
    /// Spectator mode (0.2.1): a spectator counts as "in" the battle they watch (<see cref="BattleService.AudienceBattleIdOf"/>),
    /// so they get that battle's rosters — the client builds and removes the remote tanks from them — and none of another
    /// battle's, and they are never treated as sitting in the lobby.
    /// </para>
    /// </summary>
    /// <param name="alsoTo">
    /// One more recipient whatever their seat: the player who has just left <paramref name="battle"/> for another one
    /// (<c>battle.join</c> of a second battle), who is told the roster without them before their <c>battle.left</c>, as
    /// before.
    /// </param>
    private Task PublishBattleUpsertedAsync(BattleDto battle, PlayerConnection? alsoTo = null)
    {
        var frame = _registry.Serialize(MessageTypes.BattleUpserted, new BattleUpsertedPayload(battle));
        var connections = _registry.All;
        var targets = new List<PlayerConnection>(connections.Count);
        foreach (var connection in connections)
        {
            var seat = _battles.AudienceBattleIdOf(connection.PlayerId);
            if (ReferenceEquals(connection, alsoTo) || seat is null || string.Equals(seat, battle.Id, StringComparison.Ordinal))
            {
                targets.Add(connection);
            }
        }

        return FanOutAsync(targets, frame);
    }

    /// <summary>
    /// Serialises a <c>battle.tank.state</c> once and offers it to every member of the battle <em>except</em> the tank's
    /// own player, without ever awaiting a peer. The opposite of <see cref="BroadcastToBattleAsync"/> on both counts —
    /// the sender is not an audience, and a dropped frame is fine — because a pose is superseded by the next one and a
    /// stalled peer must not hold up the sender's receive loop. An ordinary pose goes through the latest-wins send
    /// (<see cref="ConnectionRegistry.TrySendLatest"/>: skipped for a peer whose send lock is busy). A <c>snap</c> is not
    /// superseded that way — it is the respawn or first spawn every receiver must teleport to, and a skipped one would
    /// leave the corpse standing until the next keepalive — so it goes through <see cref="ConnectionRegistry.SendDetachedAsync"/>,
    /// which waits for the lock instead of skipping, in the background. Both abort a peer that stalls. Spectator mode
    /// (0.2.1): the spectators are in the audience — they must see the poses (the reference relays <c>move</c> through
    /// <c>sendToAllPlayers</c>, BattlefieldModel.java:349-352, :508-518) — and the sender-skip stays.
    /// </summary>
    private void RelayTankState(string battleId, BattleTankStatePayload state)
    {
        var members = _battles.AudienceIds(battleId);
        if (members.IsDefaultOrEmpty)
        {
            return;
        }

        var bytes = _registry.Serialize(MessageTypes.BattleTankState, state);
        foreach (var playerId in members)
        {
            if (string.Equals(playerId, state.PlayerId, StringComparison.Ordinal)
                || !_registry.TryGetByPlayer(playerId, out var peer))
            {
                continue;
            }

            if (state.Snap)
            {
                _ = _registry.SendDetachedAsync(peer, bytes);
            }
            else
            {
                _registry.TrySendLatest(peer, bytes);
            }
        }
    }

    // DropKilledObjectives and PublishObjectiveTicksAsync (the objectives + round clock) are in WebSocketHub.Objectives.cs.

    // ── notifications: battle.notice (docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse parity) ──────────────────

    /// <summary>Last <see cref="BattleNoticePayload.Id"/> handed out. One counter for every battle, so an id also rises within each.</summary>
    private long _lastNoticeId;

    /// <summary>
    /// Final fix pass (notice order): held while a notice takes its id AND queues its send on every recipient, so no peer can
    /// get notice N+1 before notice N. The gold lines (under the gold gate) and the equipment line (a handler or the
    /// equipment clock) used to take their ids and send them independently; the client drops any id at or below the last it
    /// showed (battle_notifications.gd), so the lower one was lost. Only queueing happens under it, never a wait for a peer.
    /// </summary>
    private readonly object _noticeGate = new();

    /// <summary>
    /// Sends one <c>battle.notice</c> of <paramref name="kind"/> (<see cref="BattleNoticeKinds"/>) to every member of
    /// <paramref name="battleId"/>, the actor included — the API the gold box and the in-battle garage call for their
    /// battle-wide lines (<c>gold_spawn</c>, the gold <c>user_log</c> lines, <c>has changed equipment</c>). The actor's
    /// name is read from the battle's roster now; a player who is not on it is still named when the caller passes
    /// <paramref name="playerName"/>. Live only: nothing is stored, so a late joiner never sees an old notice, as in the
    /// reference. Returns the notice sent, or null when the battle has no members.
    /// </summary>
    /// <exception cref="ArgumentOutOfRangeException"><paramref name="kind"/> is not a <see cref="BattleNoticeKinds"/> value.</exception>
    public async Task<BattleNoticePayload?> PublishBattleNoticeAsync(
        string battleId, string kind, string? playerId = null, string? playerName = null)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(battleId);
        if (!BattleNoticeKinds.All.Contains(kind))
        {
            throw new ArgumentOutOfRangeException(nameof(kind), kind, "Unknown battle.notice kind.");
        }

        var battle = _battles.TryGet(battleId);
        if (battle is null || battle.Red.Count + battle.Blue.Count == 0)
        {
            return null;
        }

        var actor = string.IsNullOrWhiteSpace(playerId) ? null : playerId;
        var name = playerName;
        if (actor is not null && string.IsNullOrWhiteSpace(name))
        {
            name = battle.Red.Concat(battle.Blue).FirstOrDefault(p => string.Equals(p.Id, actor, StringComparison.Ordinal))?.Username;
        }

        var targets = BattleTargets(battle.Id) ?? [];
        BattleNoticePayload notice;
        Task delivery;
        lock (_noticeGate)
        {
            notice = new BattleNoticePayload(battle.Id, ++_lastNoticeId, kind, actor, string.IsNullOrWhiteSpace(name) ? null : name);
            // SendToAllAsync has taken or queued every recipient's send lock when it returns (see FanOutAsync), so the ids
            // leave in the order they were handed out.
            delivery = _registry.SendToAllAsync(targets, _registry.Serialize(MessageTypes.BattleNotice, notice), CancellationToken.None);
        }

        // As FanOutAsync: a request handler awaits its delivery, a clock pass (or a publish gate) does not.
        if (!_inClockPass.Value)
        {
            await delivery.ConfigureAwait(false);
        }

        return notice;
    }

    private void LogRefusal(string requestType, string errorCode, string playerId, string turretId)
        => _logger.LogDebug("Refused {Type} from {PlayerId} with {TurretId}: {ErrorCode}", requestType, playerId, turretId, errorCode);

    private static bool IsFinite(Vector3Dto? vector)
        => vector is not null && double.IsFinite(vector.X) && double.IsFinite(vector.Y) && double.IsFinite(vector.Z);

    /// <summary>The longest turret id a client may name; the real ones are nine characters or fewer.</summary>
    private const int MaxTurretIdLength = 32;

    /// <summary>The longest player id a striker message may name (a target); real ids are GUID-sized.</summary>
    private const int MaxPlayerIdLength = 64;

    /// <summary>
    /// The highest <c>salvoIndex</c> a <c>battle.shot</c> may carry; the combat layer holds it to the modification's real
    /// salvo size (<see cref="Arena.Server.Garage.StrikerMechanics.SalvoRockets"/>).
    /// </summary>
    private const int MaxSalvoIndex = 15;

    /// <summary>
    /// A point a client reports (a shot's origin, a hit's point): finite and inside the world the pose rules allow
    /// (<see cref="TankStateService.MaxPositionMetres"/>). The point is relayed to every member and the victim's client
    /// uses it as a lever arm, so a value like 1e30 must never get past the server.
    /// </summary>
    private static bool IsWithinWorld(Vector3Dto? vector)
        => IsFinite(vector)
           && Math.Abs(vector!.X) <= TankStateService.MaxPositionMetres
           && Math.Abs(vector.Y) <= TankStateService.MaxPositionMetres
           && Math.Abs(vector.Z) <= TankStateService.MaxPositionMetres;

    /// <summary>
    /// A shot's direction: finite and of about unit length (the client sends a unit vector; anything between half and
    /// twice that is rounding or a client's own convention), returned normalised. The direction is relayed as the knockback
    /// axis of <c>battle.damaged</c>, so a zero or a 1e39 vector would otherwise reach the victim's physics as NaN.
    /// </summary>
    private static bool TryNormalize(Vector3Dto? vector, out Vector3Dto normalized)
    {
        normalized = null!;
        if (!IsFinite(vector))
        {
            return false;
        }

        var length = Math.Sqrt((vector!.X * vector.X) + (vector.Y * vector.Y) + (vector.Z * vector.Z));
        if (!double.IsFinite(length) || length < 0.5 || length > 2.0)
        {
            return false;
        }

        normalized = new Vector3Dto(vector.X / length, vector.Y / length, vector.Z / length);
        return true;
    }

    /// <summary>
    /// Validates the target list of a <c>battle.hit</c> and strips its nullability. False for any malformed entry; the
    /// whole message is then <c>invalid_payload</c>, because a partly readable hit report is not a hit report.
    /// </summary>
    private static bool TryReadTargets(
        IReadOnlyList<BattleHitTargetDto> raw,
        out List<(string PlayerId, Vector3Dto Point, double Distance, int PierceIndex, Vector3Dto? Direction, Vector3Dto? LocalPoint, int? Pellets)> targets)
    {
        targets = new List<(string, Vector3Dto, double, int, Vector3Dto?, Vector3Dto?, int?)>(raw.Count);
        foreach (var entry in raw)
        {
            // RSC port: an optional shell direction must be a unit vector like battle.shot's (TryNormalize), and an optional
            // victim-local point (WC-1) a point on a tank (IsLocalPoint).
            Vector3Dto? direction = null;
            if (entry is null
                || string.IsNullOrWhiteSpace(entry.PlayerId)
                || !IsWithinWorld(entry.Point)
                || entry.Distance is not double distance || !double.IsFinite(distance) || distance < 0.0
                || entry.PierceIndex is not int pierceIndex || pierceIndex < 0
                || (entry.Direction is not null && !TryNormalize(entry.Direction, out direction))
                || (entry.LocalPoint is { } localPoint && !IsLocalPoint(localPoint))
                || (entry.Pellets is int pellets && (pellets < 1 || pellets > CombatService.HammerPelletCount)))
            {
                targets.Clear();
                return false;
            }

            targets.Add((entry.PlayerId.Trim(), entry.Point!, distance, pierceIndex, direction, entry.LocalPoint, entry.Pellets));
        }

        return true;
    }

    /// <summary>
    /// A <c>battle.hit.targets[].localPoint</c> (WC-1): the hit point in the victim body's own frame, every component finite and
    /// within <see cref="CombatService.MaxHitLocalPointMetres"/> (ASSUMPTION A-S29). It becomes the victim's lever arm on
    /// <c>battle.damaged</c>, so a point off any tank must never get past the server.
    /// </summary>
    private static bool IsLocalPoint(Vector3Dto vector)
        => double.IsFinite(vector.X) && double.IsFinite(vector.Y) && double.IsFinite(vector.Z)
           && Math.Abs(vector.X) <= CombatService.MaxHitLocalPointMetres
           && Math.Abs(vector.Y) <= CombatService.MaxHitLocalPointMetres
           && Math.Abs(vector.Z) <= CombatService.MaxHitLocalPointMetres;

    /// <summary>
    /// RSC port (docs/RSC_PORT_SPEC.md §4.1.2, ASSUMPTION A-10): a tank's body centre on the server's latest plausible pose —
    /// <see cref="TankStateService.Latest"/>, lifted from the hull's bottom to its middle along its own up axis
    /// (<see cref="HullGeometry.Centre"/>) — or null when it has reported no pose of its current life.
    /// </summary>
    private Vector3Dto? TankCentreOf(string battleId, string playerId) => TankPoseOf(battleId, playerId).Centre;

    /// <summary>
    /// <see cref="TankCentreOf"/> with the tank's speed on that pose, m/s — what the distance check of A-10 allows for the
    /// pose's lag (<see cref="CombatService.PoseLagSeconds"/>). The velocity is the client's own word, so it counts for no more
    /// than <see cref="TankStateService.MaxPlausibleSpeed"/>; 0 without a pose.
    /// </summary>
    private (Vector3Dto? Centre, double Speed) TankPoseOf(string battleId, string playerId)
    {
        if (_tankStates.Latest(battleId, playerId) is not { } pose)
        {
            return (null, 0.0);
        }

        var v = pose.LinearVelocity;
        var speed = Math.Sqrt((v.X * v.X) + (v.Y * v.Y) + (v.Z * v.Z));
        return (HullGeometry.Centre(pose.Position, pose.Rotation, HullGeometry.Of(_combat.TryGetLoadout(playerId, battleId)?.HullId)),
            double.IsFinite(speed) ? Math.Min(speed, TankStateService.MaxPlausibleSpeed) : 0.0);
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private Task<bool> SendAsync(PlayerConnection connection, string type, object payload, CancellationToken cancellationToken)
        => _registry.SendAsync(connection, type, payload, cancellationToken);

    private Task<bool> SendErrorAsync(PlayerConnection connection, string code, string requestType, CancellationToken cancellationToken)
        => SendAsync(
            connection,
            MessageTypes.Error,
            new ErrorPayload(code, ErrorCodes.DefaultMessage(code), requestType ?? ""),
            cancellationToken);

    /// <summary>Decodes an object payload; false for a missing / non-object / malformed payload.</summary>
    private bool TryReadPayload<T>(JsonElement payload, out T value) where T : class
    {
        value = null!;
        if (payload.ValueKind != JsonValueKind.Object)
        {
            return false;
        }

        try
        {
            var decoded = payload.Deserialize<T>(_json);
            if (decoded is null)
            {
                return false;
            }

            value = decoded;
            return true;
        }
        catch (JsonException)
        {
            return false;
        }
    }

    /// <summary>Token from <c>Authorization: Bearer …</c>, falling back to the <c>access_token</c> query parameter.</summary>
    public static string? ExtractToken(HttpRequest request)
    {
        foreach (var header in request.Headers.Authorization)
        {
            if (header is null)
            {
                continue;
            }

            var trimmed = header.Trim();
            if (trimmed.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
            {
                var token = trimmed["Bearer ".Length..].Trim();
                if (token.Length > 0)
                {
                    return token;
                }
            }
        }

        var fromQuery = request.Query[AccessTokenQueryKey].ToString();
        return string.IsNullOrWhiteSpace(fromQuery) ? null : fromQuery.Trim();
    }

    private static async Task WriteUnauthorizedAsync(HttpContext context)
    {
        context.Response.Headers.WWWAuthenticate = "Bearer";
        await ApiResults.WriteErrorAsync(context, StatusCodes.Status401Unauthorized, ErrorCodes.Unauthorized).ConfigureAwait(false);
    }
}
