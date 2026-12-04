using Xunit;

namespace Arena.Server.Tests.Support;

/// <summary>
/// All integration test classes join this collection so they share one running server (one startup, one database)
/// and execute sequentially — the WebSocket tests rely on no other connection broadcasting in between.
/// </summary>
[CollectionDefinition(ServerCollection.Name)]
public sealed class ServerCollection : ICollectionFixture<ArenaWebApplicationFactory>
{
    public const string Name = "Arena server";
}
