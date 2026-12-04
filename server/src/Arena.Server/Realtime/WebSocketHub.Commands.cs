using Arena.Contracts.Chat;
using Arena.Contracts.Realtime;
using Arena.Server.Battles;
using Arena.Server.Chat;
using Arena.Server.Players;

namespace Arena.Server.Realtime;

/// <summary>
/// Chat commands, shared by the lobby chat (<c>chat.send</c>) and the battle chat (<c>battle.chat.send</c>) —
/// docs/CHAT_COMMANDS_SPEC.md §3; owner request of 2026-09-24: "/addcry for adding crystals, /addscore for rank xp,
/// /dropgold for dropping gold into the maps". A port of the reference's command branch of both chats
/// (server-main BattlefieldChatModel.java:72-195, ChatLobby.java:85-224, :516-532) with the owner's overrides: every
/// player may use <c>/addcry</c> and <c>/addscore</c>, <c>/dropgold</c> is for admins (<see cref="ChatCommandPolicy"/>),
/// and <c>/addscore N</c> adds exactly N XP (<see cref="ScoreRules"/>).
/// <para>
/// Order of checks (§3.2): the rate window and the length (<see cref="ChatService.TryConsume"/>, an <c>error</c> envelope
/// as the lobby answers today), the parse, the role read from the database on every command (no cache, so a
/// <c>set-role</c> applies without a reconnect, A39), the permission (a refused command looks exactly like an unknown
/// one, A3), then the command. A command is never broadcast, never in <c>chat.history</c> and never shown to anyone but
/// the sender; a successful one sends no text reply — the feedback is <c>profile.updated</c> or the gold line.
/// </para>
/// </summary>
public sealed partial class WebSocketHub
{
    /// <summary>Which chat a command was typed in: it picks the reply's envelope and the error's <c>requestType</c>.</summary>
    private enum ChatChannel
    {
        Lobby,
        Battle,
    }

    /// <summary>
    /// Runs one chat command end to end (§3.2-§3.5). <paramref name="battleId"/> is the sender's battle for the battle
    /// channel, null for the lobby. One <c>LogInformation</c> per command that passed the rate window.
    /// </summary>
    private async Task HandleChatCommandAsync(
        PlayerConnection connection,
        string? rawText,
        ChatChannel channel,
        string? battleId,
        CancellationToken cancellationToken)
    {
        var requestType = channel == ChatChannel.Battle ? MessageTypes.BattleChatSend : MessageTypes.ChatSend;
        var refused = _chat.TryConsume(connection.PlayerId, rawText, out var text);
        if (refused is not null)
        {
            LogRefusal(requestType, refused, connection.PlayerId, string.Empty);
            await SendErrorAsync(connection, refused, requestType, cancellationToken).ConfigureAwait(false);
            return;
        }

        var command = ChatCommandParser.Parse(text);
        var record = await _players.GetByIdAsync(connection.PlayerId, cancellationToken).ConfigureAwait(false);
        if (record is null)
        {
            _logger.LogWarning("Chat command /{Name} from {PlayerId} ({Channel}): no account row; ignored",
                command.Name, connection.PlayerId, channel);
            return;
        }

        string outcome;
        if (!ChatCommandPolicy.IsAllowed(command.Name, record.Role, _chat.OpenDevCommands))
        {
            outcome = ChatSystemCodes.UnknownCommand;
            await SendChatReplyAsync(connection, channel, battleId, outcome, cancellationToken).ConfigureAwait(false);
        }
        else
        {
            outcome = command.Name switch
            {
                ChatCommandNames.AddCry => await RunAddCryAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.AddScore => await RunAddScoreAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.DropGold => await RunDropGoldAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.DropCont => await RunDropContAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.AddPaint => await RunAddPaintAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.AddCont => await RunAddContAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.AddPrem => await RunAddPremAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.UnlockGarage => await RunUnlockGarageAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.AddBot => await RunAddBotAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                ChatCommandNames.RemoveBot => await RunRemoveBotAsync(connection, command, channel, battleId, cancellationToken).ConfigureAwait(false),
                // IsAllowed admits only the names above; kept so a future policy entry cannot fall through silently.
                _ => await ReplyAsync(ChatSystemCodes.UnknownCommand).ConfigureAwait(false),
            };
        }

        _logger.LogInformation("Chat command /{Name} from {PlayerId} ({Channel}): {Outcome}",
            command.Name, connection.PlayerId, channel, outcome);

        async Task<string> ReplyAsync(string code)
        {
            await SendChatReplyAsync(connection, channel, battleId, code, cancellationToken).ConfigureAwait(false);
            return code;
        }
    }

    /// <summary>
    /// <c>/addcry &lt;amount&gt;</c> (§3.3): <c>crystals = clamp(crystals + amount, 0, int.MaxValue)</c>, the reference lobby's
    /// semantics (ChatLobby.java:528-532, User.java:181-190) in both chats, so a negative amount removes crystals
    /// (ASSUMPTION A4: the battle's <c>&lt;= 0 → Integer.MAX_VALUE</c>, BattlefieldChatModel.java:108-110, is not ported).
    /// Answers <c>profile.updated</c> — the reference's <c>lobby;add_crystall;&lt;total&gt;</c> (TanksServices.java:87-100).
    /// </summary>
    private async Task<string> RunAddCryAsync(
        PlayerConnection connection, ChatCommand command, ChatChannel channel, string? battleId, CancellationToken cancellationToken)
    {
        var invalid = ReadAmount(command, out var amount);
        if (invalid is not null)
        {
            await SendChatReplyAsync(connection, channel, battleId, invalid, cancellationToken).ConfigureAwait(false);
            return invalid;
        }

        var updated = await _players.AdjustCrystalsAsync(connection.PlayerId, amount, cancellationToken).ConfigureAwait(false);
        if (updated is null)
        {
            return "no account row";
        }

        await SendAsync(connection, MessageTypes.ProfileUpdated, new ProfileUpdatedPayload(updated.ToProfile(_timeProvider.GetUtcNow().UtcDateTime)), cancellationToken)
            .ConfigureAwait(false);
        return $"ok, crystals {updated.Crystals}";
    }

    /// <summary>
    /// <c>/addscore &lt;amount&gt;</c> (§3.4): exactly N XP — the owner's override of the reference's ×2 (A9) — refused with
    /// <c>negative_experience</c> when the total would go below 0 (ChatLobby.java:519-523), with the reference's rank-up
    /// crystals credited in the same transaction (TanksServices.java:73-76, A11). Answers <c>profile.updated</c> (for
    /// <c>update_rang</c>, <c>update_rang_progress</c> and <c>add_score</c>, TanksServices.java:76-83); when the rank index
    /// changed and the sender sits in a battle, their roster row is re-stamped and <c>battle.upserted</c> goes out (A14).
    /// Neither the battle score nor the prize split changes (A13), and there is no level-up effect (A12).
    /// </summary>
    private async Task<string> RunAddScoreAsync(
        PlayerConnection connection, ChatCommand command, ChatChannel channel, string? battleId, CancellationToken cancellationToken)
    {
        var invalid = ReadAmount(command, out var amount);
        if (invalid is not null)
        {
            await SendChatReplyAsync(connection, channel, battleId, invalid, cancellationToken).ConfigureAwait(false);
            return invalid;
        }

        var change = await _players.AddXpAsync(connection.PlayerId, amount, cancellationToken).ConfigureAwait(false);
        if (change is null)
        {
            return "no account row";
        }

        if (change.Refused)
        {
            await SendChatReplyAsync(connection, channel, battleId, ChatSystemCodes.NegativeExperience, cancellationToken)
                .ConfigureAwait(false);
            return ChatSystemCodes.NegativeExperience;
        }

        // profile.updated, profile.rank.up when the rank rose (docs/EXPERIENCE_2015.md §7), and the roster's rank when it
        // changed — to the lobby and the battle's own members (perf pass S2; deviation from the build design's §3.4 / A43,
        // which named `_registry.BroadcastAsync` to every connection, docs/CHAT_COMMANDS_SPEC.md §3.4).
        await PublishProgressAsync(
            connection.PlayerId, change.Before.TotalXp, change.After.ToProfile(_timeProvider.GetUtcNow().UtcDateTime), change.RewardCrystals, RankUpSources.AddScore)
            .ConfigureAwait(false);

        var rankBefore = Progression.RankIndexForTotalXp(change.Before.TotalXp);
        var rankAfter = Progression.RankIndexForTotalXp(change.After.TotalXp);
        return $"ok, total xp {change.After.TotalXp}, rank {rankBefore} -> {rankAfter}, reward {change.RewardCrystals}";
    }

    /// <summary>
    /// <c>/dropgold [count]</c> (§3.5), the reference's <c>/spawngold N</c> (BattlefieldChatModel.java:190-195): up to
    /// <c>count</c> (default 1) gold boxes, each into a free gold region picked at random, with the fund gold's "soon" line and
    /// 28 s drop (<see cref="GoldBoxService.SpawnGold"/>), published at once. ASSUMPTION A15: the replies for the lobby, the
    /// finish window and "no free region" — which a battle whose Goldboxes setting is Off gets too, while one with only its
    /// Bonus boxes off still drops gold (owner request of 2026-09-30) — where the reference is silent, NPEs or answers
    /// <c>[SERVER]: Unknown command!</c>; a partial drop is silent.
    /// </summary>
    private async Task<string> RunDropGoldAsync(
        PlayerConnection connection, ChatCommand command, ChatChannel channel, string? battleId, CancellationToken cancellationToken)
    {
        if (channel != ChatChannel.Battle || battleId is null)
        {
            return await ReplyAsync(ChatSystemCodes.NotInBattle).ConfigureAwait(false);
        }

        var count = 1;
        if (command.Args.Count > 0 && (!ChatCommandParser.TryParseInt(command.Args[0], out count) || count < 1))
        {
            return await ReplyAsync(ChatSystemCodes.InvalidNumber).ConfigureAwait(false);
        }

        var battle = _battles.TryGet(battleId);
        if (battle is null)
        {
            return await ReplyAsync(ChatSystemCodes.NotInBattle).ConfigureAwait(false);
        }

        // No bonus-boxes check here: a gold box is not a bonus box. The battle's Goldboxes setting alone decides whether gold
        // exists (GoldBoxService.ApplyFund / SpawnGold / ReserveSupplyDrop read only battle.GoldDropZones), so with the bonus
        // boxes off the command still announces gold, and with Goldboxes off SpawnGold answers 0 (no_gold_region below).

        // The finish window: the port cancels announced gold at a finish (DECISIONS P3), so a gold announced now would
        // leak into the next round.
        if (_rounds.IsFinished(battleId))
        {
            return await ReplyAsync(ChatSystemCodes.RoundFinished).ConfigureAwait(false);
        }

        var announced = _gold.SpawnGold(battle, count);
        if (announced == 0)
        {
            return await ReplyAsync(ChatSystemCodes.NoGoldRegion).ConfigureAwait(false);
        }

        // At once, without waiting for the 100 ms gold clock; the publish gate keeps these in order with its events.
        await PublishGoldEventsAsync().ConfigureAwait(false);
        return $"ok, announced {announced} of {count}";

        async Task<string> ReplyAsync(string code)
        {
            await SendChatReplyAsync(connection, channel, battleId, code, cancellationToken).ConfigureAwait(false);
            return code;
        }
    }

    /// <summary>
    /// <c>/dropcont [count]</c> (owner request of 2026-10-14, docs/CHAT_COMMANDS_SPEC.md §3.10): <see cref="RunDropGoldAsync"/> for
    /// containers — up to <c>count</c> (default 1) of them, each into a free gold region picked at random with the container's
    /// "soon" line and siren and the 28 s drop (<see cref="GoldBoxService.SpawnContainer"/>), published at once. The same replies as
    /// <c>/dropgold</c>: <c>not_in_battle</c> in the lobby, <c>invalid_number</c>, <c>round_finished</c> in the finish window,
    /// <c>no_gold_region</c> when nothing was announced (no free region, a map without gold regions, Goldboxes Off); a partial drop is
    /// silent. Works for an administrator watching a battle too (the spectator chat routes its commands here).
    /// </summary>
    private async Task<string> RunDropContAsync(
        PlayerConnection connection, ChatCommand command, ChatChannel channel, string? battleId, CancellationToken cancellationToken)
    {
        if (channel != ChatChannel.Battle || battleId is null)
        {
            return await ReplyAsync(ChatSystemCodes.NotInBattle).ConfigureAwait(false);
        }

        var count = 1;
        if (command.Args.Count > 0 && (!ChatCommandParser.TryParseInt(command.Args[0], out count) || count < 1))
        {
            return await ReplyAsync(ChatSystemCodes.InvalidNumber).ConfigureAwait(false);
        }

        var battle = _battles.TryGet(battleId);
        if (battle is null)
        {
            return await ReplyAsync(ChatSystemCodes.NotInBattle).ConfigureAwait(false);
        }

        if (_rounds.IsFinished(battleId))
        {
            return await ReplyAsync(ChatSystemCodes.RoundFinished).ConfigureAwait(false);
        }

        var announced = _gold.SpawnContainer(battle, count);
        if (announced == 0)
        {
            return await ReplyAsync(ChatSystemCodes.NoGoldRegion).ConfigureAwait(false);
        }

        await PublishGoldEventsAsync().ConfigureAwait(false);
        return $"ok, announced {announced} of {count} containers";

        async Task<string> ReplyAsync(string code)
        {
            await SendChatReplyAsync(connection, channel, battleId, code, cancellationToken).ConfigureAwait(false);
            return code;
        }
    }

    /// <summary>
    /// The amount of <c>/addcry</c> and <c>/addscore</c>: null and the value, <c>not_enough_arguments</c> without one (the
    /// battle's text, BattlefieldChatModel.java:103-106, :115-118; in the lobby a deviation, A5: the reference is silent,
    /// ChatLobby.java:517-518, :529-530) or <c>invalid_number</c> for a token that is not an integer (A4, A6).
    /// </summary>
    private static string? ReadAmount(ChatCommand command, out int amount)
    {
        amount = 0;
        if (command.Args.Count < 1)
        {
            return ChatSystemCodes.NotEnoughArguments;
        }

        return ChatCommandParser.TryParseInt(command.Args[0], out amount) ? null : ChatSystemCodes.InvalidNumber;
    }

    /// <summary>
    /// One system line to the sender only (§3.6): <c>chat.system</c> in the lobby, <c>battle.chat.system</c> in battle, each
    /// with the code and its English text (<see cref="ChatSystemCodes.DefaultText"/>) as the fallback of the client's key.
    /// </summary>
    private Task<bool> SendChatReplyAsync(
        PlayerConnection connection, ChatChannel channel, string? battleId, string code, CancellationToken cancellationToken,
        string? text = null)
    {
        if (channel == ChatChannel.Battle && battleId is not null)
        {
            return SendAsync(connection, MessageTypes.BattleChatSystem,
                new BattleChatSystemPayload(battleId, code, text ?? ChatSystemCodes.DefaultText(code, battle: true)), cancellationToken);
        }

        return SendAsync(connection, MessageTypes.ChatSystem,
            new ChatSystemPayload(code, text ?? ChatSystemCodes.DefaultText(code, battle: false)), cancellationToken);
    }
}
