namespace Arena.Contracts.Clients;

/// <summary>
/// GET /api/client/notes (0.2.1, docs/PROTOCOL.md "Client version"): the release notes the launcher's "Update history"
/// panel shows, read from <c>client/deploy/release_notes.json</c> as the release pipeline publishes it. <see cref="Format"/> is
/// the tag <c>railarena-release-notes-v1</c> (ASSUMPTION N1: an object root with a format tag, like the manifest);
/// <see cref="Versions"/> is newest first, as stored — the launcher re-sorts defensively. Serialising the validated DTO
/// drops unknown fields and fixes the wire shape (camelCase <c>en</c> / <c>ru</c> / <c>ka</c>, <c>added</c> / <c>changed</c>
/// / <c>fixed</c>); the validation rules are <c>Arena.Server.Clients.ReleaseNotesStore.Validate</c>. The reference has no
/// release notes: every rule here is the project's own.
/// </summary>
public sealed record ReleaseNotesDto(string? Format, IReadOnlyList<ReleaseNoteVersionDto>? Versions);

/// <summary>One released version: a strict package version, its day as <c>YYYY-MM-DD</c>, and its sections.</summary>
public sealed record ReleaseNoteVersionDto(string? Version, string? Date, ReleaseNoteSectionsDto? Sections);

/// <summary>The three sections a version may have; each null (absent) or a non-empty list. At least one item per version.</summary>
public sealed record ReleaseNoteSectionsDto(
    IReadOnlyList<ReleaseNoteItemDto>? Added,
    IReadOnlyList<ReleaseNoteItemDto>? Changed,
    IReadOnlyList<ReleaseNoteItemDto>? Fixed);

/// <summary>One line: <c>en</c> required (non-empty, at most 300 characters), <c>ru</c> and <c>ka</c> optional (at most 300).</summary>
public sealed record ReleaseNoteItemDto(string? En, string? Ru, string? Ka);
