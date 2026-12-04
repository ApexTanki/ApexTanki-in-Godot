using System.Security.Claims;
using Arena.Contracts.Garage;
using Arena.Contracts.Realtime;
using Arena.Server.Auth;
using Arena.Server.Http;
using Arena.Server.Persistence;

namespace Arena.Server.Garage.Containers;

/// <summary>
/// Container REST routes (owner request of 2026-09-24: TankiVerse parity, docs/GARAGE_SPEC.md §10, docs/PROTOCOL.md
/// "Garage containers"), Bearer like every garage mutation. They replace the reference's lobby commands
/// <c>lobby;try_open_item</c> / <c>try_roll_item</c> / <c>try_roll_items;N</c> (LobbyManager.java:234-251); the container
/// list the reference pushes with <c>garage;init_containers</c> travels in <c>GarageState.containers</c> instead.
/// <list type="bullet">
///   <item><c>POST /api/garage/containers/open</c> <c>{ containerId, count, requestId }</c> → <c>{ player, garage, opening, replayed }</c></item>
///   <item><c>GET /api/garage/containers/pending</c> → <c>{ openings: [...] }</c></item>
///   <item><c>POST /api/garage/containers/ack</c> <c>{ requestId }</c> → <c>{ ok: true }</c></item>
/// </list>
/// Status mapping: 400 validation_failed (unreadable body) / invalid_payload / invalid_quantity, 404 item_not_found,
/// 409 not_enough_containers / request_conflict, 401 when the token or the player row is missing.
/// </summary>
public static class ContainerEndpoints
{
    public static IEndpointRouteBuilder MapContainerEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/garage/containers");
        group.MapPost("/open", OpenAsync).RequireAuthorization();
        group.MapGet("/pending", GetPendingAsync).RequireAuthorization();
        group.MapPost("/ack", AcknowledgeAsync).RequireAuthorization();
        return app;
    }

    private static async Task<IResult> OpenAsync(
        HttpContext context,
        ClaimsPrincipal user,
        ContainerService containers,
        Arena.Server.Realtime.WebSocketHub hub,
        CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<OpenContainerRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        var result = await containers.OpenAsync(playerId, request.ContainerId, request.Count, request.RequestId, cancellationToken)
            .ConfigureAwait(false);
        if (!result.IsSuccess)
        {
            return ToError(result.ErrorCode);
        }

        // Premium account (owner request of 2026-10-25): an opening that gave Premium days tells the player's socket too — the top
        // bar's premium and the battle roster's premium icon follow (profile.updated); the answer itself already carries the
        // profile and the garage with the premium paint. A replayed opening granted nothing new and tells nothing.
        var response = result.Response!;
        if (!response.Replayed && response.Opening.Rewards.Any(r => r.Kind == ContainerRewardKinds.Premium))
        {
            await hub.PublishPremiumChangedAsync(playerId, response.Player, garage: null).ConfigureAwait(false);
        }

        return ApiResults.Ok(response);
    }

    private static async Task<IResult> GetPendingAsync(
        ClaimsPrincipal user,
        PlayerRepository players,
        ContainerService containers,
        CancellationToken cancellationToken)
    {
        var playerId = await ExistingPlayerIdAsync(user, players, cancellationToken).ConfigureAwait(false);
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        return ApiResults.Ok(await containers.GetPendingAsync(playerId, cancellationToken).ConfigureAwait(false));
    }

    private static async Task<IResult> AcknowledgeAsync(
        HttpContext context,
        ClaimsPrincipal user,
        PlayerRepository players,
        ContainerService containers,
        CancellationToken cancellationToken)
    {
        var playerId = await ExistingPlayerIdAsync(user, players, cancellationToken).ConfigureAwait(false);
        if (playerId is null)
        {
            return ApiResults.Unauthorized();
        }

        var request = await ApiResults.ReadBodyAsync<ContainerAckRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        var error = await containers.AcknowledgeAsync(playerId, request.RequestId, cancellationToken).ConfigureAwait(false);
        return error is null ? ApiResults.Ok(new ContainerAckResponse(true)) : ToError(error);
    }

    /// <summary>The token's player id when that player still exists (same 401 as GET /api/garage/me otherwise).</summary>
    private static async Task<string?> ExistingPlayerIdAsync(ClaimsPrincipal user, PlayerRepository players, CancellationToken cancellationToken)
    {
        var playerId = user.GetPlayerId();
        if (playerId is null)
        {
            return null;
        }

        var record = await players.GetByIdAsync(playerId, cancellationToken).ConfigureAwait(false);
        return record?.Id;
    }

    private static IResult ToError(string? errorCode)
    {
        var code = errorCode ?? ErrorCodes.InternalError;
        return code switch
        {
            ErrorCodes.Unauthorized => ApiResults.Unauthorized(),
            ErrorCodes.ItemNotFound => ApiResults.Error(StatusCodes.Status404NotFound, code),
            ErrorCodes.NotEnoughContainers or ErrorCodes.RequestConflict => ApiResults.Conflict(code),
            ErrorCodes.InternalError => ApiResults.Error(StatusCodes.Status500InternalServerError, code),
            _ => ApiResults.BadRequest(code),
        };
    }
}
