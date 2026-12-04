using Arena.Contracts.Realtime;
using Arena.Server.Battles;

namespace Arena.Server.Bots;

/// <summary>
/// A bot's mirror of its supply cooldowns (bot plan phase 12): the server stays the authority (CombatService's locks);
/// the mirror only keeps the bot from asking while the last answer still says no. A use's answer brings the cooldowns it
/// started, the supply's own and its dependents' (<see cref="SupplyActivation.Cooldowns"/>); a refusal holds that supply
/// off a little. The server clears a tank's locks when it dies, and so does <see cref="Clear"/> at a respawn.
/// </summary>
public sealed class BotSupplyClock
{
    /// <summary>ASSUMPTION (AI tuning): how long a refused supply waits before the bot asks again.</summary>
    private const double SoonRetrySeconds = 1, OtherRetrySeconds = 2, DisabledRetrySeconds = 60;

    private readonly Dictionary<string, double> _readyAt = new(StringComparer.Ordinal);

    public bool Ready(string itemId, double now) => !_readyAt.TryGetValue(itemId, out var at) || now >= at;

    /// <summary>What the server answered to the bot's use of <paramref name="itemId"/> at <paramref name="now"/> (null: no answer).</summary>
    public void Record(string itemId, SupplyUseOutcome? outcome, double now)
    {
        if (outcome?.Activation is { } activation)
        {
            foreach (var cooldown in activation.Cooldowns) Lock(cooldown.ItemId, now + (cooldown.DurationMs / 1000.0));
            return;
        }

        switch (outcome?.Error)
        {
            case ErrorCodes.SuppliesDisabled:
                foreach (var slot in SupplyRules.SlotOrder) Lock(slot, now + DisabledRetrySeconds);
                break;
            case ErrorCodes.TooSoon or ErrorCodes.HealthFull or null:
                Lock(itemId, now + SoonRetrySeconds);
                break;
            default:
                Lock(itemId, now + OtherRetrySeconds);
                break;
        }
    }

    public void Clear() => _readyAt.Clear();

    private void Lock(string itemId, double until)
    {
        if (!_readyAt.TryGetValue(itemId, out var at) || until > at) _readyAt[itemId] = until;
    }
}
