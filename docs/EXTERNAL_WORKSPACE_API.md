# HammerForge Next 外部工作区模块插槽 API 接入指南

本文档面向希望将独立 `EditorPlugin` 面板（例如灯光台、材质校验器、场景检查工具等）挂载进 HammerForge Next 双工作区（`HFSplitWorkspace`）的开发者与其他 AI Agent。

该接口保持通用与零业务耦合：HammerForge Next 只负责管理页签、分屏、跨底栏拖拽、主题浮窗与布局记忆，不接管外部 `Control` 的生命周期，也不包含任何特定项目逻辑。

---

## 1. 能力总览

外部插件注册 `Control` 后，可直接获得：

- **共享分屏**：与内置模块（`UV` / `Materials` / `Objects` / `Level` / `Console`）同处 `main`（右侧）与 `bottom`（底栏）双工作区，支持页签合并与左右/上下分屏。
- **跨工作区拖拽**：直接拖拽页签到另一分屏、底栏工作区，或拖出成为独立浮窗。
- **主题浮窗**：自动套用当前编辑器亮/暗主题，关闭浮窗或点「停靠回去」自动回到默认工作区。
- **动态图标与标题**：支持自定义页签标题、浮窗标题与 Godot 编辑器图标备选列表。
- **布局记忆**：自动与 `_user_prefs` 联动保存/恢复模块所在工作区、分屏位置与浮窗状态；外部插件禁用期间修改内置布局也不会丢掉外部模块的历史位置。
- **语言切换保护**：HammerForge Next 切换中/英文重建内部 Dock 时，会先安全摘下外部 `Control` 并在重建完成后自动恢复，不会释放外部节点。

---

## 2. 生命周期握手协议

所有常量与方法名均为精确约定：

| 角色 | 名称 | 说明 |
|---|---|---|
| Node Group | `&"hf_external_workspace_clients"` | 外部插件将自己的监听节点（通常就是 `EditorPlugin` 自身）加入此组 |
| Engine Meta | `&"hammerforge_plugin"` | 指向当前存活的 HammerForge Next `EditorPlugin` 实例 |
| 回调方法（就绪） | `_on_hf_workspace_ready(hf_plugin: EditorPlugin) -> void` | HammerForge Next 完成 `_wire_dual_workspaces()` 后广播 |
| 回调方法（关闭） | `_on_hf_workspace_closing(hf_plugin: EditorPlugin) -> void` | HammerForge Next `_exit_tree()` 销毁工作区与浮窗**之前**广播 |

### 顺序无关握手策略

Godot 启用多个插件的顺序不固定，外部插件应同时处理两种顺序：

1. **先启用 HammerForge Next，后启用外部插件**：外部插件在 `_enter_tree()` 中检查 `Engine.has_meta(&"hammerforge_plugin")`，若存在则立即注册。
2. **先启用外部插件，后启用 HammerForge Next**：外部插件加入 `&"hf_external_workspace_clients"` 组；等 HammerForge Next 完成 `_wire_dual_workspaces()` 时会广播 `_on_hf_workspace_ready(self)`，外部插件在回调中完成注册。

### 关闭与卸载顺序

HammerForge Next 在 `_exit_tree()` 中严格按以下顺序执行：

1. 广播 `get_tree().call_group(&"hf_external_workspace_clients", &"_on_hf_workspace_closing", self)`；
2. 对 `_external_modules` 中仍未卸载的模块逐一调用 `unregister_external_module(mod_id)` 安全摘下（**严禁对外部 `Control` 调用 `queue_free()`**，仅销毁外壳浮窗 `Window`）；
3. 移除 `Engine` Meta `&"hammerforge_plugin"`。

---

## 3. 公开 API 参考

以下两个方法暴露在 HammerForge Next 的主 `EditorPlugin`（`addons/hammerforge/plugin.gd`）上：

### `register_external_module`

```gdscript
func register_external_module(
	mod_id: String,
	title: String,
	ctrl: Control,
	options: Dictionary = {}
) -> bool
```

- **`mod_id`**：全局唯一模块 ID，不能为空，且**不能与内置模块冲突**（`uv`、`materials`、`objects`、`level`、`console`）。建议加插件前缀，如 `"lighting_bench"`。
- **`title`**：页签显示标题（经过 HammerForge 翻译系统查找；无对应词条时原样显示）。
- **`ctrl`**：要挂载的外部 `Control`。若已有父节点，接口会先调用 `remove_child(ctrl)`。
- **`options`**：可选配置字典：

| 键 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `"floating_title"` | `String` | 同 `title` | 弹出浮窗时的窗口标题 |
| `"icon_names"` | `Array[String]` | `[]` | Godot 编辑器图标备选名（按顺序匹配第一个存在的图标） |
| `"default_workspace"` | `String` | `"main"` | 首次挂载的目标工作区：`"main"` 或 `"bottom"` |
| `"default_pane"` | `int` | `0` | 首次挂载的分屏索引：`0`（A 格）或 `1`（B 格） |
| `"focus"` | `bool` | `false` | 注册完成后是否立即切换到该页签 |

**返回值**：挂载成功返回 `true`；参数非法、命中内置 ID 或双工作区均不可用时返回 `false`。

**位置恢复规则**：
1. 若 `mod_id` 存在于 `_user_prefs` 的 `popped_modules` 且非 headless 模式 → 恢复为浮窗。
2. 否则若 `mod_id` 存在于 `bottom_modules` → 恢复到 `bottom` 工作区及其历史分屏。
3. 否则若 `workspace_layout` 的 `pane_a` / `pane_b` 记录了 `mod_id` → 恢复到 `main` 工作区对应分屏。
4. 否则按 `options` 中的 `default_workspace` / `default_pane` 首次挂载。

**幂等性**：若同一 `mod_id` 已注册，会先安全摘下旧挂载再重新挂入（不释放旧节点）。

### `unregister_external_module`

```gdscript
func unregister_external_module(mod_id: String) -> Control
```

- 从 `main` / `bottom` / `floating` 中安全摘下 `mod_id` 对应的 `Control`。
- 若该模块处于浮窗状态，**只销毁 HammerForge Next 包在最外层的浮窗 `Window`**。
- 若分屏因此变空，`HFSplitWorkspace` 会自动折叠回 `SINGLE` 模式。
- 清理 `_external_modules` 元数据与 `HFSplitWorkspace` 中的动态图标映射。
- 卸载过程临时锁定 `_restoring = true`，不会冲掉用户保存的该模块布局记忆。
- **返回值**：被摘下的原 `Control`（若未找到或命中内置 ID 返回 `null`）。HammerForge Next **不会**对返回节点调用 `queue_free()`。

### 辅助图标 API（`HFSplitWorkspace`）

`addons/hammerforge/ui/hf_split_workspace.gd` 同步提供动态图标静态方法：

- `HFSplitWorkspace.set_module_icon_names(mod_id: String, names: Array) -> void`
- `HFSplitWorkspace.clear_module_icon_names(mod_id: String) -> void`
- `HFSplitWorkspace.get_module_icon_names(mod_id: String) -> Array`

通常无需手动调用，`register_external_module` / `unregister_external_module` 会自动维护。

---

## 4. 可直接复制的接入模板（`EditorPlugin`）

```gdscript
@tool
extends EditorPlugin

const HF_CLIENT_GROUP := &"hf_external_workspace_clients"
const HF_PLUGIN_META := &"hammerforge_plugin"
const MODULE_ID := "my_tool_panel"

var _panel: Control = null
var _hf_plugin: EditorPlugin = null


func _enter_tree() -> void:
	add_to_group(HF_CLIENT_GROUP)
	_panel = _build_panel()
	if Engine.has_meta(HF_PLUGIN_META):
		var hf = Engine.get_meta(HF_PLUGIN_META)
		if is_instance_valid(hf):
			_on_hf_workspace_ready(hf)


func _exit_tree() -> void:
	remove_from_group(HF_CLIENT_GROUP)
	_detach_from_hf()
	if _panel != null and is_instance_valid(_panel):
		if _panel.get_parent() != null:
			_panel.get_parent().remove_child(_panel)
		_panel.queue_free()
	_panel = null


func _on_hf_workspace_ready(hf_plugin: EditorPlugin) -> void:
	if hf_plugin == null or not is_instance_valid(hf_plugin):
		return
	if not hf_plugin.has_method("register_external_module"):
		return
	_hf_plugin = hf_plugin
	if _panel == null or not is_instance_valid(_panel):
		_panel = _build_panel()
	_hf_plugin.call(
		"register_external_module",
		MODULE_ID,
		"My Tool",
		_panel,
		{
			"floating_title": "My Tool Window",
			"icon_names": ["Tools", "Node3D"],
			"default_workspace": "bottom",
			"default_pane": 1,
			"focus": false,
		}
	)


func _on_hf_workspace_closing(hf_plugin: EditorPlugin) -> void:
	if hf_plugin == _hf_plugin:
		_detach_from_hf()


func _detach_from_hf() -> void:
	if _hf_plugin != null and is_instance_valid(_hf_plugin):
		if _hf_plugin.has_method("unregister_external_module"):
			_hf_plugin.call("unregister_external_module", MODULE_ID)
	_hf_plugin = null


func _build_panel() -> Control:
	var root := VBoxContainer.new()
	root.name = "MyToolPanel"
	var label := Label.new()
	label.text = "Hello from external plugin"
	root.add_child(label)
	return root
```

---

## 5. 常见注意事项

1. **不要依赖 HammerForge 释放你的节点**：外部插件自己创建 `Control`，也在自己的 `_exit_tree()` 中释放它。
2. **避开内置 ID**：`uv`、`materials`、`objects`、`level`、`console` 为保留 ID，注册会被直接拒绝并返回 `false`。
3. **Headless 模式下不弹窗**：`DisplayServer.get_name() == "headless"` 时，即使历史记录在 `popped_modules` 中，注册也会安全回退到停靠工作区，避免无头测试挂起。
4. **注意重复调用安全**：当 HammerForge Next 切换中/英文重建内部 Dock 时，会先摘下外部 `Control` 再重建并触发 `_on_hf_workspace_ready`。如果你的 `_panel` 持有状态，请复用现有 `_panel` 实例，不要在每次回调里丢弃重建。
5. **可选降级**：如果目标用户未启用 HammerForge Next，可在 `_enter_tree()` 中判断 `Engine.has_meta(&"hammerforge_plugin")` 不存在时回退为 `add_control_to_bottom_panel()` 或 `add_control_to_dock()`，等 `_on_hf_workspace_ready` 到达时再切入 HammerForge 工作区。
