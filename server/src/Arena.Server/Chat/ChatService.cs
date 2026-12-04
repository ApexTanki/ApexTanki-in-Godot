using System.Collections.Immutable;
using System.Globalization;
using System.Text;
using Arena.Contracts.Chat;
using Arena.Contracts.Realtime;
using Arena.Server.Options;

namespace Arena.Server.Chat;

/// <summary>Outcome of <see cref="ChatService.TrySend"/>: either <see cref="Message"/> or <see cref="ErrorCode"/> is set.</summary>
public sealed record ChatSendResult(ChatMessageDto? Message, string? ErrorCode)
{
    public bool IsSuccess => Message is not null;

    public static ChatSendResult Ok(ChatMessageDto message) => new(message, null);

    public static ChatSendResult Fail(string errorCode) => new(null, errorCode);
}

/// <summary>Ring buffer of the last <c>HistorySize</c> messages plus a per-player minimum send interval.</summary>
public sealed class ChatService
{
    private readonly object _gate = new();
    private readonly Queue<ChatMessageDto> _history;
    private readonly Dictionary<string, long> _lastSentUnixMs = new(StringComparer.Ordinal);
    private readonly ChatOptions _options;
    private readonly TimeProvider _timeProvider;
    private long _nextId = 1;

    public ChatService(ChatOptions options, TimeProvider? timeProvider = null)
    {
        ArgumentNullException.ThrowIfNull(options);
        _options = options;
        _timeProvider = timeProvider ?? TimeProvider.System;
        _history = new Queue<ChatMessageDto>(Math.Max(1, options.HistorySize));
    }

    public int HistorySize => Math.Max(1, _options.HistorySize);

    public int MaxLength => Math.Max(1, _options.MaxLength);

    public int MinIntervalMs => Math.Max(0, _options.MinIntervalMs);

    /// <summary><c>Chat:OpenDevCommands</c>: whether every player may run <c>/addcry</c> and <c>/addscore</c> (<see cref="ChatCommandPolicy"/>).</summary>
    public bool OpenDevCommands => _options.OpenDevCommands;

    /// <summary>Validates, rate-limits and records a message. Oldest history entries are evicted beyond <see cref="HistorySize"/>.</summary>
    public ChatSendResult TrySend(string playerId, string username, string? rawText)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        var invalid = Validate(rawText, out var text);
        if (invalid is not null)
        {
            return ChatSendResult.Fail(invalid);
        }

        var now = _timeProvider.GetUtcNow();
        var nowMs = now.ToUnixTimeMilliseconds();

        lock (_gate)
        {
            if (!TryTakeWindowLocked(playerId, nowMs))
            {
                return ChatSendResult.Fail(ErrorCodes.RateLimited);
            }

            var message = new ChatMessageDto(_nextId++, playerId, username ?? "", text, now.UtcDateTime);
            _history.Enqueue(message);
            while (_history.Count > HistorySize)
            {
                _history.Dequeue();
            }

            return ChatSendResult.Ok(message);
        }
    }

    /// <summary>
    /// Validates (Sanitize, empty, MaxLength) and takes the sender's rate window WITHOUT recording anything — for commands
    /// and battle chat lines (docs/CHAT_COMMANDS_SPEC.md §3.2). Returns null and the sanitized text, or the error code
    /// (message_empty, message_too_long, rate_limited), in TrySend's order. It shares one window per player with
    /// <see cref="TrySend"/>, so a command, a lobby line and a battle line are all bound by <see cref="MinIntervalMs"/>
    /// (ASSUMPTION A17: the reference exempts commands).
    /// </summary>
    public string? TryConsume(string playerId, string? rawText, out string text)
    {
        ArgumentNullException.ThrowIfNull(playerId);
        var invalid = Validate(rawText, out text);
        if (invalid is not null)
        {
            return invalid;
        }

        var nowMs = _timeProvider.GetUtcNow().ToUnixTimeMilliseconds();
        lock (_gate)
        {
            return TryTakeWindowLocked(playerId, nowMs) ? null : ErrorCodes.RateLimited;
        }
    }

    /// <summary>The sanitized text and null, or <c>message_empty</c> / <c>message_too_long</c> — TrySend's first two checks.</summary>
    private string? Validate(string? rawText, out string text)
    {
        text = Sanitize(rawText);
        if (text.Length == 0)
        {
            return ErrorCodes.MessageEmpty;
        }

        return text.Length > MaxLength ? ErrorCodes.MessageTooLong : null;
    }

    /// <summary>Takes the player's rate window at <paramref name="nowMs"/>; false while the last one is under <see cref="MinIntervalMs"/> old. Under <c>_gate</c>.</summary>
    private bool TryTakeWindowLocked(string playerId, long nowMs)
    {
        if (_lastSentUnixMs.TryGetValue(playerId, out var lastMs) && nowMs - lastMs < MinIntervalMs)
        {
            return false;
        }

        _lastSentUnixMs[playerId] = nowMs;
        return true;
    }

    /// <summary>Snapshot of the history, oldest first.</summary>
    public ImmutableArray<ChatMessageDto> GetHistory()
    {
        lock (_gate)
        {
            return [.. _history];
        }
    }

    /// <summary>Drops the rate-limit entry of a player who went offline (keeps the dictionary bounded).</summary>
    public void ForgetPlayer(string playerId)
    {
        lock (_gate)
        {
            _lastSentUnixMs.Remove(playerId);
        }
    }

    /// <summary>
    /// Strips control characters (including newlines and tabs), the Unicode line and paragraph separators (U+2028 and
    /// U+2029 are hard line breaks to the client's text engine) and the invisible format characters (zero-width and
    /// bidirectional marks that blank a line or reorder it), and trims surrounding whitespace. The zero-width joiner
    /// and non-joiner stay: emoji sequences and several scripts need them.
    /// </summary>
    public static string Sanitize(string? rawText)
    {
        if (string.IsNullOrEmpty(rawText))
        {
            return "";
        }

        var builder = new StringBuilder(rawText.Length);
        foreach (var ch in rawText)
        {
            if (char.IsControl(ch))
            {
                continue;
            }

            var category = char.GetUnicodeCategory(ch);
            if (category is UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator
                || (category == UnicodeCategory.Format && ch is not ('‌' or '‍')))
            {
                continue;
            }

            builder.Append(ch);
        }

        return builder.ToString().Trim();
    }
}
