# HammerForge Next 2.0 架构路线图：Half-Edge PolyMesh 与 N-gon 支持评估

> 状态：**架构决策记录（ADR）/ 远期路线图**
> 基线版本：`v0.3.2-p42`
> 关联记录：[`FORK_CHANGES.md`](FORK_CHANGES.md)

---

## 1. 现状（`v0.3.x`）与移除「表面自由切刀」的决策

### 1.1 `DraftBrush` 实际能力边界

HammerForge Next `v0.3.x` 的核心几何体是 `DraftBrush`（`Array[FaceData]`）：

- `FaceData.local_verts` 为 `PackedVector3Array`，**已经可以存储凸 N-gon**（例如圆柱顶/底面的 16 边形）。
- 真正受限的是以下底层假设全部建立在**凸平面面片 + 无共享拓扑表**之上：
  - `FaceData.triangulate()` 使用简单扇形三角化（triangle fan），凹面会折面或背面剔除消失；
  - 射线选面、UV 投影、碰撞体生成、实时布尔/CSG 裁剪、`.map` 导入导出、`HFSolidMeasure` 闭合校验均假设面片为凸且笔刷整体为凸；
  - 顶点与边没有全局 ID，也没有邻接面引用，全靠 `0.001m–0.002m` 距离阈值匹配。

### 1.2 为何在 `v0.3.2-p42` 移除表面自由切刀

在无 Half-Edge 底座的凸体笔刷上维护单面自由多边形切割（Surface Cut），本质上是在徒手模拟半个 BMesh：

- 封闭形状与凹口切面必须强制拆分为大量碎三角形；
- 后续即使执行融并共面或消除顶点，也容易残留共线 T 型接点与蜘蛛网拓扑，连累撤销校验、光照 UV2 和邻面编辑；
- 与 TrenchBroom（纯凸体 CSG 笔刷）相比，TrenchBroom 同样**不提供**单面自由多边形切刀，只提供 2/3 点穿透式 Clip Tool；Source 2 Hammer 之所以能提供表面 Cut Tool，是因为 Valve 在 Source 2 中彻底放弃了 CSG 笔刷并重写了 Half-Edge Mesh 引擎。

**`v0.3.2-p42` 决策**：收敛 `v0.3.x` 为稳定可靠的 **TrenchBroom 风格凸体笔刷工具集**：

- 切块/斜切/跨笔刷切割：统一使用唯一的穿透切刀（`K` / `C`）；
- 单面规则细分与开洞：使用环切（`Ctrl+R`）、连接顶点（`J`）、内插（`I`）、挤出（`E`）与非破坏性红色布尔减切；
- 复杂凹面/有机模型：交由 Blender 制作后以 `.glb` 导入。

---

## 2. 耦合规模快照与拒绝「半吊子凹面补丁」的原因

截至 `v0.3.2-p41` 对 `addons/hammerforge/` 的静态统计：

- GDScript 总量：**316 个 `.gd` 文件，约 186,410 行代码**；
- 直接引用 `DraftBrush`、`FaceData`、`.faces`、`rebuild_mesh`、`csg` 或 `carve` 的文件：**152 个**（`dock.gd`、`level_root.gd`、`hf_bake_system.gd`、`hf_brush_system.gd`、`brush_instance.gd`、`hf_vertex_system.gd` 等核心文件均超过 2,700 行）。

若不更换底座、仅给 `FaceData` 打补丁引入凹面耳切（Ear-Clipping）：

- 预计需 3–5 天改动三角化、射线拾取、描边、非凸碰撞拆分与布尔保护；
- 依然**不支持带洞 N-gon**（挖洞仍须拆块）；
- 依然**没有 Half-Edge 拓扑**，无法干净执行通用 Edge/Vertex Dissolve；
- Quake `.map` 格式天生只认凸体笔刷，后续每个几何工具都要额外维护凹面边界情况，维护成本倍增。

因此明确**不采用**对 `FaceData` 强补凹面耳切的折中方案。

---

## 3. HammerForge 2.0 蓝图：独立 `PolyMesh` 节点

如果未来决定迈向 2.0（或拆分为独立的新一代关卡编辑器项目），**不要原地把 `DraftBrush` 改成网格**，而应采用共存策略：

1. **新增兄弟节点 `PolyMesh`（`HFPolyMesh`）**
   - `DraftBrush` 保留用于快速白盒凸体与 `.map` 兼容；
   - `PolyMesh` 使用真正的 **Half-Edge / BMesh** 拓扑内核：共享 `Vertex` / `HalfEdge` / `Edge` / `Face` 表、支持外环 + 任意数量内洞环（Hole Loops）、欧拉操作（Euler Ops）、约束耳切或 CDT 三角化，以及自动凸分解 / Trimesh 碰撞切换。
2. **性能与语言边界评估**
   - `v0.3.x` 保持纯 GDScript 约束；
   - 2.0 大型关卡若在纯 GDScript 下跑 Half-Edge + 实时布尔遇到瓶颈，可评估将核心拓扑内核下沉为可选 C++ / Rust GDExtension，外层工具与 UI 仍保留 GDScript。
3. **分阶段里程碑与粗略工作量**

| 阶段 | 核心内容 | 粗略工时 |
|---|---|---|
| M0 | Half-Edge 内核、拓扑不变量校验、序列化格式、增量撤销快照 | 1–2 周 |
| M1 | 点/边/面编辑、真正的表面自由切刀、无损 Dissolve、N-gon 挤出/内插/倒角/环切 | 2–3 周 |
| M2 | UV 投影与展开、Lightmap UV2、碰撞凸分解、实时烘焙与 Brush 互转桥接 | 2–4 周 |
| M3 | 边界用例压测、性能调优与回归稳定化 | 2–4 周 |

> 总计：做到「能画能切」约 2–4 周；达到与当前凸体笔刷同等的撤销/烘焙/碰撞稳定度约需 **1–3 个月**。

---

## 4. 触发升级到 2.0 的判据

满足以下大多数条件时再启动 `PolyMesh` 2.0 支线，否则继续停留在 `v0.3.x + Blender` 组合：

- 关卡白盒阶段频繁需要**在编辑器内**制作带洞墙面、弧形非凸通道或复杂多边形结构，Blender 往返已成为明显瓶颈；
- 当前核心游戏项目已进入稳定期，或有整块独立时间用于底层编辑器重构；
- 明确接受将插件演进为独立产品线（支持纯 GDScript 外的内核评估或独立仓库版本）。
