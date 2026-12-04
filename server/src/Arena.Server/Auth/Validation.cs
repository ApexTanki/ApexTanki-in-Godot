using System.Text.RegularExpressions;

namespace Arena.Server.Auth;

/// <summary>Credential rules shared with the client (PROTOCOL.md → Validation).</summary>
public static partial class Validation
{
    public const int PasswordMinLength = 8;
    public const int PasswordMaxLength = 64;

    // \z, not $: in .NET `$` also matches before a final line feed, so "admin\n" would pass, and the case-insensitive
    // unique index on players.username treats it as a different name from "admin" (a look-alike account).
    [GeneratedRegex("^[A-Za-z0-9_]{3,20}\\z", RegexOptions.CultureInvariant)]
    private static partial Regex UsernameRegex();

    public static bool IsValidUsername(string? username)
        => username is not null && UsernameRegex().IsMatch(username);

    public static bool IsValidPassword(string? password)
        => password is not null && password.Length >= PasswordMinLength && password.Length <= PasswordMaxLength;
}
