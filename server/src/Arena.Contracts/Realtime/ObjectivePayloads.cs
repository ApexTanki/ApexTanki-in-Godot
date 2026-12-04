namespace Arena.Contracts.Realtime;

public sealed record FlagStateDto(string Team, string State, Vector3Dto BasePosition,
    Vector3Dto Position, string? CarrierId, int ReturnInMs);
/// <summary>
/// One control point. <paramref name="Progress"/> is the reference's point score <c>s</c> in −100..100 (blue positive,
/// server-main DominationModel.java:170-314); <paramref name="Position"/> is the keypoint on the ground (the client draws
/// the point 3 m above it, client-main DOMModel.as:102). <paramref name="Occupants"/> (objectives port, owner request of
/// 2026-09-24: TankiVerse parity) lists the player ids standing on the point in the order they entered — the reference's
/// <c>occupated_users</c> (DominationModel.java:65-69) — which draws one capture beam per occupant for a late joiner.
/// <paramref name="ProgressRate"/> (CP visuals, owner request of 2026-09-24) is the score change the next 100 ms step will
/// make while nobody enters or leaves, per second (±10 per surplus tank, 0 at ±100, contested, or after the finish) — the
/// speed the reference sends with every score (<c>set_point_score id score addedScore</c>, DominationModel.java:313; the
/// original client's <c>setPointProgress(pointId, progress, progressSpeed)</c>, which it extrapolates between updates).
/// <paramref name="ProgressAgeMs"/> (0..100) is how long before the snapshot the step that produced
/// <paramref name="Progress"/> was due. Both only let a client draw the fill between snapshots; the score is still
/// <paramref name="Progress"/>.
/// </summary>
public sealed record ControlPointStateDto(string Id, Vector3Dto Position, double Radius,
    string? Owner, double Progress, bool Contested, int RedCount, int BlueCount,
    IReadOnlyList<string>? Occupants = null, double ProgressRate = 0, int ProgressAgeMs = 0);
/// <summary>
/// One numbered objective event. <paramref name="PlayerName"/> (notifications port, owner request of 2026-09-24:
/// TankiVerse parity) is the actor's username as the match last saw it on the roster, so a client can still name a
/// carrier who has left the battle, as the reference names it from its cached <c>flag.carrierData</c>
/// (client-main CTFModel.as:306-322). Null — and absent from the JSON — when there is no actor or no known name.
/// </summary>
public sealed record ObjectiveEventDto(long Id, string Kind, string Team, string? PlayerId, string? PointId,
    string? PlayerName = null);
public sealed record BattleObjectivesPayload(string BattleId, long Revision, string Mode, int Round,
    string Phase, string? Winner, int RemainingMs, int ScoreLimit, int RedScore, int BlueScore,
    IReadOnlyList<FlagStateDto> Flags, IReadOnlyList<ControlPointStateDto> Points,
    IReadOnlyList<ObjectiveEventDto> Events);
