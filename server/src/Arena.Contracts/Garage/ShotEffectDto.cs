namespace Arena.Contracts.Garage;

/// <summary>The independent shot-color slot introduced in November 2018; null selects the standard effect.</summary>
public sealed record MountShotEffectRequest(string ItemId, string? EffectId);
