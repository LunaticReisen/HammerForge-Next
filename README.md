# HammerForge Next

[English](README.md) | [简体中文](README.zh-CN.md)

> Independent fork of **HammerForge** (`0.4.1-dev`, by Shane Wall), licensed under the MIT License.
> Independent SemVer versioning: **`v0.3.6`** · Positioning: **Lightweight Source 2 Hammer for Godot 4.7+ / 4.8**

> [!NOTE]
> This is a personal hobby project driven by my own workflow needs. **Updates and maintenance are irregular**, and releases may include experimental changes, removed legacy features, or untested edge-case bugs. Please back up your project and use version control before adopting it in production. Bug reports are welcome, though response times cannot be guaranteed.

> **📖 Documentation (Start here)**
> - **[v0.3.6 User Guide & Shortcut Cheat Sheet (中文)](docs/guide/USER_GUIDE.md)** — Complete workflow guide from installation to baking
> - **[Comparison vs Upstream 0.4.1-dev (中文)](docs/guide/VS_UPSTREAM_0.4.1.md)** — What changed, what was added, and what was removed
> - Developer docs: [Fork Changes](docs/dev/FORK_CHANGES.md) · [UI Design System](docs/dev/UI_DESIGN_SYSTEM.md)

![HammerForge Next Editor Preview](docs/assets/preview.jpg)

Brush-based level editing inside the Godot editor. Block out rooms, carve doorways, generate stairs and arches, tune UVs, place interactive props, and bake to optimised meshes with collisions and lightmaps without leaving Godot.

## Download & Install (Where to Unzip)

Everything lives inside `addons/hammerforge/` with no external hard dependencies. Requires **Godot 4.7+** (tested on **Godot 4.8**).

1. Download a release archive or clone this repository.
2. Copy the **`addons/hammerforge/`** folder into your Godot project root so the layout matches:

```text
YourGodotProject/
├── project.godot
└── addons/
    └── hammerforge/
        ├── plugin.cfg          ← must sit directly under addons/hammerforge/
        ├── plugin.gd
        └── ...
```

> [!WARNING]
> **Common gotcha**: Do not nest the outer archive folder inside `addons/` (e.g. `addons/HammerForge-Next-main/addons/hammerforge/`), or Godot will not list **HammerForge Next** under Plugins.

3. Enable **HammerForge Next** under **Project > Project Settings > Plugins** (no editor restart required).

## 4-Step Quick Start

![HammerForge Next 4-step workflow](docs/assets/workflow.svg)

1. **Create Starter Level**: Click **Create Starter Level** in the dock to spawn a **`64 × 64` native `DraftBrush` floor** (editable & bakeable), directional sun light, and player spawn.
2. **Block Out, Cut & Generate Structures**:
   - Pick **Draw** (`B`) and a shape (`Box`, `Cylinder`, `Wedge`, `Sphere`, or `Cone`) on the left viewport rail: **click start point → move to drag base → click to lock → move to set height** (hold-drag and negative-height extrusion are both supported).
   - Press **`Shift+Z`** during a Cut drag for **Cut-Through**. Hold **`Shift`** for uniform proportions, **`Alt`** to draw from center outward, and **`Ctrl`** to invert grid snap / bypass Smart Guides.
   - Open the non-modal **Structures** floating card from the left rail to generate stairs, arches, spiral stairs, door frames, and more (3D ghost placement, **`R`** to rotate 90°, auto-grouped on creation).
3. **Apply Materials & UVs**: Drag `.png/.jpg/.webp/.tres/.material` onto brushes or faces, press **`T`** for 4-layer vertex-color Blend Paint, or apply whole-brush **`NoDraw`** in Object mode.
4. **Bake & Playtest**: Click **Test Level** in the top bar or press **`Alt+P`** to validate, bake, and playtest.

## Essential Shortcuts

| Shortcut | Action |
|---|---|
| `B` | Draw mode (two-click base + height stage) |
| `V` | Toggle Godot Select / Transform in Object mode (returns to Object mode from sub-modes) |
| `T` | Toggle 4-layer vertex-color Blend Paint (`1–4` switch channels) |
| `1` / `2` / `3` | Switch to **Vertex / Edge / Face** edit mode |
| `Tab` | Toggle Object / Edit mode |
| `Shift` / `Alt` / `Ctrl` | While drawing: uniform shape / center outward / invert snap & Smart Guides |
| `Shift+Z` | Cut-Through during a Cut drag |
| `E` | Face mode: modal Extrude (supports MMB camera orbit) |
| `I` | Face mode: popup-free 3D Inset |
| `Ctrl+X` | Dissolve redundant vertices, coplanar edges & coplanar faces |
| `J` / `Shift+J` | Vertex mode: connect/flip edge, or force slice along the two-vertex plane |
| `Ctrl+G` | Group selected brushes (**double-click** group to isolate & edit, `Esc` to exit) |
| `Shift+A` | Quick object placement popup |
| `Alt+P` | Validate, bake, and playtest (**Test Level**) |

See the full shortcut table in **[`docs/guide/USER_GUIDE.md`](docs/guide/USER_GUIDE.md#8-常用快捷键一页速查)**.

## Highlights in `v0.3.6` (vs upstream `0.4.1-dev`)

- **In-Editor One-Click Update & Restart**: Fixed letter hotfix version comparison (`0.3.5 < 0.3.5a < 0.3.5b`, `0.3.5-alpha < 0.3.5`) and added **Download & Install Update** to the Console version menu with progress bar, cancellation, ZIP validation, dev-checkout/symlink overwrite protection, and one-click Godot editor restart.

- **Dual-Layer 3D Viewport HUD Scaling & HiDPI Alignment**: All four floating HUD bars (left rail, top-right shortcut card, bottom-right bar, and bottom context island) respect Godot's `editor_scale` uniformly with scaled top-right XYZ gizmo clearance; subtly auto-fits to the active 3D viewport size without mutating your saved preference, plus a **75%–150% scale slider** and **Auto** reset button in a responsive Preferences grid (1–4 columns, word-wrapped labels).
- **3D Ray-Projected Height Drag (DPI-Independent)**: Draw Step 2 projects the cursor onto a camera-facing virtual plane along the extrusion axis so the top face tracks the pointer 1:1 (supporting negative depth and zero-jump MMB orbit re-anchoring), automatically falling back to damped **`32 px/m`** pixel drag at steep top-down angles or via the **Classic pixel-based height drag** preference toggle.

- **Non-Modal Parametric Structure Card & Auto-Grouping**: Access 8 structure builders (stairs, arches, spiral stairs, door frames, etc.) from the left rail via a compact draggable/resizable Godot-native card with soft-range sliders, 3D ghost preview, **`R`** 90° rotation, and automatic grouping on creation (**click selects group, double-click isolates & edits, `Esc` exits**).
- **Visual Grid-Snapped Array (`Array 2.0`)**: Grid-snapped interactive dragging with unbounded mouse drag support and **`Tab` / `F9`** exact input popover, fixing runaway slider/count sensitivity.
- **Native `DraftBrush` Starter Floor**: **Create Starter Level** now spawns a **`64 × 64` native `DraftBrush`** instead of a legacy giant CSG slab, so it can be edited and baked directly.
- **Native Godot 4.8 `EditorTheme` & Splittable Workspace**: Translucent left viewport rail + dynamic bottom context toolbar; unified right dock (`UV / Objects / Materials / Level`) with vertical/horizontal splits and true pop-out native `EditorDock` windows (auto-hides single-tab headers).
- **Local Dot Grid (Zero Flicker) & Transient Smart Guides**: Radial-discard anti-aliased dot grid with dark-halo high-contrast dots following surface depth (auto-hides in Step 2 & Object mode), plus transient magenta/green/cyan alignment and slope guides (`Ctrl` bypasses).
- **Two-Click Draw, MMB Navigation & Cut-Through**: Two-click base + height stage, origin crosshair, dual-layer X-ray wireframe bbox, signed normal depth readout, `0.02m` anti-Z-fighting bias, all-direction **`Shift+Z`** Cut-Through, and zero-jump MMB camera navigation during Step 2 and modal Extrude.
- **4-Layer Blend Paint (`T`)**: Compact flat 4-slot recipe drawer, **skip Cut brushes**, **single-brush lock** toggle, two-stage warning on carved brushes, live subtract preview color reprojection, full bake preservation, and `Ctrl+Z` undo for blend material changes.
- **Unlimited Local Live Boolean Preview**: Dirty-cached per-wall CSG subtract preview with no fixed subtraction count cap; carved interiors inherit the host wall material unless overridden; immediate orphan mesh cleanup on delete.
- **Vertex / Edge / Face Modeling Suite**: `V` toggles & remembers Godot Select/Transform modes; Vertex/Edge modes auto-hide gizmos; popup-free **3D Inset (`I`)**, modal Extrude (`E`), cross-brush `Bridge`, **`Ctrl+X` Dissolve** (redundant vertices, coplanar edges & faces), `J` / `Shift+J`, `Loop Cut`, and `Hollow` with top-most wireframe preview.
- **Global Project Materials, NoDraw & 1:1 UV Editor**: Auto-scans project material directories on `filesystem_changed`, drag-and-drop import, multi-folder filtering, object-mode whole-brush **NoDraw**, hides the 150 built-in prototype materials by default, clipped 1:1 UV canvas with `100%` fit and `UV ▴` popover bar, plus **automatic face-highlight dodge when hovering the UV tab**.
- **Object Browser, Volume Brushes & One-Click Bake**: Recursive scanning for `.tscn/.scn/.glb/.gltf/.obj/.fbx`, `Shift+A` single/continuous placement, `DraftBrush -> prop_detail` conversion, 11 volume brushes, non-destructive Auto NoDraw, 8-point sanity check, 0ms Draft ↔ Baked view toggle with `BakedGeometry` grab lock, and `LightmapGI` presets.
- **Conflict-Free Shortcuts, Update Check & Live CN/EN Switch**: Searchable `Shortcuts` tab and GitHub Releases update menu in the bottom Console, plus instant **CN / EN** language switching.

## Paths Written by the Plugin

- `res://.hammerforge/`: autosave and editor temporary state
- `res://hammerforge_entities.json`: optional project custom entity definitions
- `res://prefabs/`: optional user-saved prefabs
- Optional `ProjectSettings` keys: `hammerforge/lightmap/presets_dir`, `hammerforge/playtest/default_player_scene`

## Links & License

- Upstream docs: <https://saworbit.github.io/hammerforge/>
- Upstream repo: <https://github.com/saworbit/hammerforge>
- License: MIT License (upstream author Shane Wall; fork notice in [`LICENSE`](LICENSE)).
