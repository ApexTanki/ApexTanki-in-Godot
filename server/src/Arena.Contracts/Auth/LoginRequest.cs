namespace Arena.Contracts.Auth;

/// <summary>POST /api/auth/login body.</summary>
public sealed record LoginRequest(string? Username, string? Password);
