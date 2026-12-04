namespace Arena.Contracts.Chat;

/// <summary>ChatMessage (PROTOCOL.md).</summary>
public sealed record ChatMessageDto(long Id, string PlayerId, string Username, string Text, DateTime SentAtUtc);
