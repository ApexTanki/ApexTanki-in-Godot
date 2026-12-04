using Arena.Contracts.Garage;
using Arena.Server.Garage;
using Microsoft.Data.Sqlite;

namespace Arena.Server.Persistence;

/// <summary>
/// SQL of <c>garage_skins</c> (docs/GARAGE_2017_2019_SPEC.md §6.4, §6.6): the skins a player owns and which one each
/// turret or hull wears — TankiVerse's <c>user_skins(user_id, skin_id, mounted)</c>
/// (<c>TV\server-main\gtanks.sql:593-597</c>; <c>skin\user\UserSkin.java:15-30</c>). The mutations are
/// <see cref="GarageTransaction"/> extensions, so a purchase, a container grant and a mount run inside the one
/// <c>BEGIN IMMEDIATE</c> transaction of <see cref="GarageRepository.ExecuteAsync"/>.
/// </summary>
public static class GarageSkinSql
{
    /// <summary>
    /// <c>GarageState.skins</c> (§6.2): the owned skin ids in the order they were received and, per turret or hull id, the
    /// mounted one. A row the catalog no longer knows — an id that is not a skin, or not a skin of the item the row names —
    /// is not reported: the state never names a skin the catalog answer does not carry.
    /// </summary>
    public static async Task<GarageSkinsStateDto> ReadAsync(
        SqliteConnection connection,
        SqliteTransaction? transaction,
        string playerId,
        CancellationToken cancellationToken)
    {
        var owned = new List<string>();
        var mounted = new Dictionary<string, string>(StringComparer.Ordinal);
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT skin_id, item_id, mounted FROM garage_skins WHERE player_id = @player ORDER BY rowid;";
        command.Parameters.AddWithValue("@player", playerId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            var itemId = reader.GetString(1);
            if (GarageCatalog.SkinOfItemOrNull(reader.GetString(0), itemId) is not { } skinId)
            {
                continue;
            }

            owned.Add(skinId);
            if (reader.GetInt32(2) != 0)
            {
                mounted[itemId] = skinId;
            }
        }

        return owned.Count == 0 ? GarageSkinsStateDto.Empty : new GarageSkinsStateDto(owned, mounted);
    }

    /// <summary>True when the player owns <paramref name="skinId"/> (TankiVerse <c>userHaveSkin</c>).</summary>
    public static async Task<bool> OwnsSkinAsync(this GarageTransaction tx, string skinId, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        await using var command = tx.CreateCommand("SELECT 1 FROM garage_skins WHERE player_id = @player AND skin_id = @skin LIMIT 1;");
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        command.Parameters.AddWithValue("@skin", skinId);
        var value = await command.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return value is not null and not DBNull;
    }

    /// <summary>Ids of every skin the player owns (the container roll's "already owned" set).</summary>
    public static async Task<HashSet<string>> GetOwnedSkinIdsAsync(this GarageTransaction tx, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        var owned = new HashSet<string>(StringComparer.Ordinal);
        await using var command = tx.CreateCommand("SELECT skin_id FROM garage_skins WHERE player_id = @player;");
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            owned.Add(reader.GetString(0));
        }

        return owned;
    }

    /// <summary>
    /// Gives the player <paramref name="skinId"/> of <paramref name="itemId"/>, not mounted (TankiVerse <c>giveSkin</c>,
    /// <c>SkinSystem.java:58-71</c>, saves <c>mounted(false)</c>). A skin already owned is left as it is.
    /// </summary>
    public static async Task AddSkinAsync(this GarageTransaction tx, string skinId, string itemId, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        await using var command = tx.CreateCommand(
            "INSERT OR IGNORE INTO garage_skins (player_id, skin_id, item_id, mounted) VALUES (@player, @skin, @item, 0);");
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        command.Parameters.AddWithValue("@skin", skinId);
        command.Parameters.AddWithValue("@item", itemId);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// Makes <paramref name="skinId"/> the one skin <paramref name="itemId"/> wears: every other skin of the item is
    /// unmounted in the same statement (TankiVerse <c>equipSkin</c>: <c>unmountAllSkinsByItem</c>, then
    /// <c>mountSkin</c>, <c>SkinSystem.java:118-134</c>). Null unmounts them all — the standard look
    /// (<c>unmountAllSkinsByItem</c>, <c>:73-81</c>).
    /// </summary>
    public static async Task MountSkinAsync(this GarageTransaction tx, string itemId, string? skinId, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(tx);
        await using var command = tx.CreateCommand("""
            UPDATE garage_skins SET mounted = CASE WHEN skin_id = @skin THEN 1 ELSE 0 END
            WHERE player_id = @player AND item_id = @item;
            """);
        command.Parameters.AddWithValue("@player", tx.PlayerId);
        command.Parameters.AddWithValue("@item", itemId);
        command.Parameters.AddWithValue("@skin", (object?)skinId ?? DBNull.Value);
        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }
}
