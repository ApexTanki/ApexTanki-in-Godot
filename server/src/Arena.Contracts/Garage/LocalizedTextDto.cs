namespace Arena.Contracts.Garage;

/// <summary>Server-localised text: <c>{ "en": "…", "ru": "…" }</c> (GARAGE_SPEC.md → GarageItem).</summary>
public sealed record LocalizedTextDto(string En, string Ru)
{
    public static LocalizedTextDto Empty { get; } = new("", "");
}
