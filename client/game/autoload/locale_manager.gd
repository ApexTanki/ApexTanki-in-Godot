extends Node
## LocaleManager — the single place that switches the UI language.
## Applies the persisted locale on startup, validates requested locales,
## persists changes through SettingsStore and announces them on EventBus.

## Display names are never translated.
const SUPPORTED_LOCALES: Dictionary = { "en": "English", "ru": "Русский" }
const FALLBACK_LOCALE: String = "en"

var _current_locale: String = FALLBACK_LOCALE


func _ready() -> void:
	var saved_locale: String = SettingsStore.get_locale()
	if not SUPPORTED_LOCALES.has(saved_locale):
		saved_locale = FALLBACK_LOCALE
	_current_locale = saved_locale
	TranslationServer.set_locale(saved_locale)


func get_locale() -> String:
	return _current_locale


func set_locale(locale: String) -> void:
	if not SUPPORTED_LOCALES.has(locale):
		push_warning("LocaleManager: unsupported locale '%s' ignored." % locale)
		return
	_current_locale = locale
	TranslationServer.set_locale(locale)
	SettingsStore.set_locale(locale)
	EventBus.locale_changed.emit(locale)


func get_display_name(locale: String) -> String:
	var display_name: Variant = SUPPORTED_LOCALES.get(locale, "")
	if typeof(display_name) != TYPE_STRING:
		return locale
	var text_value: String = display_name
	if text_value.is_empty():
		return locale
	return text_value
