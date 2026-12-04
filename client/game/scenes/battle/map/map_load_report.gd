class_name MapLoadReport
extends RefCounted
## Problems collected while a map loads. Errors stop the load; warnings never do.
##
## Identical warnings are counted instead of repeated, so a texture missing from 120 tiles is one
## line with a count, and the Output panel stays readable on large maps.
##
## THREADS. A report is not thread-safe: [member _printed_warnings] is static and add_warning() prints.
## A WorkerThreadPool task therefore gets its own report made with [method deferred] — it only records,
## touches no static and prints nothing — and the main thread folds it into the load's report with
## [method merge], which prints and de-duplicates exactly as a direct add_warning() would have
## (docs/MAP_LOADER.md "How a map loads").

## Distinct warnings kept (and printed); further distinct ones are only counted.
const MAX_DISTINCT_WARNINGS: int = 200
## Distinct warning texts remembered as already printed in this process (see [member _printed_warnings]).
const MAX_PRINTED_WARNINGS: int = 1000

var errors: PackedStringArray = PackedStringArray()
var warnings: PackedStringArray = PackedStringArray()

## Warning text -> number of times it was reported.
var _warning_counts: Dictionary = {}
var _dropped_warning_count: int = 0
## True for a worker task's report: record only, never print, never read or write the static state.
var _deferred: bool = false

## Warning texts already printed by any report of this process. A map's data warnings are the same on every load of that
## map, so each is printed on its first load only; every report still keeps and counts all of its own (perf pass C4:
## two of them per battle were the whole per-cycle growth of the editor logger queue, which nothing drains without a
## debugger — tools/soak_check.gd, logger_pending +2 per cycle).
static var _printed_warnings: Dictionary = {}


## A report for one WorkerThreadPool task: it records errors and warnings and does nothing else, so
## several of them can be written on several threads at once. Fold it into the load's report with
## [method merge] on the main thread.
static func deferred() -> MapLoadReport:
	var report: MapLoadReport = MapLoadReport.new()
	report._deferred = true
	return report


func add_error(message: String) -> void:
	errors.append(message)
	if _deferred:
		return
	push_error("MapLoader: " + message)


func add_warning(message: String) -> void:
	_add_warning_counted(message, 1)


## Takes every error and warning of [param other] (a task's deferred report, or any report) into this
## one, with their repeat counts, printing each distinct warning as add_warning() would have. Main
## thread only, like every other call on a non-deferred report.
func merge(other: MapLoadReport) -> void:
	if other == null or other == self:
		return
	for message: String in other.errors:
		add_error(message)
	for message: String in other.warnings:
		_add_warning_counted(message, other.warning_count(message))
	_dropped_warning_count += other._dropped_warning_count


func has_errors() -> bool:
	return not errors.is_empty()


## Number of times `message` was reported (0 when never).
func warning_count(message: String) -> int:
	return int(_warning_counts.get(message, 0))


## Multi-line human-readable summary: errors, then warnings with repeat counts.
func summary() -> String:
	var lines: PackedStringArray = PackedStringArray()
	lines.append("%d error(s), %d distinct warning(s)" % [errors.size(), warnings.size()])
	for message: String in errors:
		lines.append("  ERROR  " + message)
	for message: String in warnings:
		var count: int = warning_count(message)
		lines.append("  WARN   %s%s" % [message, "" if count <= 1 else " (x%d)" % count])
	if _dropped_warning_count > 0:
		lines.append("  ... %d more distinct warning(s) not listed" % _dropped_warning_count)
	return "\n".join(lines)


func _add_warning_counted(message: String, count: int) -> void:
	if count <= 0:
		return
	if _warning_counts.has(message):
		_warning_counts[message] = int(_warning_counts[message]) + count
		return
	if warnings.size() >= MAX_DISTINCT_WARNINGS:
		_dropped_warning_count += 1
		return
	_warning_counts[message] = count
	warnings.append(message)
	if _deferred:
		return
	if _printed_warnings.has(message):
		return
	if _printed_warnings.size() < MAX_PRINTED_WARNINGS:
		_printed_warnings[message] = true
	push_warning("MapLoader: " + message)
