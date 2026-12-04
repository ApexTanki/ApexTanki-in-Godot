using Arena.Server.Options;
using Arena.Server.Tests.Support;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// BATTLE_SPEC.md §8.2: the Recruit ban (<c>Battles:AllowRecruitCreate</c>) as the shipped configuration files set it,
/// with no test override. appsettings.json keeps the reference's ban (LobbyManager.java:570-575) for production;
/// appsettings.Development.json, the environment run_server.cmd and play.cmd run in (launchSettings.json), lifts it until
/// the game has a path that earns XP (ASSUMPTION, BATTLE_SPEC.md §8.7): without it every account stays a Recruit and the
/// owner's local game could create no battle. Every other test sets the option itself, so only this one reads the files.
/// </summary>
public sealed class RecruitCreateConfigurationTests
{
    [Theory]
    [InlineData("Development", true)]
    [InlineData("Production", false)]
    public async Task TheShippedConfiguration_LiftsTheRecruitBan_OnlyInDevelopment(string environment, bool expected)
    {
        var databasePath = Path.Combine(Path.GetTempPath(), $"arena-tests-{Guid.NewGuid():N}.db");
        try
        {
            await using var baseFactory = new WebApplicationFactory<Program>();
            await using var host = baseFactory.WithWebHostBuilder(builder =>
            {
                builder.UseSetting("environment", environment);
                builder.UseSetting("Database:Path", databasePath);
                // Production refuses to start without a configured secret (Program.cs); the value is irrelevant here.
                builder.UseSetting("Jwt:Secret", ArenaWebApplicationFactory.JwtSecret);
            });

            Assert.Equal(expected, host.Services.GetRequiredService<BattlesOptions>().AllowRecruitCreate);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            foreach (var suffix in new[] { "", "-wal", "-shm", "-journal" })
            {
                try
                {
                    File.Delete(databasePath + suffix);
                }
                catch (IOException)
                {
                    // still held by a straggling connection; the OS cleans the temp folder eventually
                }
                catch (UnauthorizedAccessException)
                {
                }
            }
        }
    }
}
