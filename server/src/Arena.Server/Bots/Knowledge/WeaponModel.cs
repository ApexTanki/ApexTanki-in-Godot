namespace Arena.Server.Bots;

/// <summary>Where a turret fights (the Tanki Online wiki's weapon categories).</summary>
public enum BotRangeClass { Melee, Short, Medium, Long }

/// <summary>How a turret delivers its damage.</summary>
public enum BotDelivery { Hitscan, Projectile, Splash, ChargedBeam, Scope, Stream, Spinup, Lock }

/// <summary>Whether a turret fires single shots between reloads or holds its trigger.</summary>
public enum BotRhythm { Burst, Sustained }

/// <summary>A hull's weight class.</summary>
public enum BotHullWeight { Light, Medium, Heavy }

/// <summary>
/// One turret at one modification as the bots know it: its role (bot_knowledge.json) and the garage catalog's numbers —
/// the damage roll, the reload, and the turret's rotation speed and acceleration in radians.
/// </summary>
public sealed record BotWeaponModel(string TurretId, int Modification, BotRangeClass Range, BotDelivery Delivery, BotRhythm Rhythm,
    IReadOnlyList<string> Traits, double DamageMin, double DamageMax, double ReloadSeconds, double TurnSpeedRadians,
    double TurnAccelerationRadians);

/// <summary>One hull at one modification as the bots know it: its weight class and the catalog's armour (health) and top speed.</summary>
public sealed record BotHullModel(string HullId, int Modification, BotHullWeight Weight, double Armor, double Speed);
