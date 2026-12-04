using System.Security.Claims;

namespace Arena.Server.Auth;

public static class ClaimsPrincipalExtensions
{
    /// <summary>Player id from the <c>sub</c> claim (falls back to the mapped NameIdentifier claim).</summary>
    public static string? GetPlayerId(this ClaimsPrincipal principal)
    {
        var value = principal.FindFirst(TokenService.SubjectClaim)?.Value
                    ?? principal.FindFirst(ClaimTypes.NameIdentifier)?.Value;
        return string.IsNullOrWhiteSpace(value) ? null : value;
    }

    public static string? GetUsername(this ClaimsPrincipal principal)
    {
        var value = principal.FindFirst(TokenService.NameClaim)?.Value
                    ?? principal.FindFirst(ClaimTypes.Name)?.Value;
        return string.IsNullOrWhiteSpace(value) ? null : value;
    }
}
