using System.Text.Json;
using Arena.Server.Garage;
using Arena.Server.Persistence;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The release pack ships only the paint textures some paint is drawn with (<c>client/deploy/windows/packer/gamedata.json</c>,
/// <c>colormap_filter</c>; <c>paint_colormap_ids.json</c>). A paint the catalog can hand out whose id is missing from that list would
/// be drawn flat in a shipped build, so this holds the list to the catalog: every paint of it and the Holiday paint's occasion texture
/// are in the list, and the client's index has an entry for each.
/// </summary>
public sealed class PaintColormapIdsTests
{
    /// <summary>The Holiday paint is drawn with its occasion's colormap (client HolidayOccasion.OCCASIONS: Halloween).</summary>
    private const string HolidayOccasionColormapId = "holiday_halloween";

    [Fact]
    public void EveryPaintTheServerCanHandOut_HasItsColormapInThePacksList()
    {
        var packer = FindRepoFolder(Path.Combine("client", "deploy", "windows", "packer"));
        var index = FindRepoFolder(Path.Combine("client", "gamedata", "protlvk_data"));
        if (packer is null || index is null)
        {
            return; // the tests run away from the repository (a published copy): nothing to compare with
        }

        using var listDoc = JsonDocument.Parse(File.ReadAllText(Path.Combine(packer, "paint_colormap_ids.json")));
        var listed = listDoc.RootElement.GetProperty("ids").EnumerateArray().Select(e => e.GetString()!).ToHashSet(StringComparer.Ordinal);

        var needed = new HashSet<string>(StringComparer.Ordinal)
        {
            HolidayOccasionColormapId,
            GarageRepository.DefaultPaintId,
        };
        foreach (var item in GarageCatalog.DefaultItems.Where(i => i.Category == GarageCategories.Paint))
        {
            needed.Add(item.Id);
        }

        var missing = needed.Where(id => !listed.Contains(id)).OrderBy(id => id, StringComparer.Ordinal).ToArray();
        Assert.True(missing.Length == 0,
            "paint_colormap_ids.json (client/deploy/windows/packer) lacks: " + string.Join(", ", missing) + " - add them, or the release pack drops their textures");

        // The list names only colormaps the client's index has (the packer fails on an id it lacks; this says so before a release build).
        using var indexDoc = JsonDocument.Parse(File.ReadAllText(Path.Combine(index, "colormaps.json")));
        var known = indexDoc.RootElement.GetProperty("data").EnumerateArray().Select(e => e.GetProperty("id").GetString()!).ToHashSet(StringComparer.Ordinal);
        var unknown = listed.Where(id => !known.Contains(id)).OrderBy(id => id, StringComparer.Ordinal).ToArray();
        Assert.True(unknown.Length == 0, "paint_colormap_ids.json names ids the colormaps.json index has no entry for: " + string.Join(", ", unknown));
    }

    /// <summary>The first folder <paramref name="relative"/> found walking up from the test binaries, or null.</summary>
    private static string? FindRepoFolder(string relative)
    {
        for (var directory = new DirectoryInfo(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
        {
            var candidate = Path.Combine(directory.FullName, relative);
            if (Directory.Exists(candidate))
            {
                return candidate;
            }
        }

        return null;
    }
}
