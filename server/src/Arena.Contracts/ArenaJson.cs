using System.Text.Json;
using System.Text.Json.Serialization;

namespace Arena.Contracts;

/// <summary>
/// The single <see cref="JsonSerializerOptions"/> instance shared by the REST endpoints, the WebSocket hub and tests.
/// camelCase properties, enums as strings, nulls omitted, case-insensitive reads, DateTimes as UTC with a 'Z' suffix.
/// </summary>
public static class ArenaJson
{
    public static JsonSerializerOptions Options { get; } = CreateOptions();

    public static JsonSerializerOptions CreateOptions()
    {
        var options = new JsonSerializerOptions(JsonSerializerDefaults.Web)
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            PropertyNameCaseInsensitive = true,
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            NumberHandling = JsonNumberHandling.Strict,
        };
        options.Converters.Add(new JsonStringEnumConverter());
        options.Converters.Add(new UtcDateTimeJsonConverter());
        return options;
    }

    /// <summary>Copies the shared settings onto an existing (framework-owned) options instance.</summary>
    public static void Apply(JsonSerializerOptions target)
    {
        target.PropertyNamingPolicy = JsonNamingPolicy.CamelCase;
        target.PropertyNameCaseInsensitive = true;
        target.DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull;
        target.NumberHandling = JsonNumberHandling.Strict;
        if (!target.Converters.Any(c => c is JsonStringEnumConverter))
        {
            target.Converters.Add(new JsonStringEnumConverter());
        }

        if (!target.Converters.Any(c => c is UtcDateTimeJsonConverter))
        {
            target.Converters.Add(new UtcDateTimeJsonConverter());
        }
    }
}
