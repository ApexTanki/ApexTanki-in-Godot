using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

/// <summary>
/// One point of the worker's tactical map (bot plan phase 14, client/game/server_sim/bot_tactical_map.gd): a <c>choke</c> (a narrow
/// way much of the map's traffic passes), <c>high</c> ground or a busy <c>route</c>; <paramref name="Score"/> ranks points of
/// one kind, <paramref name="Width"/> is the way's width and <paramref name="Rise"/> the height over the ground around, in metres.
/// </summary>
public sealed record BotAnnotation(string Kind, Vector3Dto Position, double Score, double Width, double Rise);
