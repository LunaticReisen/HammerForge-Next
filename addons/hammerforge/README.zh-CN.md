# HammerForge Next

[English](README.md) | [简体中文](README.zh-CN.md)

> 基于 **HammerForge**（`0.4.1-dev`，原作者 Shane Wall）深度重构的独立分支，继续采用 MIT 协议开源。
> 独立语义化版本号：**`v0.3.2`** · 定位：**轻量化 Source 2 Hammer（Godot 4.7+ / 4.8 实测）**

> **📖 完整使用文档位于仓库根目录 `docs/guide/`**
> - `docs/guide/USER_GUIDE.md` — `v0.3.2` 使用指南与一页纸快捷键速查
> - `docs/guide/VS_UPSTREAM_0.4.1.md` — 与上游 HammerForge `0.4.1-dev` 差异总览
> - `docs/dev/FORK_CHANGES.md` · `docs/dev/UI_DESIGN_SYSTEM.md` — 开发者技术记录

在 Godot 编辑器内直接用画刷（Brush）搭建关卡：拉出房间、切割门洞、调整 UV、摆放机关道具，并一键烘焙为带碰撞与光照贴图的优化网格。

## 启用插件

1. 将本 `hammerforge` 文件夹放到项目的 `res://addons/hammerforge/`。
2. 打开 **项目 → 项目设置 → 插件（Plugins）**，勾选启用 **HammerForge Next**（无需重启编辑器）。

## 30 秒快速上手

1. 点击面板中的 **创建起始关卡（Create Starter Level）**，自动生成地板、太阳光与出生点。
2. 在 3D 视口左侧工具条选择 **绘制（`B`）** 与基础几何体（`Box`、`Cylinder`、`Wedge`、`Sphere`、`Cone`），**点一下定起点 → 移动拉底面 → 再点锁底面 → 滑动定高度**（兼容按住拖拽与负高度反向拉伸）。
3. 挖空绘制时按 **`Shift+Z`** 一键穿透当前物体；按住 **`Shift`** 锁正形、**`Alt`** 中心外扩、**`Ctrl`** 临时反转吸附 / 绕过智能辅助线。
4. 点击顶栏 **测试关卡（Test Level）** 一键自检、烘焙并试玩。

## `v0.3.2` 核心亮点（相比上游 `0.4.1-dev`）

- **原生 Godot 4.8 `EditorTheme` 与可分屏工作区**（`UV / 对象 / 材质 / 关卡` 上下/左右分屏与真原生浮窗）
- **局部点阵网格**（零闪烁、按模式着色、物体模式自动隐藏）
- **瞬态智能辅助线**（洋红中点/中心/顶点/垂直高度绿色对齐 + 青色斜边延长/90° 垂线/平行）
- **两点定底面 + 中键调视角不跳高度 + 穿透（`Shift+Z`）+ 贴侧面自动沿法向绘制**
- **4 通道顶点色混合绘制（`T`）**（扁平配方抽屉、实时切割回填与烘焙/CSG 保留）
- **无上限脏缓存局部实时布尔挖洞预览**（删块即清零残留）
- **无弹窗 3D 内缩（`I`）、融并共面、`Ctrl+X` 融并顶点/边/共面、`J`/`Shift+J` 切面、`Loop Cut`、`Hollow` 置顶线框**
- **全局项目材质自动刷新、整刷一键 NoDraw、1:1 UV 画布、对象递归扫描、11 种体积笔刷与 `LightmapGI` 管线**
- **默认 17 键无冲突快捷键、GitHub 更新检查 & 内置 CN / EN 即时切换**

上游仓库：<https://github.com/saworbit/hammerforge> · 协议：MIT License（原作者 Shane Wall；见 [`LICENSE`](LICENSE)）。
