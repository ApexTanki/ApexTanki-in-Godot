namespace Arena.Server.Persistence;

/// <summary>
/// The outcome of <see cref="PlayerRepository.ApplyBattleXpAsync"/> (docs/EXPERIENCE_2015.md §6): the row before and after,
/// the points and the Premium bonus that were new (events above the stored watermarks), the rank-up crystals credited with
/// them, and the watermark now stored per battle — what the ledger may forget.
/// </summary>
public sealed record BattleXpChange(
    PlayerRecord Before,
    PlayerRecord After,
    int BaseXp,
    int PremiumXp,
    int RewardCrystals,
    IReadOnlyDictionary<string, long> AppliedSeq)
{
    /// <summary>True when the account's experience moved.</summary>
    public bool Changed => After.TotalXp != Before.TotalXp;
}
