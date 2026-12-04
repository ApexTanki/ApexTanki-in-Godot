namespace Arena.Contracts.Auth;

/// <summary>POST /api/auth/logout body: the refresh token of the session to end.</summary>
public sealed record LogoutRequest(string? RefreshToken);
