using System.Text.Json;

namespace Arena.Contracts.Realtime;

/// <summary>
/// Incoming WebSocket frame: <c>{ "type": "chat.send", "payload": { ... } }</c>.
/// <see cref="Payload"/> is left as a raw <see cref="JsonElement"/> and decoded per message type.
/// When the frame carries no payload the element's <see cref="JsonElement.ValueKind"/> is <see cref="JsonValueKind.Undefined"/>.
/// </summary>
public sealed record WsEnvelope(string? Type, JsonElement Payload);

/// <summary>Outgoing WebSocket frame. <see cref="Payload"/> is serialised by its runtime type.</summary>
public sealed record WsOutboundEnvelope(string Type, object Payload);
