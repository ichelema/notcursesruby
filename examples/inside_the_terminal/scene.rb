# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# The shaders, in GLSL for OpenGL 3.3. renderer.rb puts COMMON before each one.
module Scene
  # Before every shader.
  COMMON = <<~GLSL
    #version 330 core
    #define PI 3.14159265
    #define PLANES 25

    uniform mat4 u_viewproj;
    uniform mat4 u_light;
    uniform vec3 u_eye;
    uniform vec3 u_sun;
    uniform float u_time;
    uniform float u_lit;     // 0 = flat terminal, 1 = 3D scene
    uniform float u_gap;     // between the blocks
    uniform float u_spread;  // distance of the rows, 1 = terminal
    uniform float u_rise;    // seconds since the start of the wave
    uniform float u_sink;    // 1 = heights, 0 = flat again
    uniform float u_gather;  // seconds since the cells leave the grid
    uniform float u_return;  // seconds since the cells leave the gem
    uniform mat3 u_gemrot;
    uniform vec3 u_gempos;
    uniform vec4 u_planes[PLANES];
    uniform float u_fog;
    uniform float u_floor;
    uniform vec2 u_size;     // of the target in pixels
    uniform float u_mirror;  // 1 in the pass of the reflection
    uniform float u_glow;    // of the gem on the background

    vec3 lin(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c)); }
    vec3 srgb(vec3 c) { c = max(c, 0.0); return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c)); }
    float sat(float x) { return clamp(x, 0.0, 1.0); }

    vec3 background(vec3 d) {
      return mix(vec3(0.010, 0.013, 0.036), vec3(0.0015, 0.002, 0.007), smoothstep(-0.05, 0.55, abs(d.z)));
    }
  GLSL

  # Where each cell is: on the screen, in the city, in the gem, or between two of them.
  CELL_VERTEX = <<~GLSL
    in vec3 in_corner;   // x, y: -1 or 1; z: 0 = top, 1 = bottom
    in vec3 in_normal;
    in vec3 in_tile;
    in vec4 in_quat;
    in vec4 in_c01;
    in vec4 in_c23;
    in vec4 in_rnd;
    in vec3 in_delay;    // wave, gather, return
    uniform sampler2D u_cell_fg;    // one pixel per cell of the screen
    uniform sampler2D u_cell_bg;
    uniform sampler2D u_cell_look;  // glyph, height, solid, glyph of the back

    out vec3 v_pos;
    out vec3 v_normal;
    out vec2 v_uv;
    out vec2 v_edge;     // position on the top face, also on the sides
    out float v_drop;    // distance from the top
    flat out vec3 f_fg;
    flat out vec3 f_bg;
    flat out vec4 f_look;
    flat out vec4 f_rnd;
    flat out float f_gem;
    flat out float f_top;
    flat out float f_glyph;
    flat out vec3 f_facet;

    vec4 qmul(vec4 a, vec4 b) {
      return vec4(a.w * b.xyz + b.w * a.xyz + cross(a.xyz, b.xyz), a.w * b.w - dot(a.xyz, b.xyz));
    }
    vec3 qrot(vec4 q, vec3 v) { return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
    vec4 slerp(vec4 a, vec4 b, float t) {
      float d = dot(a, b);
      if (d < 0.0) { b = -b; d = -d; }
      if (d > 0.9995) return normalize(mix(a, b, t));
      float th = acos(d);
      return (sin((1.0 - t) * th) * a + sin(t * th) * b) / sin(th);
    }
    float ease(float x) { x = sat(x); return x * x * x * (x * (x * 6.0 - 15.0) + 10.0); }

    uniform vec4 u_gemquat;

    void main() {
      ivec2 at = ivec2(gl_InstanceID % 80, gl_InstanceID / 80);
      vec3 in_fg = texelFetch(u_cell_fg, at, 0).rgb;
      vec3 in_bg = texelFetch(u_cell_bg, at, 0).rgb;
      vec4 in_look = texelFetch(u_cell_look, at, 0);
      vec2 cell = vec2(at);
      vec2 center = vec2(cell.x + 0.5 - 40.0, (30.0 - (cell.y + 0.5) * 2.0) * u_spread);

      float w = u_rise - in_delay.x;
      float rise = ease(w / 1.7);
      float wave = w > 0.0 ? 3.2 * exp(-2.6 * w) * sin(min(w * 5.0, 6.0 * PI)) * smoothstep(0.0, 0.12, w) : 0.0;
      float h = (in_look.y * rise + max(wave, -0.9)) * u_sink;

      float m = ease((u_gather - in_delay.y) / 1.9) * (1.0 - ease((u_return - in_delay.z) / 1.7));
      bool dust = in_rnd.w > 0.5;

      vec2 half_size = vec2(0.5, in_look.y < 0.05 ? u_spread : 1.0) - u_gap;
      int k = in_corner.y < 0.0 ? (in_corner.x < 0.0 ? 0 : 1) : (in_corner.x > 0.0 ? 2 : 3);
      vec2 tile = k == 0 ? in_c01.xy : k == 1 ? in_c01.zw : k == 2 ? in_c23.xy : in_c23.zw;
      vec2 local = mix(in_corner.xy * half_size, tile, m);
      float depth = mix(h + 1.0, 0.55, m);
      local *= 1.0 - 0.10 * m * in_corner.z;

      vec3 from = vec3(center, h);
      vec3 offset = u_gemrot * in_tile;
      if (dust) {
        float a = in_rnd.x * 2.0 * PI + u_time * (0.25 + 0.25 * in_rnd.y);
        float r = 33.0 + 12.0 * in_rnd.z;
        offset = vec3(cos(a) * r, sin(a) * r, (in_rnd.y - 0.5) * 26.0 + 2.0 * sin(u_time + in_rnd.x * 40.0));
      }
      vec3 pivot = mix(from, u_gempos + offset, m);
      float mid = 4.0 * m * (1.0 - m);
      float turn = mid * (0.55 + 0.35 * in_rnd.x);
      float reach = 1.0 + 0.28 * mid * (0.4 + in_rnd.y);
      pivot.xy = mat2(cos(turn), sin(turn), -sin(turn), cos(turn)) * pivot.xy * reach;
      pivot.z += mid * (in_rnd.z - 0.35) * 9.0;

      vec4 spin = normalize(vec4(in_rnd.xyz - 0.5, 1.0));
      vec4 q = slerp(vec4(0, 0, 0, 1), dust ? spin : qmul(u_gemquat, in_quat), m);
      vec4 wobble = normalize(vec4((in_rnd.yzx - 0.5) * 2.2 * mid, 1.0));
      q = qmul(q, wobble);

      vec3 pos = pivot + qrot(q, vec3(local, -depth * in_corner.z));
      v_pos = pos;
      v_normal = qrot(q, in_normal);
      f_facet = qrot(q, vec3(0, 0, 1));
      v_drop = depth * in_corner.z;
      v_edge = in_corner.xy * 0.5 + 0.5;
      if (in_normal.z > 0.5) v_uv = v_edge;
      else if (abs(in_normal.y) > 0.5) v_uv = vec2(in_normal.y < 0.0 ? v_edge.x : 1.0 - v_edge.x, -v_drop / 2.0);
      else v_uv = vec2(in_normal.x > 0.0 ? v_edge.y : 1.0 - v_edge.y, -v_drop / 4.0);

      f_fg = in_fg;
      f_bg = in_bg;
      f_look = in_look;
      f_rnd = in_rnd;
      f_gem = dust ? 0.0 : m;
      f_top = in_normal.z;
      f_glyph = in_normal.y > 0.5 ? in_look.w : in_look.x;
      if (u_mirror > 0.5) pos.z = -pos.z;
      gl_Position = u_viewproj * vec4(pos, 1.0);
    }
  GLSL

  SHADOW = <<~GLSL
    void main() {}
  GLSL

  # The color of a cell: flat, a block of the city, or a tile of the gem.
  CELL = <<~GLSL
    in vec3 v_pos;
    in vec3 v_normal;
    in vec2 v_uv;
    in vec2 v_edge;
    in float v_drop;
    flat in vec3 f_fg;
    flat in vec3 f_bg;
    flat in vec4 f_look;
    flat in vec4 f_rnd;
    flat in float f_gem;
    flat in float f_top;
    flat in float f_glyph;
    flat in vec3 f_facet;
    out vec4 out_color;

    uniform sampler2DArray u_glyphs;
    uniform sampler2DShadow u_shadow;
    uniform sampler2D u_reflection;

    float shadow(vec3 p, vec3 n) {
      vec4 q = u_light * vec4(p + n * 0.12, 1.0);
      vec3 s = q.xyz * 0.5 + 0.5;
      if (any(lessThan(s, vec3(0.0))) || any(greaterThan(s, vec3(1.0)))) return 1.0;
      float sum = 0.0;
      for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++) sum += texture(u_shadow, vec3(s.xy + vec2(x, y) * 1.3 / 4096.0, s.z - 0.0012));
      return sum / 9.0;
    }

    float softbox(vec3 d, vec3 c, vec3 up, vec2 size, float soft) {
      c = normalize(c);
      float z = dot(d, c);
      if (z <= 0.0) return 0.0;
      vec3 r = normalize(cross(up, c));
      vec3 u = cross(c, r);
      vec2 p = abs(vec2(dot(d, r), dot(d, u)) / z) - size;
      return smoothstep(soft, 0.0, p.x) * smoothstep(soft, 0.0, p.y);
    }

    // The lights that the gem reflects: a dark studio.
    vec3 studio(vec3 d) {
      float a = u_time * 0.55;
      vec3 c = vec3(0.020, 0.016, 0.030) + vec3(0.05, 0.05, 0.08) * smoothstep(0.0, 1.0, d.z);
      c += vec3(2.7, 2.5, 2.5) * softbox(d, vec3(-0.75, -0.75, 0.95), vec3(0, 0, 1), vec2(0.42, 0.30), 0.12);
      c += vec3(2.2, 2.4, 3.2) * softbox(d, vec3(0.95, -0.35, 0.35), vec3(0, 0, 1), vec2(0.10, 0.75), 0.10);
      c += vec3(3.4, 2.8, 2.8) * softbox(d, vec3(0.2, 0.9, 0.55), vec3(0, 0, 1), vec2(0.60, 0.16), 0.12);
      c += vec3(4.4, 4.0, 4.0) * softbox(d, vec3(cos(a), sin(a), 0.8), vec3(0, 0, 1), vec2(0.09, 0.45), 0.08);
      c += vec3(2.2, 0.7, 0.9) * softbox(d, vec3(-0.6, 0.5, -0.5), vec3(0, 0, 1), vec2(0.5, 0.35), 0.35);
      // small lights for the sparkle
      vec2 g = vec2(atan(d.y, d.x) / PI * 9.0, d.z * 5.0);
      vec2 cell = fract(g) - 0.5;
      c += vec3(16.0, 14.0, 13.0) * smoothstep(0.17, 0.05, length(cell)) * step(0.1, d.z);
      return c;
    }

    float fresnel(float cosi, float eta) { // eta = n1 / n2
      float k = 1.0 - eta * eta * (1.0 - cosi * cosi);
      if (k <= 0.0) return 1.0;
      float cost = sqrt(k);
      float a = (eta * cosi - cost) / (eta * cosi + cost);
      float b = (cosi - eta * cost) / (cosi + eta * cost);
      return 0.5 * (a * a + b * b);
    }

    // Follows the ray inside the convex gem, facet after facet.
    vec3 ruby(vec3 pos, vec3 dir, vec3 n) {
      const float ior = 1.77;
      float f = fresnel(max(dot(-dir, n), 0.02), 1.0 / ior);
      vec3 color = studio(reflect(dir, n)) * f * vec3(1.15, 0.95, 1.0);
      mat3 inv = transpose(u_gemrot);
      vec3 p = inv * (pos - u_gempos);
      vec3 r = inv * refract(dir, n, 1.0 / ior);
      float through = 1.0 - f, path = 0.0;
      for (int bounce = 0; bounce < 6; bounce++) {
        float t = 1e9;
        vec3 wall = vec3(0, 0, 1);
        for (int i = 0; i < PLANES; i++) {
          float along = dot(u_planes[i].xyz, r);
          if (along > 1e-4) {
            float s = (u_planes[i].w - dot(u_planes[i].xyz, p)) / along;
            if (s < t) { t = s; wall = u_planes[i].xyz; }
          }
        }
        t = max(t, 0.0);
        p += r * t;
        path += t;
        vec3 body = exp(-vec3(0.004, 0.135, 0.080) * path);
        float g = fresnel(dot(r, wall), ior);
        if (g < 1.0) color += through * (1.0 - g) * body * studio(u_gemrot * refract(r, -wall, ior));
        through *= g;
        if (through < 0.02) break;
        r = reflect(r, wall);
        p -= wall * 1e-3;
      }
      return color * vec3(1.5, 1.2, 1.2) + vec3(0.070, 0.0010, 0.006);
    }

    void main() {
      if (u_mirror > 0.5 && v_pos.z < 0.02) discard;
      bool blank = f_look.x < 0.5;
      bool solid = f_look.z > 0.5;
      bool top = f_top > 0.5;
      vec3 n = normalize(v_normal);
      vec3 view = normalize(v_pos - u_eye);
      float dist = length(v_pos - u_eye);

      vec2 uv = solid && !top ? clamp(v_edge, 0.02, 0.98) : v_uv;
      uv.y = 1.0 - uv.y;
      vec2 dx = dFdx(uv), dy = dFdy(uv);
      if (!top && !solid) uv.y = fract(uv.y);
      float ink = blank ? 0.0 : textureGrad(u_glyphs, vec3(uv, f_glyph), dx, dy).r;
      vec3 flat_color = lin(mix(f_bg, f_fg, ink));
      if (u_lit <= 0.0) { out_color = vec4(flat_color, 1.0); return; }

      vec3 fg = lin(f_fg), bg = lin(f_bg);
      float sun = max(dot(n, u_sun), 0.0);
      if (sun > 0.0) sun *= shadow(v_pos, n);
      float sky = 0.5 + 0.5 * n.z;
      float low = exp(-max(v_drop, 0.0) * 0.11);

      // a pulse of light that climbs the towers
      float climb = fract(f_rnd.x + u_time * 0.35);
      float pulse = exp(-pow((v_pos.z - climb * 16.0) * 0.9, 2.0));

      float bright = sat(dot(bg, vec3(0.3, 0.6, 0.1)) * 8.0); // a cell with a bright background, as in the bars
      vec3 city;
      if (blank) {
        city = bg * mix(0.55 + 2.2 * sun, (top ? 0.42 : 0.26 * low + 0.04) + 0.42 * sun, bright);
        if (top && f_gem < 0.01 && u_mirror < 0.5) {
          vec2 at = gl_FragCoord.xy / u_size;
          city += textureLod(u_reflection, at, 1.6).rgb * 0.42 * smoothstep(0.25, 0.0, abs(v_pos.z)) * u_lit;
        }
      } else if (solid) {
        vec3 c = lin(mix(f_bg, f_fg, ink));
        city = c * ((top ? 0.42 : 0.26 * low + 0.04) + (top ? 0.42 : 0.70) * sun);
      } else if (top) {
        vec3 body = max(bg, fg * 0.16);
        city = body * mix(0.5 + 1.8 * sun, 0.42 + 0.42 * sun, bright) * (1.0 - bright * ink) + fg * ink * (1.0 + 0.5 * sun);
      } else {
        vec3 body = mix(fg * (0.17 * low + 0.020), bg * 0.4 * low, bright);
        city = body * (0.55 + 1.6 * sun) + fg * ink * (0.95 * low + 0.10 + 1.5 * pulse) + fg * pulse * 0.10 * (1.0 - bright);
      }
      // light on the edges of the top face
      if (top && !blank) {
        vec2 px = min(v_edge, 1.0 - v_edge) * vec2(1.0, 2.0);
        float rim = smoothstep(0.10, 0.03, min(px.x, px.y));
        city += (solid ? lin(mix(f_bg, f_fg, ink)) : fg) * rim * (solid ? 0.22 : 0.35);
      }
      float fog = 1.0 - exp(-dist * u_fog);
      city = mix(city, background(view) + vec3(0.004, 0.004, 0.014), fog);

      vec3 color = city;
      if (f_gem > 0.0) {
        vec3 gem;
        if (top) {
          vec3 bent = normalize(n + (f_rnd.xyz - 0.5) * 0.07);
          gem = ruby(v_pos, view, bent);
          vec2 px = min(v_edge, 1.0 - v_edge) * vec2(1.0, 2.0);
          gem *= 0.55 + 0.45 * smoothstep(0.0, 0.12, min(px.x, px.y));
          vec3 mark = mix(fg, vec3(1.0, 0.55, 0.62), 0.65);
          gem += (solid ? 0.0 : ink) * mark * (0.10 + 0.35 * max(dot(n, u_sun), 0.0));
        } else {
          gem = vec3(0.10, 0.002, 0.010) * (0.4 + sun);
        }
        color = mix(city, gem, smoothstep(0.45, 1.0, f_gem));
      }
      out_color = vec4(mix(flat_color, color, u_lit), 1.0);
    }
  GLSL

  FLOOR_VERTEX = <<~GLSL
    in vec2 in_at;
    out vec3 v_pos;
    void main() {
      v_pos = vec3(in_at * 420.0, -0.03);
      gl_Position = u_viewproj * vec4(v_pos, 1.0);
    }
  GLSL

  # The floor reflects the scene.
  FLOOR = <<~GLSL
    in vec3 v_pos;
    out vec4 out_color;
    uniform sampler2D u_reflection;
    void main() {
      vec3 view = normalize(v_pos - u_eye);
      float f = 0.30 + 0.70 * pow(1.0 - abs(view.z), 3.0);
      vec2 at = gl_FragCoord.xy / u_size;
      vec3 c = textureLod(u_reflection, at, 1.3).rgb * 0.65 + textureLod(u_reflection, at, 3.6).rgb * 0.35;
      float away = length(v_pos.xy);
      vec3 ground = vec3(0.0035, 0.004, 0.010) + vec3(0.022, 0.001, 0.004) * u_glow * exp(-away * away / 1100.0);
      vec3 color = ground + c * f * 0.55;
      color = mix(color, background(view), smoothstep(60.0, 260.0, away));
      out_color = vec4(mix(background(view), color, u_floor), 1.0);
    }
  GLSL

  SCREEN_VERTEX = <<~GLSL
    in vec2 in_at;
    out vec2 v_at;
    void main() { v_at = in_at * 0.5 + 0.5; gl_Position = vec4(in_at, 0.0, 1.0); }
  GLSL

  SKY = <<~GLSL
    in vec2 v_at;
    out vec4 out_color;
    uniform mat4 u_unproject;
    void main() {
      vec4 far = u_unproject * vec4(v_at * 2.0 - 1.0, 1.0, 1.0);
      vec3 d = normalize(far.xyz / far.w - u_eye);
      vec3 c = background(d);
      if (u_mirror < 0.5) {
        float g = max(dot(d, normalize(u_gempos - u_eye)), 0.0);
        c += vec3(0.030, 0.0015, 0.008) * u_glow * pow(g, 18.0);
      }
      out_color = vec4(c, 1.0);
    }
  GLSL

  COPY = <<~GLSL
    in vec2 v_at;
    out vec4 out_color;
    uniform sampler2D u_image;
    uniform float u_weight;
    void main() { out_color = vec4(texture(u_image, v_at).rgb * u_weight, 1.0); }
  GLSL

  # The light around the bright parts: smaller and smaller images, then back.
  DOWN = <<~GLSL
    in vec2 v_at;
    out vec4 out_color;
    uniform sampler2D u_image;
    uniform float u_first;
    void main() {
      vec2 p = 1.0 / vec2(textureSize(u_image, 0));
      vec3 c = texture(u_image, v_at).rgb * 4.0;
      c += texture(u_image, v_at + p * vec2(-1, -1)).rgb + texture(u_image, v_at + p * vec2(1, -1)).rgb;
      c += texture(u_image, v_at + p * vec2(-1, 1)).rgb + texture(u_image, v_at + p * vec2(1, 1)).rgb;
      c /= 8.0;
      if (u_first > 0.5) {
        float l = max(c.r, max(c.g, c.b));
        c *= smoothstep(0.35, 1.6, l);
        c = min(c, vec3(12.0));
      }
      out_color = vec4(c, 1.0);
    }
  GLSL

  UP = <<~GLSL
    in vec2 v_at;
    out vec4 out_color;
    uniform sampler2D u_image;
    void main() {
      vec2 p = 1.0 / vec2(textureSize(u_image, 0));
      vec3 c = texture(u_image, v_at).rgb * 4.0;
      for (int i = 0; i < 4; i++) {
        vec2 a = i == 0 ? vec2(1, 0) : i == 1 ? vec2(-1, 0) : i == 2 ? vec2(0, 1) : vec2(0, -1);
        c += texture(u_image, v_at + p * a).rgb * 2.0;
        vec2 b = i == 0 ? vec2(1, 1) : i == 1 ? vec2(-1, 1) : i == 2 ? vec2(1, -1) : vec2(-1, -1);
        c += texture(u_image, v_at + p * b).rgb;
      }
      out_color = vec4(c / 16.0, 1.0);
    }
  GLSL

  # The colors of the screen.
  FINAL = <<~GLSL
    in vec2 v_at;
    out vec4 out_color;
    uniform sampler2D u_image;
    uniform sampler2D u_bloom;
    uniform float u_exposure;

    vec3 film(vec3 x) { // ACES, fit of Narkowicz
      return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
    }

    void main() {
      vec3 c = texture(u_image, v_at).rgb;
      vec3 plain = c;
      c += texture(u_bloom, v_at).rgb * 0.16;
      vec2 d = v_at - 0.5;
      c *= 1.0 - 0.55 * smoothstep(0.25, 0.85, length(d * vec2(1.1, 1.0)));
      c = film(c * u_exposure);
      vec3 s = srgb(mix(plain, c, u_lit));
      float noise = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(0.06711056, 0.00583715)))) - 0.5;
      out_color = vec4(s + noise / 255.0 * u_lit, 1.0);
    }
  GLSL
end
