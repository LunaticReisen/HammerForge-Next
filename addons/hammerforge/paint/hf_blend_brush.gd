@tool
class_name HFBlendBrush
extends RefCounted
## 两套混合笔刷模板：
##   A  （默认）= 4×4 网格 + 连续权重（软过渡）
##   B1         = 4×4 网格 + 权重拍成 2 档（硬台阶）
## 笔刷只写 HFDisplacementData.alphas（0..1，0 = 材质 A，1 = 材质 B），
## 真正的混合由 blend_mask_pbr 的 mask_source=2 读顶点色再做。

enum Style { SMOOTH = 0, HARD_2 = 1 }

const DEFAULT_STYLE := Style.SMOOTH
const DEFAULT_POWER := 2  ## 2 = 4×4 网格（(1<<2)+1 = 5 个顶点/边）
const STYLE_NAMES := ["A（连续）", "B1（2 档）"]


static func default_style() -> int:
	return DEFAULT_STYLE


static func style_name(style: int) -> String:
	if style < 0 or style >= STYLE_NAMES.size():
		return "?"
	return STYLE_NAMES[style]


## 这套风格在材质上对应的 blend_steps（0 = 连续，不拍档）
static func style_blend_steps(style: int) -> float:
	return 2.0 if style == Style.HARD_2 else 0.0


## 写入权重前按风格量化：连续风格原样，B1 拍成 0 / 0.5 / 1
static func quantize(style: int, weight: float) -> float:
	var w := clampf(weight, 0.0, 1.0)
	if style == Style.HARD_2:
		return roundf(w * 2.0) / 2.0
	return w


## 确保这块面有可写的位移数据；没有就按 4×4 建一个零位移的。
## 返回 true 表示这块面现在有 alphas 可写。
static func ensure_displacement(face: FaceData, power: int = DEFAULT_POWER) -> bool:
	if face == null:
		return false
	if face.displacement is HFDisplacementData:
		return true
	var disp := HFDisplacementData.new()
	disp.power = clampi(power, 0, 6)
	var d: int = disp.get_dim()
	disp.distances = PackedFloat32Array()
	disp.distances.resize(d * d)
	disp.alphas = PackedFloat32Array()
	disp.alphas.resize(d * d)
	face.displacement = disp
	return true


## 在 UV 空间画一笔：uv 是笔刷中心（0..1），radius 也是 UV 单位。
## target: 1 = 刷向材质 B，0 = 刷回材质 A。
## 返回被改动的顶点数。
static func paint_uv(
	face: FaceData,
	uv: Vector2,
	radius: float,
	strength: float,
	target: float,
	style: int = DEFAULT_STYLE
) -> int:
	if not ensure_displacement(face):
		return 0
	var disp: HFDisplacementData = face.displacement
	var d: int = disp.get_dim()
	if disp.alphas.size() != d * d:
		disp.alphas.resize(d * d)
	var r := maxf(radius, 0.001)
	var s := clampf(strength, 0.0, 1.0)
	var t := clampf(target, 0.0, 1.0)
	var touched := 0
	for row in d:
		for col in d:
			var p := Vector2(float(col) / float(d - 1), float(row) / float(d - 1))
			var dist := p.distance_to(uv) / r
			if dist >= 1.0:
				continue
			var falloff := 1.0 - smoothstep(0.0, 1.0, dist)
			var amount := s * falloff
			if amount <= 0.0001:
				continue
			var i: int = row * d + col
			var current: float = disp.alphas[i]
			var mixed: float = lerpf(current, t, amount)
			disp.alphas[i] = quantize(style, mixed)
			touched += 1
	return touched


## 一笔从 uv_a 拉到 uv_b（用于拖动涂抹）。
static func paint_line_uv(
	face: FaceData,
	uv_a: Vector2,
	uv_b: Vector2,
	radius: float,
	strength: float,
	target: float,
	style: int = DEFAULT_STYLE
) -> int:
	var length := uv_a.distance_to(uv_b)
	var steps := maxi(1, int(ceil(length / maxf(radius * 0.5, 0.01))))
	var touched := 0
	for i in steps + 1:
		var t := float(i) / float(steps)
		touched += paint_uv(face, uv_a.lerp(uv_b, t), radius, strength, target, style)
	return touched
