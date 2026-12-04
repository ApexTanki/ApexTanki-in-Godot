class_name PremiumFormat
extends RefCounted
## Premium account helpers without a node (owner request of 2026-10-25; docs/UI_SPEC.md "Premium account"): the time-left
## text and the "about to expire" warning's once-per-expiry memory. tools/premium_check.gd tests them directly.

## RSC `reminderCompletionPremiumTime` (86 400 s): the warning comes once premium has a day or less left.
const SOON_SECONDS: int = 86400
## Where the warning remembers which expiry it already warned about, per player (a ConfigFile in user://).
const ALERTS_PATH: String = "user://premium_alerts.cfg"
const SOON_SECTION: String = "soon_warned"


## The time left as the reference's countdowns print it (GarageFormat.duration, RSC TimeFormatter): the largest unit and
## the one below it — "12d 4h", "3h 20m", "5m 12s". "" for no time left.
static func time_left(seconds: int) -> String:
	return GarageFormat.duration(maxi(seconds, 0))


## Whether the "about to expire" warning is due: premium is on with [constant SOON_SECONDS] or less left and the warning
## has not yet been given for this expiry ([param until_utc] differs from [param warned_until], the one remembered).
## A premium extended after the warning has a new expiry, so it is warned about again when it nears its end.
static func should_warn_soon(seconds_left: int, until_utc: String, warned_until: String) -> bool:
	if seconds_left <= 0 or seconds_left > SOON_SECONDS or until_utc.is_empty():
		return false
	return warned_until != until_utc


## The expiry [param player_id] was last warned about ("" = none), from [param path].
static func warned_until(player_id: String, path: String = ALERTS_PATH) -> String:
	if player_id.is_empty():
		return ""
	var config: ConfigFile = ConfigFile.new()
	if config.load(path) != OK:
		return ""
	return str(config.get_value(SOON_SECTION, player_id, ""))


## Remembers that [param player_id] was warned about [param until_utc] (kept across logins, so a player is not warned
## again at every login of the last day).
static func remember_warned(player_id: String, until_utc: String, path: String = ALERTS_PATH) -> void:
	if player_id.is_empty() or until_utc.is_empty():
		return
	var config: ConfigFile = ConfigFile.new()
	# A missing or unreadable file starts empty; anything else in it is kept.
	config.load(path)
	config.set_value(SOON_SECTION, player_id, until_utc)
	var error: Error = config.save(path)
	if error != OK:
		push_warning("PremiumFormat: could not save %s (error %d)." % [path, error])
