using Arena.Contracts.Realtime;
using Arena.Server.Persistence;

namespace Arena.Server.Garage;

/// <summary>
/// The three protection-module slots of the 2018 garage (protection modules design notes;
/// tankionline.fandom.com/wiki/Protection_Modules): Equip puts a module into the leftmost free slot, a slot given by the client
/// takes the module in place of what was there, an occupied slot empties on unequip, and a module sits in one slot at most.
/// </summary>
public sealed partial class GarageService
{
    /// <summary>
    /// POST /api/garage/resistances/equip: puts the owned module <paramref name="itemId"/> into <paramref name="slot"/> (0..2,
    /// replacing what was there), or into the leftmost free slot when null (<c>resistance_slots_full</c> when none is). A module
    /// already in a slot is <c>resistance_already_equipped</c>, unless it is asked into the slot it already fills.
    /// </summary>
    public async Task<GarageActionResult> EquipResistanceAsync(
        string playerId, string? itemId, int? slot, CancellationToken cancellationToken)
    {
        var id = NormalizeId(itemId);
        if (id is null || slot is < 0 or >= GarageResistanceSql.SlotCount)
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        if (!_catalog.TryGet(id, out var item))
        {
            return GarageActionResult.Fail(ErrorCodes.ItemNotFound);
        }

        if (item.Category != GarageCategories.Resistance)
        {
            return GarageActionResult.Fail(ErrorCodes.NotEquippable);
        }

        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                if (await tx.GetOwnedModificationAsync(item.Id, ct).ConfigureAwait(false) is null)
                {
                    return ErrorCodes.NotOwned;
                }

                var slots = await tx.GetResistanceSlotsAsync(ct).ConfigureAwait(false);
                var current = Array.IndexOf(slots, item.Id);
                if (current >= 0)
                {
                    return slot is null || slot == current ? null : ErrorCodes.ResistanceAlreadyEquipped;
                }

                return await MountResistanceAsync(tx, item.Id, slot, ct).ConfigureAwait(false)
                    ? null
                    : ErrorCodes.ResistanceSlotsFull;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    /// <summary>POST /api/garage/resistances/unequip: empties <paramref name="slot"/> (0..2); an empty slot stays empty.</summary>
    public async Task<GarageActionResult> UnequipResistanceAsync(string playerId, int? slot, CancellationToken cancellationToken)
    {
        if (slot is not (>= 0 and < GarageResistanceSql.SlotCount))
        {
            return GarageActionResult.Fail(ErrorCodes.InvalidPayload);
        }

        var outcome = await _repository.ExecuteAsync(
            playerId,
            async (tx, ct) =>
            {
                await tx.SetResistanceSlotAsync(slot.Value, null, ct).ConfigureAwait(false);
                return null;
            },
            cancellationToken).ConfigureAwait(false);

        return ToResult(outcome);
    }

    /// <summary>
    /// Mounts <paramref name="itemId"/> into <paramref name="slot"/>, or into the leftmost free slot when null. True when it
    /// sits in a slot afterwards (already being in one counts); false only when no slot is free.
    /// </summary>
    private static async Task<bool> MountResistanceAsync(GarageTransaction tx, string itemId, int? slot, CancellationToken ct)
    {
        var slots = await tx.GetResistanceSlotsAsync(ct).ConfigureAwait(false);
        if (Array.IndexOf(slots, itemId) >= 0)
        {
            return true;
        }

        var target = slot ?? Array.IndexOf(slots, null);
        if (target < 0)
        {
            return false;
        }

        await tx.SetResistanceSlotAsync(target, itemId, ct).ConfigureAwait(false);
        return true;
    }
}
