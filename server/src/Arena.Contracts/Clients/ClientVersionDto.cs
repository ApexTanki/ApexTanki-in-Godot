namespace Arena.Contracts.Clients;

/// <summary>
/// GET /api/client/version (docs/PROTOCOL.md "Client version"). <see cref="MinimumVersion"/> is the oldest game client
/// allowed into the game ("" = no check); <see cref="LatestVersion"/> the newest update package the server offers (absent
/// when it offers none) and <see cref="PackageAvailable"/> whether one can be downloaded.
/// </summary>
public sealed record ClientVersionDto(string MinimumVersion, string? LatestVersion, bool PackageAvailable);
