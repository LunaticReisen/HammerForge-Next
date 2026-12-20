# HammerForge Next

[English](README.md) | [简体中文](README.zh-CN.md)

> Independent fork of **HammerForge** (`0.4.1-dev`, by Shane Wall), licensed under the MIT License.
> Independent SemVer versioning: **`v0.3.2`** · Positioning: **Lightweight Source 2 Hammer for Godot 4.7+ / 4.8**

> **📖 Full documentation lives in `docs/guide/` at the repository root**
> - `docs/guide/USER_GUIDE.md` — `v0.3.2` User Guide & Shortcut Cheat Sheet (中文)
> - `docs/guide/VS_UPSTREAM_0.4.1.md` — Comparison vs upstream `0.4.1-dev` (中文)
> - `docs/dev/FORK_CHANGES.md` · `docs/dev/UI_DESIGN_SYSTEM.md` — Developer docs

Brush-based level editing inside the Godot editor. Block out rooms, carve doorways,
tune UVs, place interactive props, and bake to optimised meshes without leaving Godot.

Requires **Godot 4.7 or newer** (tested on **Godot 4.8**).

## Enable it

1. Place this `hammerforge` folder at `res://addons/hammerforge/`.
2. Enable **HammerForge Next** under **Project > Project Settings > Plugins** (no restart required).

## Quick start

1. Click **Create Starter Level** in the dock to spawn a floor, sun, and player spawn.
2. Pick **Draw** (`B`) and a shape (`Box`, `Cylinder`, `Wedge`, `Sphere`, or `Cone`) on the left rail. **Click start → move base → click to lock → slide height** (supports hold-drag and negative extrusion).
3. Press **`Shift+Z`** during Cut for **Cut-Through**. Hold **`Shift`** for uniform, **`Alt`** from center, **`Ctrl`** to invert snap / bypass Smart Guides.
4. Click **Test Level** to validate, bake, and playtest.

## Highlights in `v0.3.2`

- **Native Godot 4.8 `EditorTheme` & Splittable `EditorDock` Workspace**
- **Local Dot Grid** (zero flicker, mode-tinted, auto-hidden in Object mode)
- **Transient Smart Guides** (midpoint/centre/vertex/vertical height + sloped edge extension/perpendicular 90°/parallel)
- **Two-Click Base + Height, MMB Navigation, `Shift+Z` Cut-Through, Side-Face Normal Drawing**
- **4-Layer Blend Paint (`T`)** (flat recipe drawer, live cut preview reprojection & bake/CSG preservation)
- **Unlimited Local Live Boolean Preview** (with immediate cleanup on delete)
- **3D Inset (`I`), `Merge Faces`, `Ctrl+X` Dissolve, `J`/`Shift+J` Slice, `Loop Cut`, `Hollow` Wireframe Preview**
- **Global Auto-Refreshing Materials, Whole-Brush NoDraw, 1:1 UV Canvas, 11 Volume Brushes & `LightmapGI` Pipeline**
- **17-Key Non-Conflicting Shortcuts, Update Check & Live CN / EN Switch**

Upstream repo: <https://github.com/saworbit/hammerforge> · License: MIT License (Shane Wall; see [`LICENSE`](LICENSE)).
