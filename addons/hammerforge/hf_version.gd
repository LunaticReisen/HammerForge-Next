@tool
class_name HFVersion
extends RefCounted
## Single source of truth for HammerForge Next version strings.
##
## `plugin.cfg` holds the release/base version (e.g. "0.3.1a" or "0.3.1").
## `DEV_BUILD` holds the optional internal patch suffix (e.g. "p23") during
## testing; set it to "" before cutting a public release.

const PLUGIN_CFG := "res://addons/hammerforge/plugin.cfg"
const DEV_BUILD := ""

static var _cached_release: String = ""


## Base release version from `plugin.cfg`, without leading "v" or `DEV_BUILD`.
## Use this for release update comparisons so dev suffixes never distort semver checks.
static func release(force_reload: bool = false) -> String:
	if not force_reload and _cached_release != "":
		return _cached_release
	var config := ConfigFile.new()
	if config.load(PLUGIN_CFG) != OK:
		return _cached_release
	var raw := str(config.get_value("plugin", "version", "")).strip_edges()
	if raw.begins_with("v") or raw.begins_with("V"):
		raw = raw.substr(1).strip_edges()
	_cached_release = raw
	return _cached_release


## Full display version, including `-DEV_BUILD` when set (e.g. "0.3.1a-p23").
static func display(force_reload: bool = false) -> String:
	var base := release(force_reload)
	if base == "":
		return ""
	if DEV_BUILD != "":
		return "%s-%s" % [base, DEV_BUILD]
	return base


## Prefixed display tag (e.g. "v0.3.1a-p23").
static func display_tag(force_reload: bool = false) -> String:
	var d := display(force_reload)
	return "v" + d if d != "" else ""
