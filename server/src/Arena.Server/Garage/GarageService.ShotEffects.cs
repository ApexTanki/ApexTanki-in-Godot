using Arena.Contracts.Realtime;
using Arena.Server.Persistence;

namespace Arena.Server.Garage;

public sealed partial class GarageService
{
    /// <summary>A shot color is cosmetic, independent of model skin, rank and modification. All colors are freely available even
    /// before the turret is purchased; an in-battle mount takes effect on the next spawn, without an equipment penalty.</summary>
    public async Task<GarageActionResult> MountShotEffectAsync(string playerId, string? itemId, string? effectId,
        CancellationToken cancellationToken)
    {
        var id = NormalizeId(itemId);
        if (id is null || !_catalog.TryGet(id, out var item) || item.Category != GarageCategories.Turret)
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        var requested = NormalizeId(effectId);
        var effect = requested is null ? null : ShotEffectCatalog.Find(requested);
        if (requested is not null && (effect is null || effect.TurretId != id))
            return GarageActionResult.Fail("shot_effect_not_owned");
        var outcome = await _repository.ExecuteAsync(playerId, async (tx, ct) =>
        {
            // All shot effects are free for every account (owner request, 22 October 2026).
            if (effect is not null)
                await tx.AddSkinAsync(effect.Id, GarageShotEffectSql.Bucket(id), ct).ConfigureAwait(false);
            await tx.MountSkinAsync(GarageShotEffectSql.Bucket(id), effect?.Id, ct).ConfigureAwait(false);
            return null;
        }, cancellationToken).ConfigureAwait(false);
        return ToResult(outcome);
    }
}
