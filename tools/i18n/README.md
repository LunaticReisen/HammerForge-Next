# HammerForge 汉化管线

产物是 `addons/hammerforge/translations/zh_CN.po`，插件运行时直接读它（`.po` 未被导入
时 `hf_translation.gd` 走文本解析兜底），所以改完不用重新导入。

| 步骤 | 脚本 | 输入 → 输出 |
| --- | --- | --- |
| 切分模板 | `split_pot.py` | `addons/hammerforge/translations/hammerforge.pot` → `msgids.json` + `chunks/chunk_XX.json`（每块 200 条） |
| 翻译分块 | 人工/子代理 | `chunks/chunk_XX.json` → `out/chunk_XX.json`（`{"序号": "中文"}`，键必须原样保留 `{count}` 之类占位符） |
| 合并 | `merge_po.py` | `msgids.json` + `out/chunk_*.json` + `extra_ui_zh.json` → `zh_CN.po`；`out/` 不在时用现有 `zh_CN.po` 里的译文兜底 |

`hammerforge.pot` 只收 `HFTranslation.t()/tn()` 调用、命令表里的 label/help 和 `.tscn`
的 text。停靠面板构建时直接传给 `_make_check/_make_button/_make_label_row/
collapsible_section.create` 的裸字面量（"Show HUD"、"Motion:"、"Settings"……）不在模板里，
但它们在编辑器里同样按 `hammerforge` 域自动翻译，所以：

1. `scan_ui_strings.py` 扫 `addons/hammerforge/**.gd/**.tscn` 的这些字面量，减去模板已有的，
   写到 `ui_strings.json`（99 条；含多段拼接的 tooltip）。
2. 译文放 `extra_ui_zh.json`（源英文 → 中文，键逐字节一致）。
3. `merge_po.py` 把它们作为 extras 追加进 `zh_CN.po`，与模板重复的 msgid 自动跳过。

模板和上面的扫描都漏掉的，是**把字面量当参数传**的地方：状态页的
`_row("geometry", "Geometry budget", ...)`、控制台的 `page.name = "Notes"`、教程向导的整句、
浮动上下文工具栏的 `"Align Grid to Selection ({grid_align})"`。这些由：

1. `missing_text.py` 扫 7 个界面源文件，得到模板里没有的 549 条 → `missing_text.json`；
2. 按 183 条/块写成 `missing_chunk_1..3.json`，译文进 `missing_zh_1..3.json`；
3. `merge_po.py` 自动把 `missing_zh_*.json` 一并并入 extras（当前共 817 条 extras）。

tooltip 是单独一块：`addons/hammerforge/ui/hf_tooltip_text.gd` 的 `TEXTS` 目录
（151 条）Godot 不会自动翻译，所以 `HFTooltipText.set_tooltip()` 显式走 `t()`，
`apply_all()` 末尾再用 `translate_tree()` 扫一遍子树兜底。目录外的 156 条
悬停提示经 `missing_tooltips.json → missing_zh_4.json` 补齐；两段跨行拼接的
长提示（`map_scale_spin`、`reset_tool_settings_btn`）直接写在 `extra_ui_zh.json` 里。

状态页（Console 的 **Status** 页）默认保持英文：它是日志旁边的诊断读数。开关在停靠面板的
**Manage > Settings > Language:** 下面（*Translate the Status board*，默认关），
按 `Node.auto_translate_mode` 门控整页子树并 `propagate_notification(NOTIFICATION_TRANSLATION_CHANGED)`，
所以切换即时生效、只影响这一页；偏好在 `hf_user_prefs.gd` 的 `translate_status`。

## 回归

```bash
godot --headless --path . --script tools/tests/test_hf_translation_zh.gd
godot --headless --path . --script tools/tests/test_hf_toolbar_language.gd
```

26 项检查：模板每一条都能取到中文（只剩 25 条标识符/单位保持英文）、tooltip 目录 151 条
全部有译文且 meta 保留英文原文、99 条界面字面量全部有译文、549 条补漏词里凡是译过的都能取到、
状态页/控制台标签/工具栏/教程抽查、`tr()`/`atr()`/复数/占位符格式化和 `en` 回落都对。
`test_hf_toolbar_language.gd` 另有 31 项，覆盖语言开关、停靠面板记忆标签、Status 页开关。
模板升级后重跑一遍。

## 加一门语言

复制 `zh_CN.po`，改 `msgstr` 行，文件名就是 locale（`de.po`、`fr.po`…），再在
`hf_translation.gd` 的 `LANGUAGE_CHOICES` 里加一项、`language_labels()` 里加个名字。
