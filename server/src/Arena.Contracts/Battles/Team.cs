using System.Text.Json.Serialization;

namespace Arena.Contracts.Battles;

/// <summary>Team side. Serialised as lowercase "red" / "blue" as required by PROTOCOL.md.</summary>
public enum Team
{
    [JsonStringEnumMemberName("red")]
    Red = 0,

    [JsonStringEnumMemberName("blue")]
    Blue = 1,
}

public static class TeamNames
{
    public const string Red = "red";
    public const string Blue = "blue";

    /// <summary>Parses "red"/"blue" (case-insensitive, trimmed).</summary>
    public static bool TryParse(string? value, out Team team)
    {
        var normalized = value?.Trim().ToLowerInvariant();
        switch (normalized)
        {
            case Red:
                team = Team.Red;
                return true;
            case Blue:
                team = Team.Blue;
                return true;
            default:
                team = Team.Red;
                return false;
        }
    }

    public static string ToWire(this Team team) => team == Team.Blue ? Blue : Red;
}
