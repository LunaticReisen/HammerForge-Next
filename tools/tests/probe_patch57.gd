extends SceneTree

const HFSplitWorkspaceScript = preload("res://addons/hammerforge/ui/hf_split_workspace.gd")
const HFUserPrefsScript = preload("res://addons/hammerforge/hf_user_prefs.gd")
const LevelRootScript = preload("res://addons/hammerforge/level_root.gd")
const HFVersionScript = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("PASS: ", msg)
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)


func _init() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	_check(HFVersionScript.DEV_BUILD == "p57", "HFVersion.DEV_BUILD == p57")

	# T1: HFSplitWorkspace dynamic icons, default_pane=1 split, focus, collapse on unregister
	var main_ws = HFSplitWorkspaceScript.new()
	main_ws.workspace_id = "main"
	var bot_ws = HFSplitWorkspaceScript.new()
	bot_ws.workspace_id = "bottom"
	bot_ws.auto_hide_single_header = true
	get_root().add_child(main_ws)
	get_root().add_child(bot_ws)

	var uv := Control.new()
	var mats := Control.new()
	var console := Control.new()
	main_ws.register_module("uv", "UV", uv)
	main_ws.register_module("materials", "Materials", mats)
	bot_ws.register_module("console", "Console", console)

	HFSplitWorkspaceScript.set_module_icon_names("lighting_bench", ["DirectionalLight3D", "World3D"])
	_check(
		HFSplitWorkspaceScript.get_module_icon_names("lighting_bench") == ["DirectionalLight3D", "World3D"],
		"T1: dynamic icon names set and retrieved"
	)
	_check(
		not HFSplitWorkspaceScript.get_module_icon_names("uv").is_empty(),
		"T1: builtin icon fallback preserved"
	)

	var ext1 := Control.new()
	ext1.name = "LightingBenchPanel"
	bot_ws.register_module("lighting_bench", "Lighting Bench", ext1, 1)
	_check(bot_ws.has_module("lighting_bench"), "T1: ext1 mounted in bottom workspace")
	_check(bot_ws._pane_b_ids.has("lighting_bench"), "T1: default_pane=1 placed ext1 in pane_b")
	_check(bot_ws._split_mode != HFSplitWorkspaceScript.SplitMode.SINGLE, "T1: bottom split expanded")
	_check(bot_ws.focus_module("lighting_bench"), "T1: focus_module returns true for ext1")
	_check(bot_ws._active_b == "lighting_bench", "T1: ext1 focused in pane_b")

	# T2: unregister returns original valid Control and collapses empty split to SINGLE
	var detached: Control = bot_ws.unregister_module("lighting_bench")
	_check(detached == ext1 and is_instance_valid(ext1), "T2: unregister returns original valid Control")
	_check(ext1.get_parent() == null, "T2: detached Control has no parent")
	_check(not bot_ws.has_module("lighting_bench"), "T2: removed from bottom workspace")
	_check(bot_ws._split_mode == HFSplitWorkspaceScript.SplitMode.SINGLE, "T2: empty pane_b collapses to SINGLE")
	HFSplitWorkspaceScript.clear_module_icon_names("lighting_bench")
	_check(HFSplitWorkspaceScript.get_module_icon_names("lighting_bench").is_empty(), "T2: dynamic icons cleared")

	# T3: Unregistered external module ids in prefs do not break apply_state
	var prefs = HFUserPrefsScript.new()
	prefs.data["bottom_modules"] = ["ext_saved_bot"]
	prefs.data["bottom_workspace_layout"] = {
		"split_mode": HFSplitWorkspaceScript.SplitMode.HORIZONTAL,
		"pane_a": ["console"],
		"pane_b": ["ext_saved_bot"],
	}
	prefs.data["workspace_layout"] = {
		"split_mode": HFSplitWorkspaceScript.SplitMode.HORIZONTAL,
		"pane_a": ["uv"],
		"pane_b": ["materials", "ext_saved_main"],
	}
	main_ws.apply_state(prefs.get_workspace_layout())
	bot_ws.apply_state(prefs.get_bottom_workspace_layout())
	_check(main_ws.has_module("uv") and main_ws.has_module("materials"), "T3: main apply_state ignores missing external ids")
	_check(bot_ws.has_module("console"), "T3: bottom apply_state ignores missing external ids")

	ext1.free()
	main_ws.free()
	bot_ws.free()

	# T4: plugin.gd contract verification (EditorPlugin is virtual in headless SceneTree)
	var psrc := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	_check(psrc.contains('const EXTERNAL_WORKSPACE_CLIENTS_GROUP := &"hf_external_workspace_clients"'), "T4: group constant matches exact spec")
	_check(psrc.contains('const PLUGIN_ENGINE_META := &"hammerforge_plugin"'), "T4: Engine meta key matches exact spec")
	_check(psrc.contains("var _external_modules: Dictionary = {}"), "T4: _external_modules dict declared")
	_check(
		psrc.contains("func register_external_module(\n\tmod_id: String, title: String, ctrl: Control, options: Dictionary = {}\n) -> bool"),
		"T4: register_external_module exact signature"
	)
	_check(psrc.contains("func unregister_external_module(mod_id: String) -> Control"), "T4: unregister_external_module exact signature")
	_check(psrc.contains("Engine.set_meta(PLUGIN_ENGINE_META, self)"), "T4: _wire_dual_workspaces sets Engine meta")
	_check(psrc.contains('get_tree().call_group(EXTERNAL_WORKSPACE_CLIENTS_GROUP, &"_on_hf_workspace_ready", self)'), "T4: _wire_dual_workspaces broadcasts ready")
	_check(psrc.contains('get_tree().call_group(EXTERNAL_WORKSPACE_CLIENTS_GROUP, &"_on_hf_workspace_closing", self)'), "T4: _exit_tree broadcasts closing")
	_check(psrc.contains("Engine.remove_meta(PLUGIN_ENGINE_META)"), "T4: _exit_tree removes Engine meta")

	var exit_idx := psrc.find("func _exit_tree():")
	var closing_idx := psrc.find('call_group(EXTERNAL_WORKSPACE_CLIENTS_GROUP, &"_on_hf_workspace_closing"', exit_idx)
	var teardown_idx := psrc.find("HFPluginConsoleType.teardown(self)", exit_idx)
	var unreg_loop_idx := psrc.find("unregister_external_module(str(ext_id))", exit_idx)
	_check(
		exit_idx >= 0 and closing_idx > exit_idx and unreg_loop_idx > closing_idx and teardown_idx > unreg_loop_idx,
		"T4: _exit_tree calls closing -> unregisters externals -> tears down console/workspaces"
	)

	var unreg_fn_idx := psrc.find("func unregister_external_module(mod_id: String) -> Control:")
	var unreg_fn_end := psrc.find("\nfunc ", unreg_fn_idx + 1)
	var unreg_body := psrc.substr(unreg_fn_idx, unreg_fn_end - unreg_fn_idx)
	_check(not unreg_body.contains("queue_free"), "T4: unregister_external_module never calls queue_free on external Control")

	_check(psrc.contains("_module_title_key(mod_id)"), "T4: _module_title_key used for dynamic titles")
	_check(psrc.contains("_floating_title_key(mod_id, title_key)"), "T4: _floating_title_key used for floating titles")
	_check(psrc.contains("_module_icon_names(mod_id)"), "T4: _module_icon_names used for floating drag icon")
	_check(psrc.contains("saved_external"), "T4: rebuild_for_language preserves external modules")
	_check(psrc.contains("Preserve popped state for currently unregistered external modules"), "T4: _save_workspace_module_prefs preserves disabled popped modules")
	_check(psrc.contains("Preserve bottom assignment for currently unregistered external modules"), "T4: _save_workspace_module_prefs preserves disabled bottom modules")

	var ws_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_split_workspace.gd")
	_check(ws_src.contains("HFSplitWorkspace.get_module_icon_names("), "T4: hf_split_workspace uses dynamic icon lookup")
	_check(ws_src.count("MODULE_ICONS.get(") == 1, "T4: no bypassed MODULE_ICONS.get() calls")

	# T5: PlaytestSun duplicate directional light fix + nested WorldEnvironment discovery
	var wrapper := Node3D.new()
	wrapper.name = "BrutalistHallHF"
	var rig := Node3D.new()
	rig.name = "StandardLightingRig"
	var env := WorldEnvironment.new()
	env.name = "WorldEnvironment"
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	rig.add_child(env)
	rig.add_child(sun)
	wrapper.add_child(rig)
	var lr1 := LevelRootScript.new()
	lr1.name = "LevelRoot"
	wrapper.add_child(lr1)
	get_root().add_child(wrapper)
	_check(lr1.find_level_environment() == env, "T5: find_level_environment finds nested StandardLightingRig/WorldEnvironment")
	lr1._light_like_a_playtest_export()
	_check(lr1.get_node_or_null("PlaytestSun") == null, "T5: no duplicate PlaytestSun when sibling rig Sun exists")
	wrapper.free()

	var lr2 := LevelRootScript.new()
	lr2.name = "EmptyLevelRoot"
	get_root().add_child(lr2)
	lr2._light_like_a_playtest_export()
	_check(lr2.get_node_or_null("PlaytestSun") is DirectionalLight3D, "T5: fallback PlaytestSun created when scene has no Light3D")
	lr2.free()

	# T6: Docs file exists & covers key contract symbols
	var doc_text := FileAccess.get_file_as_string("D:/Project/Godot/HammerForge-Next/docs/EXTERNAL_WORKSPACE_API.md")
	_check(doc_text.contains("hf_external_workspace_clients") and doc_text.contains("hammerforge_plugin"), "T6: docs cover group & meta")
	_check(doc_text.contains("register_external_module") and doc_text.contains("unregister_external_module"), "T6: docs cover both APIs")

	print("PROBE_PATCH57: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
