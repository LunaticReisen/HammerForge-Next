@tool
class_name HFPluginUpdateCheck
extends RefCounted
## Once-a-day and on-demand GitHub Releases update check for HammerForge Next.
## `HFUpdateCheck` decides; this performs the request and updates UI state.

const HFUpdateCheckType = preload("hf_update_check.gd")
const HFVersionType = preload("hf_version.gd")
const HFConsoleLogType = preload("hf_console_log.gd")
const HFTranslationType = preload("hf_translation.gd")

const START_DELAY_SECONDS := 5.0
const REQUEST_NAME := "HFUpdateCheckRequest"
const ENABLE_UPDATE_CHECK := true

## Test seams.
static var editor_state := Callable()
static var version := ""
static var fetch := Callable()
static var open_url := Callable()


static func setup(plugin: Object) -> void:
	if not ENABLE_UPDATE_CHECK:
		return
	if not Engine.is_editor_hint():
		return
	var tree: SceneTree = plugin.get_tree() if plugin.has_method("get_tree") else null
	if tree == null:
		return
	tree.create_timer(START_DELAY_SECONDS).timeout.connect(
		func():
			if is_instance_valid(plugin) and plugin.is_inside_tree():
				start(plugin, false)
	)


static func start(plugin: Object, manual: bool = false) -> bool:
	if not ENABLE_UPDATE_CHECK and not manual and not fetch.is_valid():
		return false
	var prefs = plugin.get("_user_prefs")
	var dock = plugin.get("dock")
	var state := _editor_state(plugin)
	var reason := HFUpdateCheckType.why_not(
		current_version(),
		prefs,
		state.get("online") == true,
		state.get("checks") == true,
		_now(),
		manual
	)
	if reason != "":
		HFConsoleLogType.shared().debug("Update check skipped: %s." % reason, "update")
		if manual and dock and dock.has_method("show_toast"):
			dock.show_toast(HFTranslationType.t("Update check skipped: %s") % reason, 1)
		return false
	if prefs:
		prefs.set_pref(HFUpdateCheckType.LAST_CHECKED, _now())
		prefs.save()
	var done := func(ok: bool, body: PackedByteArray): answered(plugin, ok, body, manual)
	if fetch.is_valid():
		fetch.call(HFUpdateCheckType.API_URL, done)
		return true
	var request := HTTPRequest.new()
	request.name = REQUEST_NAME
	request.timeout = HFUpdateCheckType.TIMEOUT_SECONDS
	plugin.add_child(request)
	request.request_completed.connect(
		func(result: int, code: int, _headers, body: PackedByteArray):
			request.queue_free()
			done.call(result == HTTPRequest.RESULT_SUCCESS and code == 200, body)
	)
	var headers := PackedStringArray([
		"User-Agent: HammerForge-Next/%s" % current_version(),
		"Accept: application/vnd.github+json",
	])
	if request.request(HFUpdateCheckType.API_URL, headers) != OK:
		request.queue_free()
		done.call(false, PackedByteArray())
	return true


static func answered(
	plugin: Object, ok: bool, body: PackedByteArray, manual: bool = false
) -> void:
	var dock = plugin.get("dock")
	var panel = plugin.get("console_panel")
	var info := HFUpdateCheckType.release_from(body) if ok else {}
	var latest := str(info.get("version", ""))
	if latest == "":
		HFConsoleLogType.shared().debug(
			"Update check: no usable answer from GitHub Releases.", "update"
		)
		if manual and dock and dock.has_method("show_toast"):
			dock.show_toast(HFTranslationType.t("Could not reach GitHub Releases"), 1)
		return
	var cur := current_version()
	var rel_url := str(info.get("url", ""))
	var notice := HFUpdateCheckType.notice_for(
		latest, cur, plugin.get("_user_prefs"), _now(), rel_url, manual
	)
	if notice.is_empty():
		if manual:
			if panel and is_instance_valid(panel):
				panel.record_update({})
			if dock and dock.has_method("show_toast"):
				dock.show_toast(
					HFTranslationType.t("HammerForge Next %s is up to date") % cur, 0
				)
		return
	if panel and is_instance_valid(panel):
		panel.record_update(notice)
	if manual and dock and dock.has_method("show_toast"):
		dock.show_toast(HFTranslationType.t("Update available: v%s") % latest, 0)


static func handle_action(plugin: Object, action_id: String) -> void:
	var panel = plugin.get("console_panel")
	var dock = plugin.get("dock")
	var notice: Dictionary = panel.update_notice() if (panel and is_instance_valid(panel)) else {}
	var latest := str(notice.get("latest", ""))
	var prefs = plugin.get("_user_prefs")
	match action_id:
		"update_check_now":
			start(plugin, true)
		"update_open_releases":
			_open(HFUpdateCheckType.RELEASES_PAGE_URL)
		"update_notes":
			var url := str(notice.get("url", "")).strip_edges()
			if url == "":
				url = HFUpdateCheckType.RELEASE_URL % latest if latest != "" else HFUpdateCheckType.RELEASES_PAGE_URL
			_open(url)
		"update_skip":
			if prefs and latest != "":
				prefs.set_pref(HFUpdateCheckType.SKIPPED, latest)
				prefs.save()
			if panel and is_instance_valid(panel):
				panel.record_update({})
		"update_later", "update_snooze_7d":
			if prefs:
				prefs.set_pref(
					HFUpdateCheckType.LATER_UNTIL,
					_now() + HFUpdateCheckType.SNOOZE_7_DAYS * HFUpdateCheckType.DAY_SECONDS
				)
				prefs.save()
			if panel and is_instance_valid(panel):
				panel.record_update({})
			if dock and dock.has_method("show_toast"):
				dock.show_toast(HFTranslationType.t("Update reminders snoozed for 7 days"), 0)
		"update_snooze_30d":
			if prefs:
				prefs.set_pref(
					HFUpdateCheckType.LATER_UNTIL,
					_now() + HFUpdateCheckType.SNOOZE_30_DAYS * HFUpdateCheckType.DAY_SECONDS
				)
				prefs.save()
			if panel and is_instance_valid(panel):
				panel.record_update({})
			if dock and dock.has_method("show_toast"):
				dock.show_toast(HFTranslationType.t("Update reminders snoozed for 30 days"), 0)
		"update_unsnooze":
			if prefs:
				prefs.set_pref(HFUpdateCheckType.LATER_UNTIL, 0.0)
				prefs.save()
			if panel and is_instance_valid(panel) and panel.has_method("_refresh_version_button"):
				panel._refresh_version_button()
			if dock and dock.has_method("show_toast"):
				dock.show_toast(HFTranslationType.t("Update reminders resumed"), 0)
		"update_disable":
			if prefs:
				prefs.set_pref(HFUpdateCheckType.ENABLED, false)
				prefs.save()
			if panel and is_instance_valid(panel):
				panel.record_update({})
			if dock and dock.has_method("show_toast"):
				dock.show_toast(HFTranslationType.t("Automatic update checks disabled"), 0)
		"update_toggle_auto":
			if prefs:
				var next_on: bool = prefs.get_pref(HFUpdateCheckType.ENABLED, true) != true
				prefs.set_pref(HFUpdateCheckType.ENABLED, next_on)
				if next_on:
					prefs.set_pref(HFUpdateCheckType.LATER_UNTIL, 0.0)
				prefs.save()
				if panel and is_instance_valid(panel):
					if not next_on:
						panel.record_update({})
					elif panel.has_method("_refresh_version_button"):
						panel._refresh_version_button()
				if dock and dock.has_method("show_toast"):
					dock.show_toast(
						HFTranslationType.t("Automatic update checks enabled")
						if next_on
						else HFTranslationType.t("Automatic update checks disabled"),
						0
					)


static func _open(url: String) -> void:
	if open_url.is_valid():
		open_url.call(url)
	else:
		OS.shell_open(url)


static func current_version() -> String:
	return version if version != "" else HFVersionType.release()


static func _editor_state(plugin: Object) -> Dictionary:
	if editor_state.is_valid():
		return editor_state.call()
	var editor = (
		plugin.get_editor_interface() if plugin.has_method("get_editor_interface") else null
	)
	var settings = (
		editor.get_editor_settings()
		if editor and editor.has_method("get_editor_settings")
		else null
	)
	if settings == null:
		return {"online": false, "checks": false}
	var mode: Variant = settings.get_setting("network/connection/network_mode")
	var checks: Variant = settings.get_setting("network/connection/check_for_updates")
	return {
		"online": (mode is int or mode is float) and int(mode) != 0,
		"checks": (checks is int or checks is float) and int(checks) != 0,
	}


static func _now() -> float:
	return Time.get_unix_time_from_system()
