using System.Security.Claims;
using Arena.Server.Auth;
using Arena.Server.Http;
using Arena.Server.Persistence;

namespace Arena.Server.Players;

/// <summary>GET /api/players/me (Bearer).</summary>
public static class PlayerEndpoints
{
    public static IEndpointRouteBuilder MapPlayerEndpoints(this IEndpointRouteBuilder app)
    {
        app.MapGet("/api/players/me", GetMeAsync).RequireAuthorization();
        return app;
    }

    private static async Task<IResult> GetMeAsync(
        ClaimsPrincipal user,
        PlayerRepository players,
        TimeProvider timeProvider,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var record = await players.GetByIdAsync(playerId, cancellationToken).ConfigureAwait(false);
        if (record is null)
        {
            // Token is genuine but the player row is gone (database reset): same 401 ApiError body as a bad token.
            return ApiResults.Unauthorized();
        }

        return ApiResults.Ok(record.ToProfile(timeProvider.GetUtcNow().UtcDateTime));
    }
}
