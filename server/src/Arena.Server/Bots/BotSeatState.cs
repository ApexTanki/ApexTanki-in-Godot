namespace Arena.Server.Bots;

/// <summary>
/// What the server keeps between ticks for one seated bot to send what a human's client sends for itself: its supply
/// requests' numbering and its contacts with mines and flags. One bot's, touched under its battle's gate only.
/// </summary>
public sealed class BotSeatState
{
    /// <summary>
    /// A touch the bot still makes is sent again after this long — the human client's <c>TOUCH_REARM_MS</c> for mines and
    /// flags (mine_field.gd, objective_field.gd; an ASSUMPTION there, the reference never re-sends).
    /// </summary>
    public const int TouchRearmMs = 1000;

    /// <summary>When (the brain's clock, seconds) the bot may next change its loadout between lives (bot plan phase 16).</summary>
    public double LoadoutChangeAt { get; set; }

    private readonly Dictionary<string, (string Target, long AtMs)> _contacts = new(StringComparer.Ordinal);
    private int _supplySeq;

    /// <summary>The next <c>seq</c> of the bot's <c>battle.supply.use</c>.</summary>
    public int NextSupplySeq() => ++_supplySeq;

    private IReadOnlyList<Arena.Contracts.Realtime.Vector3Dto> _searchPoints = [];

    /// <summary>
    /// The worker sends a bot's search points once per navigation component (bot plan phase 10): a view without them gets
    /// the last ones, so the team coordinator and the brain always see a list.
    /// </summary>
    public BotObservation WithSearchPoints(BotObservation view)
    {
        if (view.SearchPoints is null) return view with { SearchPoints = _searchPoints };
        _searchPoints = view.SearchPoints;
        return view;
    }

    /// <summary>
    /// Whether the bot sends a touch of <paramref name="target"/> on <paramref name="channel"/> (one per mine field or flag)
    /// at <paramref name="nowMs"/>: when a contact starts, then once per <see cref="TouchRearmMs"/> while it lasts. A null
    /// target ends the channel's contact, so the next one is sent at once.
    /// </summary>
    public bool ShouldTouch(string channel, string? target, long nowMs)
    {
        if (target is null)
        {
            _contacts.Remove(channel);
            return false;
        }

        if (_contacts.TryGetValue(channel, out var last) && last.Target == target && nowMs - last.AtMs < TouchRearmMs) return false;
        _contacts[channel] = (target, nowMs);
        return true;
    }
}
