using Arena.Server.Auth;
using Arena.Server.Options;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The JWT key file of a server without a configured secret (SigningKeyStore): created once, the same key on every
/// later start, and never silently replaced — replacing it would sign every player out.
/// </summary>
public sealed class SigningKeyStoreTests : IDisposable
{
    private readonly string _folder = Path.Combine(Path.GetTempPath(), $"arena-key-tests-{Guid.NewGuid():N}");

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

    [Theory]
    [InlineData(@"C:\srv\arena.db", @"C:\srv\arena.jwt.key")]
    [InlineData(@"C:\tmp\arena-tests-0a1b.db", @"C:\tmp\arena-tests-0a1b.jwt.key")]
    [InlineData(@"C:\data\arena", @"C:\data\arena.jwt.key")]
    public void KeyPathFor_PutsTheKeyBesideTheDatabase(string database, string expected)
    {
        Assert.Equal(expected, SigningKeyStore.KeyPathFor(database));
    }

    [Fact]
    public void LoadOrCreate_CreatesTheFileOnce_ThenReturnsTheSameKey()
    {
        var path = Path.Combine(_folder, "nested", "arena.jwt.key");

        var first = SigningKeyStore.LoadOrCreate(path, out var createdFirst);
        var second = SigningKeyStore.LoadOrCreate(path, out var createdSecond);

        Assert.True(createdFirst);
        Assert.False(createdSecond);
        Assert.Equal(first, second);
        Assert.True(first.Length >= JwtOptions.MinSecretLength);
        Assert.Equal(first, File.ReadAllText(path));
        Assert.Empty(Directory.GetFiles(Path.GetDirectoryName(path)!, "*.tmp")); // no temp file left behind
        // The key is usable as-is by the token service.
        _ = new TokenService(new JwtOptions { Secret = first });
    }

    [Fact]
    public void LoadOrCreate_ReadsAnExistingKey_TrimmingAHandEditedNewline()
    {
        Directory.CreateDirectory(_folder);
        var path = Path.Combine(_folder, "arena.jwt.key");
        var key = new string('k', 48);
        File.WriteAllText(path, key + "\r\n");

        Assert.Equal(key, SigningKeyStore.LoadOrCreate(path, out var created));
        Assert.False(created);
    }

    [Theory]
    [InlineData("")]
    [InlineData("   \n")]
    [InlineData("too-short-for-hs256")]
    public void LoadOrCreate_RefusesAnUnusableFile_AndNeverOverwritesIt(string content)
    {
        Directory.CreateDirectory(_folder);
        var path = Path.Combine(_folder, "arena.jwt.key");
        File.WriteAllText(path, content);

        var error = Assert.Throws<InvalidOperationException>(() => SigningKeyStore.LoadOrCreate(path, out _));

        Assert.Contains(path, error.Message);
        Assert.Equal(content, File.ReadAllText(path));
    }

    [Fact]
    public async Task LoadOrCreate_RacingStarts_AllAgreeOnOneKey()
    {
        var path = Path.Combine(_folder, "arena.jwt.key");
        using var start = new Barrier(8);

        // Dedicated threads, so the barrier never waits on the thread pool to grow.
        var keys = await Task.WhenAll(Enumerable.Range(0, 8).Select(racer => Task.Factory.StartNew(
            () =>
            {
                start.SignalAndWait();
                return SigningKeyStore.LoadOrCreate(path, out _);
            },
            CancellationToken.None,
            TaskCreationOptions.LongRunning,
            TaskScheduler.Default)));

        Assert.Single(keys.Distinct());
        Assert.Equal(keys[0], File.ReadAllText(path));
        Assert.Empty(Directory.GetFiles(_folder, "*.tmp"));
    }
}
