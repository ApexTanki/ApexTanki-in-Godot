using System.Globalization;
using System.Threading.RateLimiting;
using Arena.Contracts;
using Arena.Contracts.Realtime;
using Microsoft.AspNetCore.RateLimiting;

namespace Arena.Server.Auth;

/// <summary>
/// Throttling of the anonymous sign-in routes (<c>Auth:RateLimit</c>). Every login and registration costs a 210 000
/// iteration password hash and a SQLite write, so without a limit one address can guess passwords at CPU speed, keep every
/// core busy (the battle tickers share the process) and create accounts without end.
/// </summary>
public sealed class AuthRateLimitOptions
{
    public const string SectionName = "Auth:RateLimit";

    /// <summary>
    /// Not set: on in Production, off everywhere else, so Development and the tests, which sign many accounts in from one
    /// address, are not throttled. Set it to force either way.
    /// </summary>
    public bool? Enabled { get; set; }

    /// <summary><c>POST /api/auth/login</c> and <c>/register</c> (each costs a password hash), per remote address.</summary>
    public int CredentialPermitLimit { get; set; } = 12;

    /// <summary><c>POST /api/auth/refresh</c> and <c>/logout</c>, per remote address.</summary>
    public int SessionPermitLimit { get; set; } = 60;

    public int WindowSeconds { get; set; } = 60;
}

/// <summary>
/// Fixed windows per remote address, no queue. A refusal is <c>429 rate_limited</c> with <c>Retry-After</c> in whole seconds.
/// Behind the reverse proxy the address is the client's, because Program.cs trusts <c>X-Forwarded-For</c> from the local
/// proxy only (<c>UseForwardedHeaders</c>). Registered only when the limits are on; each policy carries its own
/// <c>OnRejected</c>.
/// </summary>
public static class AuthRateLimits
{
    /// <summary>Login and register: one shared bucket per address.</summary>
    public const string Credentials = "auth-credentials";

    /// <summary>Refresh and logout: one shared bucket per address.</summary>
    public const string Sessions = "auth-sessions";

    public static IServiceCollection AddAuthRateLimits(this IServiceCollection services, AuthRateLimitOptions limits)
    {
        ArgumentNullException.ThrowIfNull(limits);
        return services.AddRateLimiter(options =>
        {
            options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
            options.AddPolicy<string>(Credentials, new AddressPolicy(Credentials, limits.CredentialPermitLimit, limits.WindowSeconds));
            options.AddPolicy<string>(Sessions, new AddressPolicy(Sessions, limits.SessionPermitLimit, limits.WindowSeconds));
        });
    }

    private sealed class AddressPolicy(string name, int permits, int seconds) : IRateLimiterPolicy<string>
    {
        public Func<OnRejectedContext, CancellationToken, ValueTask>? OnRejected => OnRejectedAsync;

        public RateLimitPartition<string> GetPartition(HttpContext httpContext) =>
            RateLimitPartition.GetFixedWindowLimiter(
                name + "|" + (httpContext.Connection.RemoteIpAddress?.ToString() ?? "unknown"),
                _ => new FixedWindowRateLimiterOptions
                {
                    PermitLimit = Math.Max(1, permits),
                    Window = TimeSpan.FromSeconds(Math.Max(1, seconds)),
                    QueueLimit = 0,
                    AutoReplenishment = true,
                });

        private static async ValueTask OnRejectedAsync(OnRejectedContext rejected, CancellationToken cancellationToken)
        {
            var context = rejected.HttpContext;
            if (rejected.Lease.TryGetMetadata(MetadataName.RetryAfter, out var retryAfter))
            {
                context.Response.Headers.RetryAfter = Math.Max(1, (int)Math.Ceiling(retryAfter.TotalSeconds)).ToString(CultureInfo.InvariantCulture);
            }

            context.Response.StatusCode = StatusCodes.Status429TooManyRequests;
            await context.Response
                .WriteAsJsonAsync(ApiError.Create(ErrorCodes.RateLimited, "Too many attempts. Try again in a moment."), ArenaJson.Options, cancellationToken)
                .ConfigureAwait(false);
        }
    }
}
