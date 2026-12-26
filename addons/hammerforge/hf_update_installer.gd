@tool
class_name HFUpdateInstaller
extends RefCounted
## Pure-GDScript archive validator and safe in-place installer for HammerForge Next.
## Refuses to overwrite local git checkouts or symlink/junction directories.


## True when `addon_dir_abs` is inside a plugin git repo or is a symlink/junction.
static func is_dev_checkout(addon_dir_abs: String) -> bool:
	var dir_path := addon_dir_abs.simplify_path().trim_suffix("/")
	if dir_path == "":
		return false
	if DirAccess.dir_exists_absolute(dir_path.path_join(".git")) or FileAccess.file_exists(dir_path.path_join(".git")):
		return true
	var parent_dir := dir_path.get_base_dir()
	var da := DirAccess.open(parent_dir)
	if da != null and da.has_method("is_link"):
		if bool(da.call("is_link", dir_path.get_file())):
			return true
	# Standalone plugin repo layout: <repo>/.git + <repo>/addons/hammerforge/plugin.cfg (no project.godot)
	var repo_root := parent_dir.get_base_dir()
	if repo_root != "" and (DirAccess.dir_exists_absolute(repo_root.path_join(".git")) or FileAccess.file_exists(repo_root.path_join(".git"))):
		if not FileAccess.file_exists(repo_root.path_join("project.godot")):
			if FileAccess.file_exists(repo_root.path_join("addons/hammerforge/plugin.cfg")):
				return true
	return false


## Locate the directory prefix inside `zip` that contains `plugin.cfg` for this addon.
## Prefers `.../addons/hammerforge/plugin.cfg`, falls back to `.../hammerforge/plugin.cfg` or `plugin.cfg`.
static func find_addon_prefix_in_zip(zip: ZIPReader) -> String:
	var files := zip.get_files()
	for raw_entry in files:
		var entry := str(raw_entry).replace("\\", "/")
		if entry == "addons/hammerforge/plugin.cfg":
			return "addons/hammerforge/"
		if entry.ends_with("/addons/hammerforge/plugin.cfg"):
			return entry.substr(0, entry.length() - "plugin.cfg".length())
	for raw_entry in files:
		var entry := str(raw_entry).replace("\\", "/")
		if entry == "hammerforge/plugin.cfg":
			return "hammerforge/"
		if entry.ends_with("/hammerforge/plugin.cfg"):
			return entry.substr(0, entry.length() - "plugin.cfg".length())
		if entry == "plugin.cfg":
			return ""
	return "__MISSING__"


## Safely extract addon files from `zip_path` into `target_addon_dir_abs`.
## Rejects path traversal entries (`..`, absolute paths) and `.git/` contents.
static func install_from_zip(zip_path: String, target_addon_dir_abs: String) -> Dictionary:
	var target_dir := target_addon_dir_abs.simplify_path().trim_suffix("/")
	if target_dir == "":
		return {"ok": false, "error": "Invalid target addon directory"}
	var zip := ZIPReader.new()
	var open_err := zip.open(zip_path)
	if open_err != OK:
		return {"ok": false, "error": "Failed to open update archive (err %d)" % open_err}
	var prefix := find_addon_prefix_in_zip(zip)
	if prefix == "__MISSING__":
		zip.close()
		return {"ok": false, "error": "Archive does not contain addons/hammerforge/plugin.cfg"}

	var files_written := 0
	var skipped_unsafe := 0
	var entries := zip.get_files()
	for raw_entry in entries:
		var entry := str(raw_entry).replace("\\", "/")
		if entry.ends_with("/"):
			continue
		if prefix != "" and not entry.begins_with(prefix):
			continue
		var rel := entry.substr(prefix.length())
		if rel == "" or rel.begins_with("/") or rel.begins_with("\\"):
			skipped_unsafe += 1
			continue
		if rel.contains("..") or rel.begins_with(".git/") or rel == ".git":
			skipped_unsafe += 1
			continue
		var dest := target_dir.path_join(rel)
		var mk_err := DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		if mk_err != OK:
			zip.close()
			return {"ok": false, "error": "Failed to create directory: %s" % dest.get_base_dir()}
		var bytes := zip.read_file(raw_entry)
		var fh := FileAccess.open(dest, FileAccess.WRITE)
		if fh == null:
			zip.close()
			return {"ok": false, "error": "Failed to write file: %s" % rel}
		fh.store_buffer(bytes)
		fh.close()
		files_written += 1
	zip.close()
	if files_written == 0:
		return {"ok": false, "error": "No addon files found in archive"}
	return {
		"ok": true,
		"files_written": files_written,
		"skipped_unsafe": skipped_unsafe,
	}
