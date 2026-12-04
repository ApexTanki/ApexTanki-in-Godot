using System.Text.Json.Serialization;

namespace Arena.Contracts.Garage;

/// <summary>
/// Body of <c>POST /api/garage/supplies/buy</c>. <c>Quantity</c> tolerates an integral JSON float (<c>10.0</c>) because the
/// Godot client stores every JSON number as a float; a fractional or out-of-range value becomes <c>null</c>-like
/// (deserialisation failure) and is answered with <c>invalid_quantity</c> by the endpoint.
/// </summary>
public sealed record BuySupplyRequest(
    string? ItemId,
    [property: JsonConverter(typeof(LenientInt32JsonConverter))] int? Quantity);
