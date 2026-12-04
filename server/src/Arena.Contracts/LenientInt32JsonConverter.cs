using System.Globalization;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Arena.Contracts;

/// <summary>
/// Reads an <see cref="int"/> from a JSON integer, an integral JSON float (<c>10.0</c>) or a numeric string; anything else
/// (fractions, out-of-range values, other tokens) throws <see cref="JsonException"/> so the caller sees a malformed body.
/// Exists because the Godot client represents every JSON number as a double.
/// </summary>
public sealed class LenientInt32JsonConverter : JsonConverter<int?>
{
    public override int? Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        switch (reader.TokenType)
        {
            case JsonTokenType.Null:
                return null;
            case JsonTokenType.Number:
                if (reader.TryGetInt32(out var integer))
                {
                    return integer;
                }

                if (reader.TryGetDouble(out var number) && TryToInt32(number, out var fromDouble))
                {
                    return fromDouble;
                }

                throw new JsonException("Expected an integer.");
            case JsonTokenType.String:
                var text = reader.GetString();
                if (int.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed))
                {
                    return parsed;
                }

                if (double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var parsedDouble)
                    && TryToInt32(parsedDouble, out var fromText))
                {
                    return fromText;
                }

                throw new JsonException("Expected an integer.");
            default:
                throw new JsonException("Expected an integer.");
        }
    }

    public override void Write(Utf8JsonWriter writer, int? value, JsonSerializerOptions options)
    {
        if (value is null)
        {
            writer.WriteNullValue();
        }
        else
        {
            writer.WriteNumberValue(value.Value);
        }
    }

    private static bool TryToInt32(double value, out int result)
    {
        result = 0;
        if (double.IsNaN(value) || double.IsInfinity(value) || Math.Floor(value) != value || value < int.MinValue || value > int.MaxValue)
        {
            return false;
        }

        result = (int)value;
        return true;
    }
}
