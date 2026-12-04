using System.Xml.Linq;

namespace Arena.Server.Tests.Support;

/// <summary>
/// <c>server/maps</c> as it lies on disk — the very files the client reads and the server embeds
/// (<see cref="Arena.Server.Maps.MapRegistry"/>, docs/MAP_XML.md) — so a test can derive what the registry must say from the raw
/// XML instead of pinning numbers. Found by walking up from the test binary, like the other tests that read the source tree.
/// </summary>
internal static class MapXmlDisk
{
    /// <summary>The <c>server/maps</c> folder.</summary>
    public static string Root { get; } = FindRoot();

    /// <summary>Every map XML, path relative to <see cref="Root"/> with forward slashes (<c>Garadoki/map_garadoki.xml</c>), in ordinal path order.</summary>
    public static string[] MapFiles() => Relative("*.xml");

    /// <summary>Every picture beside a map (<c>.jpg</c>, <c>.png</c>), relative path with forward slashes, in ordinal path order.</summary>
    public static string[] Pictures() => [.. Relative("*.jpg").Concat(Relative("*.png")).Order(StringComparer.Ordinal)];

    /// <summary>The bytes of a file below <see cref="Root"/> (forward slashes).</summary>
    public static byte[] Bytes(string relativePath) => File.ReadAllBytes(Path.Combine(Root, relativePath));

    /// <summary>The text of a file below <see cref="Root"/> (forward slashes).</summary>
    public static string Text(string relativePath) => File.ReadAllText(Path.Combine(Root, relativePath));

    /// <summary>The parsed XML of a map file (its <see cref="Arena.Contracts.Maps.MapInfoDto.MapFile"/>).</summary>
    public static XDocument Document(string mapFile) => XDocument.Load(Path.Combine(Root, mapFile));

    /// <summary>A Tanki point's centimetres as Godot metres (x, z, −y) × 0.01, unrounded; <paramref name="tanki"/> has x, y and z children.</summary>
    public static (double X, double Y, double Z) Godot(XElement tanki)
    {
        double V(string name) => double.Parse((string)tanki.Element(name)!, System.Globalization.CultureInfo.InvariantCulture);
        return (V("x") * 0.01, V("z") * 0.01, -V("y") * 0.01);
    }

    private static string[] Relative(string pattern)
        => [.. Directory.EnumerateFiles(Root, pattern, SearchOption.AllDirectories)
            .Select(f => Path.GetRelativePath(Root, f).Replace('\\', '/'))
            .Order(StringComparer.Ordinal)];

    private static string FindRoot()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir is not null; dir = dir.Parent)
        {
            if (File.Exists(Path.Combine(dir.FullName, "Arena.sln")) && Directory.Exists(Path.Combine(dir.FullName, "maps")))
                return Path.Combine(dir.FullName, "maps");
        }

        throw new DirectoryNotFoundException("server/maps not found above " + AppContext.BaseDirectory);
    }
}
