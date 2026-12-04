using System.Buffers.Text;
using System.Security.Cryptography;
using System.Text;

namespace Arena.Server.Auth;

/// <summary>
/// Refresh tokens: opaque random strings the launcher keeps to renew a session without the password
/// (<c>POST /api/auth/refresh</c>). Only their SHA-256 is stored (<c>auth_sessions.token_hash</c>); neither the token nor
/// its hash is ever logged. A token of 32 random bytes needs no slow hash — there is nothing to brute-force.
/// <para>
/// ASSUMPTION: the reference has no refresh model at all (TankiVerse AuthService.java compares the password on every
/// socket), so the 32 bytes of entropy and the <see cref="Prefix"/> are engineering choices. The prefix makes a leaked
/// token easy to find with a text search of logs or a repository.
/// </para>
/// </summary>
public static class RefreshTokens
{
    public const string Prefix = "arena_rt_";

    private const int EntropyBytes = 32;

    public static string Generate() => Prefix + Base64Url.EncodeToString(RandomNumberGenerator.GetBytes(EntropyBytes));

    /// <summary>Lower-case hex SHA-256 of the token's UTF-8 bytes: the only form that is ever stored.</summary>
    public static string Hash(string token) => Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(token)));
}
