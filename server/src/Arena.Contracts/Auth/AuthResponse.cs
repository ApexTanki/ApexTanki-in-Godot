using Arena.Contracts.Players;

namespace Arena.Contracts.Auth;

/// <summary>
/// Success body of register, login, refresh and upgrade. <see cref="RefreshToken"/> renews the session through
/// <c>POST /api/auth/refresh</c> until <see cref="RefreshExpiresAtUtc"/> (docs/PROTOCOL.md "Sessions"); only the launcher
/// keeps it, and a client that predates it simply ignores both fields.
/// </summary>
public sealed record AuthResponse(
    string AccessToken,
    DateTime ExpiresAtUtc,
    PlayerProfileDto Player,
    string? RefreshToken = null,
    DateTime? RefreshExpiresAtUtc = null);
