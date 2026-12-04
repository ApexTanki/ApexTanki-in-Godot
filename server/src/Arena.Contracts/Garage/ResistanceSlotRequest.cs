namespace Arena.Contracts.Garage;

/// <summary>
/// Body of <c>POST /api/garage/resistances/equip</c> (<c>{ itemId, slot? }</c>: the module, and the slot 0..2 it goes into,
/// the leftmost free one when omitted) and <c>POST /api/garage/resistances/unequip</c> (<c>{ slot }</c>)
/// (protection modules design notes).
/// </summary>
public sealed record ResistanceSlotRequest(string? ItemId = null, int? Slot = null);
