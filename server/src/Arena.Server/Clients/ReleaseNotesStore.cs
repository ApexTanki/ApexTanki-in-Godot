using System.Text.Json;
using System.Text.RegularExpressions;
using Arena.Contracts;
using Arena.Contracts.Clients;
using Arena.Server.Options;

namespace Arena.Server.Clients;

/// <summary>
/// The release notes <c>GET /api/client/notes</c> serves (0.2.1, docs/PROTOCOL.md "Client version"): the file
/// <c>Client:ReleaseNotesFile</c>, by default <see cref="DefaultFileName"/> in <c>Client:PackageDirectory</c> (where
/// client/deploy/windows/install_client_package.sh installs <c>client/deploy/release_notes.json</c> with every published package). The
/// file is re-read whenever its length or last-write time differs from the last read — the design's "read per request"
/// without re-parsing an unchanged file — and served only when it passes <see cref="Validate"/>; a missing, unreadable
/// or invalid file is null (the endpoint answers <c>404 release_notes_unavailable</c>) and is warned about once per
/// distinct problem, so a request storm does not spam the log. The launcher (<c>client/launcher/scenes/home/release_notes.gd</c>)
/// applies the same rules. The reference has no release notes: format and caps are the project's own (ASSUMPTIONS N1, N2).
/// </summary>
public sealed partial class ReleaseNotesStore
{
    /// <summary>The <c>format</c> tag of the file (ASSUMPTION N1: an object root with a tag, like the manifest).</summary>
    public const string Format = "railarena-release-notes-v1";

    /// <summary>The file name next to the packages when <c>Client:ReleaseNotesFile</c> is empty.</summary>
    public const string DefaultFileName = "release_notes.json";

    /// <summary>The largest file read: 256 KiB (ASSUMPTION N2; 200 versions of a few lines are a few tens of KiB).</summary>
    public const int MaxFileBytes = 256 * 1024;

    /// <summary>At most this many versions (ASSUMPTION N2).</summary>
    public const int MaxVersions = 200;

    /// <summary>At most this many characters per <c>en</c> / <c>ru</c> / <c>ka</c> text (ASSUMPTION N2).</summary>
    public const int MaxItemLength = 300;

    private readonly string _path;
    private readonly ILogger<ReleaseNotesStore> _logger;
    private readonly object _gate = new();

    /// <summary>The (length, last write) the cached answer was read at; null before the first read.</summary>
    private (long Length, DateTime LastWriteUtc)? _readAt;
    private ReleaseNotesDto? _cached;
    private string? _lastProblem;

    public ReleaseNotesStore(ClientOptions options, ILogger<ReleaseNotesStore> logger)
    {
        _path = ResolvePath(options);
        _logger = logger;
    }

    /// <summary>The file read, or "" when neither <c>Client:ReleaseNotesFile</c> nor <c>Client:PackageDirectory</c> is set.</summary>
    public string Path => _path;

    /// <summary><c>Client:ReleaseNotesFile</c> when set, else <c>&lt;PackageDirectory&gt;/release_notes.json</c>, else "".</summary>
    public static string ResolvePath(ClientOptions options)
    {
        if (!string.IsNullOrWhiteSpace(options.ReleaseNotesFile))
        {
            return System.IO.Path.GetFullPath(options.ReleaseNotesFile.Trim());
        }

        return string.IsNullOrWhiteSpace(options.PackageDirectory)
            ? ""
            : System.IO.Path.GetFullPath(System.IO.Path.Combine(options.PackageDirectory.Trim(), DefaultFileName));
    }

    /// <summary>The validated notes, or null when there is no valid file right now.</summary>
    public ReleaseNotesDto? Latest()
    {
        if (_path.Length == 0)
        {
            return null;
        }

        lock (_gate)
        {
            var info = new FileInfo(_path);
            if (!info.Exists)
            {
                return Remember(null, null, "the file does not exist");
            }

            var stamp = (info.Length, info.LastWriteTimeUtc);
            if (_readAt == stamp)
            {
                return _cached;
            }

            if (info.Length > MaxFileBytes)
            {
                return Remember(stamp, null, $"the file is {info.Length} bytes, more than {MaxFileBytes}");
            }

            ReleaseNotesDto? notes;
            try
            {
                notes = JsonSerializer.Deserialize<ReleaseNotesDto>(File.ReadAllBytes(_path), ArenaJson.Options);
            }
            catch (Exception ex) when (ex is JsonException or IOException or UnauthorizedAccessException)
            {
                return Remember(stamp, null, "it could not be read: " + ex.Message);
            }

            var problem = Validate(notes);
            return problem is null ? Remember(stamp, notes, null) : Remember(stamp, null, problem);
        }
    }

    /// <summary>Stores the answer for this stamp and warns once per distinct problem. Caller holds <see cref="_gate"/>.</summary>
    private ReleaseNotesDto? Remember((long, DateTime)? stamp, ReleaseNotesDto? notes, string? problem)
    {
        _readAt = stamp;
        _cached = notes;
        if (problem is null)
        {
            if (_lastProblem is not null)
            {
                _logger.LogInformation("Release notes {Path} are served again ({Count} version(s))", _path, notes!.Versions!.Count);
            }

            _lastProblem = null;
        }
        else if (!string.Equals(problem, _lastProblem, StringComparison.Ordinal))
        {
            _logger.LogWarning("Release notes {Path} are not served: {Problem}", _path, problem);
            _lastProblem = problem;
        }

        return notes;
    }

    /// <summary>
    /// Why <paramref name="notes"/> must not be served, or null when they are sound: the <see cref="Format"/> tag; 0..
    /// <see cref="MaxVersions"/> versions (an empty list is the cleared history and is sound; a missing one is not), each a
    /// strict package version (<see cref="ClientVersion.IsPackageVersion"/>) that
    /// appears once, with a <c>YYYY-MM-DD</c> date and at least one item across its <c>added</c> / <c>changed</c> /
    /// <c>fixed</c> sections; every item with a non-blank <c>en</c> of at most <see cref="MaxItemLength"/> characters and
    /// optional <c>ru</c> / <c>ka</c> of the same length. Unknown sections cannot arrive (the DTO has only the three);
    /// unknown fields are dropped by the DTO. The order is kept as stored.
    /// </summary>
    public static string? Validate(ReleaseNotesDto? notes)
    {
        if (notes is null)
        {
            return "empty notes";
        }

        if (!string.Equals(notes.Format, Format, StringComparison.Ordinal))
        {
            return $"its format is '{notes.Format}', not '{Format}'";
        }

        // No "versions" list at all is a broken file; an EMPTY list is the cleared history (the 1.0.0b release ships one) and
        // is served as it is, so the launcher shows "No update notes yet." and forgets any older list it had cached.
        if (notes.Versions is null)
        {
            return "it has no 'versions' list";
        }

        if (notes.Versions.Count > MaxVersions)
        {
            return $"it lists {notes.Versions.Count} versions, more than {MaxVersions}";
        }

        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var version in notes.Versions)
        {
            if (version is null || !ClientVersion.IsPackageVersion(version.Version))
            {
                return $"version '{version?.Version}' is not a package version (major.minor.patch[channel][-pre|+build])";
            }

            if (!seen.Add(version.Version!))
            {
                return $"version '{version.Version}' is listed twice";
            }

            if (version.Date is null || !DatePattern().IsMatch(version.Date))
            {
                return $"version '{version.Version}' has no YYYY-MM-DD date ('{version.Date}')";
            }

            if (version.Sections is null)
            {
                return $"version '{version.Version}' has no sections";
            }

            var items = 0;
            foreach (var (section, list) in new[]
            {
                ("added", version.Sections.Added), ("changed", version.Sections.Changed), ("fixed", version.Sections.Fixed),
            })
            {
                if (list is null)
                {
                    continue;
                }

                foreach (var item in list)
                {
                    var problem = ValidateItem(item);
                    if (problem is not null)
                    {
                        return $"version '{version.Version}', section '{section}': {problem}";
                    }

                    items++;
                }
            }

            if (items == 0)
            {
                return $"version '{version.Version}' has no items";
            }
        }

        return null;
    }

    private static string? ValidateItem(ReleaseNoteItemDto? item)
    {
        if (item is null || string.IsNullOrWhiteSpace(item.En))
        {
            return "an item has no 'en' text";
        }

        if (item.En.Length > MaxItemLength)
        {
            return $"an 'en' text is longer than {MaxItemLength} characters";
        }

        if (item.Ru is { Length: > MaxItemLength })
        {
            return $"a 'ru' text is longer than {MaxItemLength} characters";
        }

        if (item.Ka is { Length: > MaxItemLength })
        {
            return $"a 'ka' text is longer than {MaxItemLength} characters";
        }

        return null;
    }

    [GeneratedRegex(@"^\d{4}-\d{2}-\d{2}$")]
    private static partial Regex DatePattern();
}
