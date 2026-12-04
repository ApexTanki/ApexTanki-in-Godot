extends RefCounted
## A shell turret's flight numbers, for the bot worker and its weapon bridge. They are the weapon's own, read through
## the family-neutral [WeaponStats] accessors (docs/RSC_PORT_SPEC.md §3.3, §3.9): RSC twins `speed` /
## `min_damage_radius` / `shellRadius`, RSC ricochet `shellSpeed` / `shotDistance` / `shellRadius`, TankiVerse hammer
## `shot_speed` / `shot_range` / `shot_radius`. 0 speed and reach for a turret with no shell.

static func speed(stats: WeaponStats) -> float:
	return stats.shell_speed_mps()

static func reach(stats: WeaponStats) -> float:
	return stats.shell_range_m()

static func radius(stats: WeaponStats) -> float:
	var value: float = stats.shell_radius_m()
	return value if value > 0.0 else .2
