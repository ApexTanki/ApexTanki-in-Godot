namespace Arena.Contracts.Clients;

/// <summary>
/// The client architectures the update endpoints serve (0.2.1, docs/PROTOCOL.md "Client version"): the <c>?arch=</c>
/// query of <c>GET /api/client/version</c>, <c>/manifest</c> and <c>/files/…</c>, and the optional <c>arch</c> field of a
/// manifest. The names are Godot's feature tags (<c>OS.has_feature("x86_32")</c>), which is what the launcher sends.
/// </summary>
public static class ClientArch
{
    /// <summary>The 64-bit Windows build — every package until 0.2.1, and the default when no arch is asked for.</summary>
    public const string X86_64 = "x86_64";

    /// <summary>The 32-bit Windows build (added in 0.2.1).</summary>
    public const string X86_32 = "x86_32";

    /// <summary>The known values, in the order the server lists its roots.</summary>
    public static IReadOnlyList<string> All { get; } = [X86_64, X86_32];

    /// <summary>True for exactly <see cref="X86_64"/> or <see cref="X86_32"/> (ordinal: <c>X86_64</c> is not known).</summary>
    public static bool IsKnown(string? arch) => arch is X86_64 or X86_32;

    /// <summary>
    /// The architecture a request asks for: <see cref="X86_64"/> when the query is absent or empty — so a 0.2.0 launcher,
    /// which sends no query, keeps getting the x64 package — the value itself when known, and null for anything else
    /// (the endpoints answer <c>400 validation_failed</c>). Never trimmed or case-folded: the launcher sends the exact tag.
    /// </summary>
    public static string? Normalize(string? query)
    {
        if (string.IsNullOrEmpty(query))
        {
            return X86_64;
        }

        return IsKnown(query) ? query : null;
    }
}
