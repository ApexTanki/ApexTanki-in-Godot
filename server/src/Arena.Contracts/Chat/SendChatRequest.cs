namespace Arena.Contracts.Chat;

/// <summary>Payload of the <c>chat.send</c> message.</summary>
public sealed record SendChatRequest(string? Text);
