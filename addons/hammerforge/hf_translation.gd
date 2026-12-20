@tool
class_name HFTranslation
extends RefCounted
## HammerForge's words in the editor's language (#1702).
##
## Its catalogs live in a translation domain of their own, `hammerforge`, so they
## never change one of the editor's words, and the editor's catalogs never change
## one of HammerForge's. Every surface the plugin puts in the editor's tree is
## given the domain with `adopt()`, and its controls look their text up there by
## themselves. Text put together in code goes through `t()` or `tn()` first, with
## named placeholders filled in after:
## `HFTranslation.t("Repeat: {command}").format({"command": label})`. A message
## the Console's log or the bridge reads too goes through `message()` instead,
## which keeps it English and lets the toast or the status line show `shown()`.
##
## Any `.po` file in `translations/` loads when the plugin starts, and a word a
## catalog does not have stays English. The Console's log, the bridge's replies
## and error codes are never looked up, so a bug report and an agent read the
## same words in every language. `docs/translating.md` is the contributor's page.

const DOMAIN := "hammerforge"
const CATALOGS := "res://addons/hammerforge/translations"
const EXTENSIONS := ["po", "mo"]
## The preference the language switch writes: which language HammerForge's words
## are shown in, `""` following the editor's own. See `LANGUAGE_CHOICES`.
const LANGUAGE_PREF := "ui_language"
## What the language switch offers: the editor's language, then the locales the
## plugin ships a catalog for. `LANGUAGE_LABELS` has the words it lists.
const LANGUAGE_CHOICES := ["", "en", "zh_CN"]
## How many messages `shown()` remembers. Far more than are on screen at once.
const SHOWN_LIMIT := 256

## Where `load_catalogs()` reads, and the language it shows: the editor's when
## empty. A test points these at its own and puts them back.
static var folder := CATALOGS
static var language := ""

## English message -> the same message in the language shown, for the messages
## `message()` and `message_n()` made that read differently. Oldest first.
static var _shown := {}


static func domain() -> TranslationDomain:
	return TranslationServer.get_or_add_domain(DOMAIN)


## Every catalog in `folder` into the domain, shown in `language` or else the
## editor's. Returns the locales loaded. The plugin calls this before it builds a
## control, since a control looks its text up as it enters the tree.
static func load_catalogs() -> PackedStringArray:
	var into := domain()
	into.clear()
	into.set_locale_override(language if language != "" else TranslationServer.get_tool_locale())
	var locales := PackedStringArray()
	if not DirAccess.dir_exists_absolute(folder):
		return locales
	var files := DirAccess.get_files_at(folder)
	files.sort()
	for file in files:
		if not EXTENSIONS.has(file.get_extension()):
			continue
		var path := folder.path_join(file)
		var catalog = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if not catalog is Translation and file.get_extension() == "po":
			# The editor imports a `.po` into a Translation the first time it sees
			# one, and a project that has just added its catalog, or a headless
			# run, gets here before that happened. Its text is read directly then.
			catalog = _read_po(path)
		if catalog is Translation:
			into.add_translation(catalog)
			locales.append((catalog as Translation).locale)
	return locales


## Show the catalogs in `code`: one of `LANGUAGE_CHOICES`, `""` being the
## editor's own language. Returns the locales loaded, most catalogs translating
## one message into one locale.
static func apply_language(code: String) -> PackedStringArray:
	language = code if LANGUAGE_CHOICES.has(code) else ""
	return load_catalogs()


## The choices of `LANGUAGE_CHOICES`, in the language now shown. A dropdown's
## items are handed to it as text, so the words are looked up here first.
static func language_labels() -> Array:
	return [t("Follow editor"), t("English"), t("中文")]


## Restart the plugin, so the words it baked into a control while building it are
## made again in the language now shown. A control reads its text as it enters the
## tree, so changing a catalog alone leaves the dock it already built in the old
## language. Done deferred, and from an object of its own: the plugin is freed by
## the restart, so a call made from the plugin itself would not finish.
static func schedule_reload() -> void:
	_reload_holder = HFTranslation.new()
	_reload_holder.call_deferred("_reload_plugin")


## Keeps the object `schedule_reload()` deferred its call on alive until it ran.
static var _reload_holder: HFTranslation = null


func _reload_plugin() -> void:
	_reload_holder = null
	if not Engine.is_editor_hint() or not EditorInterface:
		return
	for id in _plugin_ids():
		if not EditorInterface.is_plugin_enabled(id):
			continue
		EditorInterface.set_plugin_enabled(id, false)
		EditorInterface.set_plugin_enabled(id, true)
		return
	push_warning(
		"HammerForge could not reload itself after the language changed. "
		+ "Turn it off and on again under Project > Project Settings > Plugins."
	)


## The names `EditorInterface` knows this plugin by. Its name is its directory's
## name; the other spellings cover older editor builds, and a project that saved
## the plugin under a different path.
static func _plugin_ids() -> Array[String]:
	var ids: Array[String] = [
		"hammerforge",
		"res://addons/hammerforge",
		"res://addons/hammerforge/plugin.cfg",
	]
	for entry in ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray()):
		var path := str(entry)
		if path.get_file() != "plugin.cfg" or not path.contains("/hammerforge/"):
			continue
		var folder := path.get_base_dir()
		for id in [folder.get_file(), folder]:
			if not ids.has(id):
				ids.append(id)
	return ids


## The messages of a `.po` file that was not imported yet, as a catalog of its
## own, its locale taken from the file's name or its header.
static func _read_po(path: String) -> Translation:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return null
	var catalog := Translation.new()
	var locale := path.get_file().get_basename()
	var msgid := ""
	var plural := ""
	var forms := PackedStringArray()
	var last := ""
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		if line.begins_with('"'):
			var more := _po_unquote(line)
			match last:
				"msgid":
					msgid += more
				"plural":
					plural += more
				"form":
					if not forms.is_empty():
						forms[forms.size() - 1] += more
			continue
		if line.begins_with("msgid_plural "):
			plural = _po_unquote(line.substr(13))
			last = "plural"
			continue
		if line.begins_with("msgid "):
			_flush_po(catalog, msgid, plural, forms)
			msgid = _po_unquote(line.substr(6))
			plural = ""
			forms = PackedStringArray()
			last = "msgid"
			continue
		if line.begins_with("msgstr["):
			var close := line.find("]")
			if close >= 0:
				forms.append(_po_unquote(line.substr(close + 2)))
				last = "form"
			continue
		if line.begins_with("msgstr "):
			var value := _po_unquote(line.substr(7))
			if msgid.is_empty():
				# The header: its `Language:` may name one the file name does not.
				if value.contains("Language:"):
					var named := value.get_slice("Language:", 1).strip_edges()
					named = named.get_slice("\n", 0).strip_edges()
					if not named.is_empty() and named != "C":
						locale = named.replace("-", "_")
			else:
				forms.append(value)
				last = "form"
			continue
	_flush_po(catalog, msgid, plural, forms)
	catalog.locale = locale
	return catalog


static func _flush_po(
	catalog: Translation, msgid: String, plural: String, forms: PackedStringArray
) -> void:
	if msgid.is_empty() or forms.is_empty():
		return
	if plural.is_empty():
		if not forms[0].is_empty():
			catalog.add_message(msgid, forms[0])
		return
	var out := PackedStringArray()
	for form in forms:
		out.append(form)
	catalog.add_plural_message(msgid, out)


## The text a `.po` line quotes, escapes decoded.
static func _po_unquote(text: String) -> String:
	var out := text.strip_edges()
	if out.begins_with('"'):
		out = out.substr(1)
	if out.ends_with('"') and out.length() > 0:
		out = out.substr(0, out.length() - 1)
	var result := ""
	var i := 0
	while i < out.length():
		var ch := out[i]
		if ch == "\\" and i + 1 < out.length():
			match out[i + 1]:
				"n":
					result += "\n"
				"t":
					result += "\t"
				"r":
					result += "\r"
				"\"":
					result += "\""
				"\\":
					result += "\\"
				_:
					result += out[i + 1]
			i += 2
			continue
		result += ch
		i += 1
	return result


## Take the catalogs out again, as the plugin stops.
static func unload() -> void:
	_shown.clear()
	if TranslationServer.has_domain(DOMAIN):
		TranslationServer.remove_domain(DOMAIN)


## Put `node`, and everything under it, in the domain. For a surface the plugin
## adds to the editor's own tree, which would otherwise look its words up in the
## editor's catalogs and translate some of them.
static func adopt(node: Node) -> void:
	if node != null:
		node.set_translation_domain(DOMAIN)


## `text` in the language shown.
static func t(text: String, context := "") -> String:
	return String(domain().translate(text, context))


## `one` or `many` in the language shown, by `count` and that language's plural
## rules. Put the number in with a `{count}` placeholder, never by gluing it on.
static func tn(one: String, many: String, count: int, context := "") -> String:
	return String(domain().translate_plural(one, many, count, context))


## `text` filled in from `values`, in English, for a message the Console's log or
## the bridge reads as well as a toast or the status line. The log and an agent
## read the same words in every language; the toast and the status line show
## `shown()` of it, in the language shown. `words` holds values that are words of
## their own, such as a count's phrase from `message_n()` in a sentence with two
## counts: the English takes them as they are, the language shown as `shown()`.
static func message(text: String, values := {}, words := {}) -> String:
	var shown_values := values.duplicate()
	for key in words:
		shown_values[key] = shown(str(words[key]))
	return _remember(text.format(values.merged(words)), t(text).format(shown_values))


## `one` or `many` filled in from `values`, as `message()` does, by `count`. The
## count goes in as `{count}` without being named in `values`.
static func message_n(one: String, many: String, count: int, values := {}) -> String:
	var filled := values.duplicate()
	filled["count"] = count
	var english := one if count == 1 else many
	return _remember(english.format(filled), tn(one, many, count).format(filled))


## `parts` joined into one list, in English, as `message()` keeps it, with the
## list of their `shown()` remembered beside it. A sentence takes it as a word.
static func joined(parts: PackedStringArray, separator := ", ") -> String:
	var shown_parts := PackedStringArray()
	for part in parts:
		shown_parts.append(shown(part))
	return _remember(separator.join(parts), separator.join(shown_parts))


## What a toast or the status line shows for `text`: the language shown when
## `message()` or `message_n()` made it, and `text` as it is otherwise.
static func shown(text: String) -> String:
	return str(_shown.get(text, text))


static func _remember(english: String, translated: String) -> String:
	if translated != english:
		_shown.erase(english)
		_shown[english] = translated
		while _shown.size() > SHOWN_LIMIT:
			_shown.erase(_shown.keys()[0])
	return english
