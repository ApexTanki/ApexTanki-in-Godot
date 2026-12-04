namespace Arena.Contracts.Garage;

/// <summary>
/// Body of <c>POST /api/garage/skins/buy</c> (docs/GARAGE_2017_2019_SPEC.md §6.3): buy <c>SkinId</c> for its crystal
/// price — TankiVerse's <c>garage;buy_skin;&lt;client_id&gt;</c> (<c>TV\server-main\…\lobby\LobbyManager.java:386-388</c>).
/// </summary>
public sealed record SkinBuyRequest(string? SkinId);

/// <summary>
/// Body of <c>POST /api/garage/skins/mount</c> (docs/GARAGE_2017_2019_SPEC.md §6.3): put the owned skin <c>SkinId</c> on
/// the turret or hull <c>ItemId</c>, or — with <c>SkinId</c> null — give the item its standard look back. The original's
/// <c>MountSkinItemModel.mountSkin</c> (ORIG <c>projects\tanks\client\garage\skins\MountSkinItemModelServer.as</c>;
/// RSC <c>garage;mountSkin</c>), whose "Standard settings" row mounts the item itself.
/// </summary>
public sealed record SkinMountRequest(string? ItemId, string? SkinId);
