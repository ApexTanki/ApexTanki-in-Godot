namespace Arena.Contracts.Auth;

/// <summary>POST /api/auth/refresh body: the refresh token of the session to renew.</summary>
public sealed record RefreshRequest(string? RefreshToken);
