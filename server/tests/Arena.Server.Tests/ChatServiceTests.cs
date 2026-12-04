using Arena.Contracts.Realtime;
using Arena.Server.Chat;
using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>PROTOCOL.md → chat.send validation (trim, 1..300 chars, control chars stripped, 500 ms per sender) and the history cap.</summary>
public sealed class ChatServiceTests
{
    private const string AliceId = "p-alice";
    private const string BobId = "p-bob";
    private const int DefaultMinIntervalMs = 500;

    private readonly FakeTimeProvider _clock = new();

    // ── happy path ───────────────────────────────────────────────────────────────

    [Fact]
    public void TrySend_ValidMessage_RecordsItAndReturnsIt()
    {
        var chat = CreateService();

        var result = chat.TrySend(AliceId, "Alice", "hello");

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Null(result.ErrorCode);
        var message = result.Message!;
        Assert.Equal(1, message.Id);
        Assert.Equal(AliceId, message.PlayerId);
        Assert.Equal("Alice", message.Username);
        Assert.Equal("hello", message.Text);
        Assert.Equal(_clock.UtcNow, message.SentAtUtc);
        Assert.Equal(DateTimeKind.Utc, message.SentAtUtc.Kind);
        Assert.Equal(message, Assert.Single(chat.GetHistory()));
    }

    [Fact]
    public void TrySend_AssignsIncreasingIdsAcrossSenders()
    {
        var chat = CreateService();

        var first = chat.TrySend(AliceId, "Alice", "one");
        var second = chat.TrySend(BobId, "Bob", "two");
        _clock.AdvanceMilliseconds(DefaultMinIntervalMs);
        var third = chat.TrySend(AliceId, "Alice", "three");

        Assert.Equal(1, first.Message!.Id);
        Assert.Equal(2, second.Message!.Id);
        Assert.Equal(3, third.Message!.Id);
    }

    // ── history cap ──────────────────────────────────────────────────────────────

    [Fact]
    public void GetHistory_IsCappedAtHistorySize_KeepingTheNewestMessagesOldestFirst()
    {
        var chat = CreateService(historySize: 3);
        for (var i = 1; i <= 5; i++)
        {
            var sent = chat.TrySend(AliceId, "Alice", $"m{i}");
            Assert.True(sent.IsSuccess, sent.ErrorCode);
            _clock.AdvanceMilliseconds(DefaultMinIntervalMs);
        }

        var history = chat.GetHistory();

        Assert.Equal(3, history.Length);
        Assert.Equal(new long[] { 3, 4, 5 }, history.Select(m => m.Id).ToArray());
        Assert.Equal(new[] { "m3", "m4", "m5" }, history.Select(m => m.Text).ToArray());
    }

    [Fact]
    public void GetHistory_BelowTheCap_ReturnsEverythingOldestFirst()
    {
        var chat = CreateService(historySize: 100);
        chat.TrySend(AliceId, "Alice", "first");
        chat.TrySend(BobId, "Bob", "second");

        var history = chat.GetHistory();

        Assert.Equal(new[] { "first", "second" }, history.Select(m => m.Text).ToArray());
    }

    [Fact]
    public void GetHistory_ReturnsASnapshot_NotTheLiveBuffer()
    {
        var chat = CreateService();
        chat.TrySend(AliceId, "Alice", "first");

        var before = chat.GetHistory();
        chat.TrySend(BobId, "Bob", "second");

        Assert.Single(before);
        Assert.Equal(2, chat.GetHistory().Length);
    }

    [Fact]
    public void GetHistory_OnAFreshService_IsEmpty()
    {
        Assert.Empty(CreateService().GetHistory());
    }

    // ── rate limit ───────────────────────────────────────────────────────────────

    [Fact]
    public void TrySend_SecondMessageInsideTheMinInterval_IsRateLimited_AndRejectionsDoNotResetTheWindow()
    {
        var chat = CreateService(minIntervalMs: DefaultMinIntervalMs);
        Assert.True(chat.TrySend(AliceId, "Alice", "one").IsSuccess);

        var immediate = chat.TrySend(AliceId, "Alice", "two");
        Assert.Equal(ErrorCodes.RateLimited, immediate.ErrorCode);
        Assert.Null(immediate.Message);

        _clock.AdvanceMilliseconds(DefaultMinIntervalMs - 1);
        var justBefore = chat.TrySend(AliceId, "Alice", "three");
        Assert.Equal(ErrorCodes.RateLimited, justBefore.ErrorCode);

        _clock.AdvanceMilliseconds(1); // exactly MinIntervalMs after the accepted message
        var onTime = chat.TrySend(AliceId, "Alice", "four");
        Assert.True(onTime.IsSuccess, onTime.ErrorCode);

        Assert.Equal(new[] { "one", "four" }, chat.GetHistory().Select(m => m.Text).ToArray());
    }

    [Fact]
    public void TrySend_RateLimitIsPerPlayer()
    {
        var chat = CreateService();

        var alice = chat.TrySend(AliceId, "Alice", "hi");
        var bob = chat.TrySend(BobId, "Bob", "hi too");

        Assert.True(alice.IsSuccess, alice.ErrorCode);
        Assert.True(bob.IsSuccess, bob.ErrorCode);
    }

    [Fact]
    public void TrySend_WithMinIntervalZero_NeverRateLimits()
    {
        var chat = CreateService(minIntervalMs: 0);

        Assert.True(chat.TrySend(AliceId, "Alice", "a").IsSuccess);
        Assert.True(chat.TrySend(AliceId, "Alice", "b").IsSuccess);
        Assert.True(chat.TrySend(AliceId, "Alice", "c").IsSuccess);
    }

    [Fact]
    public void ForgetPlayer_ClearsTheSenderRateLimit()
    {
        var chat = CreateService();
        Assert.True(chat.TrySend(AliceId, "Alice", "one").IsSuccess);

        chat.ForgetPlayer(AliceId);
        var afterForget = chat.TrySend(AliceId, "Alice", "two");

        Assert.True(afterForget.IsSuccess, afterForget.ErrorCode);
    }

    [Fact]
    public void ForgetPlayer_ForAnUnknownPlayer_DoesNothing()
    {
        var chat = CreateService();

        chat.ForgetPlayer("ghost");

        Assert.Empty(chat.GetHistory());
    }

    // ── length ───────────────────────────────────────────────────────────────────

    [Fact]
    public void TrySend_TextLongerThanMaxLength_ReturnsMessageTooLong()
    {
        var chat = CreateService(maxLength: 300);

        var result = chat.TrySend(AliceId, "Alice", new string('a', 301));

        Assert.False(result.IsSuccess);
        Assert.Equal(ErrorCodes.MessageTooLong, result.ErrorCode);
        Assert.Empty(chat.GetHistory());
    }

    [Fact]
    public void TrySend_TextOfExactlyMaxLength_IsAccepted()
    {
        var chat = CreateService(maxLength: 300);

        var result = chat.TrySend(AliceId, "Alice", new string('a', 300));

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(300, result.Message!.Text.Length);
    }

    [Fact]
    public void TrySend_TrimsSurroundingWhitespaceBeforeCheckingTheLength()
    {
        var chat = CreateService(maxLength: 300);

        var result = chat.TrySend(AliceId, "Alice", "   " + new string('b', 300) + "   ");

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal(new string('b', 300), result.Message!.Text);
    }

    [Fact]
    public void TrySend_TooLongIsReportedBeforeRateLimiting_AndDoesNotConsumeTheWindow()
    {
        var chat = CreateService(maxLength: 10);
        Assert.True(chat.TrySend(AliceId, "Alice", "short").IsSuccess);

        var tooLong = chat.TrySend(AliceId, "Alice", new string('x', 11));
        Assert.Equal(ErrorCodes.MessageTooLong, tooLong.ErrorCode);

        _clock.AdvanceMilliseconds(DefaultMinIntervalMs);
        var next = chat.TrySend(AliceId, "Alice", "again");
        Assert.True(next.IsSuccess, next.ErrorCode);
    }

    // ── empty / sanitising ───────────────────────────────────────────────────────

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("\t\r\n")]
    [InlineData("")]
    [InlineData("   ")]
    public void TrySend_EmptyOrWhitespaceOrControlOnlyText_ReturnsMessageEmpty(string? text)
    {
        var chat = CreateService();

        var result = chat.TrySend(AliceId, "Alice", text);

        Assert.False(result.IsSuccess);
        Assert.Equal(ErrorCodes.MessageEmpty, result.ErrorCode);
        Assert.Empty(chat.GetHistory());
    }

    [Fact]
    public void TrySend_EmptyMessageDoesNotConsumeTheRateLimitWindow()
    {
        var chat = CreateService();
        Assert.Equal(ErrorCodes.MessageEmpty, chat.TrySend(AliceId, "Alice", "   ").ErrorCode);

        var next = chat.TrySend(AliceId, "Alice", "hello");

        Assert.True(next.IsSuccess, next.ErrorCode);
    }

    [Fact]
    public void TrySend_StripsControlCharactersAndTrims()
    {
        var chat = CreateService();

        var result = chat.TrySend(AliceId, "Alice", "  hi there\r\n");

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal("hi there", result.Message!.Text);
    }

    [Fact]
    public void TrySend_KeepsUnicodeTextIntact()
    {
        var chat = CreateService();

        var result = chat.TrySend(AliceId, "Alice", "Привет, мир! ✓");

        Assert.True(result.IsSuccess, result.ErrorCode);
        Assert.Equal("Привет, мир! ✓", result.Message!.Text);
    }

    [Theory]
    [InlineData(null, "")]
    [InlineData("", "")]
    [InlineData("  x  ", "x")]
    [InlineData("a\tb", "ab")]
    [InlineData("line1\nline2", "line1line2")]
    [InlineData("bell", "bell")]
    [InlineData("plain", "plain")]
    public void Sanitize_RemovesControlCharactersAndTrims(string? raw, string expected)
    {
        Assert.Equal(expected, ChatService.Sanitize(raw));
    }

    [Fact]
    public void TrySend_ChecksEmptyBeforeLength()
    {
        var chat = CreateService(maxLength: 5);

        var result = chat.TrySend(AliceId, "Alice", new string(' ', 50));

        Assert.Equal(ErrorCodes.MessageEmpty, result.ErrorCode);
    }

    // ── options ──────────────────────────────────────────────────────────────────

    [Fact]
    public void Options_AreClampedToSaneMinimums()
    {
        var chat = new ChatService(new ChatOptions { HistorySize = 0, MaxLength = 0, MinIntervalMs = -5 }, _clock);

        Assert.Equal(1, chat.HistorySize);
        Assert.Equal(1, chat.MaxLength);
        Assert.Equal(0, chat.MinIntervalMs);
    }

    [Fact]
    public void Options_DefaultsMatchTheProtocol()
    {
        var chat = new ChatService(new ChatOptions(), _clock);

        Assert.Equal(100, chat.HistorySize);
        Assert.Equal(300, chat.MaxLength);
        Assert.Equal(500, chat.MinIntervalMs);
    }

    // ── TryConsume: chat commands and battle lines (docs/CHAT_COMMANDS_SPEC.md §3.2, §5.2) ─────────────────────────────

    [Fact]
    public void TryConsume_ReturnsTheSanitizedText_AndRecordsNoHistory()
    {
        var chat = CreateService();

        var error = chat.TryConsume(AliceId, "  /addcry\t100 ", out var text);

        Assert.Null(error);
        Assert.Equal("/addcry100", text);
        Assert.Empty(chat.GetHistory());
        // The ids of recorded lines are not consumed either.
        Assert.Equal(1, chat.TrySend(BobId, "Bob", "hello").Message!.Id);
    }

    [Fact]
    public void TryConsume_SharesTheRateWindowWithTrySend_InBothDirections()
    {
        var chat = CreateService();

        Assert.True(chat.TrySend(AliceId, "Alice", "line").IsSuccess);
        Assert.Equal(ErrorCodes.RateLimited, chat.TryConsume(AliceId, "/addcry 1", out _));

        _clock.AdvanceMilliseconds(DefaultMinIntervalMs);
        Assert.Null(chat.TryConsume(AliceId, "/addcry 1", out _));
        Assert.Equal(ErrorCodes.RateLimited, chat.TrySend(AliceId, "Alice", "line").ErrorCode);
        Assert.Equal(ErrorCodes.RateLimited, chat.TryConsume(AliceId, "battle line", out _));

        // Another sender has a window of their own.
        Assert.Null(chat.TryConsume(BobId, "battle line", out _));
        Assert.DoesNotContain(chat.GetHistory(), m => m.PlayerId == BobId);
    }

    [Fact]
    public void TryConsume_KeepsTrySendsErrorOrder_EmptyThenLengthThenRate()
    {
        var chat = CreateService(maxLength: 5);

        Assert.Equal(ErrorCodes.MessageEmpty, chat.TryConsume(AliceId, new string(' ', 50), out _));
        Assert.Equal(ErrorCodes.MessageEmpty, chat.TryConsume(AliceId, null, out var empty));
        Assert.Equal("", empty);
        Assert.Equal(ErrorCodes.MessageTooLong, chat.TryConsume(AliceId, "/addcry 5", out _));
        // Neither refusal took the window: the next valid one passes, and only then is the window taken.
        Assert.Null(chat.TryConsume(AliceId, "/a 1", out _));
        Assert.Equal(ErrorCodes.MessageTooLong, chat.TryConsume(AliceId, "/addcry 5", out _));
        Assert.Equal(ErrorCodes.RateLimited, chat.TryConsume(AliceId, "/a 1", out _));
    }

    // ── helpers ──────────────────────────────────────────────────────────────────

    private ChatService CreateService(int historySize = 100, int maxLength = 300, int minIntervalMs = DefaultMinIntervalMs)
        => new(new ChatOptions { HistorySize = historySize, MaxLength = maxLength, MinIntervalMs = minIntervalMs }, _clock);
}
