class_name HolidayOccasion
extends RefCounted
## What the "Holiday" paint looks like today (owner request of 2026-10-14).
##
## The paint is described, in the game's own catalog, as "a unique and smart paint that can change its appearance
## depending on the occasion: on a regular day it is simply a gray and white, checkered texture, but when a holiday
## kicks in, its appearance changes dramatically". Its id stays [constant PAINT_ID] on the wire and in every garage
## record - what changes is which colour map and which garage picture the CLIENT draws for it, by the calendar:
##
##   * no occasion in force: the checkered `holiday/Absent.jpg` and the paint-can picture it always had;
##   * [constant HALLOWEEN] (October 1 through November 7, local date): `holiday/Halloween_RedBlack.png`, the generated
##     crimson/black pumpkin, bat and cobweb tile (512 x 512), and `holiday_halloween.webp`, its matching transparent
##     pumpkin-over-swatch garage picture (166 x 106). Sources and prompts live in client/gamedata/halloween_src;
##     tools/build_holiday_halloween.gd imports both (owner request of 2026-10-15). colormaps.json names the texture
##     as `holiday_halloween`.
##
## [b]The window.[/b] Halloween runs October 1 through November 7. It is one table, [constant OCCASIONS];
## a developer or a tool can force an occasion with [method force] ("" forces none) and go back to the calendar
## with [method follow_calendar]. Every client applies the rule on its own clock, so the paint is the occasion's
## on a machine whose date is inside the window and the checker on one outside it.
##
## Every call is a cheap dictionary read; nothing is cached across calls so a change of date or [method force] is
## seen at once by the next [method TankParts.colormap_file_name] / [method GarageFormat.paint_preview_path].

const PAINT_ID: String = "holiday"
const HALLOWEEN: String = "halloween"

## Occasion -> the colormaps.json id of its texture, its garage picture and its calendar window (inclusive,
## [month, day]). A window must not wrap over New Year; add two rows for that.
const OCCASIONS: Dictionary = {
	HALLOWEEN: {
		"colormap_id": "holiday_halloween",
		"preview": "res://assets/tankiverse/paints/tlvk/holiday_halloween.webp",
		"first": [10, 1],
		"last": [11, 7],
	},
}

static var _forced: String = ""
static var _is_forced: bool = false


## The occasion in force: a key of [constant OCCASIONS], or "" for none.
static func active_occasion() -> String:
	if _is_forced:
		return _forced
	var today: Dictionary = Time.get_date_dict_from_system()
	return occasion_on(int(today.get("month", 0)), int(today.get("day", 0)))


## The occasion whose window holds [param month] / [param day], "" when none does.
static func occasion_on(month: int, day: int) -> String:
	var stamp: int = month * 100 + day
	for occasion: String in OCCASIONS:
		var window: Dictionary = OCCASIONS[occasion]
		var first: Array = window["first"]
		var last: Array = window["last"]
		if stamp >= int(first[0]) * 100 + int(first[1]) and stamp <= int(last[0]) * 100 + int(last[1]):
			return occasion
	return ""


## Forces [param occasion] ("" = none) whatever the date is - for tools and checks.
static func force(occasion: String) -> void:
	_forced = occasion if OCCASIONS.has(occasion) else ""
	_is_forced = true


## Back to the calendar.
static func follow_calendar() -> void:
	_forced = ""
	_is_forced = false


## The colormaps.json id [param paint_id] is drawn with: the occasion's for the Holiday paint while one is in
## force, [param paint_id] itself for every other paint and for a Holiday paint on an ordinary day.
static func colormap_id(paint_id: String) -> String:
	if paint_id.to_lower() != PAINT_ID:
		return paint_id
	var occasion: String = active_occasion()
	if occasion.is_empty():
		return paint_id
	return String(Dictionary(OCCASIONS[occasion]).get("colormap_id", paint_id))


## The occasion's garage picture for the Holiday paint, "" for any other paint or when no occasion is in force.
static func preview_path(paint_id: String) -> String:
	if paint_id.to_lower() != PAINT_ID:
		return ""
	var occasion: String = active_occasion()
	if occasion.is_empty():
		return ""
	return String(Dictionary(OCCASIONS[occasion]).get("preview", ""))
