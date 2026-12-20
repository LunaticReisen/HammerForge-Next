shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;

uniform float snap_size = 0.5;
uniform vec4 grid_color : source_color = vec4(0.62, 0.90, 1.0, 0.88);
uniform float major_line_frequency = 4.0;
uniform vec3 cursor_point = vec3(0.0);
uniform bool cursor_visible = false;
uniform float focus_radius = 6.0;

varying vec2 v_pos;
varying vec2 v_cursor;

float grid_dot_px(vec2 coord, float spacing, float px_radius, vec2 fw) {
    vec2 cell = abs(mod(coord + spacing * 0.5, spacing) - spacing * 0.5) / fw;
    float d = length(cell);
    return 1.0 - smoothstep(px_radius - 0.65, px_radius + 0.65, d);
}

void vertex() {
    vec3 plane_center = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
    vec3 ref_world = cursor_visible ? cursor_point : plane_center;
    vec3 plane_n = normalize((MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
    vec3 to_cam = CAMERA_POSITION_WORLD - ref_world;
    float cam_dist = length(to_cam);
    float side = dot(to_cam, plane_n) >= 0.0 ? 1.0 : -1.0;
    VERTEX.y += side * clamp(cam_dist * 0.0006, 0.003, 0.02);

    v_pos = VERTEX.xz;
    v_cursor = (inverse(MODEL_MATRIX) * vec4(cursor_point, 1.0)).xz;
}

void fragment() {
    if (!cursor_visible) {
        discard;
    }
    vec2 center = v_cursor;
    float r = max(focus_radius, 0.5);
    float dist_c = length(v_pos - center);
    float radial = 1.0 - smoothstep(r * 0.25, r * 0.85, dist_c);
    if (radial <= 0.002) {
        discard;
    }

    vec2 fw = max(fwidth(v_pos), vec2(1e-5));
    float px_per_unit = 1.0 / max(fw.x, fw.y);

    float size = max(snap_size, 0.001);
    float major_spacing = size * max(major_line_frequency, 1.0);

    // Dual sub-pixel fade for BOTH minor and major dots to eliminate moire.
    float minor_fade = smoothstep(5.0, 12.0, size * px_per_unit);
    float major_fade = smoothstep(5.0, 12.0, major_spacing * px_per_unit);

    float minor_core = grid_dot_px(v_pos, size, 1.35, fw) * minor_fade;
    float minor_halo = grid_dot_px(v_pos, size, 2.45, fw) * minor_fade;
    float major_core = grid_dot_px(v_pos, major_spacing, 2.45, fw) * major_fade;
    float major_halo = grid_dot_px(v_pos, major_spacing, 3.75, fw) * major_fade;

    float core_cov = max(minor_core * 0.62, major_core);
    float halo_cov = max(minor_halo * 0.50, major_halo * 0.82);

    vec3 halo_col = vec3(0.04, 0.06, 0.10);
    float alpha = max(halo_cov * 0.72, core_cov * grid_color.a) * radial;
    float core_mix = clamp(core_cov / max(halo_cov, 0.001), 0.0, 1.0);
    vec3 color = mix(halo_col, grid_color.rgb, core_mix);

    vec2 dc = abs(v_pos - v_cursor) / fw;
    float d_cur = length(dc);
    float ring_core = 1.0 - smoothstep(0.35, 1.25, abs(d_cur - 5.2));
    float ring_halo = 1.0 - smoothstep(1.25, 2.35, abs(d_cur - 5.2));
    float cross_h = (1.0 - smoothstep(0.35, 1.1, dc.y)) * (1.0 - smoothstep(2.4, 3.4, dc.x));
    float cross_v = (1.0 - smoothstep(0.35, 1.1, dc.x)) * (1.0 - smoothstep(2.4, 3.4, dc.y));
    float anchor_core = clamp(max(ring_core, max(cross_h, cross_v)), 0.0, 1.0);
    float anchor_halo = clamp(max(ring_halo, anchor_core), 0.0, 1.0);
    if (anchor_halo > 0.001) {
        vec3 anchor_col = mix(halo_col, mix(grid_color.rgb, vec3(1.0), 0.55), clamp(anchor_core / max(anchor_halo, 0.001), 0.0, 1.0));
        color = mix(color, anchor_col, anchor_halo);
        alpha = max(alpha, max(anchor_halo * 0.78, min(grid_color.a * 1.15, 0.98) * anchor_core));
    }

    ALBEDO = color;
    ALPHA = alpha;
}
