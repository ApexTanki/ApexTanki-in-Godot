namespace Arena.Contracts.Clients;

/// <summary>
/// The handshake header of <c>GET /ws</c> that carries the game client's version (<c>application/config/version</c> in
/// client/game/project.godot). A client below <c>Client:MinimumVersion</c>, or one that sends none, is closed with 4426.
/// </summary>
public static class ClientVersionHeader
{
    public const string Name = "X-Arena-Client-Version";
}
