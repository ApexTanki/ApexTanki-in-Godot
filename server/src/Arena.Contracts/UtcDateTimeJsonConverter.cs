using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Arena.Contracts;

/// <summary>
/// Pins every <see cref="DateTime"/> on the wire to the PROTOCOL.md shape: UTC ISO-8601 with millisecond precision
/// and a <c>Z</c> suffix (<c>2026-09-12T16:48:50.654Z</c>), regardless of the value's <see cref="DateTimeKind"/>.
/// Reads any ISO-8601 value and normalises it to UTC (an offset-less value is treated as UTC).
/// </summary>
public sealed class UtcDateTimeJsonConverter : JsonConverter<DateTime>
{
    private const string WireFormat = "yyyy-MM-dd'T'HH:mm:ss.fff'Z'";

    public override DateTime Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType != JsonTokenType.String || !reader.TryGetDateTime(out var value))
        {
            throw new JsonException("Expected an ISO-8601 date-time string.");
        }

        return ToUtc(value);
    }

    public override void Write(Utf8JsonWriter writer, DateTime value, JsonSerializerOptions options)
        => writer.WriteStringValue(ToUtc(value).ToString(WireFormat, CultureInfo.InvariantCulture));

    private static DateTime ToUtc(DateTime value) => value.Kind switch
    {
        DateTimeKind.Utc => value,
        DateTimeKind.Local => value.ToUniversalTime(),
        _ => DateTime.SpecifyKind(value, DateTimeKind.Utc),
    };
}
