using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// Bot plan phase 18: what the server hands a worker process. A packaged worker on the server reads its map data (a maps folder, the layout of <c>server/maps</c>:
/// <c>&lt;MapFile&gt;</c> under it, one XML file per map) and tank models from the folders the options name (the worker's ARENA_BOT_MAPS / ARENA_BOT_TANK_GLTF / ARENA_BOT_TANK_DATA), and
/// runs from its own pack, with no Godot project folder; it never inherits the server's own ARENA_ settings (its secrets).
/// </summary>
public sealed class BotWorkerLaunchTests
{
    [Fact]
    public void AWorkerGetsTheFoldersTheOptionsName_AndNoneOfTheServersSettings()
    {
        var options = new BotOptions { MapsPath = "srv/maps", TankModelsPath = "srv/tanks_gltf" };
        var environment = new Dictionary<string, string?> { ["ARENA_Jwt__Secret"] = "secret", ["PATH"] = "/usr/bin" };

        GodotBotWorkerLauncher.PrepareEnvironment(environment, options, 4242, "key");

        Assert.False(environment.ContainsKey("ARENA_Jwt__Secret"));
        Assert.Equal("/usr/bin", environment["PATH"]);
        Assert.Equal(Path.GetFullPath("srv/maps"), environment["ARENA_BOT_MAPS"]);
        Assert.Equal(Path.GetFullPath("srv/tanks_gltf"), environment["ARENA_BOT_TANK_GLTF"]);
        Assert.False(environment.ContainsKey("ARENA_BOT_TANK_DATA"));
        Assert.Equal(("4242", "key", "0"), (environment["ARENA_BOT_PORT"], environment["ARENA_BOT_KEY"], environment["ARENA_BOT_DIAGNOSTICS"]));
    }


    /// <summary>Milestone 4 review (Important 3): a packaged worker whose folders are not configured reads the ones the build
    /// puts beside it, never a development path that does not exist in an exported build (where missing tank models would
    /// silently give fallback hulls).</summary>
    [Fact]
    public void APackagedWorkerWithoutConfiguredFolders_ReadsTheOnesBesideIt()
    {
        var options = new BotOptions { WorkerExecutable = "srv/bot-worker/ArenaBotWorker.x86_64" };
        var environment = new Dictionary<string, string?>();

        GodotBotWorkerLauncher.PrepareEnvironment(environment, options, 1, "key");

        Assert.Equal(Path.GetFullPath("srv/bot-worker/maps"), environment["ARENA_BOT_MAPS"]);
        Assert.Equal(Path.GetFullPath("srv/bot-worker/tanks_gltf"), environment["ARENA_BOT_TANK_GLTF"]);
    }
    [Fact]
    public void APackagedWorker_RunsFromItsPack_AndADevelopmentOneFromTheProject()
    {
        var packaged = GodotBotWorkerLauncher.Arguments(null, "w.log");
        Assert.DoesNotContain("--path", packaged);
        // No scene path: an exported binary refuses one (found on the VDS, 2026-10-02) - its main scene is the bot world through
        // the "arena_bot_worker" feature override in project.godot.
        Assert.Equal(["--headless", "--max-fps", "60", "--log-file", "w.log"], packaged);

        var development = GodotBotWorkerLauncher.Arguments("C:/arena/client", "w.log");
        Assert.Equal(["--headless", "--path", "C:/arena/client", "--max-fps", "60", "--log-file", "w.log", "res://server_sim/bot_world.tscn"], development);
    }
}
