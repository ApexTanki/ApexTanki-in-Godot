namespace Arena.Contracts.Players;

/// <summary>
/// Rank reference (docs/RANKS.md): <c>id</c> is the lowercase identifier ("recruit" … "legend"), <c>name</c> the English
/// name, <c>legendLevel</c> 0 for every non-Legend rank and 1 for Legend, the top rank (there are no numbered Legends; the
/// field only stays on the wire for older clients).
/// </summary>
public sealed record RankDto(string Id, string Name, int LegendLevel = 0);
