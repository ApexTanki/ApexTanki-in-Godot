namespace Arena.Contracts.Realtime;

// ── objectives + round end (docs/OBJECTIVE_MODES.md, docs/PROTOCOL.md; owner request of 2026-09-24: TankiVerse parity,
// DECISIONS O1-O8) ──────────────────────────────────────────────────────────────────────────────────────────────────

/// <summary>
/// The two phases of a battle round: <see cref="Running"/>, and <see cref="Finished"/> — the reference's 10 000 ms between
/// <c>battle_finish</c> and <c>battle_restart</c> (server-main TankKillModel.java:380-397), when the results table is up,
/// every control is locked and no objective moves.
/// </summary>
public static class BattleRoundPhases
{
    public const string Running = "running";
    public const string Finished = "finished";
}

/// <summary>
/// <c>battle.flag.touch</c> (client → server): the local tank's hull touched the 1 × 1 × 4 m trigger box of the flag of
/// <paramref name="Team"/> ("red" | "blue") — the reference's <c>battle;attempt_to_take_flag;&lt;TEAM&gt;;x;y;z</c>
/// (client-main CTFModel.as:595-620). The server validates the sender against its own stored pose
/// (<c>ObjectiveService.TouchFlag</c>) before it applies <c>attemptToTakeFlag</c> (server-main CTFModel.java:38-119).
/// </summary>
public sealed record BattleFlagTouchRequest(string? Team);

/// <summary>
/// <c>battle.flag.drop</c> (client → server), the F key. <paramref name="OverGround"/> false is the reference's
/// <c>battle;suicide_flag</c> — the tank had no static ground within 200 m below it, so the flag is dropped and returned
/// at once (client-main CTFModel.as:674-706, server-main BattlefieldPlayerController.java:297-301). A missing member (the
/// old empty payload) reads as true.
/// </summary>
public sealed record BattleFlagDropRequest(bool? OverGround);

/// <summary>
/// <c>battle.round.state</c> (server → a joiner, and → every member on each change): the round clock and the numbers of
/// the bottom-right fields frame for EVERY mode — the reference's <c>init_gui_model</c> (<c>fund</c>, <c>scoreLimit</c>,
/// <c>timeLimit</c>, <c>currTime</c>, <c>score_red</c>, <c>score_blue</c>; server-main JSONUtils.java:263-287),
/// <c>change_fund</c> (TankKillModel.java:449), <c>change_team_scores</c> for TDM (:266-278) and <c>battle_restart</c>
/// (BattlefieldModel.java:193-199).
/// <list type="bullet">
/// <item><see cref="Round"/> rises by one at every restart.</item>
/// <item><see cref="Phase"/> is a <see cref="BattleRoundPhases"/> value.</item>
/// <item><see cref="TimeLimitSec"/> is the battle's own limit, 0 = none; <see cref="RemainingMs"/> the time left in this
/// round (0 with no limit, and 0 while finished).</item>
/// <item><see cref="ScoreLimit"/> is the battle's own limit, 0 = none: a player's kills in DM/TDM, a team's captures in CTF,
/// a team's points in CP.</item>
/// <item><see cref="Fund"/> is the battle fund, whole crystals (the reference broadcasts <c>(int) battleFund</c>).</item>
/// <item><see cref="RedScore"/> / <see cref="BlueScore"/> are the team scores (TDM kills, CTF captures, CP points; 0 in DM).</item>
/// </list>
/// </summary>
public sealed record BattleRoundStatePayload(
    string BattleId,
    int Round,
    string Phase,
    int TimeLimitSec,
    int RemainingMs,
    int ScoreLimit,
    int Fund,
    int RedScore,
    int BlueScore);

/// <summary>
/// One row of the results table: the reference's <c>battle_finish</c> user (<c>kills</c>, <c>deaths</c>, <c>id</c>,
/// <c>rank</c>, <c>prize</c>, <c>team_type</c>, <c>score</c>; server-main JSONUtils.java:203-226). <see cref="Team"/> is
/// "red" | "blue", or "none" in DM; <see cref="Rank"/> the 1..31 rank index; <see cref="Reward"/> the crystals the prize
/// calculation credited to this player's account — the whole credit, the Premium bonus included.
/// <para>
/// Premium account (owner request of 2026-10-25; RSC <c>Battle.kt:576</c>): <see cref="Premium"/> is <c>true</c> when the player's
/// Premium was running at the round's end (null, absent, otherwise), and <see cref="PremiumBonus"/> the part of
/// <see cref="Reward"/> that Premium added (prize × <c>Experience:PremiumCrystalMultiplier</c> − prize; null, absent, when none).
/// </para>
/// </summary>
public sealed record BattleResultRowDto(
    string Id,
    string Username,
    string Team,
    int Rank,
    int Kills,
    int Deaths,
    int Score,
    int Reward,
    bool? Premium = null,
    int? PremiumBonus = null);

/// <summary>
/// <c>battle.finished</c> (server → every member, and → a joiner who arrives during the finish window): the round is over —
/// the reference's <c>battle_finish</c> with <c>time_to_restart</c> 10 000 (TankKillModel.java:386-387). The client opens
/// the results table (client-main StatisticsModel.finish :285-297) with a "Battle restarts in" countdown from
/// <see cref="RestartInMs"/>. <see cref="Winner"/> is "red" | "blue" in a team battle that did not end in a draw, else null.
/// </summary>
public sealed record BattleFinishedPayload(
    string BattleId,
    int Round,
    string? Winner,
    int RestartInMs,
    int RedScore,
    int BlueScore,
    IReadOnlyList<BattleResultRowDto> Players);
