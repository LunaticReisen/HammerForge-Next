# HammerForge Next UI Design System (V7)

本文档定义 HammerForge Next 在 Godot 4.8 编辑器中的统一界面设计规范，面向后续所有面板、属性卡与插件模块开发。

---

## 1. 三条核心设计铁律

1. **所有一级折叠大卡 =「纯白亮顶帽 + 标题下 1px 横线 + 极浅净灰肚皮」**
   - 无论位于 `UV`、`对象`、`关卡` 还是 `控制台`，任何一级折叠卡片（`HFCollapsibleSection`）或独立属性卡（如 `HFObjectLogicInspector`）都采用同一套结构：
     - **纯白亮顶帽 + 四边完整 1px 实色边**：浅色 `#FFFFFF` / 暗色 `base.lightened(0.12)`，上下保留 `7px` 呼吸留白，外轮廓使用 100% 不透明浅实色边（浅 `#DDDDDD` / 暗 `base.lightened(0.17)`，禁止半透明黑边抗锯齿发黑）。
     - **标题下 `1px` 单横线 + 极浅净灰肚皮**：展开体顶边保留 `1px` 分隔横线，正文使用 `#F6F6F6`（暗 `base.lightened(0.07)`），卡片之间保持 `6px` 垂直呼吸间距；L1 外框（`r=7`, `pad=1`）与内层（`r=6`）严格同心。
2. **平铺小分组留在同一张卡片内**
   - 像 `Bake only`、`Bake Pipeline` 这类**不可折叠**的小分组，禁止再切出灰色子条（避免白-灰-白-灰斑马纹），统一留在父卡内，仅用 `1px` 极淡水平细线（`HFEditorTheme.make_thin_divider()`）轻隔。
3. **真正的二级可折叠子面板 = 微沉通栏 + 0 gap 直抹到底**
   - 只有真正带折叠箭头的二级子面板（如 `Projection / Repeats / Trim / Smoothing`、`Face Inset`）在展开时，才使用微沉一档的通栏色带（浅色 `#EFEFEF` / 暗色 `base.darkened(0.03)`），左右 0 gap 贴满父卡内壁，底部 `expand_margin_bottom = 8` 顺着父卡底部圆角裁切，不留白条。

---

## 2. 浅色 / 暗色双主题色阶表（V8.1 纯中性白浅灰定稿）

| 层级 / 元素 | 浅色主题（对齐 Godot 4.8 原生浅白灰） | 暗色主题（Blender 5.0 镜像，基于 `base_color` 动态派生） | 圆角 |
|---|---|---|---|
| **L0 无框托底** (`well`) | `#E6E6E6`（无边框，pad `2px`） | `base.darkened(0.24)`（无边框） | `0px` |
| **L1 可拖拽分栏画布** (`canvas`) | `#ECECEC`（实色边 `#D8D8D8`，`pad=1px`） | `base`（实色边 `base.lightened(0.11)`） | `7px` |
| **L1 Tab 槽** (`tabbar`) | `#E4E4E4` | `base.darkened(0.18)` | 顶部 `6px` |
| **L2 一级卡片顶帽** (`card_cap`) | `#FFFFFF`（四边完整实色边 `#DDDDDD`） | `base.lightened(0.12)`（实色边 `base.lightened(0.17)`） | `6px` |
| **L2 一级卡片肚皮** (`card`) | `#F6F6F6`（顶边 `1px` 保留横线） | `base.lightened(0.07)`（顶边 `1px` 保留横线） | `6px` |
| **二级子折叠通栏色带** (`band`) | `#EFEFEF`（无边框） | `base.darkened(0.03)`（无边框） | `0px`（受父卡 `clip_contents` 顺切） |
| **内嵌瓷砖 / 卡片** (`tile`) | `#FFFFFF`（实色边 `#E0E0E0`） | `base.lightened(0.10)`（实色边 `base.lightened(0.15)`） | `5px` |
| **浅色柔和按钮** | normal `#EAEAEA` / hover `#E2E2E2` / pressed `#D8D8D8`（实色边 `#D8D8D8`） | 沿用编辑器暗色按钮主题 | `4px` |
| **输入控件** | `#FAFAFA`（Godot 原生 `LineEdit`） | 沿用编辑器暗色输入框主题 | `3px` |

---

## 3. Godot 4.8 实现避坑指南

1. **`theme_changed` 回调必须加重入锁**：
   - 在控件的 `theme_changed` 信号回调中调用 `add_theme_stylebox_override()` 会再次触发 `theme_changed`，无重入锁保护会引发无限递归导致拖出窗口卡死与样式退化为纯黑 `#000000`。统一在 `_applying_theme` / `meta` 保护或 `_notification(NOTIFICATION_THEME_CHANGED)` 中刷新。
2. **`clip_contents` 与通栏 `expand_margin`**：
   - 仅**一级父卡**（`not _is_sub_section`）开启 `clip_contents = true`，负责顺着父卡圆角裁切内部内容；
   - **二级子折叠**（`_is_sub_section == true`）必须强制设置 `clip_contents = false`，否则其 `StyleBoxFlat.expand_margin_left/right/bottom` 会被自身裁掉，导致左右白缝（gap）与底部白条。
3. **叠加在预览图上的角标按钮**：
   - `Button` 默认自带主题边距与最小尺寸，直接用 `offset_left = -18` 锚定右上角会向右顶出边框。角标按钮必须覆写 `normal/hover/pressed/hover_pressed/focus` 为零边距 `StyleBoxEmpty`，并固定 `custom_minimum_size = Vector2(18, 18)`；预览容器开启 `clip_contents = true`，缩略图四周保留 `4px` 安全内边距。
4. **搜索自定义 `class_name` 控件**：
   - Godot 4 的 `Node.find_children("*", "CustomClassName", ...)` 仅匹配原生 C++ 类名，不识别 GDScript `class_name`。查找 `HFCollapsibleSection` 等自定义控件必须递归遍历并判断 `node is HFCollapsibleSection`。
5. **顶栏工具按钮图标**：
   - 优先选用单色线性 `EditorIcons`（如 `Keyboard`、`Tools`、`Reload`），避免混入彩色资源类图标（如 `InputEventShortcut`）破坏工具栏一致性。

---

## 6. Inline Controls & Recessed Spin Sliders (V8.2 / Patch 11)

- **Recessed Grey Well (`LineEdit`, `EditorSpinSlider`)**:
  - Light normal: `#EAEAEA` (`Color(0.918, 0.918, 0.918)`) with 1px opaque `#DADADA` border (`corner_radius = 4`).
  - Focus: `#FFFFFF` with 1px `accent_color` border.
  - Dark normal/focus: derived from editor `base_color` (`darkened(0.22)` / `darkened(0.32)`).
- **Neutral Soft-Ghost Inline Buttons (`FlatButton` / Icon & `/2` / `x2`)**:
  - Normal: transparent (`StyleBoxEmpty`).
  - Hover: `#E2E2E2` fill + 1px `#CFCFCF` border (`corner_radius = 4`).
  - Pressed: `#D4D4D4` fill + 1px `#C2C2C2` border; **no lingering blue fill or focus ring on release**.
  - Persistent toggles rely on subtle recessed tray + icon `accent_color` tint.
- **Soft UI Slider Ranges (`allow_greater = true`) & Clean Accent Bar**:
  - Never feed huge validation limits (e.g. `4096.0`) directly into `EditorSpinSlider.max_value` — that pins the grabber at the far left and causes runaway drags. Always set a practical daily-use soft `max_value` with `allow_greater = true` (so manual keyboard entry stays unrestricted) and apply `HFUIFactory.style_compact_spin_slider()` for a recessed grey well + crisp `2px` `accent_color` bottom progress bar without a bulky square grabber dot.
- **Aligned Compact Floating Forms**:
  - Use fixed-width right-aligned labels (`46px` in 2-column core `GridContainer`, `68px` in 1-column advanced sections) and tuck low-frequency options into a collapsed-by-default V8.1 sub-band (`HFCollapsibleSection.set_sub_section(true)`).

---

## 7. Thumbnail Grid Selection & Theme Token Rules (Patch 30)

- **No `CLIP_CHILDREN_AND_DRAW` on translucent button backgrounds**: In Godot 4, `CanvasItem.CLIP_CHILDREN_AND_DRAW` multiplies child alpha by the parent's drawn alpha. Using a translucent `StyleBoxFlat` on a grid tile button washes out thumbnails, badges, and labels. Always use `clip_contents = true` (`CLIP_CHILDREN_DISABLED`) instead.
- **Native borderless accent-fill selection** (matches Godot `ItemList` / FileSystem dock):
  - **Selected**: opaque `pal["card"].lerp(accent_color, 0.24 if is_light else 0.34)` (or `pal["tile"]` for Object Browser cards), **0px border**, `corner_radius = 4px` (5px for Object Browser cards).
  - **Label contrast**: resolve `font_selected_color` from `ItemList` theme, falling back to `Editor` `font_color` if luminance contrast is `< 0.25`.
  - **Unselected hover/press**: transparent `normal` (`StyleBoxEmpty`), subtle `font_color` tint (`0.08` / `0.14` alpha), 0px border.
  - **No overlay borders**: never place a `SelectionBorder` `Panel` on top of thumbnail contents.
- **No hardcoded dark backgrounds or white text** in dialogs, popups, wizards, or example cards: always resolve surfaces via `HFEditorTheme.get_palette()` / `make_l2_inner_card_stylebox()` and text via `HFThemeUtils` (`primary_text`, `muted_text`, `accent`, `success_color`, `warning_color`, `error_color`).
- **Dynamic light-theme buttons**: derive `HFUIFactory.apply_slim_inspector_button_theme()` light button shades from the editor `base_color` rather than fixed gray constants so custom light themes stay cohesive.

---

## 8. 3D Viewport Floating HUD Bars, Responsive Density & Popovers (V8.3 / Patch 37)

- **Unified HUD Button Template (`HFEditorTheme.style_hud_button()`)**:
  - `"normal"`: transparent resting surface, subtle neutral hover/pressed fill, 0px border.
  - `"active"`: soft recessed `accent_color` tint fill (`0.14` light / `0.20` dark), **0px border** — never draw thick blue outline pills around active toggles.
  - `"danger"` / `"close"`: calm neutral resting appearance; show `error_color` / `warning_color` tint and icon color **on hover/pressed only** — never leave persistent orange/red boxes around Delete or Close buttons.
  - `"warn"` / `"ok"`: soft borderless tint (`0.16` fill, `0px` border) reserved for genuine active status indicators (e.g. pending cut count).
  - `"chip"`: compact mode icon (+ short numeric badge such as brush count or live knife angle) instead of verbose mode text.
- **Segmented Controls (`HFEditorTheme.make_hud_segmented_tray_stylebox()`)**:
  - Mutually exclusive choices (e.g. Cut `Through` / `Surface`, Keep `Both` / `Front` / `Back`) sit inside a recessed tray (`corner_radius = 5`, `1px` subtle border, `content_margin = 2`).
- **Responsive Density Budget (1920×1200 / High-DPI)**:
  - Wide viewports (`>= 980px`): keep **icon + concise label** (never force all buttons to icon-only globally).
  - Narrow / High-DPI viewports (`< 980px`): automatically tighten button/island margins and hide secondary labels so the centered context island never overlaps the right-side status island (`Filter / Group / Entity`).
- **Contextual Sub-mode Visibility**:
  - Cross-submode actions auto-collapse (`Through`-only controls hide in `Surface`; vertex-only ops hide in Edge mode; edge-only ops hide in Vertex mode).
  - Within the same submode, selection-count-dependent actions stay in place and grey out with a clear disabled tooltip.
- **Viewport Toast Anchor**:
  - Bottom-left `HFViewportToast` always clears the visible bottom context island height (`bottom_margin = maxf(58.0, island_height + 22.0)`).
- **Bottom Dock Drawer Vertical Budget (`<= 198px`)**:
  - Side drawers inside the bottom dock (such as `HFBlendRecipeDrawer`) wrap slot grids and sliders in a `ScrollContainer` and pin compact action footers below so nothing clips on short 1920×1200 laptop layouts.

### 3D Viewport Floating Parameter Popovers (V8.4)

- **Unified Surface Opacity & Radius**:
  - All 3D viewport floating parameter popovers (`HFBuildPopover`, `HFStructurePopover`, etc.) share `HFEditorTheme.make_hud_surface_stylebox(..., 10, 0.94)`. The left vertical rail uses `r=9, alpha=0.94` so all floating chrome reads as one cohesive family.
- **Slim Inspector Theme & Nested Sub-Sections**:
  - Every floating parameter popover MUST call `HFUIFactory.apply_slim_inspector_button_theme(popup, base_control)`.
  - Collapsible sections hosted inside a floating popover MUST enable `set_sub_section(true)` (V8.1 compact sub-band disclosure header) rather than rendering bright white L2 card caps.
- **Centered Dock-Snap & Zero-Padding Edge Resize**:
  - Default spawn position is vertically centered beside the left rail (`DOCK_SNAP_GAP = 8px`), magnetically locked until dragged past `28px`, and auto-reattached within `18px`.
  - Resizing MUST use zero-padding invisible overlay edge/corner handles (`6px` right/bottom, `14×14px` corner with hover-only accent L-indicator); never allocate a dedicated bottom `grip_row`.
