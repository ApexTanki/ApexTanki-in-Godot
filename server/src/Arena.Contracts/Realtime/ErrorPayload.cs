namespace Arena.Contracts.Realtime;

/// <summary>Payload of the <c>error</c> message. <see cref="RequestType"/> is "" when not applicable.</summary>
public sealed record ErrorPayload(string Code, string Message, string RequestType);
