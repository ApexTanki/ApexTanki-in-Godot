using Arena.Contracts.Garage;
using Arena.Server.Garage;
using Microsoft.Data.Sqlite;

namespace Arena.Server.Persistence;

/// <summary>Shot cosmetics share the existing cosmetic ownership table but use a separate per-turret mount bucket.
/// A model skin and a shot effect can therefore be mounted together. No destructive database migration is required.</summary>
public static class GarageShotEffectSql
{
    public static string Bucket(string turretId) => "shot:" + turretId;

    public static async Task<GarageSkinsStateDto> ReadAsync(SqliteConnection connection, SqliteTransaction? transaction,
        string playerId, CancellationToken cancellationToken)
    {
        var owned = ShotEffectCatalog.All.Select(effect => effect.Id).ToArray();
        var mounted = new Dictionary<string, string>(StringComparer.Ordinal);
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT skin_id, item_id, mounted FROM garage_skins WHERE player_id = @player AND item_id LIKE 'shot:%' ORDER BY rowid;";
        command.Parameters.AddWithValue("@player", playerId);
        await using var reader = await command.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            var effect = ShotEffectCatalog.Find(reader.GetString(0));
            if (effect is null || reader.GetString(1) != Bucket(effect.TurretId)) continue;
            if (reader.GetInt32(2) != 0) mounted[effect.TurretId] = effect.Id;
        }
        return new GarageSkinsStateDto(owned, mounted);
    }
}
