using System.Net;
using System.Text;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Clients;
using Arena.Contracts.Realtime;
using Arena.Server.Clients;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// <c>GET /api/client/notes</c> (0.2.1, docs/PROTOCOL.md "Client version"): the launcher's "Update history" reads the
/// validated <c>release_notes.json</c> (<c>railarena-release-notes-v1</c>) from <c>Client:ReleaseNotesFile</c>, by default
/// <c>&lt;PackageDirectory&gt;/release_notes.json</c>; without a valid file the answer is <c>404 release_notes_unavailable</c>.
/// </summary>
public sealed class ReleaseNotesTests : IDisposable
{
    private readonly string _folder = Path.Combine(Path.GetTempPath(), $"arena-notes-{Guid.NewGuid():N}");

    public ReleaseNotesTests()
    {
        Directory.CreateDirectory(_folder);
    }

    public void Dispose()
    {
        try
        {
            Directory.Delete(_folder, recursive: true);
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
    }

    private const string ValidNotes = """
        {
          "format": "railarena-release-notes-v1",
          "versions": [
            { "version": "0.2.1", "date": "2026-09-26",
              "sections": { "added": [ { "en": "FPS and ping indicators", "ru": "Индикаторы FPS и пинга", "ka": "FPS და პინგი" } ],
                            "fixed": [ { "en": "Mouse control could not be enabled" } ] },
              "extra": "dropped" },
            { "version": "0.2.0", "date": "2026-09-25",
              "sections": { "changed": [ { "en": "The game has a new name", "ru": "У игры новое название" } ] } }
          ],
          "unknown": 5
        }
        """;

    [Fact]
    public async Task Notes_WithoutAFile_Are404()
    {
        await using var host = new ArenaWebApplicationFactory();
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientNotesPath);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ReleaseNotesUnavailable);
    }

    [Fact]
    public async Task Notes_AreServedFromThePackageDirectoryByDefault_DroppingUnknownFieldsAndKeepingTheOrder()
    {
        File.WriteAllText(Path.Combine(_folder, ReleaseNotesStore.DefaultFileName), ValidNotes, new UTF8Encoding(false));
        await using var host = new ArenaWebApplicationFactory { ClientPackageDirectory = _folder };
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientNotesPath);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        var root = document.RootElement;
        Assert.Equal("railarena-release-notes-v1", root.GetProperty("format").GetString());
        Assert.False(root.TryGetProperty("unknown", out _));
        var versions = root.GetProperty("versions").EnumerateArray().ToArray();
        Assert.Equal(new[] { "0.2.1", "0.2.0" }, versions.Select(v => v.GetProperty("version").GetString()).ToArray());
        Assert.False(versions[0].TryGetProperty("extra", out _));
        Assert.Equal("2026-09-26", versions[0].GetProperty("date").GetString());
        var sections = versions[0].GetProperty("sections");
        Assert.False(sections.TryGetProperty("changed", out _));
        var added = sections.GetProperty("added")[0];
        Assert.Equal(("FPS and ping indicators", "Индикаторы FPS и пинга", "FPS და პინგი"),
            (added.GetProperty("en").GetString(), added.GetProperty("ru").GetString(), added.GetProperty("ka").GetString()));
        var fixedItem = sections.GetProperty("fixed")[0];
        Assert.Equal("Mouse control could not be enabled", fixedItem.GetProperty("en").GetString());
        Assert.False(fixedItem.TryGetProperty("ru", out _));
        Assert.False(fixedItem.TryGetProperty("ka", out _));

        // The typed DTO reads it back too (what the launcher's parser mirrors).
        var dto = JsonSerializer.Deserialize<ReleaseNotesDto>(root.GetRawText(), ArenaJson.Options);
        Assert.Equal(2, dto!.Versions.Count);
        Assert.Null(dto.Versions[1].Sections.Added);
    }

    [Fact]
    public async Task Notes_AreServedFromAnExplicitFile_AndARewriteIsPickedUp()
    {
        var file = Path.Combine(_folder, "notes-elsewhere.json");
        File.WriteAllText(file, ValidNotes, new UTF8Encoding(false));
        await using var host = new ArenaWebApplicationFactory { ClientReleaseNotesFile = file };
        using var client = host.CreateClient();

        using (var first = await client.GetAsync(TestApi.ClientNotesPath))
        {
            Assert.Equal(HttpStatusCode.OK, first.StatusCode);
            Assert.Contains("\"0.2.1\"", await first.Content.ReadAsStringAsync());
        }

        // A newer file (a later publish): a different length and write time, so the cache re-reads it.
        var rewritten = ValidNotes.Replace("\"0.2.1\"", "\"0.2.2\"").Replace("FPS and ping indicators", "FPS and ping indicators in the HUD");
        File.WriteAllText(file, rewritten, new UTF8Encoding(false));
        File.SetLastWriteTimeUtc(file, File.GetLastWriteTimeUtc(file).AddSeconds(5));
        using (var second = await client.GetAsync(TestApi.ClientNotesPath))
        {
            Assert.Equal(HttpStatusCode.OK, second.StatusCode);
            var text = await second.Content.ReadAsStringAsync();
            Assert.Contains("\"0.2.2\"", text);
            Assert.DoesNotContain("\"0.2.1\"", text);
        }

        // A file that goes bad is no longer served.
        File.WriteAllText(file, "not json", new UTF8Encoding(false));
        File.SetLastWriteTimeUtc(file, File.GetLastWriteTimeUtc(file).AddSeconds(5));
        using var third = await client.GetAsync(TestApi.ClientNotesPath);
        await TestApi.AssertErrorAsync(third, HttpStatusCode.NotFound, ErrorCodes.ReleaseNotesUnavailable);
    }

    public static IEnumerable<object[]> InvalidShapes()
    {
        yield return ["not json"];
        yield return ["[]"];
        yield return ["""{ "format": "something-else", "versions": [ { "version": "0.2.1", "date": "2026-09-26", "sections": { "added": [ { "en": "x" } ] } } ] }"""];
        // no "versions" list at all (an EMPTY list is the cleared history and is valid: Notes_TheClearedHistory...)
        yield return ["""{ "format": "railarena-release-notes-v1" }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": null }"""];
        yield return ["""{ "format": "something-else", "versions": [] }"""];
        // a bad version
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2", "date": "2026-09-26", "sections": { "added": [ { "en": "x" } ] } } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "1.0.0B", "date": "2026-09-26", "sections": { "added": [ { "en": "x" } ] } } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "1.0.0b1", "date": "2026-09-26", "sections": { "added": [ { "en": "x" } ] } } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1-x/../y", "date": "2026-09-26", "sections": { "added": [ { "en": "x" } ] } } ] }"""];
        // a bad date
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "26.09.2026", "sections": { "added": [ { "en": "x" } ] } } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "sections": { "added": [ { "en": "x" } ] } } ] }"""];
        // no items / no sections / an unknown section
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "2026-09-26", "sections": { "added": [] } } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "2026-09-26" } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "2026-09-26", "sections": { "removed": [ { "en": "x" } ] } } ] }"""];
        // a missing / empty / too long en, a too long ru
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "2026-09-26", "sections": { "added": [ { "ru": "x" } ] } } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "2026-09-26", "sections": { "added": [ { "en": "  " } ] } } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "2026-09-26", "sections": { "added": [ { "en": """ + "\"" + new string('a', 301) + "\"" + """ } ] } } ] }"""];
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "2026-09-26", "sections": { "added": [ { "en": "x", "ru": """ + "\"" + new string('б', 301) + "\"" + """ } ] } } ] }"""];
        // a duplicate version
        yield return ["""{ "format": "railarena-release-notes-v1", "versions": [ { "version": "0.2.1", "date": "2026-09-26", "sections": { "added": [ { "en": "x" } ] } }, { "version": "0.2.1", "date": "2026-09-25", "sections": { "fixed": [ { "en": "y" } ] } } ] }"""];
    }

    [Theory]
    [MemberData(nameof(InvalidShapes))]
    public async Task Notes_EveryInvalidShape_Is404(string text)
    {
        var file = Path.Combine(_folder, "invalid.json");
        File.WriteAllText(file, text, new UTF8Encoding(false));
        await using var host = new ArenaWebApplicationFactory { ClientReleaseNotesFile = file };
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientNotesPath);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ReleaseNotesUnavailable);
    }

    /// <summary>
    /// The 1.0.0b release clears the update history: <c>"versions": []</c> is a valid file and is served as it is, so the
    /// launcher shows "No update notes yet." (and forgets any older list it cached) instead of getting a 404 it would answer
    /// with that cached list.
    /// </summary>
    [Fact]
    public async Task Notes_TheClearedHistory_IsServedAsAnEmptyList()
    {
        var file = Path.Combine(_folder, "cleared.json");
        File.WriteAllText(file, """{ "format": "railarena-release-notes-v1", "versions": [] }""", new UTF8Encoding(false));
        await using var host = new ArenaWebApplicationFactory { ClientReleaseNotesFile = file };
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientNotesPath);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.Equal("railarena-release-notes-v1", document.RootElement.GetProperty("format").GetString());
        Assert.Equal(JsonValueKind.Array, document.RootElement.GetProperty("versions").ValueKind);
        Assert.Equal(0, document.RootElement.GetProperty("versions").GetArrayLength());
    }

    [Fact]
    public async Task Notes_AVersionWithAChannel_IsServed_AndTheChannelOrdersTheHistory()
    {
        var file = Path.Combine(_folder, "beta.json");
        File.WriteAllText(file, """
            { "format": "railarena-release-notes-v1",
              "versions": [
                { "version": "1.0.1b", "date": "2026-10-10", "sections": { "added": [ { "en": "y" } ] } },
                { "version": "1.0.0b", "date": "2026-10-05", "sections": { "added": [ { "en": "x" } ] } } ] }
            """, new UTF8Encoding(false));
        await using var host = new ArenaWebApplicationFactory { ClientReleaseNotesFile = file };
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientNotesPath);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
        Assert.Equal(new[] { "1.0.1b", "1.0.0b" },
            document.RootElement.GetProperty("versions").EnumerateArray().Select(v => v.GetProperty("version").GetString()).ToArray());
    }

    [Fact]
    public async Task Notes_AFileOver256KiB_Is404()
    {
        var file = Path.Combine(_folder, "huge.json");
        var padding = new string(' ', ReleaseNotesStore.MaxFileBytes);
        File.WriteAllText(file, ValidNotes + padding, new UTF8Encoding(false));
        await using var host = new ArenaWebApplicationFactory { ClientReleaseNotesFile = file };
        using var client = host.CreateClient();

        using var response = await client.GetAsync(TestApi.ClientNotesPath);

        await TestApi.AssertErrorAsync(response, HttpStatusCode.NotFound, ErrorCodes.ReleaseNotesUnavailable);
    }

    [Fact]
    public void Validate_NamesTheRules()
    {
        var item = new ReleaseNoteItemDto("x", null, null);
        var sections = new ReleaseNoteSectionsDto([item], null, null);
        var good = new ReleaseNotesDto(ReleaseNotesStore.Format, [new ReleaseNoteVersionDto("0.2.1", "2026-09-26", sections)]);

        Assert.Null(ReleaseNotesStore.Validate(good));
        Assert.NotNull(ReleaseNotesStore.Validate(null));
        Assert.NotNull(ReleaseNotesStore.Validate(good with { Format = "x" }));
        Assert.Null(ReleaseNotesStore.Validate(good with { Versions = [] }));        // the cleared history is sound
        Assert.NotNull(ReleaseNotesStore.Validate(good with { Versions = null }));   // a missing list is not
        Assert.NotNull(ReleaseNotesStore.Validate(good with
        {
            Versions = Enumerable.Range(0, ReleaseNotesStore.MaxVersions + 1)
                .Select(i => new ReleaseNoteVersionDto($"0.{i}.0", "2026-09-26", sections)).ToList(),
        }));
        Assert.NotNull(ReleaseNotesStore.Validate(good with { Versions = [new ReleaseNoteVersionDto("0.2.1", "2026-9-26", sections)] }));
        Assert.NotNull(ReleaseNotesStore.Validate(good with
        {
            Versions = [new ReleaseNoteVersionDto("0.2.1", "2026-09-26", new ReleaseNoteSectionsDto(null, null, null))],
        }));
        Assert.NotNull(ReleaseNotesStore.Validate(good with
        {
            Versions = [new ReleaseNoteVersionDto("0.2.1", "2026-09-26", new ReleaseNoteSectionsDto([new ReleaseNoteItemDto("", null, null)], null, null))],
        }));
        Assert.NotNull(ReleaseNotesStore.Validate(good with
        {
            Versions = [new ReleaseNoteVersionDto("0.2.1", "2026-09-26", new ReleaseNoteSectionsDto([new ReleaseNoteItemDto("x", null, new string('ა', 301))], null, null))],
        }));
    }

    /// <summary>
    /// The file the release script publishes (client/deploy/release_notes.json) must pass the server's own rules. The publish script
    /// checks the format tag, the BOM and the version, but not the 300-character limit of an item: the 0.2.3 publish put an
    /// item of 336 characters on the VDS and <c>/api/client/notes</c> answered 404 for every version until it was shortened.
    /// </summary>
    [Fact]
    public void TheShippedReleaseNotesFile_PassesTheServersRules()
    {
        string? path = null;
        for (var folder = new DirectoryInfo(AppContext.BaseDirectory); folder is not null; folder = folder.Parent)
        {
            var candidate = Path.Combine(folder.FullName, "client", "deploy", "release_notes.json");
            if (File.Exists(candidate))
            {
                path = candidate;
                break;
            }
        }

        if (path is null)
        {
            return; // a checkout without client/deploy has nothing to check
        }

        var notes = JsonSerializer.Deserialize<ReleaseNotesDto>(File.ReadAllBytes(path), ArenaJson.Options);
        Assert.Null(ReleaseNotesStore.Validate(notes));
    }
}
