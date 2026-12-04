using Microsoft.Data.Sqlite;

namespace Arena.Server.Persistence;

/// <summary>
/// The three protection-module slots, <c>garage_resistance_slots</c> (protection modules design notes):
/// one row per filled slot, a module in one slot at most. Published as <c>GarageStateDto.Resistances</c>, always three entries,
/// null for an empty slot.
/// </summary>
public static class GarageResistanceSql
{
    /// <summary>The slot count of the 2018 garage.</summary>
    public const int SlotCount = 3;

    /// <summary>The slots in order, null where empty.</summary>
    public static async Task<string?[]> ReadAsync(
        SqliteConnection connection, SqliteTransaction? transaction, string playerId, CancellationToken cancellationToken)
    {
        var slots = new string?[SlotCount];
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT slot, item_id FROM garage_resistance_slots WHERE player_id = @player;";
        command.Parameters.AddWithValue("@player", playerId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            var slot = reader.GetInt32(0);
            if (slot is >= 0 and < SlotCount)
            {
                slots[slot] = reader.GetString(1);
            }
        }

        return slots;
    }

    /// <summary>Puts <paramref name="itemId"/> into <paramref name="slot"/> (replacing what was there), or empties it when null.</summary>
    public static async Task SetAsync(
        SqliteConnection connection, SqliteTransaction transaction, string playerId, int slot, string? itemId, CancellationToken cancellationToken)
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = itemId is null
            ? "DELETE FROM garage_resistance_slots WHERE player_id = @player AND slot = @slot;"
            : """
              INSERT INTO garage_resistance_slots (player_id, slot, item_id) VALUES (@player, @slot, @item)
              ON CONFLICT (player_id, slot) DO UPDATE SET item_id = excluded.item_id;
              """;
        command.Parameters.AddWithValue("@player", playerId);
        command.Parameters.AddWithValue("@slot", slot);
        if (itemId is not null)
        {
            command.Parameters.AddWithValue("@item", itemId);
        }

        await command.ExecuteNonQueryAsync(cancellationToken).ConfigureAwait(false);
    }
}
