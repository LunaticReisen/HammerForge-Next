# HammerForge Next

[English](README.md) | [简体中文](README.zh-CN.md)

> Independent fork of **HammerForge** (`0.4.1-dev`, by Shane Wall), licensed under the MIT License.
> Independent SemVer versioning: **`v0.3.5`** · Positioning: **Lightweight Source 2 Hammer for Godot 4.7+ / 4.8**

> [!NOTE]
> This is a personal hobby project driven by my own workflow needs. **Updates and maintenance are irregular**, and releases may include experimental changes, removed legacy features, or untested edge-case bugs. Please back up your project and use version control before adopting it in production. Bug reports are welcome, though response times cannot be guaranteed.

> **📖 Documentation (Start here)**
> - **[v0.3.5 User Guide & Shortcut Cheat Sheet (中文)](docs/guide/USER_GUIDE.md)** — Complete workflow guide from installation to baking
> - **[Comparison vs Upstream 0.4.1-dev (中文)](docs/guide/VS_UPSTREAM_0.4.1.md)** — What changed, what was added, and what was removed
> - Developer docs: [Fork Changes](docs/dev/FORK_CHANGES.md) · [UI Design System](docs/dev/UI_DESIGN_SYSTEM.md)

![HammerForge Next v0.3.5 Editor Preview](docs/assets/preview.jpg)

Brush-based level editing inside the Godot editor. Block out rooms, carve doorways,
tune UVs, place interactive props, and bake to optimised meshes with collisions
and lightmaps without leaving Godot.

Requires **Godot 4.7 or newer** (tested on **Godot 4.8**).

## Enable it

Everything lives inside `addons/hammerforge/` with no external hard dependencies.

1. Copy `addons/hammerforge/` into your project at `res://addons/hammerforge/`.
2. Enable **HammerForge Next** under **Project > Project Settings > Plugins** (no editor restart required).

## Quick start

1. Click **Create Starter Level** in the dock to spawn a floor, sun, and player spawn.
2. Pick **Draw** (`B`) and a shape (`Box`, `Cylinder`, `Wedge`, `Sphere`, or `Cone`) on the left viewport rail. **Click to place the start point → move to drag the base → click to lock → move to set height** (hold-drag and negative-height extrusion are both supported).
3. Press **`Shift+Z`** during a Cut drag for **Cut-Through**. Hold **`Shift`** for uniform proportions, **`Alt`** to draw from center outward, and **`Ctrl`** to invert grid snap / bypass Smart Guides.
4. Click **Test Level** in the top bar to validate, bake, and playtest.

See the full shortcut table in **[`docs/guide/USER_GUIDE.md`](docs/guide/USER_GUIDE.md#8-常用快捷键一页速查)**.

## Highlights in `v0.3.5` (vs upstream `0.4.1-dev`)

- **Native Godot 4.8 `EditorTheme` & Splittable Workspace**: Translucent left viewport rail + dynamic bottom context toolbar; unified right dock (`UV / Objects / Materials / Level`) with vertical/horizontal splits and true pop-out native `EditorDock` windows (auto-hides single-tab headers).
- **Local Dot Grid (Zero Flicker)**: Replaces the legacy 500m wireframe sheet with a radial-discard anti-aliased dot grid (dark-halo high-contrast dots legible on white and dark surfaces, dual sub-pixel fade, cursor-distance bias, hidden when cursor leaves). Follows surface depth, stays anchored over empty space, rises with the top face in Step 2, auto-hides in Object mode, and tints by mode.
- **Transient Smart Guides**: Active in Draw & Edit modes (bypassed by `Ctrl`, max 2 finite segments, vanishes immediately when leaving reach): vertex/midpoint/centre alignment (including face-local U/V, dual-axis intersections, and vertical height green guides) plus sloped edge **Extension / Perpendicular 90° / Parallel** guides.
- **Two-Click Draw, MMB Navigation & Cut-Through**: Two-click base + height stage, origin crosshair on first click, translucent preview with **dual-layer X-ray wireframe bbox**, **signed normal depth readout** (e.g. `4.5 x -7.5 x 5.5`), automatic side-face normal drawing, `0.02m` anti-Z-fighting bias, **`Shift+Z`** Cut-Through (horizontal & vertical faces), 0ms modifier refresh while stationary, and **zero-jump MMB camera navigation** during Draw Step 2 / two-click Step 1 / modal Extrude.
- **4-Layer Blend Paint (`T`)**: Top-level vertex-color blend paint mode with a compact flat 4-slot recipe drawer, two-stage warning on carved brushes, live subtract preview color reprojection, and full bake / CSG weight preservation.
- **Unlimited Local Live Boolean Preview**: Dirty-cached per-wall CSG subtract preview with no fixed subtraction count cap; carved interiors inherit the host wall material unless overridden; immediate orphan mesh cleanup on delete.
- **Vertex / Edge / Face Modeling Suite**: `V` toggles & remembers Godot Select/Transform modes; Vertex/Edge modes auto-hide gizmos; popup-free **3D Inset (`I`)**, modal Extrude (`E`), cross-brush `Bridge`, `Merge Faces`, **`Ctrl+X` Dissolve** (redundant vertices, coplanar edges & faces), `J` connect/flip & `Shift+J` force slice, `Loop Cut`, and `Hollow` with top-most wireframe preview.
- **Global Project Materials, NoDraw & 1:1 UV Editor**: Auto-scans project material directories on `filesystem_changed`, supports drag-and-drop import, multi-folder filtering, object-mode **whole-brush NoDraw** (`Alt+T` / footer button), optional **New brushes default to NoDraw** preference, and hides the 150 built-in prototype materials by default. Clipped square 1:1 UV canvas with `100%` fit and a compact bottom `UV ▴` popover bar.
- **Object Browser & Logic Props**: Recursive scanning for `.tscn/.scn/.glb/.gltf/.obj/.fbx` with 3D thumbnails, `Shift+A` single/continuous placement, and one-click `DraftBrush -> prop_detail` conversion with inline wiring.
- **11 Volume Brushes & One-Click Bake Pipeline**: Non-destructive **Auto NoDraw**, **8-point sanity check**, 0ms Draft ↔ Baked view toggle with `BakedGeometry` grab lock, and `LightmapGI` presets (`Draft / Preview / Final`).
- **17-Key Non-Conflicting Shortcuts, Update Check & Live CN/EN Switch**: Searchable `Shortcuts` tab and GitHub Releases update menu in the bottom Console, plus instant **CN / EN** language switching.

## Paths Written by the Plugin

- `res://.hammerforge/`: autosave and editor temporary state
- `res://hammerforge_entities.json`: optional project custom entity definitions
- `res://prefabs/`: optional user-saved prefabs
- Optional `ProjectSettings` keys: `hammerforge/lightmap/presets_dir`, `hammerforge/playtest/default_player_scene`

## Links & License

- Upstream docs: <https://saworbit.github.io/hammerforge/>
- Upstream repo: <https://github.com/saworbit/hammerforge>
- License: MIT License (upstream author Shane Wall; fork notice in [`LICENSE`](LICENSE)).
