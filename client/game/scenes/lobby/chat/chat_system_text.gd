class_name ChatSystemText
extends RefCounted
## The text of one chat system line: the server's reply to this client's own chat command (docs/CHAT_COMMANDS_SPEC.md
## §3.6 and §6.8). The lobby chat row (ChatMessageRow) and the battle chat (BattleChatOutput) both render through it,
## so the battle HUD does not depend on the lobby row class.
##
## The server sends a `code` (Arena.Contracts.Chat.ChatSystemCodes) and `text`, its English wording of that code
## (ChatSystemCodes.DefaultText). The client shows its own translation of the code and uses the server's text only when
## it has no key for the code. Lookup order (§3.6):
## - in battle: `BATTLE_CHAT_SYS_<CODE>`, then `CHAT_SYS_<CODE>`, then the fallback. The battle key exists only where the
##   reference's battle chat words a reply differently from its lobby: "Command unknown"
##   (TankiVerse server-main BattlefieldChatModel.java:87) against the lobby's "Unknown command" (ChatLobby.java:91);
## - in the lobby: `CHAT_SYS_<CODE>`, then the fallback.
## `<CODE>` is the code upper-cased. An empty code goes straight to the fallback.
##
## Static and stateless: a caller re-renders on NOTIFICATION_TRANSLATION_CHANGED by calling it again.

## Prefix of the battle chat's own wording of a code (strings.csv BATTLE_CHAT_SYS_*).
const BATTLE_KEY_PREFIX: String = "BATTLE_CHAT_SYS_"
## Prefix of the wording both chats share (strings.csv CHAT_SYS_*).
const KEY_PREFIX: String = "CHAT_SYS_"


## The text to show for a system line with [param code] and the server's [param fallback] text, in the current locale.
## [param in_battle] selects the battle chat's lookup (the `BATTLE_CHAT_SYS_` key first).
static func text_for(code: String, fallback: String, in_battle: bool) -> String:
	if code.is_empty():
		return fallback
	var suffix: String = code.to_upper()
	if in_battle:
		var battle_text: String = _translation_of(BATTLE_KEY_PREFIX + suffix)
		if not battle_text.is_empty():
			return battle_text
	var shared_text: String = _translation_of(KEY_PREFIX + suffix)
	if not shared_text.is_empty():
		return shared_text
	return fallback


## The current locale's text of [param key], or "" when no loaded translation has the key (TranslationServer answers a
## missing key with the key itself).
static func _translation_of(key: String) -> String:
	var translated: String = String(TranslationServer.translate(key))
	if translated == key:
		return ""
	return translated
