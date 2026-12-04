using System.Security.Claims;
using Arena.Contracts.Players;
using Arena.Server.Auth;
using Arena.Server.Http;

namespace Arena.Server.Players;

/// <summary>
/// <c>POST /api/premium/welcome-seen</c> (Bearer; owner request of 2026-10-25, docs/PROTOCOL.md "Premium account"): the client has
/// shown the "Welcome (back) to the ranks of Premium tankers!" alert, so <c>premiumWelcome</c> is no longer pending. No body;
/// answers <c>{ player }</c> — the profile without <c>premiumWelcome</c>. Idempotent. A greeting granted while the player was
/// offline stays pending until this, so the next login still greets them. 401 when the token or the player row is missing.
/// </summary>
public static class PremiumEndpoints
{
    public static IEndpointRouteBuilder MapPremiumEndpoints(this IEndpointRouteBuilder app)
    {
        app.MapPost("/api/premium/welcome-seen", WelcomeSeenAsync).RequireAuthorization();
        return app;
    }

    private static async Task<IResult> WelcomeSeenAsync(
        ClaimsPrincipal user,
        PremiumService premium,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var record = await premium.MarkWelcomeSeenAsync(playerId, cancellationToken).ConfigureAwait(false);
        return record is null
            ? ApiResults.Unauthorized()
            : ApiResults.Ok(new PremiumWelcomeSeenResponse(record.ToProfile(premium.UtcNow)));
    }
}
