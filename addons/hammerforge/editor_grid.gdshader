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
    vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    vec3 plane_n = normalize((MODEL_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
    vec3 to_cam = CAMERA_POSITION_WORLD - world_pos;
    float cam_dist = length(to_cam);
    float side = dot(to_cam, plane_n) >= 0.0 ? 1.0 : -1.0;
    VERTEX.y += side * clamp(cam_dist * 0.0012, 0.004, 0.05);

    v_pos = VERTEX.xz;
    v_cursor = (inverse(MODEL_MATRIX) * vec4(cursor_point, 1.0)).xz;
}

void fragment() {
    vec2 center = cursor_visible ? v_cursor : vec2(0.0);
    float r = max(focus_radius, 0.5);
    float dist_c = length(v_pos - center);
    float radial = 1.0 - smoothstep(r * 0.42, r, dist_c);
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

    float minor_dot = grid_dot_px(v_pos, size, 1.35, fw) * minor_fade;
    float major_dot = grid_dot_px(v_pos, major_spacing, 2.35, fw) * major_fade;

    float alpha = max(minor_dot * 0.42, major_dot * 0.90) * grid_color.a * radial;
    vec3 color = grid_color.rgb;

    if (cursor_visible) {
        vec2 dc = abs(v_pos - v_cursor) / fw;
        float d_cur = length(dc);
        float ring = 1.0 - smoothstep(0.35, 1.25, abs(d_cur - 5.2));
        float cross_h = (1.0 - smoothstep(0.35, 1.1, dc.y)) * (1.0 - smoothstep(2.4, 3.4, dc.x));
        float cross_v = (1.0 - smoothstep(0.35, 1.1, dc.x)) * (1.0 - smoothstep(2.4, 3.4, dc.y));
        float anchor = clamp(max(ring, max(cross_h, cross_v)), 0.0, 1.0);
        if (anchor > 0.001) {
            color = mix(color, vec3(1.0), 0.55 * anchor);
            alpha = max(alpha, min(grid_color.a * 1.15, 0.96) * anchor);
        }
    }

    ALBEDO = color;
    ALPHA = alpha;
}
