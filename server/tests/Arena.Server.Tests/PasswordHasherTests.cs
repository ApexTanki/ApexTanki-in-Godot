using System.Globalization;
using Arena.Server.Auth;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>PBKDF2 hashing contract: <c>pbkdf2$iterations$saltB64$hashB64</c>, constant-time verify, never throws.</summary>
public sealed class PasswordHasherTests
{
    private const string Password = "correct horse battery staple";

    private readonly PasswordHasher _hasher = new();

    [Fact]
    public void Hash_ThenVerify_WithTheSamePassword_ReturnsTrue()
    {
        var stored = _hasher.Hash(Password);

        var verified = _hasher.Verify(Password, stored);

        Assert.True(verified);
    }

    [Fact]
    public void Verify_WithWrongPassword_ReturnsFalse()
    {
        var stored = _hasher.Hash(Password);

        Assert.False(_hasher.Verify("Correct horse battery staple", stored));
        Assert.False(_hasher.Verify(Password + " ", stored));
        Assert.False(_hasher.Verify("", stored));
    }

    [Fact]
    public void Verify_WithTamperedHashPart_ReturnsFalse()
    {
        var stored = _hasher.Hash(Password);
        var parts = stored.Split('$');
        var hashBytes = Convert.FromBase64String(parts[3]);
        hashBytes[0] ^= 0xFF;
        parts[3] = Convert.ToBase64String(hashBytes);
        var tampered = string.Join('$', parts);

        Assert.NotEqual(stored, tampered);
        Assert.False(_hasher.Verify(Password, tampered));
    }

    [Fact]
    public void Verify_WithTamperedSaltPart_ReturnsFalse()
    {
        var stored = _hasher.Hash(Password);
        var parts = stored.Split('$');
        var saltBytes = Convert.FromBase64String(parts[2]);
        saltBytes[^1] ^= 0x01;
        parts[2] = Convert.ToBase64String(saltBytes);
        var tampered = string.Join('$', parts);

        Assert.False(_hasher.Verify(Password, tampered));
    }

    [Fact]
    public void Hash_ProducesFourDollarSeparatedParts_WithPrefixIterationsSaltAndHash()
    {
        var stored = _hasher.Hash(Password);

        var parts = stored.Split('$');

        Assert.Equal(4, parts.Length);
        Assert.Equal("pbkdf2", parts[0]);
        Assert.Equal(PasswordHasher.Prefix, parts[0]);
        Assert.Equal(210_000, int.Parse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture));
        Assert.Equal(PasswordHasher.Iterations, int.Parse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture));
        Assert.Equal(PasswordHasher.SaltSize, Convert.FromBase64String(parts[2]).Length);
        Assert.Equal(16, Convert.FromBase64String(parts[2]).Length);
        Assert.Equal(PasswordHasher.HashSize, Convert.FromBase64String(parts[3]).Length);
        Assert.Equal(32, Convert.FromBase64String(parts[3]).Length);
    }

    [Fact]
    public void Hash_SamePasswordTwice_UsesDifferentSalts_AndBothVerify()
    {
        var first = _hasher.Hash(Password);
        var second = _hasher.Hash(Password);

        Assert.NotEqual(first, second);
        Assert.NotEqual(first.Split('$')[2], second.Split('$')[2]);
        Assert.True(_hasher.Verify(Password, first));
        Assert.True(_hasher.Verify(Password, second));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("plain-text")]
    [InlineData("pbkdf2$210000$AAAAAAAAAAAAAAAAAAAAAA==")]
    [InlineData("pbkdf2$210000$AAAAAAAAAAAAAAAAAAAAAA==$AAAA$extra")]
    [InlineData("md5$210000$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")]
    [InlineData("pbkdf2$0$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")]
    [InlineData("pbkdf2$-1$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")]
    [InlineData("pbkdf2$abc$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")]
    [InlineData("pbkdf2$1000$not*base64$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")]
    [InlineData("pbkdf2$1000$AAAAAAAAAAAAAAAAAAAAAA==$not*base64")]
    [InlineData("pbkdf2$1000$$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")]
    [InlineData("pbkdf2$1000$AAAAAAAAAAAAAAAAAAAAAA==$")]
    public void Verify_WithMalformedStoredValue_ReturnsFalseWithoutThrowing(string? stored)
    {
        var verified = _hasher.Verify(Password, stored);

        Assert.False(verified);
    }

    [Fact]
    public void Hash_WithNullPassword_Throws()
    {
        Assert.Throws<ArgumentNullException>(() => _hasher.Hash(null!));
    }
}
