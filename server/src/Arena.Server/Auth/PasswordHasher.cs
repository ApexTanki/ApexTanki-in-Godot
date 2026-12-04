using System.Globalization;
using System.Security.Cryptography;

namespace Arena.Server.Auth;

/// <summary>
/// PBKDF2-SHA256, 210 000 iterations, 16-byte salt, 32-byte hash.
/// Stored format: <c>pbkdf2$&lt;iterations&gt;$&lt;saltBase64&gt;$&lt;hashBase64&gt;</c>. Comparison is constant-time.
/// </summary>
public sealed class PasswordHasher
{
    public const string Prefix = "pbkdf2";
    public const int Iterations = 210_000;
    public const int SaltSize = 16;
    public const int HashSize = 32;

    public string Hash(string password)
    {
        ArgumentNullException.ThrowIfNull(password);
        var salt = RandomNumberGenerator.GetBytes(SaltSize);
        var hash = Rfc2898DeriveBytes.Pbkdf2(password, salt, Iterations, HashAlgorithmName.SHA256, HashSize);
        return string.Join('$',
            Prefix,
            Iterations.ToString(CultureInfo.InvariantCulture),
            Convert.ToBase64String(salt),
            Convert.ToBase64String(hash));
    }

    /// <summary>A hash of nothing in particular, made once: the thing an unknown username is checked against.</summary>
    private static readonly Lazy<string> DummyHash = new(() => new PasswordHasher().Hash("arena-unknown-user-dummy"));

    /// <summary>
    /// Spends the time of one <see cref="Verify"/> against a throw-away hash and says nothing. A login for a username that
    /// does not exist calls it, so it costs what a wrong password costs and the response time does not reveal which
    /// usernames exist.
    /// </summary>
    public void VerifyAgainstDummy(string password) => Verify(password, DummyHash.Value);

    /// <summary>Returns false for a wrong password or any malformed stored value; never throws.</summary>
    public bool Verify(string password, string? stored)
    {
        if (password is null || string.IsNullOrEmpty(stored))
        {
            return false;
        }

        var parts = stored.Split('$');
        if (parts.Length != 4 || !string.Equals(parts[0], Prefix, StringComparison.Ordinal))
        {
            return false;
        }

        if (!int.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out var iterations) || iterations <= 0)
        {
            return false;
        }

        byte[] salt;
        byte[] expected;
        try
        {
            salt = Convert.FromBase64String(parts[2]);
            expected = Convert.FromBase64String(parts[3]);
        }
        catch (FormatException)
        {
            return false;
        }

        if (salt.Length == 0 || expected.Length == 0)
        {
            return false;
        }

        var actual = Rfc2898DeriveBytes.Pbkdf2(password, salt, iterations, HashAlgorithmName.SHA256, expected.Length);
        return CryptographicOperations.FixedTimeEquals(actual, expected);
    }
}
