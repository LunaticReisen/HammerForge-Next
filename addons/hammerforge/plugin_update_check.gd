@tool
class_name HFPluginUpdateCheck
extends RefCounted
## Once-a-day and on-demand GitHub Releases update check for HammerForge Next.
## `HFUpdateCheck` decides; this performs the request and updates UI state.

const HFUpdateCheckType = preload("hf_update_check.gd")
const HFUpdateInstallerType = preload("hf_update_installer.gd")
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
	var zip_url := str(info.get("zip_url", ""))
	var notes := str(info.get("notes", ""))
	var notice := HFUpdateCheckType.notice_for(
		latest, cur, plugin.get("_user_prefs"), _now(), rel_url, manual, zip_url, notes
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
		"update_install":
			start_install(plugin)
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


static func start_install(plugin: Object) -> void:
	if plugin == null:
		return
	var panel = plugin.get("console_panel")
	var notice: Dictionary = panel.update_notice() if (panel and is_instance_valid(panel)) else {}
	var latest := str(notice.get("latest", "")).strip_edges()
	var zip_url := str(notice.get("zip_url", "")).strip_edges()
	var rel_url := str(notice.get("url", "")).strip_edges()
	if rel_url == "":
		rel_url = (
			HFUpdateCheckType.RELEASE_URL % latest
			if latest != ""
			else HFUpdateCheckType.RELEASES_PAGE_URL
		)
	if zip_url == "":
		_open(rel_url)
		return
	var addon_dir_abs := ProjectSettings.globalize_path("res://addons/hammerforge")
	if HFUpdateInstallerType.is_dev_checkout(addon_dir_abs):
		var warn_dlg := AcceptDialog.new()
		warn_dlg.title = HFTranslationType.t("Updating HammerForge Next")
		warn_dlg.dialog_text = HFTranslationType.t(
			"Local source checkout or symlink detected at addons/hammerforge. Automatic overwrite was blocked to protect your uncommitted changes."
		)
		var open_btn := warn_dlg.add_button(HFTranslationType.t("Open GitHub Releases"), false, "open_releases")
		open_btn.pressed.connect(func(): _open(rel_url))
		warn_dlg.confirmed.connect(warn_dlg.queue_free)
		warn_dlg.canceled.connect(warn_dlg.queue_free)
		plugin.add_child(warn_dlg)
		warn_dlg.popup_centered(Vector2i(460, 140))
		return

	var tmp_user_path := "user://hf_update_download.zip"
	var tmp_abs_path := ProjectSettings.globalize_path(tmp_user_path)

	var dlg := AcceptDialog.new()
	dlg.title = HFTranslationType.t("Updating HammerForge Next")
	dlg.ok_button_text = HFTranslationType.t("Cancel")
	dlg.min_size = Vector2i(420, 140)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	var status_lbl := Label.new()
	status_lbl.text = HFTranslationType.t("Downloading HammerForge Next v%s...") % latest
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(status_lbl)
	var progress := ProgressBar.new()
	progress.min_value = 0.0
	progress.max_value = 100.0
	progress.value = 0.0
	progress.custom_minimum_size = Vector2(360, 20)
	vbox.add_child(progress)
	dlg.add_child(vbox)

	var req := HTTPRequest.new()
	req.max_redirects = 8
	req.timeout = 60.0
	req.download_file = tmp_user_path
	dlg.add_child(req)

	var poll := Timer.new()
	poll.wait_time = 0.15
	poll.one_shot = false
	dlg.add_child(poll)
	poll.timeout.connect(func():
		var total := req.get_body_size()
		var got := req.get_downloaded_bytes()
		if total > 0:
			progress.value = clampf(float(got) * 100.0 / float(total), 0.0, 100.0)
	)

	var state := {"done": false}
	var cancel_fn := func():
		if bool(state["done"]):
			return
		state["done"] = true
		poll.stop()
		req.cancel_request()
		if FileAccess.file_exists(tmp_abs_path):
			DirAccess.remove_absolute(tmp_abs_path)
		var dock = plugin.get("dock")
		if dock and dock.has_method("show_toast"):
			dock.show_toast(HFTranslationType.t("Update cancelled."), 0)
		dlg.queue_free()

	dlg.confirmed.connect(cancel_fn)
	dlg.canceled.connect(cancel_fn)
	req.request_completed.connect(func(result: int, code: int, _headers, _body: PackedByteArray):
		if bool(state["done"]):
			return
		state["done"] = true
		poll.stop()
		if result != HTTPRequest.RESULT_SUCCESS or code != 200:
			if FileAccess.file_exists(tmp_abs_path):
				DirAccess.remove_absolute(tmp_abs_path)
			status_lbl.text = HFTranslationType.t(
				"Download failed (HTTP %d). You can download manually from GitHub Releases."
			) % code
			progress.visible = false
			dlg.ok_button_text = HFTranslationType.t("Close")
			var manual_btn := dlg.add_button(HFTranslationType.t("Open GitHub Releases"), false, "open_releases")
			manual_btn.pressed.connect(func(): _open(rel_url))
			return
		var res := HFUpdateInstallerType.install_from_zip(tmp_abs_path, addon_dir_abs)
		if FileAccess.file_exists(tmp_abs_path):
			DirAccess.remove_absolute(tmp_abs_path)
		dlg.queue_free()
		if not bool(res.get("ok", false)):
			var err_dlg := AcceptDialog.new()
			err_dlg.title = HFTranslationType.t("Updating HammerForge Next")
			err_dlg.dialog_text = str(res.get("error", "Install failed"))
			err_dlg.confirmed.connect(err_dlg.queue_free)
			err_dlg.canceled.connect(err_dlg.queue_free)
			plugin.add_child(err_dlg)
			err_dlg.popup_centered(Vector2i(420, 130))
			return
		if panel and is_instance_valid(panel):
			panel.record_update({})
		if Engine.is_editor_hint():
			var fs := EditorInterface.get_resource_filesystem()
			if fs:
				fs.scan()
		var written := int(res.get("files_written", 0))
		var restart_dlg := ConfirmationDialog.new()
		restart_dlg.title = HFTranslationType.t("Updating HammerForge Next")
		restart_dlg.ok_button_text = HFTranslationType.t("Restart Editor")
		restart_dlg.dialog_text = (
			HFTranslationType.t(
				"HammerForge Next v%s has been installed (%d files updated).\nRestart the Godot editor now to load the new version?"
			) % [latest, written]
		)
		restart_dlg.confirmed.connect(func():
			restart_dlg.queue_free()
			if Engine.is_editor_hint():
				EditorInterface.restart_editor(true)
		)
		restart_dlg.canceled.connect(restart_dlg.queue_free)
		plugin.add_child(restart_dlg)
		restart_dlg.popup_centered(Vector2i(460, 140))
	)

	plugin.add_child(dlg)
	dlg.popup_centered(Vector2i(420, 140))
	var headers := PackedStringArray([
		"User-Agent: HammerForge-Next/%s" % current_version(),
		"Accept: application/octet-stream",
	])
	var req_err := req.request(zip_url, headers)
	if req_err != OK:
		state["done"] = true
		poll.stop()
		if FileAccess.file_exists(tmp_abs_path):
			DirAccess.remove_absolute(tmp_abs_path)
		status_lbl.text = HFTranslationType.t(
			"Download failed (HTTP %d). You can download manually from GitHub Releases."
		) % req_err
		progress.visible = false
		dlg.ok_button_text = HFTranslationType.t("Close")
		return
	poll.start()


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
