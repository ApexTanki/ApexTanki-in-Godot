using Arena.Contracts.Clients;
using Arena.Contracts.Realtime;
using Arena.Server.Http;
using Arena.Server.Options;
using Microsoft.AspNetCore.Mvc;

namespace Arena.Server.Clients;

/// <summary>
/// GET /api/client/version, /api/client/manifest, /api/client/files/{version}/{path} and /api/client/notes
/// (docs/PROTOCOL.md "Client version"), all anonymous: the launcher asks before anyone signs in, and the packages hold
/// nothing secret. Whether the installed client must be updated depends on <c>Client:MinimumVersion</c> and on the newest
/// package offered here, never on the server's own build, so a server-only update never shows the launcher's Update
/// button. A launcher from 0.2.0 on also applies a package newer than its install when the minimum does not ask for one;
/// a 0.1.0 launcher updates only below the minimum (docs/PROTOCOL.md "Client version").
/// <para>
/// Architecture (0.2.1): the three package routes take <c>?arch=x86_64|x86_32</c> (<see cref="ClientArch"/>). No query
/// means <c>x86_64</c> — the 0.2.0 launchers send none and must keep getting the x64 package — and an unknown value is
/// <c>400 validation_failed</c>. Each arch has its own root (<see cref="ClientPackageStore"/>); an unconfigured x86_32
/// root answers <c>packageAvailable: false</c> with no <c>latestVersion</c>, so an x86_32 launcher says UP_TO_DATE and
/// never receives x64 files.
/// </para>
/// <para>
/// <c>/notes</c> (0.2.1) serves the validated release notes (<see cref="ReleaseNotesStore"/>) for the launcher's "Update
/// history"; without a valid file it is <c>404 release_notes_unavailable</c>. It is arch-independent.
/// </para>
/// </summary>
public static class ClientEndpoints
{
    /// <summary>The message of the <c>400 validation_failed</c> an unknown <c>arch</c> gets.</summary>
    public const string ArchMessage = "arch must be x86_64 or x86_32";

    public static IEndpointRouteBuilder MapClientEndpoints(this IEndpointRouteBuilder app)
    {
        var group = app.MapGroup("/api/client").AllowAnonymous();
        group.MapGet("/version", GetVersion);
        group.MapGet("/manifest", GetManifest);
        group.MapGet("/files/{version}/{**path}", GetFile);
        group.MapGet("/notes", GetNotes);
        return app;
    }

    private static IResult GetVersion(ClientOptions options, ClientPackageStore packages, [FromQuery] string? arch)
    {
        if (ClientArch.Normalize(arch) is not { } known)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed, ArchMessage);
        }

        var latest = packages.Latest(known);
        return ApiResults.Ok(new ClientVersionDto(options.MinimumVersion.Trim(), latest?.Version, latest is not null));
    }

    private static IResult GetManifest(ClientPackageStore packages, [FromQuery] string? arch)
    {
        if (ClientArch.Normalize(arch) is not { } known)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed, ArchMessage);
        }

        var latest = packages.Latest(known);
        return latest is null
            ? ApiResults.Error(StatusCodes.Status404NotFound, ErrorCodes.PackageUnavailable)
            : ApiResults.Ok(latest);
    }

    // The catch-all is nullable: /files/<v>/ and /files/<v> (and /files/<v>/../x, which normalises to them) bind no
    // path, and a non-nullable parameter would turn that into a 500 with a stack trace in the log instead of a 404.
    private static IResult GetFile(string version, string? path, ClientPackageStore packages, [FromQuery] string? arch)
    {
        if (ClientArch.Normalize(arch) is not { } known)
        {
            return ApiResults.BadRequest(ErrorCodes.ValidationFailed, ArchMessage);
        }

        var file = string.IsNullOrEmpty(path) ? null : packages.ResolveFile(known, version, path);
        return file is null
            ? ApiResults.Error(StatusCodes.Status404NotFound, ErrorCodes.PackageUnavailable)
            : Results.File(file, "application/octet-stream", enableRangeProcessing: true);
    }

    private static IResult GetNotes(ReleaseNotesStore notes)
        => notes.Latest() is { } dto
            ? ApiResults.Ok(dto)
            : ApiResults.Error(StatusCodes.Status404NotFound, ErrorCodes.ReleaseNotesUnavailable);
}
