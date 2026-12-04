using System.Security.Claims;
using Arena.Contracts.Auth;
using Arena.Contracts.Realtime;
using Arena.Server.Http;
using Arena.Server.Persistence;

namespace Arena.Server.Auth;

/// <summary>
/// POST /api/auth/register, /login, /refresh, /logout and /upgrade (PROTOCOL.md → REST, "Sessions"). Every sign-in
/// starts a session (<see cref="AuthSessionRepository"/>): the response carries a short-lived access token that names it
/// and a refresh token that renews it. Request bodies and tokens are never logged.
/// </summary>
public static class AuthEndpoints
{
    /// <param name="app">The route builder.</param>
    /// <param name="rateLimited">
    /// Put the anonymous routes behind the <see cref="AuthRateLimits"/> policies. Only when they are registered, and the
    /// rate limiter middleware is in the pipeline (Program.cs).
    /// </param>
    public static IEndpointRouteBuilder MapAuthEndpoints(this IEndpointRouteBuilder app, bool rateLimited = false)
    {
        var group = app.MapGroup("/api/auth").AllowAnonymous();
        var register = group.MapPost("/register", RegisterAsync);
        var login = group.MapPost("/login", LoginAsync);
        // Anonymous: the access token of the session being renewed or ended may already have expired.
        var refresh = group.MapPost("/refresh", RefreshAsync);
        var logout = group.MapPost("/logout", LogoutAsync);
        if (rateLimited)
        {
            register.RequireRateLimiting(AuthRateLimits.Credentials);
            login.RequireRateLimiting(AuthRateLimits.Credentials);
            refresh.RequireRateLimiting(AuthRateLimits.Sessions);
            logout.RequireRateLimiting(AuthRateLimits.Sessions);
        }

        // Outside the anonymous group on purpose: AllowAnonymous metadata would override RequireAuthorization.
        app.MapPost("/api/auth/upgrade", UpgradeAsync).RequireAuthorization();
        return app;
    }

    private static async Task<IResult> RegisterAsync(
        HttpContext context,
        PlayerRepository players,
        GarageRepository garage,
        PasswordHasher hasher,
        TokenService tokens,
        AuthSessionRepository sessions,
        ILoggerFactory loggerFactory,
        CancellationToken cancellationToken)
    {
        var request = await ApiResults.ReadBodyAsync<RegisterRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        if (!Validation.IsValidUsername(request.Username))
        {
            return ApiResults.BadRequest(ErrorCodes.InvalidUsername);
        }

        if (!Validation.IsValidPassword(request.Password))
        {
            return ApiResults.BadRequest(ErrorCodes.WeakPassword);
        }

        var username = request.Username!;
        var password = request.Password!;

        var existing = await players.GetByUsernameAsync(username, cancellationToken).ConfigureAwait(false);
        if (existing is not null)
        {
            return ApiResults.Conflict(ErrorCodes.UsernameTaken);
        }

        var created = await players.CreateAsync(username, hasher.Hash(password), cancellationToken).ConfigureAwait(false);
        if (created is null)
        {
            // Lost a race with a concurrent registration of the same name.
            return ApiResults.Conflict(ErrorCodes.UsernameTaken);
        }

        // Default loadout (smoky M0, wasp M0, green — all equipped). Best effort: the players row is already committed,
        // and GarageRepository seeds the loadout lazily on first garage access anyway, so a failure here must not turn a
        // successful registration into a 500 (the user would retry and get 409 username_taken for a name they never saw succeed).
        try
        {
            await garage.EnsureDefaultLoadoutAsync(created.Id, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            loggerFactory
                .CreateLogger(typeof(AuthEndpoints).FullName!)
                .LogWarning(ex, "Default loadout seed failed for new player {PlayerId}; it will be created on first garage access", created.Id);
        }

        return ApiResults.Ok(await StartSessionAsync(tokens, sessions, created, cancellationToken).ConfigureAwait(false));
    }

    private static async Task<IResult> LoginAsync(
        HttpContext context,
        PlayerRepository players,
        PasswordHasher hasher,
        TokenService tokens,
        AuthSessionRepository sessions,
        CancellationToken cancellationToken)
    {
        var request = await ApiResults.ReadBodyAsync<LoginRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null || string.IsNullOrEmpty(request.Username) || string.IsNullOrEmpty(request.Password))
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        if (!Validation.IsValidUsername(request.Username) || !Validation.IsValidPassword(request.Password))
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        var record = await players.GetByUsernameAsync(request.Username, cancellationToken).ConfigureAwait(false);
        if (record is null)
        {
            // Spend the time of a real check, so the response time does not tell a taken name from a free one.
            hasher.VerifyAgainstDummy(request.Password);
            return ApiResults.Unauthorized(ErrorCodes.InvalidCredentials);
        }

        if (!hasher.Verify(request.Password, record.PasswordHash))
        {
            return ApiResults.Unauthorized(ErrorCodes.InvalidCredentials);
        }

        return ApiResults.Ok(await StartSessionAsync(tokens, sessions, record, cancellationToken).ConfigureAwait(false));
    }

    /// <summary>
    /// Renews a session: the presented refresh token is traded for a new one (rotation, <see cref="AuthSessionRepository.RotateAsync"/>)
    /// plus a fresh access token of the same session. 401 <c>session_invalid</c> / <c>session_revoked</c> /
    /// <c>session_expired</c> are the only answers after which the launcher asks for the password again. A token the
    /// session has already rotated away revokes the whole session (reuse detection) and answers <c>session_revoked</c>.
    /// </summary>
    private static async Task<IResult> RefreshAsync(
        HttpContext context,
        PlayerRepository players,
        TokenService tokens,
        AuthSessionRepository sessions,
        ILoggerFactory loggerFactory,
        CancellationToken cancellationToken)
    {
        var request = await ApiResults.ReadBodyAsync<RefreshRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null || string.IsNullOrWhiteSpace(request.RefreshToken))
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        var next = RefreshTokens.Generate();
        var rotated = await sessions
            .RotateAsync(RefreshTokens.Hash(request.RefreshToken), RefreshTokens.Hash(next), tokens.RefreshLifetime, cancellationToken)
            .ConfigureAwait(false);
        switch (rotated.Status)
        {
            case RotateStatus.Invalid:
                return ApiResults.Unauthorized(ErrorCodes.SessionInvalid);
            case RotateStatus.Revoked:
                return ApiResults.Unauthorized(ErrorCodes.SessionRevoked);
            case RotateStatus.ReuseDetected:
                // Ids only: never the token or its hash.
                loggerFactory
                    .CreateLogger(typeof(AuthEndpoints).FullName!)
                    .LogWarning("A retired refresh token of session {SessionId} (player {PlayerId}) was presented again; the session is revoked", rotated.SessionId, rotated.PlayerId);
                return ApiResults.Unauthorized(ErrorCodes.SessionRevoked);
            case RotateStatus.Expired:
                return ApiResults.Unauthorized(ErrorCodes.SessionExpired);
        }

        var record = await players.GetByIdAsync(rotated.PlayerId!, cancellationToken).ConfigureAwait(false);
        if (record is null)
        {
            // The account is gone (database reset): the session can never be used again.
            await sessions.RevokeAsync(rotated.SessionId!, "player_missing", cancellationToken).ConfigureAwait(false);
            return ApiResults.Unauthorized(ErrorCodes.SessionInvalid);
        }

        var issued = tokens.CreateToken(record.Id, record.Username, rotated.SessionId);
        return ApiResults.Ok(new AuthResponse(issued.Token, issued.ExpiresAtUtc, record.ToProfile(), next, rotated.ExpiresAtUtc));
    }

    /// <summary>
    /// Ends the session of the presented refresh token (current or previous), which also ends every access token that
    /// names it. 204 whether or not a session matched, so a repeated or late log out never fails.
    /// </summary>
    private static async Task<IResult> LogoutAsync(
        HttpContext context,
        AuthSessionRepository sessions,
        CancellationToken cancellationToken)
    {
        var request = await ApiResults.ReadBodyAsync<LogoutRequest>(context, cancellationToken).ConfigureAwait(false);
        if (request is null || string.IsNullOrWhiteSpace(request.RefreshToken))
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed);
        }

        await sessions.RevokeByTokenAsync(RefreshTokens.Hash(request.RefreshToken), "logout", cancellationToken).ConfigureAwait(false);
        return Results.NoContent();
    }

    /// <summary>
    /// Migration of a sign-in remembered before sessions existed: its access token has no <c>sid</c>, and while it is
    /// still valid it is exchanged for a session without the password. A token that already names a session is refused
    /// (<c>400 validation_failed</c>), so an access token can never be turned into a second, longer-lived session.
    /// </summary>
    private static async Task<IResult> UpgradeAsync(
        ClaimsPrincipal user,
        PlayerRepository players,
        TokenService tokens,
        AuthSessionRepository sessions,
        CancellationToken cancellationToken)
    {
        if (!string.IsNullOrWhiteSpace(user.FindFirst(TokenService.SessionClaim)?.Value))
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed, "This sign-in already has a session.");
        }

        var playerId = user.GetPlayerId();
        var record = playerId is null ? null : await players.GetByIdAsync(playerId, cancellationToken).ConfigureAwait(false);
        if (record is null)
        {
            return ApiResults.Unauthorized();
        }

        return ApiResults.Ok(await StartSessionAsync(tokens, sessions, record, cancellationToken).ConfigureAwait(false));
    }

    private static async Task<AuthResponse> StartSessionAsync(
        TokenService tokens,
        AuthSessionRepository sessions,
        PlayerRecord record,
        CancellationToken cancellationToken)
    {
        var refreshToken = RefreshTokens.Generate();
        var (sessionId, refreshExpires) = await sessions
            .CreateAsync(record.Id, RefreshTokens.Hash(refreshToken), tokens.RefreshLifetime, cancellationToken)
            .ConfigureAwait(false);
        var issued = tokens.CreateToken(record.Id, record.Username, sessionId);
        return new AuthResponse(issued.Token, issued.ExpiresAtUtc, record.ToProfile(), refreshToken, refreshExpires);
    }
}
