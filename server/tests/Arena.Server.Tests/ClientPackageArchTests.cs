using System.Net;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text.Json;
using Arena.Contracts;
using Arena.Contracts.Clients;
using Arena.Contracts.Realtime;
using Arena.Server.Clients;
using Arena.Server.Tests.Support;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The per-architecture package store (0.2.1, docs/PROTOCOL.md "Client version"): <c>?arch=</c> on the three client
/// endpoints selects the x86_64 root (<c>Client:PackageDirectory</c>, the default when the query is absent, so 0.2.0
/// launchers keep getting the x64 package) or the x86_32 root (<c>Client:PackageDirectoryX86_32</c>); an unknown arch is
/// <c>400 validation_failed</c>; an x86_32 root only offers manifests that carry <c>"arch": "x86_32"</c>, an x86_64 root
/// only manifests without <c>arch</c> (their canonical text stays v1 for installed launchers).
/// </summary>
public sealed class ClientPackageArchTests : IDisposable
{
    private readonly string _x64 = Path.Combine(Path.GetTempPath(), $"arena-packages-x64-{Guid.NewGuid():N}");
    private readonly string _x86 = Path.Combine(Path.GetTempPath(), $"arena-packages-x86-{Guid.NewGuid():N}");

    public void Dispose()
    {
        foreach (var folder in new[] { _x64, _x86 })
        {
            try
            {
                Directory.Delete(folder, recursive: true);
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }

    [Fact]
    public void Validate_RequiresTheArchOfTheRoot()
    {
        var file = new ClientFileDto("Arena.exe", new string('a', 64), 1);

        // The x86_32 root: only a manifest that says so.
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("0.2.1", [file]), "0.2.1", ClientArch.X86_32));
        Assert.Null(ClientPackageStore.Validate(new ClientManifestDto("0.2.1", [file], Arch: ClientArch.X86_32), "0.2.1", ClientArch.X86_32));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("0.2.1", [file], Arch: "arm64"), "0.2.1", ClientArch.X86_32));

        // The x86_64 root: no arch at all (a v1 manifest); an explicit "x86_64" is refused too, by contract.
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("0.2.1", [file], Arch: ClientArch.X86_32), "0.2.1", ClientArch.X86_64));
        Assert.NotNull(ClientPackageStore.Validate(new ClientManifestDto("0.2.1", [file], Arch: ClientArch.X86_64), "0.2.1", ClientArch.X86_64));
        Assert.Null(ClientPackageStore.Validate(new ClientManifestDto("0.2.1", [file]), "0.2.1", ClientArch.X86_64));
        // The two-argument form is the x86_64 rule (every existing caller).
        Assert.Null(ClientPackageStore.Validate(new ClientManifestDto("0.2.1", [file]), "0.2.1"));
    }

    [Theory]
    [InlineData(null, ClientArch.X86_64)]
    [InlineData("", ClientArch.X86_64)]
    [InlineData("x86_64", ClientArch.X86_64)]
    [InlineData("x86_32", ClientArch.X86_32)]
    [InlineData("arm64", null)]
    [InlineData("X86_64", null)]
    [InlineData("x86_32/../", null)]
    public void Normalize_DefaultsToX86_64_AndRefusesAnythingUnknown(string? query, string? expected)
    {
        Assert.Equal(expected, ClientArch.Normalize(query));
    }

    [Fact]
    public async Task Version_DefaultsToX86_64_AndArchSelectsTheStore()
    {
        WritePackage(_x64, "0.2.1", null, ("Arena.exe", "x64 client"u8.ToArray()));
        WritePackage(_x86, "0.2.1", ClientArch.X86_32, ("Arena.exe", "x86 client"u8.ToArray()));
        await using var host = new ArenaWebApplicationFactory
        {
            ClientMinimumVersion = "0.1.0", ClientPackageDirectory = _x64, ClientPackageDirectoryX86_32 = _x86,
        };
        using var client = host.CreateClient();

        Assert.Equal(new ClientVersionDto("0.1.0", "0.2.1", true),
            await client.GetFromJsonAsync<ClientVersionDto>(TestApi.ClientVersionPath, ArenaJson.Options));
        Assert.Equal(new ClientVersionDto("0.1.0", "0.2.1", true),
            await client.GetFromJsonAsync<ClientVersionDto>(TestApi.ClientVersionPath + "?arch=x86_64", ArenaJson.Options));
        Assert.Equal(new ClientVersionDto("0.1.0", "0.2.1", true),
            await client.GetFromJsonAsync<ClientVersionDto>(TestApi.ClientVersionPath + "?arch=x86_32", ArenaJson.Options));

        foreach (var path in new[] { TestApi.ClientVersionPath, TestApi.ClientManifestPath, TestApi.ClientFilesPath + "0.2.1/Arena.exe" })
        {
            using var refused = await client.GetAsync(path + "?arch=arm64");
            await TestApi.AssertErrorAsync(refused, HttpStatusCode.BadRequest, ErrorCodes.ValidationFailed);
        }

        using var x64Manifest = JsonDocument.Parse(await client.GetStringAsync(TestApi.ClientManifestPath));
        Assert.False(x64Manifest.RootElement.TryGetProperty("arch", out _));
        using var x86Manifest = JsonDocument.Parse(await client.GetStringAsync(TestApi.ClientManifestPath + "?arch=x86_32"));
        Assert.Equal("x86_32", x86Manifest.RootElement.GetProperty("arch").GetString());
    }

    [Fact]
    public async Task Files_ComeOnlyFromTheirArchStore()
    {
        WritePackage(_x64, "0.2.1", null, ("Arena.exe", "x64 client"u8.ToArray()));
        WritePackage(_x86, "0.2.1", ClientArch.X86_32, ("Arena.exe", "x86 client"u8.ToArray()), ("only32.bin", new byte[] { 3, 2 }));
        await using var host = new ArenaWebApplicationFactory { ClientPackageDirectory = _x64, ClientPackageDirectoryX86_32 = _x86 };
        using var client = host.CreateClient();

        Assert.Equal("x64 client"u8.ToArray(), await client.GetByteArrayAsync(TestApi.ClientFilesPath + "0.2.1/Arena.exe"));
        Assert.Equal("x64 client"u8.ToArray(), await client.GetByteArrayAsync(TestApi.ClientFilesPath + "0.2.1/Arena.exe?arch=x86_64"));
        Assert.Equal("x86 client"u8.ToArray(), await client.GetByteArrayAsync(TestApi.ClientFilesPath + "0.2.1/Arena.exe?arch=x86_32"));
        Assert.Equal(new byte[] { 3, 2 }, await client.GetByteArrayAsync(TestApi.ClientFilesPath + "0.2.1/only32.bin?arch=x86_32"));

        using var missing = await client.GetAsync(TestApi.ClientFilesPath + "0.2.1/only32.bin");
        await TestApi.AssertErrorAsync(missing, HttpStatusCode.NotFound, ErrorCodes.PackageUnavailable);
    }

    [Fact]
    public async Task X86_32Root_Unconfigured_OffersNothing()
    {
        WritePackage(_x64, "0.2.1", null, ("Arena.exe", "x64 client"u8.ToArray()));
        await using var host = new ArenaWebApplicationFactory { ClientMinimumVersion = "0.1.0", ClientPackageDirectory = _x64 };
        using var client = host.CreateClient();

        using var version = await client.GetAsync(TestApi.ClientVersionPath + "?arch=x86_32");
        Assert.Equal(HttpStatusCode.OK, version.StatusCode);
        using var document = JsonDocument.Parse(await version.Content.ReadAsStringAsync());
        Assert.Equal("0.1.0", document.RootElement.GetProperty("minimumVersion").GetString());
        Assert.False(document.RootElement.GetProperty("packageAvailable").GetBoolean());
        Assert.False(document.RootElement.TryGetProperty("latestVersion", out _));

        using var manifest = await client.GetAsync(TestApi.ClientManifestPath + "?arch=x86_32");
        await TestApi.AssertErrorAsync(manifest, HttpStatusCode.NotFound, ErrorCodes.PackageUnavailable);
        using var file = await client.GetAsync(TestApi.ClientFilesPath + "0.2.1/Arena.exe?arch=x86_32");
        await TestApi.AssertErrorAsync(file, HttpStatusCode.NotFound, ErrorCodes.PackageUnavailable);

        // The x64 package is untouched by the empty x86 root.
        Assert.Equal(new ClientVersionDto("0.1.0", "0.2.1", true),
            await client.GetFromJsonAsync<ClientVersionDto>(TestApi.ClientVersionPath, ArenaJson.Options));
    }

    [Fact]
    public async Task MisplacedPackages_AreNotOffered()
    {
        // An arch manifest in the x64 root and a no-arch manifest in the x86 root: both skipped.
        WritePackage(_x64, "0.2.1", ClientArch.X86_32, ("Arena.exe", "x86 in x64"u8.ToArray()));
        WritePackage(_x86, "0.2.1", null, ("Arena.exe", "x64 in x86"u8.ToArray()));
        await using var host = new ArenaWebApplicationFactory { ClientPackageDirectory = _x64, ClientPackageDirectoryX86_32 = _x86 };
        using var client = host.CreateClient();

        foreach (var query in new[] { "", "?arch=x86_32" })
        {
            var version = await client.GetFromJsonAsync<ClientVersionDto>(TestApi.ClientVersionPath + query, ArenaJson.Options);
            Assert.False(version!.PackageAvailable);
            Assert.Null(version.LatestVersion);
            using var manifest = await client.GetAsync(TestApi.ClientManifestPath + query);
            await TestApi.AssertErrorAsync(manifest, HttpStatusCode.NotFound, ErrorCodes.PackageUnavailable);
        }
    }

    /// <summary>Writes a package the way client/deploy/windows/publish_client.ps1 -Arch does: <c>arch</c> only for x86_32.</summary>
    private static void WritePackage(string root, string version, string? arch, params (string Path, byte[] Bytes)[] files)
    {
        var folder = Path.Combine(root, version);
        foreach (var (path, bytes) in files)
        {
            var target = Path.GetFullPath(Path.Combine(folder, "files", path));
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            File.WriteAllBytes(target, bytes);
        }

        var manifest = new ClientManifestDto(
            version,
            files.Select(f => new ClientFileDto(f.Path, Convert.ToHexStringLower(SHA256.HashData(f.Bytes)), f.Bytes.Length)).ToList(),
            Arch: arch);
        File.WriteAllText(Path.Combine(folder, ClientPackageStore.ManifestFileName), JsonSerializer.Serialize(manifest, ArenaJson.Options));
    }
}
