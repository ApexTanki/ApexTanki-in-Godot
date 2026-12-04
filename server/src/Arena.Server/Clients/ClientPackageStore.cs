using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Clients;
using Arena.Server.Options;

namespace Arena.Server.Clients;

/// <summary>
/// The update packages in <c>Client:PackageDirectory</c> (client/deploy/windows/publish_client.ps1 writes them):
/// <code>
/// &lt;dir&gt;/&lt;version&gt;/manifest.json      { "version", "arch"?, "files": [ { "path", "sha256", "size" } ],
///                                     "launcher"?: { "path", "sha256", "size" }, "signature"? }
/// &lt;dir&gt;/&lt;version&gt;/files/&lt;path&gt;       the bytes of each listed file (and of the launcher entry)
/// </code>
/// A manifest is used only when it passes <see cref="Validate"/>; one that does not is skipped with a warning, so a
/// half-copied package is never offered. The folder is read on every call — it holds a handful of small manifests and is
/// asked once per launcher start and once per downloaded file — so a package published while the server runs is offered
/// at once, with no cache to go stale.
/// <para>
/// Per-architecture roots (0.2.1, docs/PROTOCOL.md "Client version"): one root per <see cref="ClientArch"/> —
/// <c>x86_64</c> is <c>Client:PackageDirectory</c>, <c>x86_32</c> is <c>Client:PackageDirectoryX86_32</c>; an empty
/// setting means that architecture is offered nothing. The x86_32 root only offers manifests that carry
/// <c>"arch": "x86_32"</c>; the x86_64 root only manifests with no <c>arch</c> at all, so their canonical text stays the v1
/// text installed 0.2.0 launchers verify. A manifest in the wrong root is skipped like any other invalid one.
/// </para>
/// </summary>
public sealed class ClientPackageStore
{
    public const string ManifestFileName = "manifest.json";
    public const string FilesFolderName = "files";

    /// <summary>Written by the launcher into the install folder; a package must never overwrite it.</summary>
    public const string InstalledVersionFileName = "client_version.json";

    /// <summary>The temp twin the launcher writes <see cref="InstalledVersionFileName"/> through (temp file, then rename).</summary>
    public const string InstalledVersionTempFileName = InstalledVersionFileName + ".tmp";

    /// <summary>The launcher's own work folder inside the install folder (staging, backup, journal).</summary>
    public const string UpdateWorkFolderName = ".update";

    /// <summary>
    /// The longest <see cref="ClientManifestDto.Signature"/> accepted, in base64 characters. ASSUMPTION: 2048, room for an
    /// RSA signature of up to 12288 bits (the release pipeline's RSA-3072 one is 512 characters); the reference has no
    /// updater to take a limit from.
    /// </summary>
    public const int MaxSignatureLength = 2048;

    /// <summary>
    /// The names Windows maps to a device in any folder and with any extension (<c>nul.txt</c> is <c>NUL</c>), from
    /// Microsoft's "Naming Files, Paths, and Namespaces" (including the superscript-digit COM / LPT ports).
    /// </summary>
    private static readonly HashSet<string> WindowsDeviceNames = new(
        new[] { "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "COM¹", "COM²", "COM³", "LPT¹", "LPT²", "LPT³" }
            .Concat(Enumerable.Range(0, 10).SelectMany(digit => new[] { $"COM{digit}", $"LPT{digit}" })),
        StringComparer.OrdinalIgnoreCase);

    /// <summary>The root folder per architecture; "" when that architecture is offered nothing.</summary>
    private readonly IReadOnlyDictionary<string, string> _roots;
    private readonly ILogger<ClientPackageStore> _logger;

    public ClientPackageStore(ClientOptions options, ILogger<ClientPackageStore> logger)
    {
        _roots = new Dictionary<string, string>(StringComparer.Ordinal)
        {
            [ClientArch.X86_64] = ResolveRoot(options.PackageDirectory),
            [ClientArch.X86_32] = ResolveRoot(options.PackageDirectoryX86_32),
        };
        _logger = logger;
    }

    private static string ResolveRoot(string? configured)
        => string.IsNullOrWhiteSpace(configured) ? "" : Path.GetFullPath(configured.Trim());

    /// <summary>The root of <paramref name="arch"/>, or "" for an unknown or unconfigured architecture.</summary>
    private string RootOf(string arch) => _roots.TryGetValue(arch, out var root) ? root : "";

    /// <summary>The newest valid package of <paramref name="arch"/> (a <see cref="ClientArch"/> value), or null when there is none.</summary>
    public ClientManifestDto? Latest(string arch)
    {
        var root = RootOf(arch);
        if (root.Length == 0 || !Directory.Exists(root))
        {
            return null;
        }

        ClientManifestDto? latest = null;
        ClientVersionNumber latestVersion = default;
        foreach (var directory in Directory.EnumerateDirectories(root))
        {
            var name = Path.GetFileName(directory);
            if (!ClientVersion.TryParse(name, out var version))
            {
                continue;
            }

            var manifest = Load(arch, name);
            if (manifest is not null && (latest is null || ClientVersion.Compare(version, latestVersion) > 0))
            {
                latest = manifest;
                latestVersion = version;
            }
        }

        return latest;
    }

    /// <summary>The valid manifest of one version in the root of <paramref name="arch"/>, or null.</summary>
    public ClientManifestDto? Load(string arch, string version)
    {
        var root = RootOf(arch);
        if (root.Length == 0 || !ClientVersion.IsPackageVersion(version))
        {
            return null;
        }

        var path = Path.Combine(root, version, ManifestFileName);
        if (!File.Exists(path))
        {
            return null;
        }

        ClientManifestDto? manifest;
        try
        {
            manifest = JsonSerializer.Deserialize<ClientManifestDto>(File.ReadAllText(path), ArenaJson.Options);
        }
        catch (Exception ex) when (ex is JsonException or IOException or UnauthorizedAccessException)
        {
            _logger.LogWarning("Client package {Version} ({Arch}): manifest.json could not be read ({Error})", version, arch, ex.Message);
            return null;
        }

        var problem = Validate(manifest, version, arch);
        if (problem is not null)
        {
            _logger.LogWarning("Client package {Version} ({Arch}) is not offered: {Problem}", version, arch, problem);
            return null;
        }

        return manifest;
    }

    /// <summary>
    /// The file on disk behind <paramref name="relativePath"/> of <paramref name="version"/> in the root of
    /// <paramref name="arch"/>, or null unless the path is listed in that version's manifest and resolves inside its
    /// <c>files</c> folder.
    /// </summary>
    public string? ResolveFile(string arch, string version, string relativePath)
    {
        var manifest = Load(arch, version);
        if (manifest is null)
        {
            return null;
        }

        var normalised = relativePath.Replace('\\', '/');
        if (!manifest.Files.Any(file => string.Equals(file.Path, normalised, StringComparison.Ordinal))
            && !string.Equals(manifest.Launcher?.Path, normalised, StringComparison.Ordinal))
        {
            return null;
        }

        var filesRoot = Path.GetFullPath(Path.Combine(RootOf(arch), version, FilesFolderName)) + Path.DirectorySeparatorChar;
        var full = Path.GetFullPath(Path.Combine(filesRoot, normalised));
        if (!full.StartsWith(filesRoot, StringComparison.OrdinalIgnoreCase) || !File.Exists(full))
        {
            return null;
        }

        return full;
    }

    /// <summary>
    /// Why a manifest must not be offered from the root of <paramref name="arch"/>, or null when it is sound. The arch
    /// rule (0.2.1): an x86_32 root requires <c>"arch": "x86_32"</c>; the x86_64 root requires NO arch (an explicit
    /// <c>"x86_64"</c> is refused too — x64 manifests stay v1 by contract); any other value is refused everywhere.
    /// </summary>
    public static string? Validate(ClientManifestDto? manifest, string folderVersion, string arch = ClientArch.X86_64)
    {
        if (manifest is null)
        {
            return "empty manifest";
        }

        if (!ClientVersion.IsPackageVersion(manifest.Version))
        {
            return $"its version '{manifest.Version}' is not a package version (major.minor.patch[-pre|+build])";
        }

        if (!string.Equals(manifest.Version, folderVersion, StringComparison.Ordinal))
        {
            return $"its version '{manifest.Version}' is not its folder's";
        }

        var expectedArch = arch == ClientArch.X86_64 ? null : arch;
        if (!string.Equals(manifest.Arch, expectedArch, StringComparison.Ordinal))
        {
            return manifest.Arch is null
                ? $"it carries no arch, and this store is {arch}"
                : $"its arch '{manifest.Arch}' is not this store's ({arch})";
        }

        if (manifest.Files is null || manifest.Files.Count == 0)
        {
            return "it lists no files";
        }

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var file in manifest.Files)
        {
            var problem = ValidateFile(file);
            if (problem is not null)
            {
                return problem;
            }

            if (!seen.Add(file!.Path))
            {
                return $"'{file.Path}' is listed twice";
            }
        }

        // The launcher entry is fetched through the same files route and obeys the same rules; it may not share a path with
        // a game file, or one URL would stand for two different files.
        if (manifest.Launcher is not null)
        {
            var problem = ValidateFile(manifest.Launcher);
            if (problem is not null)
            {
                return "launcher entry: " + problem;
            }

            if (seen.Contains(manifest.Launcher.Path))
            {
                return $"the launcher entry's path '{manifest.Launcher.Path}' is also a file of the package";
            }
        }

        if (manifest.Signature is not null && !IsBase64Signature(manifest.Signature))
        {
            return $"its signature is not base64 of at most {MaxSignatureLength} characters";
        }

        return null;
    }

    /// <summary>Why one file entry must not be offered, or null: an unsafe path, no lower-case hex SHA-256, a negative size.</summary>
    private static string? ValidateFile(ClientFileDto? file)
    {
        if (file is null || !IsSafeRelativePath(file.Path))
        {
            return $"unsafe path '{file?.Path}'";
        }

        if (file.Sha256 is not { Length: 64 } || !file.Sha256.All(char.IsAsciiHexDigitLower))
        {
            return $"'{file.Path}' has no lower-case hex SHA-256";
        }

        return file.Size < 0 ? $"'{file.Path}' has a negative size" : null;
    }

    private static bool IsBase64Signature(string signature)
    {
        return signature.Length is > 0 and <= MaxSignatureLength
               && Convert.TryFromBase64String(signature, new byte[signature.Length], out _);
    }

    /// <summary>
    /// A relative path with forward slashes that cannot leave the install folder or touch what the launcher owns there:
    /// no rooted or drive path, no <c>..</c> or empty segment, not <c>client_version.json</c> (nor its <c>.tmp</c> twin),
    /// nothing under <c>.update/</c>. Windows aliases of those names are refused too: a segment that ends in <c>.</c> or a
    /// space (Windows drops them, so <c>client_version.json.</c> is <c>client_version.json</c>), an alternate data stream
    /// (<c>:</c>), an 8.3 short name (<c>CLIENT~1.JSO</c>), and a reserved device name with or without an extension
    /// (<c>CON</c>, <c>nul.txt</c>, <c>COM1</c> ...), compared case-insensitively. The launcher's
    /// <c>ClientUpdater.is_safe_package_path</c> applies the same rules — and, since only it knows where it runs, also
    /// refuses its own executable and pck.
    /// </summary>
    public static bool IsSafeRelativePath(string? path)
    {
        if (string.IsNullOrWhiteSpace(path) || path.Contains('\\') || path.Contains(':') || path.StartsWith('/'))
        {
            return false;
        }

        var segments = path.Split('/');
        foreach (var segment in segments)
        {
            if (segment.Length == 0 || segment == "." || segment == ".." || segment.EndsWith('.') || segment.EndsWith(' ')
                || IsShortNameAlias(segment) || IsWindowsDeviceName(segment))
            {
                return false;
            }
        }

        return !(segments.Length == 1 && (string.Equals(path, InstalledVersionFileName, StringComparison.OrdinalIgnoreCase)
                                          || string.Equals(path, InstalledVersionTempFileName, StringComparison.OrdinalIgnoreCase)))
               && !string.Equals(segments[0], UpdateWorkFolderName, StringComparison.OrdinalIgnoreCase);
    }

    private static bool IsWindowsDeviceName(string segment)
    {
        var dot = segment.IndexOf('.');
        var stem = (dot < 0 ? segment : segment[..dot]).TrimEnd(' ');
        return WindowsDeviceNames.Contains(stem);
    }

    /// <summary>An 8.3 short-name form such as <c>CLIENT~1.JSO</c>: a <c>~</c> followed by a digit.</summary>
    private static bool IsShortNameAlias(string segment)
    {
        var tilde = segment.IndexOf('~');
        while (tilde >= 0)
        {
            if (tilde + 1 < segment.Length && char.IsAsciiDigit(segment[tilde + 1]))
            {
                return true;
            }

            tilde = segment.IndexOf('~', tilde + 1);
        }

        return false;
    }
}
