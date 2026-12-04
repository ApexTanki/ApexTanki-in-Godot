using System.Text.Json.Serialization;

namespace Arena.Contracts.Realtime;

/// <summary>
/// Payload of the client → server <c>heartbeat.ack</c> envelope: the <c>id</c> of the <c>heartbeat</c> being answered.
/// <c>Id</c> tolerates an integral JSON float (<c>7.0</c>) because the Godot client stores every JSON number as a float;
/// a fractional or out-of-range value fails to deserialise and is answered with <c>invalid_payload</c>.
/// </summary>
public sealed record HeartbeatAckRequest(
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Id);
