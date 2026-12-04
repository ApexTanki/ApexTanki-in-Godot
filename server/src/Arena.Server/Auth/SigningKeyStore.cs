using System.Security.Cryptography;
using Arena.Server.Options;

namespace Arena.Server.Auth;

/// <summary>
/// The JWT signing key of a server that has no configured <c>Jwt:Secret</c>, kept in a file next to the database
/// (<c>arena.db</c> → <c>arena.jwt.key</c>) so it outlives the process. Before this file existed every Development start
/// signed with a fresh random key, and every restart — every server update — made every issued token invalid, which is
/// what logged players out of the launcher. The key and the accounts it vouches for now live and move together.
/// <para>
/// The file is created once, atomically (a private temp file, then a no-overwrite rename), and is never regenerated
/// silently: a file that exists but is unusable fails startup, because replacing it would end every session. The key
/// itself is never logged — only the path. On Windows the file inherits the ACL of its folder (the user profile or the
/// server folder); on Linux/macOS it is created 0600.
/// </para>
/// </summary>
public static class SigningKeyStore
{
    /// <summary>64 random bytes, base64: 88 characters, well above <see cref="JwtOptions.MinSecretLength"/>.</summary>
    private const int KeyBytes = 64;

    /// <summary>Key file of a database file: the same name with <c>.jwt.key</c> in place of the extension.</summary>
    public static string KeyPathFor(string databaseFilePath) => Path.ChangeExtension(databaseFilePath, ".jwt.key");

    /// <summary>
    /// Returns the key stored at <paramref name="keyPath"/>, creating the file first when there is none.
    /// <paramref name="created"/> is true when this call wrote it. Throws when the file exists but holds fewer than
    /// <see cref="JwtOptions.MinSecretLength"/> characters.
    /// </summary>
    public static string LoadOrCreate(string keyPath, out bool created)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(keyPath);
        created = false;
        if (File.Exists(keyPath))
        {
            return ReadExisting(keyPath);
        }

        var directory = Path.GetDirectoryName(Path.GetFullPath(keyPath));
        if (!string.IsNullOrEmpty(directory))
        {
            Directory.CreateDirectory(directory);
        }

        var secret = Convert.ToBase64String(RandomNumberGenerator.GetBytes(KeyBytes));
        // A temp name of its own per call: two servers starting on one database never write into the same file, and a
        // temp file a crashed start left behind never blocks the next one.
        var temp = $"{keyPath}.{Guid.NewGuid():N}.tmp";
        try
        {
            var options = new FileStreamOptions { Mode = FileMode.CreateNew, Access = FileAccess.Write, Share = FileShare.None };
            if (!OperatingSystem.IsWindows())
            {
                options.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite;
            }

            using (var stream = new FileStream(temp, options))
            using (var writer = new StreamWriter(stream))
            {
                writer.Write(secret);
                writer.Flush();
                stream.Flush(flushToDisk: true);
            }

            try
            {
                File.Move(temp, keyPath, overwrite: false);
            }
            catch (IOException) when (File.Exists(keyPath))
            {
                // Another process created it between the check above and this rename: its key wins, ours is discarded.
                return ReadExisting(keyPath);
            }

            created = true;
            return secret;
        }
        finally
        {
            try
            {
                File.Delete(temp);
            }
            catch (IOException)
            {
            }
            catch (UnauthorizedAccessException)
            {
            }
        }
    }

    private static string ReadExisting(string keyPath)
    {
        var value = File.ReadAllText(keyPath).Trim();
        if (value.Length < JwtOptions.MinSecretLength)
        {
            throw new InvalidOperationException(
                $"The JWT signing key file {keyPath} is empty or shorter than {JwtOptions.MinSecretLength} characters. " +
                "Restore it from a backup of the server folder, or set Jwt:Secret / ARENA_Jwt__Secret. Deleting the file " +
                "makes the server issue a new key, which signs every player out once.");
        }

        return value;
    }
}
