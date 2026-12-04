namespace Arena.Server.Persistence;

/// <summary>
/// The outcome of <see cref="PlayerRepository.AddXpAsync"/> (<c>/addscore</c>, docs/CHAT_COMMANDS_SPEC.md §3.4): the row
/// before and after, whether the change was refused because the total would have gone below 0 (then
/// <paramref name="After"/> equals <paramref name="Before"/>), and the rank-up crystals credited with it.
/// </summary>
public sealed record XpChange(PlayerRecord Before, PlayerRecord After, bool Refused, int RewardCrystals);
