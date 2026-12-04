using Arena.Contracts.Realtime;
using Arena.Server.Battles;

namespace Arena.Server.Realtime;

/// <summary>
/// Tank-versus-tank contact, the server's half (docs/PROTOCOL.md "battle.tank.separate"; docs/PHYSICS_SPEC.md
/// "Tank-versus-tank contact"): the 100 ms clock (<see cref="PublishTankOverlapTicksAsync"/>, run by
/// <see cref="TankOverlapTicker"/>) hands the stored poses of every battle's ACTIVE tanks to the overlap monitor
/// (<see cref="TankOverlapMonitor"/>) and sends each hint it produces to its owner. The contact itself is resolved by each
/// owning client on its own tank (PlayerTank._resolve_tank_contacts); this only asks two owners whose stored poses have
/// stayed embedded to separate. It never moves a tank and never rewrites or refuses a stored pose (the server has no map
/// geometry, and the pose stays client-authoritative, TankStateService). ASSUMPTION: the reference server has no such
/// logic (BattlefieldPlayerController.java:308-349).
/// </summary>
public sealed partial class WebSocketHub
{
    private readonly TankOverlapMonitor _overlaps;

    /// <summary>
    /// One pass of the overlap clock: for every battle with at least two members, every member's stored pose is built into
    /// the box of its hull (<see cref="HullGeometry.Of"/>, <see cref="TankOverlap.Footprint"/>) with its age and whether the
    /// tank is ACTIVE (<see cref="TankLifeState.Active"/> — the only state that collides, as on the client); the monitor
    /// judges the active ones with a pose at most <see cref="TankOverlapMonitor.MaxPoseAgeMs"/> old, and every hint goes to its receiver
    /// through the skip-if-busy send the pose relay uses (a hint repeats while the overlap lasts, so a skipped one is
    /// followed by the next). A pair embedded past <see cref="TankOverlapMonitor.LogPersistMs"/> is logged once.
    /// </summary>
    public Task PublishTankOverlapTicksAsync()
    {
        foreach (var clock in _battles.RoundClocks())
        {
            var members = _battles.MemberIds(clock.Id);
            if (members.Length < 2)
            {
                continue;
            }

            var entries = new List<OverlapEntry>(members.Length);
            foreach (var playerId in members)
            {
                if (_tankStates.LatestWithAge(clock.Id, playerId) is not { } stored)
                {
                    continue;
                }

                var active = _combat.LifeStateOf(clock.Id, playerId) == TankLifeState.Active;

                var hull = HullGeometry.Of(_combat.TryGetLoadout(playerId, clock.Id)?.HullId);
                entries.Add(new OverlapEntry(playerId, stored.State.Incarnation,
                    TankOverlap.Footprint(stored.State.Position, stored.State.Rotation, hull), stored.Age, active));
            }

            var observation = _overlaps.Observe(clock.Id, entries);
            foreach (var overlap in observation.Persistent)
            {
                _logger.LogWarning(
                    "Tanks {First} and {Second} of battle {BattleId} have stayed {Depth:F2} m inside each other for {Seconds:F1} s by their stored poses",
                    overlap.FirstId, overlap.SecondId, overlap.BattleId, overlap.Depth, overlap.Duration.TotalSeconds);
            }

            foreach (var hint in observation.Hints)
            {
                if (!_registry.TryGetByPlayer(hint.ReceiverId, out var receiver))
                {
                    continue;
                }

                var frame = _registry.Serialize(MessageTypes.BattleTankSeparate, new BattleTankSeparatePayload(
                    hint.OtherId, new Vector3Dto(hint.NormalX, 0.0, hint.NormalZ), hint.Depth, hint.ReceiverIncarnation));
                var sent = _registry.TrySendLatest(receiver, frame);
                _logger.LogDebug(
                    "battle.tank.separate to {Receiver} about {Other} in battle {BattleId}: {Depth:F2} m along ({NormalX:F2}, {NormalZ:F2}), incarnation {Incarnation}, sent {Sent}",
                    hint.ReceiverId, hint.OtherId, clock.Id, hint.Depth, hint.NormalX, hint.NormalZ, hint.ReceiverIncarnation, sent);
            }
        }

        return Task.CompletedTask;
    }

    /// <summary>The overlap monitor (tests).</summary>
    internal TankOverlapMonitor Overlaps => _overlaps;
}
