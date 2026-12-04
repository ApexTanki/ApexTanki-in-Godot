using System.Text;
using Arena.Server.Options;
using Arena.Server.Persistence;
using Microsoft.IdentityModel.JsonWebTokens;
using Microsoft.IdentityModel.Tokens;

namespace Arena.Server.Auth;

/// <summary>A freshly issued access token.</summary>
public sealed record IssuedToken(string Token, DateTime ExpiresAtUtc);

/// <summary>Identity extracted from a validated token. <see cref="SessionId"/> is null for a token minted without one.</summary>
public sealed record TokenIdentity(string PlayerId, string Username, DateTime ExpiresAtUtc, string? SessionId = null);

/// <summary>
/// HS256 JWTs with claims <c>sub</c> (player id), <c>name</c> (username), <c>sid</c> (the sign-in session, see
/// <see cref="AuthSessionRepository"/>), <c>exp</c>, <c>iss</c>, <c>aud</c>.
/// <see cref="ValidationParameters"/> is the single instance shared with the JwtBearer middleware and the WebSocket hub.
/// <para>
/// A token that names a session is accepted only while that session is active, so a log out ends its access tokens
/// too. A token without <c>sid</c> — one issued before sessions existed — is still accepted until it expires, which is
/// what lets <c>POST /api/auth/upgrade</c> move a remembered pre-session sign-in onto a session without a password.
/// </para>
/// </summary>
public sealed class TokenService
{
    public const string SubjectClaim = JwtRegisteredClaimNames.Sub;
    public const string NameClaim = JwtRegisteredClaimNames.Name;
    public const string SessionClaim = JwtRegisteredClaimNames.Sid;

    private readonly JwtOptions _options;
    private readonly SigningCredentials _credentials;
    private readonly JsonWebTokenHandler _handler;
    private readonly TimeProvider _timeProvider;
    private volatile IAuthSessionStore? _sessions;

    public TokenService(JwtOptions options, TimeProvider? timeProvider = null)
    {
        ArgumentNullException.ThrowIfNull(options);
        var keyBytes = Encoding.UTF8.GetBytes(options.Secret ?? "");
        if (keyBytes.Length < JwtOptions.MinSecretLength)
        {
            throw new InvalidOperationException(
                $"Jwt:Secret must be at least {JwtOptions.MinSecretLength} bytes long (got {keyBytes.Length}).");
        }

        _options = options;
        _timeProvider = timeProvider ?? TimeProvider.System;
        var key = new SymmetricSecurityKey(keyBytes);
        _credentials = new SigningCredentials(key, SecurityAlgorithms.HmacSha256);
        _handler = new JsonWebTokenHandler { MapInboundClaims = false };

        ValidationParameters = new TokenValidationParameters
        {
            ValidateIssuer = true,
            ValidIssuer = options.Issuer,
            ValidateAudience = true,
            ValidAudience = options.Audience,
            ValidateIssuerSigningKey = true,
            IssuerSigningKey = key,
            ValidAlgorithms = [SecurityAlgorithms.HmacSha256],
            ValidateLifetime = true,
            RequireExpirationTime = true,
            RequireSignedTokens = true,
            ClockSkew = TimeSpan.FromSeconds(30),
            NameClaimType = NameClaim,
            RoleClaimType = "role",
        };
    }

    public TokenValidationParameters ValidationParameters { get; }

    public TimeSpan Lifetime => TimeSpan.FromHours(_options.LifetimeHours > 0 ? _options.LifetimeHours : 12);

    /// <summary>How far every refresh moves a session's end (<see cref="JwtOptions.RefreshLifetimeDays"/>).</summary>
    public TimeSpan RefreshLifetime => TimeSpan.FromDays(_options.RefreshLifetimeDays > 0 ? _options.RefreshLifetimeDays : 30);

    /// <summary>
    /// Makes <see cref="ValidateAsync"/> refuse tokens of sessions that are no longer active. Program attaches the
    /// repository once, right after the host is built (the service is created before the container, for JwtBearer).
    /// </summary>
    public void AttachSessionStore(IAuthSessionStore store)
    {
        ArgumentNullException.ThrowIfNull(store);
        _sessions = store;
    }

    public IssuedToken CreateToken(string playerId, string username, string? sessionId = null)
    {
        var now = _timeProvider.GetUtcNow().UtcDateTime;
        var expires = now.Add(Lifetime);
        var claims = new Dictionary<string, object>
        {
            [SubjectClaim] = playerId,
            [NameClaim] = username,
        };
        if (sessionId is not null)
        {
            claims[SessionClaim] = sessionId;
        }

        var descriptor = new SecurityTokenDescriptor
        {
            Issuer = _options.Issuer,
            Audience = _options.Audience,
            IssuedAt = now,
            NotBefore = now,
            Expires = expires,
            SigningCredentials = _credentials,
            Claims = claims,
        };

        var token = _handler.CreateToken(descriptor);
        return new IssuedToken(token, expires);
    }

    /// <summary>
    /// Validates signature, issuer, audience, lifetime and — for a token that names one — that its session is still
    /// active. Returns null for any invalid token; never throws for a bad token.
    /// </summary>
    public async Task<TokenIdentity?> ValidateAsync(string? token, CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(token))
        {
            return null;
        }

        cancellationToken.ThrowIfCancellationRequested();

        TokenValidationResult result;
        try
        {
            result = await _handler.ValidateTokenAsync(token, ValidationParameters).ConfigureAwait(false);
        }
        catch (Exception)
        {
            return null;
        }

        if (!result.IsValid || result.SecurityToken is not JsonWebToken jwt)
        {
            return null;
        }

        var playerId = jwt.Subject;
        if (string.IsNullOrWhiteSpace(playerId))
        {
            return null;
        }

        var sessionId = jwt.TryGetPayloadValue<string>(SessionClaim, out var sid) && !string.IsNullOrWhiteSpace(sid) ? sid : null;
        var sessions = _sessions;
        if (sessionId is not null && sessions is not null
            && !await sessions.IsActiveAsync(sessionId, cancellationToken).ConfigureAwait(false))
        {
            return null;
        }

        var username = jwt.TryGetPayloadValue<string>(NameClaim, out var name) ? name : "";
        var expires = DateTime.SpecifyKind(jwt.ValidTo, DateTimeKind.Utc);
        return new TokenIdentity(playerId, username ?? "", expires, sessionId);
    }
}
