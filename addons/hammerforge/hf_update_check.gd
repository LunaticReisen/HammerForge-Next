@tool
class_name HFUpdateCheck
extends RefCounted
## Checks GitHub Releases for a newer HammerForge Next build.
##
## Asks at most once a day automatically (only when the editor is online, its own
## update check is on, HammerForge Next's switch is on, not snoozed, and not a
## `-dev` build). Manual checks ignore the cooldown/snooze/disabled flags so the
## user can always check on demand.

const REPO_SLUG := "LunaticReisen/HammerForge-Next"
const API_URL := "https://api.github.com/repos/LunaticReisen/HammerForge-Next/releases/latest"
const RELEASES_PAGE_URL := "https://github.com/LunaticReisen/HammerForge-Next/releases"
const RELEASE_URL := "https://github.com/LunaticReisen/HammerForge-Next/releases/tag/v%s"
const ASSET_URL := API_URL
const TIMEOUT_SECONDS := 10.0
const DAY_SECONDS := 86400
const SNOOZE_7_DAYS := 7
const SNOOZE_30_DAYS := 30
const LATER_DAYS := 7

## The preferences it keeps.
const ENABLED := "check_for_updates"
const LAST_CHECKED := "update_last_checked"
const SKIPPED := "update_skip_version"
const LATER_UNTIL := "update_later_until"


## Extract leading numeric tuple from a version tag (e.g. "v0.3.1a" -> [0, 3, 1]).
static func numbers(version: String) -> Array[int]:
	var core := version.strip_edges().trim_prefix("v").trim_prefix("V").get_slice("-", 0).get_slice("+", 0)
	var out: Array[int] = []
	for part in core.split("."):
		var digits := ""
		for i in range(part.length()):
			var ch := part.unicode_at(i)
			if ch >= 48 and ch <= 57:
				digits += part[i]
			else:
				break
		if digits != "":
			out.append(digits.to_int())
		elif part.is_valid_int():
			out.append(part.to_int())
		else:
			out.append(0)
	return out


## Extract lowercase letter hotfix suffix attached directly to the last numeric
## segment (e.g. "0.3.5a" -> "a", "0.3.5-rc1" -> "", "0.3.5" -> "").
static func _letter_suffix(version: String) -> String:
	var core := version.strip_edges().trim_prefix("v").trim_prefix("V").get_slice("-", 0).get_slice("+", 0)
	var parts := core.split(".")
	if parts.is_empty():
		return ""
	var last := parts[parts.size() - 1]
	var i := 0
	while i < last.length():
		var ch := last.unicode_at(i)
		if ch >= 48 and ch <= 57:
			i += 1
		else:
			break
	if i == 0 or i >= last.length():
		return ""
	var suffix := last.substr(i).to_lower()
	for j in range(suffix.length()):
		var c := suffix.unicode_at(j)
		if c < 97 or c > 122:
			return ""
	return suffix


## True when `version` carries an explicit hyphenated prerelease tag such as
## "0.3.5-alpha", "0.3.5-rc1", or "0.3.5-dev".
static func _has_prerelease_suffix(version: String) -> bool:
	var v := version.strip_edges().trim_prefix("v").trim_prefix("V")
	return v.contains("-")


## Whether `latest` is newer than `current`.
## Supports numeric tuples (0.3.5.1 > 0.3.5), letter hotfixes (0.3.5b > 0.3.5a > 0.3.5),
## and hyphenated prereleases (0.3.5 > 0.3.5-alpha).
static func newer(latest: String, current: String) -> bool:
	var a := numbers(latest)
	var b := numbers(current)
	for i in maxi(a.size(), b.size()):
		var x := a[i] if i < a.size() else 0
		var y := b[i] if i < b.size() else 0
		if x != y:
			return x > y
	var la := _letter_suffix(latest)
	var lb := _letter_suffix(current)
	if la != lb:
		return la > lb
	if _has_prerelease_suffix(current) and not _has_prerelease_suffix(latest):
		return true
	return false


## Why an update check must not run right now, or "" when it may.
static func why_not(
	current: String, prefs, editor_online: bool, editor_checks: bool, now: float, manual: bool = false
) -> String:
	if not editor_online:
		return "the editor is offline"
	if manual:
		return ""
	if current == "" or current.contains("-dev"):
		return "a development build"
	if not editor_checks:
		return "the editor's update check is off"
	if prefs != null and prefs.get_pref(ENABLED, true) != true:
		return "turned off in Settings"
	if prefs != null and now < _number(prefs.get_pref(LATER_UNTIL, 0.0)):
		return "snoozed"
	var last := _number(prefs.get_pref(LAST_CHECKED, 0.0) if prefs != null else 0.0)
	if now - last < DAY_SECONDS:
		return "asked within the last day"
	return ""


## Parse a GitHub Releases latest JSON response into
## {"version", "url", "name", "zip_url", "notes"}, or {}.
static func release_from(body: PackedByteArray) -> Dictionary:
	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or not (json.data is Dictionary):
		return {}
	var raw_ver: Variant = json.data.get("tag_name")
	if not (raw_ver is String) or str(raw_ver).strip_edges() == "":
		raw_ver = json.data.get("version_string")
	if not (raw_ver is String):
		return {}
	var ver := str(raw_ver).strip_edges().trim_prefix("v").trim_prefix("V")
	if ver == "" or numbers(ver).is_empty():
		return {}
	var html_url := str(json.data.get("html_url", "")).strip_edges()
	if html_url == "":
		html_url = RELEASE_URL % ver
	var title := str(json.data.get("name", "")).strip_edges()
	var zip_url := ""
	var assets: Variant = json.data.get("assets", [])
	if assets is Array:
		for asset in assets:
			if not (asset is Dictionary):
				continue
			var aname := str(asset.get("name", "")).to_lower()
			var dl := str(asset.get("browser_download_url", "")).strip_edges()
			if aname.ends_with(".zip") and dl != "":
				zip_url = dl
				break
	if zip_url == "":
		zip_url = str(json.data.get("zipball_url", "")).strip_edges()
	var notes := str(json.data.get("body", "")).strip_edges()
	if notes.length() > 1200:
		notes = notes.substr(0, 1200) + "..."
	return {
		"version": ver,
		"url": html_url,
		"name": title,
		"zip_url": zip_url,
		"notes": notes,
	}


## Backward-compatible helper returning only the version string.
static func version_from(body: PackedByteArray) -> String:
	return str(release_from(body).get("version", ""))


## What the UI shows, `{"latest", "current", "url", "zip_url", "notes"}`, or {} when nothing should show.
static func notice_for(
	latest: String,
	current: String,
	prefs,
	now: float,
	release_url: String = "",
	manual: bool = false,
	zip_url: String = "",
	notes: String = ""
) -> Dictionary:
	if latest == "" or not newer(latest, current):
		return {}
	if not manual and prefs != null:
		if str(prefs.get_pref(SKIPPED, "")) == latest:
			return {}
		if now < _number(prefs.get_pref(LATER_UNTIL, 0.0)):
			return {}
	var url := release_url.strip_edges()
	if url == "":
		url = RELEASE_URL % latest
	return {
		"latest": latest,
		"current": current,
		"url": url,
		"zip_url": zip_url.strip_edges(),
		"notes": notes.strip_edges(),
	}


static func snooze_remaining_days(prefs, now: float) -> int:
	if prefs == null:
		return 0
	var until := _number(prefs.get_pref(LATER_UNTIL, 0.0))
	if now >= until:
		return 0
	return maxi(1, int(ceil((until - now) / float(DAY_SECONDS))))


static func _number(value: Variant) -> float:
	return float(value) if value is int or value is float else 0.0
