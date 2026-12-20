# HammerForge Next

[English](README.md) | [简体中文](README.zh-CN.md)

> 基于 **HammerForge**（`0.4.1-dev`，原作者 Shane Wall）深度重构的独立分支，继续采用 MIT 协议开源。
> 独立语义化版本号：**`v0.3.1a`** · 定位：**轻量化 Source 2 Hammer（Godot 4.7+ / 4.8 实测）**

> **📖 文档导航（第一次使用请先看这里）**
> - **[v0.3.1a 使用指南与快捷键速查](docs/guide/USER_GUIDE.md)** — 从安装、绘制、点阵网格、AI 智能辅助线到烘焙的完整上手手册
> - **[与上游 HammerForge 0.4.1-dev 差异总览](docs/guide/VS_UPSTREAM_0.4.1.md)** — 改了什么、新增了什么、移除了什么（按模块对比）
> - 开发者参考：[魔改变更明细](docs/dev/FORK_CHANGES.md) · [UI 设计规范](docs/dev/UI_DESIGN_SYSTEM.md)

![HammerForge Next v0.3.1a 编辑器预览](docs/assets/preview.jpg)

在 Godot 编辑器内直接用画刷（Brush）搭建关卡：拉出房间、切割门洞、调整 UV、摆放机关道具，并一键烘焙为带碰撞与光照贴图的优化网格。

## 启用插件

整个插件全部位于 `addons/hammerforge/` 目录内，无外部硬依赖。

1. 将 `addons/hammerforge/` 文件夹放到项目的 `res://addons/hammerforge/`。
2. 打开 **项目 → 项目设置 → 插件（Plugins）**，勾选启用 **HammerForge Next**（无需重启编辑器）。

## 30 秒快速上手

1. 点击面板中的 **创建起始关卡（Create Starter Level）**，自动生成地板、太阳光与出生点。
2. 在 3D 视口左侧工具条选择 **绘制（`D`）** 与基础几何体（`Box`、`Cylinder`、`Wedge`、`Sphere`、`Cone`），**点一下定起点 → 移动拉底面 → 再点锁底面 → 滑动定高度**（兼容按住拖拽与负高度反向拉伸）。
3. 挖空绘制时按 **`Shift+Z`** 一键穿透当前物体；按住 **`Shift`** 锁正形、**`Alt`** 中心外扩、**`Ctrl`** 临时反转吸附 / 绕过智能辅助线。
4. 点击顶栏 **测试关卡（Test Level）** 一键自检、烘焙并试玩。

完整按键表与技巧见 **[`docs/guide/USER_GUIDE.md`](docs/guide/USER_GUIDE.md#8-常用快捷键一页速查)**。

## `v0.3.1a` 核心亮点（相比上游 `0.4.1-dev`）

- **原生 Godot 4.8 `EditorTheme` 与可分屏工作区**：3D 视口左侧工具条 + 动态底部上下文条；右侧 `UV / 对象 / 材质 / 关卡` 支持上下/左右分屏与拖出真原生 `EditorDock` 浮窗，单页签自动隐藏多余顶栏。
- **BoxCutter 局部点阵网格（零闪烁）**：彻底移除旧 500m 全屏线框网格，改为双子像素淡出的圆形径向点阵（**1px 深色暗边 + 高饱和亮芯**，纯白顶面与深灰地面均清晰）；实时贴合表面深度、空地不漂移、无光标隐藏、**Step 2 随顶面升降**，**物体模式自动隐藏**（交给 Godot 原生 3D 网格）。
- **Adobe AI 风格瞬态智能辅助线**：绘制/编辑模式下靠近顶点/中点/中心弹出洋红对齐线（含贴面局部 U/V 与双轴交点），靠近斜边弹出青色延长线 / 90° 垂线 / 平行线；移开即灭、`Ctrl` 临时绕过。
- **BoxCutter 级绘制与穿透**：两点定底面、首击十字标点、半透明预览 + **双层置顶透视线框**、**法向负号显示**（`4.5 x -7.5 x 5.5`）、悬停侧面自动沿法向绘制、挖空自动外扩 `0.02m` 防 Z-fighting、**全方向（含水平顶面）`Shift+Z` 一键穿透**、修饰键静止即时刷新。
- **无上限局部实时布尔挖洞**：按加法墙体脏缓存实时更新 CSG 挖洞（不限减法块数量），内壁默认继承宿主主材质，删块即刻清理孤儿替身网格。
- **点 / 边 / 面建模套件**：物体模式 `V` 切换选择/变换；点/线自动藏 Gizmo；无弹窗 **3D 内缩（`I`）**、模态挤出（`E`）、`Bridge` 桥接、`Merge Faces` 融并共面、`J` / `Shift+J` 连点翻边与强制切分、`Loop Cut`、`Hollow` 置顶线框预览。
- **全局项目材质库与 1:1 UV 编辑器**：监听文件系统自动刷新项目材质、拖入即导入、默认隐藏 150 个内置原型材质；1:1 裁切正方形 UV 画布、`100%` 一键适配与底栏 `UV ▴` 上弹子栏。
- **对象库与逻辑机关**：递归扫描 `.tscn / .scn / .glb / .gltf / .obj / .fbx` 与 3D 缩略图，`Shift+A` 单次/连放，`DraftBrush` 一键转静态逻辑道具 `prop_detail`。
- **11 种体积笔刷与一键烘焙管线**：非破坏 **Auto NoDraw**、**8 项烘焙前自检**、0ms 草稿态 ↔ 烘焙态切换与 `BakedGeometry` 防误拖锁定、`LightmapGI` 预设（`Draft / Preview / Final`）。
- **默认 17 键无冲突快捷键 & 内置中文热切换**：控制台自带可搜索 `Shortcuts` 页签，顶栏支持 **CN / EN** 即时切换。

## 项目写入路径与配置

- `res://.hammerforge/`：自动保存与编辑器临时状态
- `res://hammerforge_entities.json`：项目自定义实体定义（可选）
- `res://prefabs/`：手动保存的 Prefab（可选）
- `ProjectSettings` 可选键：`hammerforge/lightmap/presets_dir`、`hammerforge/playtest/default_player_scene`

## 相关链接与协议

- 上游文档：<https://saworbit.github.io/hammerforge/>
- 上游仓库：<https://github.com/saworbit/hammerforge>
- 开源协议：MIT License（上游原作者 Shane Wall；独立分支版权归属见 [`LICENSE`](LICENSE)）。
