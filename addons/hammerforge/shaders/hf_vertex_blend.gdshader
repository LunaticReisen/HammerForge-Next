shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Generic 4-layer vertex-color PBR blend shader (Source 2 WorldVertexTransition style).
// Channel mapping:
//   Base = 1.0 - (R + G + B)
//   R    = COLOR.r
//   G    = COLOR.g
//   B    = COLOR.b

group_uniforms Layer_Base;
uniform sampler2D albedo_base : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 tint_base : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform sampler2D normal_base : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float normal_strength_base : hint_range(0.0, 2.0) = 0.0;
uniform sampler2D roughness_tex_base : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float roughness_base : hint_range(0.0, 1.0) = 0.85;
uniform sampler2D height_base : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform bool use_height_tex_base = false;
uniform float uv_scale_base : hint_range(0.05, 32.0) = 1.0;

group_uniforms Layer_R;
uniform sampler2D albedo_r : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 tint_r : source_color = vec4(0.85, 0.72, 0.58, 1.0);
uniform sampler2D normal_r : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float normal_strength_r : hint_range(0.0, 2.0) = 0.0;
uniform sampler2D roughness_tex_r : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float roughness_r : hint_range(0.0, 1.0) = 0.85;
uniform sampler2D height_r : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform bool use_height_tex_r = false;
uniform float uv_scale_r : hint_range(0.05, 32.0) = 1.0;

group_uniforms Layer_G;
uniform sampler2D albedo_g : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 tint_g : source_color = vec4(0.55, 0.70, 0.45, 1.0);
uniform sampler2D normal_g : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float normal_strength_g : hint_range(0.0, 2.0) = 0.0;
uniform sampler2D roughness_tex_g : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float roughness_g : hint_range(0.0, 1.0) = 0.85;
uniform sampler2D height_g : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform bool use_height_tex_g = false;
uniform float uv_scale_g : hint_range(0.05, 32.0) = 1.0;

group_uniforms Layer_B;
uniform sampler2D albedo_b : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec4 tint_b : source_color = vec4(0.48, 0.60, 0.75, 1.0);
uniform sampler2D normal_b : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float normal_strength_b : hint_range(0.0, 2.0) = 0.0;
uniform sampler2D roughness_tex_b : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float roughness_b : hint_range(0.0, 1.0) = 0.85;
uniform sampler2D height_b : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform bool use_height_tex_b = false;
uniform float uv_scale_b : hint_range(0.05, 32.0) = 1.0;

group_uniforms Blending;
uniform float height_contrast : hint_range(0.0, 1.0) = 0.65;
uniform float debug_weight_preview : hint_range(0.0, 1.0) = 0.0;

float _pseudo_height(vec3 col) {
	return dot(col, vec3(0.299, 0.587, 0.114));
}

void fragment() {
	vec2 uv0 = UV * uv_scale_base;
	vec2 uv1 = UV * uv_scale_r;
	vec2 uv2 = UV * uv_scale_g;
	vec2 uv3 = UV * uv_scale_b;

	vec3 c0 = texture(albedo_base, uv0).rgb * tint_base.rgb;
	vec3 c1 = texture(albedo_r, uv1).rgb * tint_r.rgb;
	vec3 c2 = texture(albedo_g, uv2).rgb * tint_g.rgb;
	vec3 c3 = texture(albedo_b, uv3).rgb * tint_b.rgb;

	float r0 = texture(roughness_tex_base, uv0).g * roughness_base;
	float r1 = texture(roughness_tex_r, uv1).g * roughness_r;
	float r2 = texture(roughness_tex_g, uv2).g * roughness_g;
	float r3 = texture(roughness_tex_b, uv3).g * roughness_b;

	float h0 = use_height_tex_base ? texture(height_base, uv0).r : _pseudo_height(c0);
	float h1 = use_height_tex_r ? texture(height_r, uv1).r : _pseudo_height(c1);
	float h2 = use_height_tex_g ? texture(height_g, uv2).r : _pseudo_height(c2);
	float h3 = use_height_tex_b ? texture(height_b, uv3).r : _pseudo_height(c3);

	float w1 = clamp(COLOR.r, 0.0, 1.0);
	float w2 = clamp(COLOR.g, 0.0, 1.0);
	float w3 = clamp(COLOR.b, 0.0, 1.0);
	float rgb_sum = w1 + w2 + w3;
	float w0 = 0.0;
	if (rgb_sum > 1.0) {
		w1 /= rgb_sum;
		w2 /= rgb_sum;
		w3 /= rgb_sum;
	} else {
		w0 = 1.0 - rgb_sum;
	}

	// Height-based blending for crisp seams around mortar/stones/mud puddles.
	float depth = mix(0.65, 0.04, clamp(height_contrast, 0.0, 1.0));
	float a0 = w0 > 0.0001 ? (h0 + w0) : -1.0;
	float a1 = w1 > 0.0001 ? (h1 + w1) : -1.0;
	float a2 = w2 > 0.0001 ? (h2 + w2) : -1.0;
	float a3 = w3 > 0.0001 ? (h3 + w3) : -1.0;
	float ma = max(max(a0, a1), max(a2, a3)) - depth;

	float b0 = w0 > 0.0001 ? max(a0 - ma, 0.0) : 0.0;
	float b1 = w1 > 0.0001 ? max(a1 - ma, 0.0) : 0.0;
	float b2 = w2 > 0.0001 ? max(a2 - ma, 0.0) : 0.0;
	float b3 = w3 > 0.0001 ? max(a3 - ma, 0.0) : 0.0;
	float bsum = b0 + b1 + b2 + b3;
	if (bsum > 0.0001) {
		b0 /= bsum;
		b1 /= bsum;
		b2 /= bsum;
		b3 /= bsum;
	} else {
		b0 = w0;
		b1 = w1;
		b2 = w2;
		b3 = w3;
	}

	vec3 final_albedo = c0 * b0 + c1 * b1 + c2 * b2 + c3 * b3;
	float final_roughness = r0 * b0 + r1 * b1 + r2 * b2 + r3 * b3;

	float n_depth = b0 * normal_strength_base
		+ b1 * normal_strength_r
		+ b2 * normal_strength_g
		+ b3 * normal_strength_b;
	if (n_depth > 0.001) {
		vec3 flat_n = vec3(0.5, 0.5, 1.0);
		vec3 n0 = normal_strength_base > 0.001 ? texture(normal_base, uv0).rgb : flat_n;
		vec3 n1 = normal_strength_r > 0.001 ? texture(normal_r, uv1).rgb : flat_n;
		vec3 n2 = normal_strength_g > 0.001 ? texture(normal_g, uv2).rgb : flat_n;
		vec3 n3 = normal_strength_b > 0.001 ? texture(normal_b, uv3).rgb : flat_n;
		NORMAL_MAP = n0 * b0 + n1 * b1 + n2 * b2 + n3 * b3;
		NORMAL_MAP_DEPTH = n_depth;
	}

	if (debug_weight_preview > 0.01) {
		vec3 heat = vec3(0.22, 0.22, 0.24) * w0
			+ vec3(0.95, 0.20, 0.20) * w1
			+ vec3(0.20, 0.88, 0.30) * w2
			+ vec3(0.20, 0.50, 0.98) * w3;
		final_albedo = mix(final_albedo, heat, debug_weight_preview);
	}

	ALBEDO = final_albedo;
	ROUGHNESS = clamp(final_roughness, 0.0, 1.0);
}
