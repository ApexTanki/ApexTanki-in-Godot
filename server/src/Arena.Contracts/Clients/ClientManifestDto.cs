namespace Arena.Contracts.Clients;

/// <summary>
/// GET /api/client/manifest: every file of one client version, with the SHA-256 the launcher verifies it by.
/// <see cref="Launcher"/> (optional) is the launcher executable of the same release, served by the same files route but
/// never written into the install folder by path: a launcher from 0.2.0 on replaces itself with it (client/launcher/README.md
/// "Launcher self-update"); older launchers ignore it. <see cref="Signature"/> (optional) is the base64 RSA signature of
/// the manifest's canonical text (docs/PROTOCOL.md "Client version"), made by the release pipeline and checked by the
/// launcher against its pinned public key — the server stores and serves it, it never checks it. Both are left out of
/// the JSON when absent, so a manifest without them reads exactly as before.
/// <para>
/// <see cref="Arch"/> (optional, 0.2.1, docs/PROTOCOL.md "Client version"): the architecture of the package's binaries,
/// <c>x86_32</c> for the 32-bit Windows build. An x86_64 package carries NO arch — its canonical text then stays the v1
/// text installed 0.2.0 launchers verify — while an x86_32 package must carry <c>"arch": "x86_32"</c> (canonical text
/// v2, <c>railarena-manifest-v2</c>). Serialised as <c>arch</c> only when not null; the server's per-architecture store
/// (<c>ClientPackageStore.Validate</c>) refuses a manifest in the wrong root.
/// </para>
/// </summary>
public sealed record ClientManifestDto(
    string Version,
    IReadOnlyList<ClientFileDto> Files,
    ClientFileDto? Launcher = null,
    string? Signature = null,
    string? Arch = null);

/// <summary>One file of a package: a relative path with forward slashes, its lower-case hex SHA-256 and its size in bytes.</summary>
public sealed record ClientFileDto(string Path, string Sha256, long Size);
