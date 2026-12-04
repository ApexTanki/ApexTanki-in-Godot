using System.Globalization;
using System.Text.RegularExpressions;

namespace Arena.Server.Clients;

/// <summary>
/// A parsed game-client version: <see cref="Major"/>.<see cref="Minor"/>.<see cref="Patch"/> and the
/// <see cref="Channel"/> - the lower-case letters directly after the patch number ("b" in <c>1.0.0b</c>), "" for a stable
/// release.
/// </summary>
public readonly record struct ClientVersionNumber(int Major, int Minor, int Patch, string Channel = "");

/// <summary>
/// Game-client version numbers (docs/PROTOCOL.md "Client version"): <c>major.minor.patch</c> compared as three integers,
/// then the CHANNEL — the lower-case letters directly after the patch number (<c>1.0.0b</c>: "b" is the beta; "a" alpha,
/// "rc" release candidate). A version without a channel is the stable release and is newer than every channel of the same
/// numbers (<c>1.0.0b</c> &lt; <c>1.0.0</c>, as in semantic versioning); two channels compare as plain ordinal strings
/// ("a" &lt; "b" &lt; "rc"); a higher <c>major.minor.patch</c> always wins (<c>0.2.4</c> &lt; <c>1.0.0b</c> &lt;
/// <c>1.0.1b</c>). A channel is accepted only after a full three-part version and is at most
/// <see cref="MaxChannelLength"/> letters. After all that a pre-release (<c>-beta</c>) or build (<c>+abc</c>) suffix is
/// ignored and a missing part counts as 0, so <c>0.2.0-beta</c> equals <c>0.2.0</c> and <c>1.2</c> equals <c>1.2.0</c>.
/// The launcher's <c>autoload/client_install.gd</c> compares by exactly the same rules.
/// </summary>
public static partial class ClientVersion
{
    /// <summary>
    /// The longest version a package may carry. ASSUMPTION: 64 characters, far more than any real version needs; the
    /// reference has no updater to take a limit from.
    /// </summary>
    public const int MaxPackageVersionLength = 64;

    /// <summary>The longest channel ("b", "rc", "beta"…). ASSUMPTION: 8 letters; the launcher's <c>MAX_CHANNEL_LENGTH</c>.</summary>
    public const int MaxChannelLength = 8;

    public static bool TryParse(string? text, out ClientVersionNumber version)
    {
        version = default;
        if (string.IsNullOrWhiteSpace(text))
        {
            return false;
        }

        var core = text.Trim();
        var suffix = core.IndexOfAny(['-', '+']);
        if (suffix >= 0)
        {
            core = core[..suffix];
        }

        // The channel: the lower-case ASCII letters at the very end of the version text.
        var channelStart = core.Length;
        while (channelStart > 0 && char.IsAsciiLetterLower(core[channelStart - 1]))
        {
            channelStart--;
        }

        var channel = core[channelStart..];
        core = core[..channelStart];
        var parts = core.Split('.');
        if (parts.Length is < 1 or > 3
            || (channel.Length > 0 && (channel.Length > MaxChannelLength || parts.Length != 3)))
        {
            return false;
        }

        var numbers = new int[3];
        for (var i = 0; i < parts.Length; i++)
        {
            if (parts[i].Length == 0
                || !parts[i].All(char.IsAsciiDigit)
                || !int.TryParse(parts[i], NumberStyles.None, CultureInfo.InvariantCulture, out numbers[i]))
            {
                return false;
            }
        }

        version = new ClientVersionNumber(numbers[0], numbers[1], numbers[2], channel);
        return true;
    }

    public static bool IsValid(string? text) => TryParse(text, out _);

    /// <summary>
    /// True for a version that may name an update package — and so a folder, here under <c>Client:PackageDirectory</c>
    /// and in the launcher's install folder: exactly <c>major.minor.patch</c>, an optional channel of up to
    /// <see cref="MaxChannelLength"/> lower-case letters (<c>1.0.0b</c>) and an optional <c>-pre</c> / <c>+build</c>
    /// suffix of ASCII letters, digits and dots, no <c>..</c>, at most <see cref="MaxPackageVersionLength"/> characters,
    /// untrimmed, and numbers that fit an int. Stricter than <see cref="TryParse"/>, which also reads what a client reports
    /// and what an operator configures. The launcher (<c>ClientInstall.is_package_version</c>) and
    /// <c>tools/publish_client.ps1</c> apply the same rule, so no <c>/</c>, <c>\</c>, <c>:</c> or <c>..</c> in a version can
    /// ever become part of a path.
    /// </summary>
    public static bool IsPackageVersion(string? text)
        => text is { Length: > 0 and <= MaxPackageVersionLength }
           && PackageVersionPattern().IsMatch(text)
           && !text.Contains("..", StringComparison.Ordinal)
           && TryParse(text, out _);

    /// <summary>
    /// Negative, zero or positive as <paramref name="a"/> is older than, equal to or newer than <paramref name="b"/>: the
    /// three numbers first, then the channel (none — the stable release — is newer than any channel; two channels compare
    /// ordinally).
    /// </summary>
    public static int Compare(ClientVersionNumber a, ClientVersionNumber b)
    {
        var major = a.Major.CompareTo(b.Major);
        if (major != 0)
        {
            return major;
        }

        var minor = a.Minor.CompareTo(b.Minor);
        if (minor != 0)
        {
            return minor;
        }

        var patch = a.Patch.CompareTo(b.Patch);
        if (patch != 0)
        {
            return patch;
        }

        var left = a.Channel ?? "";
        var right = b.Channel ?? "";
        if (left.Length == 0 || right.Length == 0)
        {
            return right.Length.CompareTo(left.Length);
        }

        return Math.Sign(string.CompareOrdinal(left, right));
    }

    /// <summary>
    /// True when a client that reported <paramref name="reported"/> may play against <paramref name="minimum"/>: always
    /// when no minimum is set; otherwise only when the report parses and is not older. A client that reports nothing is
    /// older than any minimum.
    /// </summary>
    public static bool IsCompatible(string? reported, string? minimum)
    {
        if (string.IsNullOrWhiteSpace(minimum))
        {
            return true;
        }

        return TryParse(minimum, out var required)
               && TryParse(reported, out var actual)
               && Compare(actual, required) >= 0;
    }

    // \z, not $: in .NET "$" also matches before a final "\n", which would let "0.2.0\n" through.
    [GeneratedRegex(@"^[0-9]+\.[0-9]+\.[0-9]+[a-z]{0,8}([-+][0-9A-Za-z.]+)?\z", RegexOptions.CultureInvariant)]
    private static partial Regex PackageVersionPattern();
}
