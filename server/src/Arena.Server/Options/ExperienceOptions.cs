namespace Arena.Server.Options;

/// <summary>
/// Section "Experience": the battle experience ruleset <see cref="Ruleset"/> — Tanki Online as it stood at the end of 2015
/// (docs/EXPERIENCE_2015.md). Every number says where it comes from:
/// <list type="bullet">
/// <item><b>VP</b> — an official or developer post of the time;</item>
/// <item><b>VS</b> — a 2015 capture of the Tanki wiki;</item>
/// <item><b>REF</b> — the TankiVerse/gtanks reference server (fan-built, not official);</item>
/// <item><b>CONF</b> — 2015 sources disagree; the default is the better-supported reading;</item>
/// <item><b>ASSUMPTION</b> — no source found; our choice, here so it can be changed without code.</item>
/// </list>
/// Battle score and experience are the same points (owner decision of 2026-10-15); Premium adds to the account only — its
/// experience bonus <see cref="PremiumXpPercent"/> and, since 2026-10-25, its ×<see cref="PremiumCrystalMultiplier"/> battle crystals.
/// </summary>
public sealed class ExperienceOptions
{
    public const string SectionName = "Experience";

    /// <summary>The name of the ruleset these defaults reproduce.</summary>
    public const string Ruleset = "TO-2015-12-31";

    /// <summary>
    /// A kill in Deathmatch: <b>10</b> to the killer. VS (en.tankiwiki Battle_modes 2015-05-01 capture, ru «Каждый сам за себя»
    /// 2015-03-17 capture: "10 XP per kill in DM").
    /// </summary>
    public int DmKillPoints { get; set; } = 10;

    /// <summary>
    /// A kill in a team mode (TDM, CTF, CP) by one player alone: <b>10</b>. CONF: the ru wiki of 2015 and the developer post of
    /// 2014-11-27 make the 15-point pot depend on the kill being shared ("совместное уничтожение"), so a lone kill stays 10;
    /// the en wiki's wording "a share of 15 XP per kill in team battles" can be read as 15 for every kill.
    /// </summary>
    public int TeamSoloKillPoints { get; set; } = 10;

    /// <summary>
    /// A team-mode kill to which two or more enemies of the victim dealt damage inside <see cref="SharedKillWindowMs"/>:
    /// <b>15</b> points in total, split in proportion to that damage whoever fired last. VP (ru forum topic 490774,
    /// 2014-11-27, CTF and CP) and VS (en.tankiwiki Ranks 2015: TDM, CTF and CP).
    /// </summary>
    public int SharedKillPoints { get; set; } = 15;

    /// <summary>
    /// Destroying the enemy carrying a flag in CTF: <b>20</b>. VS (ru «Захват флага», captures of 2015-03-20/06-21/11-18).
    /// Split by damage like <see cref="SharedKillPoints"/> when shared — ASSUMPTION.
    /// </summary>
    public int FlagCarrierKillPoints { get; set; } = 20;

    /// <summary>
    /// How far back the damage that shares a kill reaches, in ms: <b>10 000</b>. VP for CTF and CP (topic 490774: "наносившими
    /// урон цели последние 10 секунд"); the same window in TDM is an ASSUMPTION (no source names one).
    /// </summary>
    public int SharedKillWindowMs { get; set; } = 10_000;

    /// <summary>
    /// Isida: points per successful heal tick of <see cref="HealReferenceTickMs"/>, in hundredths: <b>34</b> (0.34 points, so
    /// 0.68 per second of healing). That healing paid points is VS (every 2015 page); the rate is REF
    /// (IsidaModel.addScoreForHealing, 0.34 per tick with isida.cfg tickPeriod 500). A tick counts only when the ally
    /// actually gained health. CONF: the en wiki's «Isida guide» of 2015 says the points follow the health actually restored,
    /// with no rate given — and 2015 health is 14-17 times smaller than this game's 2018 balance, so no per-HP figure could
    /// be carried over; the per-tick rule is kept.
    /// </summary>
    public int HealCentiPointsPerTick { get; set; } = 34;

    /// <summary>The tick <see cref="HealCentiPointsPerTick"/> is quoted for: <b>500</b> ms (REF isida.cfg tickPeriod).</summary>
    public int HealReferenceTickMs { get; set; } = 500;

    /// <summary>
    /// After the Isida's fire is released (<c>battle.shot.stop</c>), how long the heal session stays open for the one trailing
    /// tick the server still accepts, in ms: <b>600</b>. The points are paid when the session closes, floored, the rest dropped
    /// (REF IsidaModel.calculateHealedScore on stopFire; the en «Isida guide» of 2015-02-19 says the same). ASSUMPTION.
    /// </summary>
    public int IsidaStopGraceMs { get; set; } = 600;

    /// <summary>
    /// A heal session with no successful heal for this long is closed and paid even without a release (the beam lost its
    /// ally, the ally reached full health), in ms: <b>1 000</b>. ASSUMPTION.
    /// </summary>
    public int IsidaIdleTimeoutMs { get; set; } = 1_000;

    /// <summary>
    /// A healer destroyed in the middle of a heal session loses its points: <b>true</b>. CONF: the en wiki's «Isida guide» of
    /// 2015 (capture 2015-02-19) says the points come only with the release of the fire key, so a death mid-heal loses them;
    /// the reference server pays them at the death (TankKillModel.killTank → stopFire → calculateHealedScore). A leave, the
    /// end of the round and a server stop still pay (ASSUMPTION: the player could not release).
    /// </summary>
    public bool IsidaHealLostOnDeath { get; set; } = true;

    /// <summary>
    /// CTF's unit: the points for destroying every tank of the enemy team ("очков от уничтожения всех вражеских танков", VS ru
    /// «Захват флага» 2015) = this × enemy team size: <b>10</b>, a lone kill.
    /// </summary>
    public int CtfPointsPerEnemy { get; set; } = 10;

    /// <summary>Taking the enemy flag from its stand: <b>20 %</b> of the full wipe. VS.</summary>
    public double CtfTakeShare { get; set; } = 0.2;

    /// <summary>
    /// Carrying the flag: <b>30 %</b> of the full wipe, divided among every player who carried it in that run, paid at the
    /// delivery. VS ("делённые на количество танков, участвующих в переносе"); the equal split is an ASSUMPTION.
    /// </summary>
    public double CtfCarryShare { get; set; } = 0.3;

    /// <summary>Delivering the flag: <b>50 %</b> of the full wipe, plus the deliverer's carry share. VS.</summary>
    public double CtfDeliveryShare { get; set; } = 0.5;

    /// <summary>
    /// Returning one's own dropped flag by touch: <b>50 %</b> of the full wipe "divided by the return distance" (VS wording).
    /// How the distance divides is unknown; see <see cref="CtfReturn"/>.
    /// </summary>
    public double CtfReturnShare { get; set; } = 0.5;

    /// <summary>
    /// How a return is scaled. <c>ThreatScaled</c> (default, ASSUMPTION): <c>share × W × clamp(1 − d / D, 0, 1)</c>, d the distance
    /// from the dropped flag to the stand the enemy carrier was heading for, D the stand-to-stand distance — a flag saved next
    /// to the enemy base pays the most. <c>None</c>: returns pay nothing (the reference server's 0).
    /// </summary>
    public CtfReturnScoring CtfReturn { get; set; } = CtfReturnScoring.ThreatScaled;

    /// <summary>
    /// Seconds before the same player can be paid again for taking the same flag from its stand: <b>30</b>. ASSUMPTION — an
    /// anti-farming bound (a carrier whose flag goes home at once could otherwise take it again for another 20 %).
    /// </summary>
    public int CtfTakeCooldownSeconds { get; set; } = 30;

    /// <summary>
    /// Self-destruction in a team mode costs this many battle points: <b>5</b>. VS (ru «Командный бой», «Захват флага»,
    /// «Контроль точек» 2015: "При самоуничтожении вы теряете 5 очков"). Battle score only: experience is never taken back
    /// (ASSUMPTION; only the Fandom wiki says so).
    /// </summary>
    public int SelfDestructScorePenalty { get; set; } = 5;

    /// <summary>Self-destruction takes this many kills off the player's count, every mode: <b>1</b>. VS ("и 1 фраг").</summary>
    public int SelfDestructKillPenalty { get; set; } = 1;

    /// <summary>
    /// In TDM a self-destruction also takes one kill off the player's team score. VS (ru «Командный бой» 2015: "ваша команда
    /// — 1 фраг"; «Контроль точек»: the CP team loses nothing). Bots are exempt (they did not exist in 2015).
    /// </summary>
    public bool SelfDestructTeamPenalty { get; set; } = true;

    /// <summary>
    /// Premium account: <b>+50 %</b> experience on top of the points, to the account only, never to the battle score. VP
    /// (tankionline.com 2015-10-20 "Premium accounts"; kept at +50 % for experience on 2015-11-11 while crystals went to
    /// +100 % — that crystal bonus is <see cref="PremiumCrystalMultiplier"/>).
    /// </summary>
    public int PremiumXpPercent { get; set; } = 50;

    /// <summary>
    /// Premium account: a premium player's battle prize is multiplied by <b>2</b> (owner request of 2026-10-25: the RSC premium,
    /// <c>Battle.kt:576</c>; the 2015-11-11 "+100 % crystals" above). Judged at the round's end; the total is credited and the results
    /// row shows the extra part as <c>premiumBonus</c> (WebSocketHub.PublishFinishAsync). Values below 1 read as 1 (no bonus).
    /// </summary>
    public int PremiumCrystalMultiplier { get; set; } = 2;

    /// <summary>
    /// A further experience bonus in percent on every point, added to the Premium one: <b>0</b>. The hook for 2015's score
    /// multiplier passes (30 / 50 / 100 %, VP Update 331), which this game does not sell.
    /// </summary>
    public int ExtraXpPercent { get; set; }

    /// <summary>
    /// Destroying a bot gives experience like destroying a player: <b>true</b> (owner decision of 2026-10-15). Bots did not exist
    /// in 2015. False keeps the battle points of a bot victim off the account.
    /// </summary>
    public bool BotsGiveXp { get; set; } = true;

    /// <summary>
    /// How often earned experience is written to the database, in ms: <b>1 000</b> (ASSUMPTION; the original credited it at
    /// once). 0 turns the timer off — the tests flush by hand.
    /// </summary>
    public int FlushIntervalMs { get; set; } = 1_000;
}

/// <summary>How a CTF flag return by touch is scored (<see cref="ExperienceOptions.CtfReturn"/>).</summary>
public enum CtfReturnScoring
{
    /// <summary>Half the full wipe, scaled by how close the flag was to being captured (ASSUMPTION).</summary>
    ThreatScaled,

    /// <summary>Nothing.</summary>
    None,
}
