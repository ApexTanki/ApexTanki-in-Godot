namespace Arena.Contracts.Auth;

/// <summary>POST /api/auth/register body. Properties are nullable so a missing field is a validation error, not a 500.</summary>
public sealed record RegisterRequest(string? Username, string? Password);
