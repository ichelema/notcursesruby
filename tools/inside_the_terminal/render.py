"""Renders the video "Inside the terminal" on the GPU, without a window.

  python render.py cells.json --still 2.5,9,16.5,23.5,29.9 --out stills/
  python render.py cells.json --video master.mkv [--size 480x360]
"""

import argparse
import json
import math
import re
import subprocess
import sys
import time
from pathlib import Path

import moderngl
import numpy as np
from PIL import Image, ImageDraw, ImageFont

FPS, FRAMES = 24, 720
ROWS, COLS = 30, 80
FONT = Path.home() / ".local/share/fonts/FiraCode"
GLYPH_W, GLYPH_H = 96, 192  # 8 times a cell of 12x24
SOLID = set("▀▁▂▃▄▅▆▇█")
FLAT_FOV = 40.0
FLAT_EYE = 30.0 / math.tan(math.radians(FLAT_FOV / 2))

WAVE, GATHER, RETURN, FLAT = 5.0, 19.5, 26.0, 29.3
GEM = np.array([0.0, 0.0, 27.0])


# ---------------------------------------------------------------- curves

def smooth(a, b, x):
    x = min(max((x - a) / (b - a), 0.0), 1.0)
    return x * x * x * (x * (x * 6 - 15) + 10)


def track(keys, t):
    """Monotone cubic curve through (time, value...) keys."""
    ts = np.array([k[0] for k in keys], float)
    vs = np.array([np.atleast_1d(np.asarray(k[1], float)) for k in keys])
    if t <= ts[0]:
        return vs[0]
    if t >= ts[-1]:
        return vs[-1]
    h = np.diff(ts)[:, None]
    d = np.diff(vs, axis=0) / h
    m = np.zeros_like(vs)
    a, b = d[:-1], d[1:]
    w1, w2 = 2 * h[1:] + h[:-1], h[1:] + 2 * h[:-1]
    with np.errstate(divide="ignore", invalid="ignore"):
        inner = (w1 + w2) / (w1 / a + w2 / b)
    m[1:-1] = np.where(a * b > 0, inner, 0.0)
    i = int(np.searchsorted(ts, t, side="right") - 1)
    s, step = (t - ts[i]) / h[i, 0], h[i, 0]
    return ((1 + 2 * s) * (1 - s) ** 2 * vs[i] + s * (1 - s) ** 2 * step * m[i]
            + s * s * (3 - 2 * s) * vs[i + 1] + s * s * (s - 1) * step * m[i + 1])


STREET = 22.5  # y of the blank row 7 of the screen when the rows are spread by 1.5
CAMERA = [  # time, (eye, target, up, field of view)
    (4.9, (0, 0, FLAT_EYE, 0, 0, 0, 0, 1, 0, FLAT_FOV)),
    (7.2, (-6, -50, 62, 0, -3, 1, 0, 0.75, 0.65, 42)),
    (9.6, (-40, -54, 38, -4, 0, 3, 0, 0.1, 1, 46)),
    (11.4, (-66, 4, 21, -22, 17, 4, 0, 0, 1, 52)),
    (12.8, (-48, STREET - 1.0, 7.5, -22, STREET, 4.5, 0, 0, 1, 62)),
    (14.2, (-34, STREET, 4.2, -10, STREET, 4.6, 0, 0.06, 1, 68)),
    (16.4, (-9, STREET, 4.6, 14, STREET - 0.8, 5.4, 0, -0.06, 1, 68)),
    (17.5, (7, STREET - 0.5, 8.5, 27, 19, 5, 0, 0, 1, 66)),
    (18.6, (12, 2, 20, 25, 13, 4, 0, 0, 1, 60)),
    (19.8, (16, -30, 34, 5, 4, 9, 0, 0, 1, 52)),
    (21.6, (14, -62, 37, *(GEM + (0, 0, -5)), 0, 0, 1, 45)),
    (24.0, (0, -68, 34, *(GEM + (0, 0, -7)), 0, 0, 1, 43)),
    (26.0, (-14, -66, 36, *(GEM + (0, 0, -7)), 0, 0, 1, 43)),
    (27.6, (-6, -34, 74, 0, -2, 10, 0, 0.7, 0.7, 41)),
    (29.2, (0, 0, FLAT_EYE, 0, 0, 0, 0, 1, 0, FLAT_FOV)),
]


def look_at(eye, target, up):
    f = target - eye
    f /= np.linalg.norm(f)
    s = np.cross(f, up)
    s /= np.linalg.norm(s)
    u = np.cross(s, f)
    m = np.eye(4)
    m[0, :3], m[1, :3], m[2, :3] = s, u, -f
    m[:3, 3] = -m[:3, :3] @ eye
    return m


def perspective(fov, aspect, near=0.3, far=700.0):
    f = 1 / math.tan(math.radians(fov) / 2)
    m = np.zeros((4, 4))
    m[0, 0], m[1, 1] = f / aspect, f
    m[2, 2], m[2, 3] = (far + near) / (near - far), 2 * far * near / (near - far)
    m[3, 2] = -1
    return m


def orthographic(r, near, far):
    m = np.eye(4)
    m[0, 0] = m[1, 1] = 1 / r
    m[2, 2], m[2, 3] = -2 / (far - near), -(far + near) / (far - near)
    return m


# ---------------------------------------------------------------- terminal

def glyph(char, bold):
    """Coverage of a character in one cell: blocks and lines fill the cell, like in a terminal."""
    w, h = GLYPH_W, GLYPH_H
    image = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(image)
    line = 10
    x0, y0 = w // 2 - line // 2, h // 2 - line // 2
    if char == "▀":
        draw.rectangle((0, 0, w, h // 2 - 1), 255)
    elif char in SOLID:
        eighths = "▁▂▃▄▅▆▇█".index(char) + 1
        draw.rectangle((0, h - h * eighths // 8, w, h), 255)
    elif char == "─":
        draw.rectangle((0, y0, w, y0 + line - 1), 255)
    elif char == "│":
        draw.rectangle((x0, 0, x0 + line - 1, h), 255)
    elif char in "╭╮╰╯":
        r = w // 2 + line // 2
        right, below = char in "╭╰", char in "╭╮"
        cx = x0 + r if right else x0 + line - r
        cy = y0 + r if below else y0 + line - r
        start = {"╭": 180, "╮": 270, "╯": 0, "╰": 90}[char]
        draw.arc((cx - r, cy - r, cx + r - 1, cy + r - 1), start, start + 90, 255, line)
        draw.rectangle((x0, cy, x0 + line - 1, h) if below else (x0, 0, x0 + line - 1, cy), 255)
    else:
        font = ImageFont.truetype(str(FONT / f"FiraCodeNerdFontMono-{'Bold' if bold else 'Medium'}.ttf"), 160)
        draw.text((0, round(h * 0.935 / 1.2)), char, 255, font=font, anchor="ls", features=["-liga", "-calt"])
    return np.asarray(image)


class Terminal:
    """The states exported by screen.rb, as arrays."""

    def __init__(self, path):
        data = json.loads(Path(path).read_text())
        assert (data["rows"], data["cols"]) == (ROWS, COLS)
        names = {(" ", False): 0}
        glyphs = [names.setdefault((c[0], "bold" in c[1] and c[0] != " "), len(names)) for c in data["cells"]]
        rgb = lambda v: ((v >> 16) / 255, ((v >> 8) & 255) / 255, (v & 255) / 255)
        self.atlas = np.stack([np.zeros((GLYPH_H, GLYPH_W), np.uint8)] + [glyph(*k) for k in list(names)[1:]])
        cells = np.array(data["steps"])
        self.steps = len(cells)
        self.glyph = np.array(glyphs, np.float32)[cells]
        self.fg = np.array([rgb(c[2]) for c in data["cells"]], np.float32)[cells]
        self.bg = np.array([rgb(c[3]) for c in data["cells"]], np.float32)[cells]
        self.solid = np.array([c[0] in SOLID for c in data["cells"]], np.float32)[cells]
        self.height = self.heights(data["cells"], cells)
        self.back = self.reversed_words(np.array([c[2] for c in data["cells"]])[cells])

    def reversed_words(self, color):
        """The back of a wall shows the cells of each word in the opposite order: it reads from there too."""
        back = self.glyph.reshape(self.steps, ROWS, COLS).copy()
        color = color.reshape(back.shape)
        done = {}
        for step in range(self.steps):
            for row in (*range(2, 18), 19):
                key = (row, back[step, row].tobytes(), color[step, row].tobytes())
                if key not in done:
                    line, col = back[step, row].copy(), 0
                    while col < COLS:
                        end = col + 1
                        while end < COLS and line[col] and line[end] and color[step, row, end] == color[step, row, col]:
                            end += 1
                        line[col:end] = line[col:end][::-1].copy()
                        col = end
                    done[key] = line
                back[step, row] = done[key]
        return back.reshape(self.steps, ROWS * COLS)

    def heights(self, table, cells):
        chars = np.array([c[0] for c in table])[cells].reshape(self.steps, ROWS, COLS)
        bg = np.array([c[3] for c in table])[cells].reshape(self.steps, ROWS, COLS)
        lum = (self.fg @ (0.3, 0.6, 0.1)).reshape(self.steps, ROWS, COLS)
        low = (self.bg @ (0.3, 0.6, 0.1)).reshape(self.steps, ROWS, COLS)
        h = np.zeros((self.steps, ROWS, COLS))
        h[:, 0], h[:, 29] = 2.2, 2.2
        code = chars[0]
        for row in range(1, 19):  # a word is a building
            col = 0
            while col < COLS:
                end = col
                while end < COLS and code[row, end] != " ":
                    end += 1
                if end > col:
                    seed = np.random.default_rng(row * 131 + col)
                    border = code[row, col] in "│─╭╮╰╯"
                    number = col < 3
                    tall = 13 if row in (6, 8) else 10.5
                    h[:, row, col:end] = 1.1 if border else 1.8 if number else seed.uniform(5.0, tall)
                    if number and end > 3:
                        h[:, row, col:end] = 1.8
                col = max(end, col + 1)
        for row in (1, 18):
            h[:, row] = np.where(np.isin(code[row], list("─╭╮╰╯")), 1.1, np.where(code[row] == " ", 0, 2.4))
        picture = np.s_[:, 2:18, 49:79]
        drawn = (bg[picture] != 0x10131F) | (chars[picture] == "▀")
        shade = np.where(chars[picture] == "▀", (lum[picture] + low[picture]) / 2, low[picture])
        h[picture] = np.where(drawn, 2.5 + 9.0 * shade, 0)
        h[:, 19] = np.where(chars[:, 19] != " ", 3.0, 0) + np.where(bg[:, 19] == 0xFFFFFF, 1.5, 0)
        plot = chars[:, 20:29]
        filled = plot != " "
        level = filled.sum(axis=1, keepdims=True)
        h[:, 20:29] = np.where(filled, 1.0 + 1.0 * level, 0)
        kernel = np.exp(-0.5 * (np.arange(-6, 7) / 1.8) ** 2)
        kernel /= kernel.sum()
        out = sum(k * np.roll(h, i - 6, axis=0) for i, k in enumerate(kernel))
        out[np.broadcast_to(h.max(axis=0) == 0, h.shape)] = 0
        return out.reshape(self.steps, ROWS * COLS)

    def buffer(self, t):
        at = t / 30 * self.steps
        step = int(at + 1e-6) % self.steps
        rest = at - int(at + 1e-6)
        height = self.height[step] * (1 - rest) + self.height[(step + 1) % self.steps] * rest
        look = np.stack([self.glyph[step], height, self.solid[step], self.back[step]], axis=1)
        return np.concatenate([self.fg[step], self.bg[step], look], axis=1).astype("f4")


# ---------------------------------------------------------------- gem

def quaternion(m):
    w = math.sqrt(max(0, 1 + m[0, 0] + m[1, 1] + m[2, 2])) / 2
    x = math.copysign(math.sqrt(max(0, 1 + m[0, 0] - m[1, 1] - m[2, 2])) / 2, m[2, 1] - m[1, 2])
    y = math.copysign(math.sqrt(max(0, 1 - m[0, 0] + m[1, 1] - m[2, 2])) / 2, m[0, 2] - m[2, 0])
    z = math.copysign(math.sqrt(max(0, 1 - m[0, 0] - m[1, 1] + m[2, 2])) / 2, m[1, 0] - m[0, 1])
    q = np.array([x, y, z, w])
    return q / np.linalg.norm(q)


def facets(r):
    """Table, crown and pavilion of a gem with 8 sides: polygons from outside."""
    ring = lambda radius, z, turn: [np.array([radius * math.cos(a), radius * math.sin(a), z])
                                    for a in (2 * math.pi * (i + turn) / 8 for i in range(8))]
    table, girdle = ring(0.60 * r, 0.36 * r, 0.5), ring(r, 0.0, 0.0)
    culet = np.array([0, 0, -0.98 * r])
    out = [table]
    for i in range(8):
        j = (i + 1) % 8
        out.append([girdle[i], girdle[j], table[i]])
        out.append([table[i], girdle[j], table[j]])
        out.append([girdle[j], girdle[i], culet])
    return out


def tiles(r, density=1.0):
    """Covers each facet with rows of cells, parallel to its longest horizontal side."""
    found, planes = [], []
    for polygon in facets(r):
        pts = np.array(polygon)
        n = np.cross(pts[1] - pts[0], pts[2] - pts[0])
        n /= np.linalg.norm(n)
        if n @ pts.mean(axis=0) < 0:
            n = -n
        planes.append([*n, n @ pts[0]])
        v = np.array([0, 0, 1.0]) - n * n[2]
        v = np.array([0, 1.0, 0]) if np.linalg.norm(v) < 1e-6 else v / np.linalg.norm(v)
        u = np.cross(v, n)
        flat = np.stack([pts @ u, pts @ v], axis=1)
        low, high = flat[:, 1].min(), flat[:, 1].max()
        count = max(1, round((high - low) / 2 * density))
        for k in range(count):
            y0, y1 = low + (high - low) * k / count, low + (high - low) * (k + 1) / count
            a, b = span(flat, y0 + 1e-6), span(flat, y1 - 1e-6)
            columns = max(1, round((a[1] - a[0] + b[1] - b[0]) / 2 * density))
            for c in range(columns):
                f0, f1 = c / columns, (c + 1) / columns
                quad = np.array([(a[0] + (a[1] - a[0]) * f0, y0), (a[0] + (a[1] - a[0]) * f1, y0),
                                 (b[0] + (b[1] - b[0]) * f1, y1), (b[0] + (b[1] - b[0]) * f0, y1)])
                mid = quad.mean(axis=0)
                local = quad - mid
                local -= np.sign(local) * np.minimum(np.abs(local) * 0.5, 0.045)
                pos = u * mid[0] + v * mid[1] + n * (n @ pts[0])
                found.append((pos, quaternion(np.stack([u, v, n], axis=1)), local.ravel()))
    return found, np.array(planes, "f4")


def span(flat, y):
    xs = []
    for i, p in enumerate(flat):
        q = flat[(i + 1) % len(flat)]
        if (p[1] - y) * (q[1] - y) <= 0 and p[1] != q[1]:
            xs.append(p[0] + (q[0] - p[0]) * (y - p[1]) / (q[1] - p[1]))
    return min(xs), max(xs)


def instances():
    """One tile of the gem per cell, like a cloth: the centre of the screen is the table of the gem."""
    r = 20.0
    while len(tiles(r + 0.02)[0]) <= ROWS * COLS - 110:
        r += 0.02
    found, planes = tiles(r)
    total = ROWS * COLS
    col, row = np.arange(total) % COLS, np.arange(total) // COLS
    x, y = col + 0.5 - 40, 30 - (row + 0.5) * 2
    rng = np.random.default_rng(7)
    rnd = rng.random((total, 4))
    reach = np.maximum(np.abs(x) / 40, np.abs(y) / 30) + 0.25 * np.hypot(x / 40, y / 30)
    cells = np.argsort(reach)
    pos = np.array([f[0] for f in found])
    depth = np.where(pos[:, 2] > 0.3 * r, np.hypot(pos[:, 0], pos[:, 1]) / r, 2 - pos[:, 2] / r)
    order = np.argsort(depth)
    dust = np.sort(rng.choice(total, total - len(found), replace=False))
    cells = np.delete(cells, dust)
    slot = np.zeros(total, int) - 1
    size = 90
    for i in range(0, len(found), size):
        c, f = cells[i:i + size], order[i:i + size]
        c = c[np.argsort(np.arctan2(y[c], x[c]))]
        f = f[np.argsort(np.arctan2(pos[f, 1], pos[f, 0]))]
        slot[c] = f
    out = np.zeros((total, 3 + 4 + 8 + 4 + 3), "f4")
    rank = np.zeros(total)
    rank[np.argsort(reach)] = np.linspace(0, 1, total)
    for i in range(total):
        if slot[i] >= 0:
            p, q, corners = found[slot[i]]
        else:
            s = 0.55
            p, q, corners = np.zeros(3), (0, 0, 0, 1), np.array([-.5, -1, .5, -1, .5, 1, -.5, 1]) * s
        out[i, :3], out[i, 3:7], out[i, 7:15] = p, q, corners
    out[:, 15:18] = rnd[:, :3]
    out[:, 18] = slot < 0
    cursor = np.hypot(x - (3.5 - 40), y - (30 - 19.5 * 2))
    out[:, 19] = cursor / cursor.max() * 2.6
    out[:, 20] = rank * 1.0 + rnd[:, 0] * 0.35
    out[:, 21] = (1 - rank) * 0.7 + rnd[:, 1] * 0.3
    return out, planes, r, len(found)


# ---------------------------------------------------------------- renderer

def cube():
    """6 faces of 2 triangles, with the normals."""
    faces = [((0, 0, 1), [(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)]),
             ((0, 0, -1), [(-1, 1, 1), (1, 1, 1), (1, -1, 1), (-1, -1, 1)]),
             ((0, -1, 0), [(-1, -1, 1), (1, -1, 1), (1, -1, 0), (-1, -1, 0)]),
             ((0, 1, 0), [(1, 1, 1), (-1, 1, 1), (-1, 1, 0), (1, 1, 0)]),
             ((1, 0, 0), [(1, -1, 1), (1, 1, 1), (1, 1, 0), (1, -1, 0)]),
             ((-1, 0, 0), [(-1, 1, 1), (-1, -1, 1), (-1, -1, 0), (-1, 1, 0)])]
    return np.array([(*c[i], *n) for n, c in faces for i in (0, 1, 2, 0, 2, 3)], "f4")


class Renderer:
    def __init__(self, terminal, size, blur, scale=2):
        self.terminal, self.size, self.blur = terminal, size, blur
        self.ctx = ctx = moderngl.create_context(standalone=True, backend="egl", require=430)
        name = ctx.info["GL_RENDERER"]
        print("OpenGL:", name, ctx.info["GL_VERSION"], file=sys.stderr)
        if "llvmpipe" in name or "softpipe" in name:
            sys.exit(f"FAIL: {name} renders on the CPU")
        parts = dict(re.findall(r"^//@ (\S+)\n(.*?)(?=^//@ |\Z)", (Path(__file__).parent / "scene.glsl").read_text(), re.M | re.S))
        program = lambda v, f: ctx.program(parts["common"] + parts[v], parts["common"] + parts[f])
        self.cell = program("cell.vert", "cell.frag")
        self.depth = program("cell.vert", "shadow.frag")
        self.floor = program("floor.vert", "floor.frag")
        self.sky, self.copy, self.down, self.up, self.final = (
            program("screen.vert", f"{n}.frag") for n in ("sky", "copy", "down", "up", "final"))
        self.programs = [self.cell, self.depth, self.floor, self.sky, self.copy, self.down, self.up, self.final]

        static, self.planes, self.radius, used = instances()
        print(f"gem: radius {self.radius:.1f}, {used} tiles, {ROWS * COLS - used} loose cells", file=sys.stderr)
        box, fixed = ctx.buffer(cube().tobytes()), ctx.buffer(static.tobytes())
        self.live = ctx.buffer(reserve=ROWS * COLS * 10 * 4, dynamic=True)
        layout = lambda p: [self.used(p, box, "3f 3f", ("in_corner", "in_normal")),
                            self.used(p, fixed, "3f 4f 4f 4f 4f 3f/i", ("in_tile", "in_quat", "in_c01", "in_c23", "in_rnd", "in_delay")),
                            self.used(p, self.live, "3f 3f 4f/i", ("in_fg", "in_bg", "in_look"))]
        self.cells = ctx.vertex_array(self.cell, layout(self.cell))
        self.caster = ctx.vertex_array(self.depth, layout(self.depth))
        quad = ctx.buffer(np.array([-1, -1, 1, -1, -1, 1, 1, 1], "f4").tobytes())
        self.quads = {p: ctx.vertex_array(p, [(quad, "2f", "in_at")]) for p in self.programs[2:]}

        atlas = terminal.atlas
        self.glyphs = ctx.texture_array((GLYPH_W, GLYPH_H, len(atlas)), 1, atlas.tobytes(), alignment=1)
        self.glyphs.build_mipmaps()
        self.glyphs.filter = (moderngl.LINEAR_MIPMAP_LINEAR, moderngl.LINEAR)
        self.glyphs.anisotropy = 16
        self.glyphs.repeat_x = self.glyphs.repeat_y = False

        w, h = size
        big = self.big = (w * scale, h * scale)
        self.shadow_map = ctx.depth_texture((4096, 4096))
        self.shadow_map.compare_func = "<="
        self.shadow_fbo = ctx.framebuffer(depth_attachment=self.shadow_map)
        self.mirror = ctx.texture((w, h), 4, dtype="f2")
        self.mirror.filter = (moderngl.LINEAR_MIPMAP_LINEAR, moderngl.LINEAR)
        self.mirror.repeat_x = self.mirror.repeat_y = False
        self.mirror_fbo = ctx.framebuffer([self.mirror], ctx.depth_renderbuffer((w, h)))
        self.many = ctx.framebuffer([ctx.renderbuffer(big, 4, samples=8, dtype="f2")], ctx.depth_renderbuffer(big, samples=8))
        self.one = self.target(big, "f2")
        self.sum = self.target(big, "f4")
        self.image = self.target(size, "f4")
        self.pyramid = [self.target((max(1, w >> i), max(1, h >> i)), "f2") for i in range(1, 8)]
        self.out = ctx.framebuffer([ctx.texture(size, 3)])

    def target(self, size, dtype):
        texture = self.ctx.texture(size, 4, dtype=dtype)
        texture.repeat_x = texture.repeat_y = False
        return self.ctx.framebuffer([texture])

    @staticmethod
    def used(program, buffer, layout, names):
        """The attributes that the compiler removed become padding."""
        kinds = layout.replace("/i", "").split()
        kinds = [k if n in program else f"{int(k[0]) * 4}x" for k, n in zip(kinds, names)]
        return (buffer, " ".join(kinds) + ("/i" if "/i" in layout else ""), *[n for n in names if n in program])

    def set(self, **values):
        for program in self.programs:
            for name, value in values.items():
                if f"u_{name}" in program:
                    uniform = program[f"u_{name}"]
                    if isinstance(value, np.ndarray):
                        uniform.write(value.astype("f4").tobytes())
                    else:
                        uniform.value = value

    def pose(self, t):
        cam = track(CAMERA, t)
        eye, target, up, fov = cam[:3], cam[3:6], cam[6:9], cam[9]
        proj = perspective(fov, 4 / 3)
        spin = 0.9 + 0.38 * (t - 21)
        rot = np.array([[math.cos(spin), -math.sin(spin), 0], [math.sin(spin), math.cos(spin), 0], [0, 0, 1]])
        lit = smooth(4.9, 6.6, t) * (1 - smooth(27.9, 29.2, t))
        sun = np.array([-0.55, -0.42, 0.72]) / np.linalg.norm([-0.55, -0.42, 0.72])
        light = orthographic(66, 1, 260) @ look_at(np.array([0, 0, 8]) + sun * 130, np.array([0, 0, 8.0]), np.array([0, 1.0, 0]))
        gem = smooth(GATHER + 0.6, GATHER + 2.6, t) * (1 - smooth(RETURN + 0.3, RETURN + 2.0, t))
        view = look_at(eye, target, up)
        return dict(
            eye=eye, view=view, proj=proj, light=light, sun=sun, lit=lit, gemrot=rot,
            gemquat=np.array([0, 0, math.sin(spin / 2), math.cos(spin / 2)]), gempos=GEM, time=t,
            gap=0.045 * smooth(4.9, 6.4, t) * (1 - smooth(27.6, 29.1, t)),
            spread=1 + 0.5 * smooth(8.5, 12.0, t) * (1 - smooth(20.5, 23.0, t)),
            rise=t - WAVE, sink=1 - smooth(GATHER + 1.5, GATHER + 4.0, t), gather=t - GATHER, back=t - RETURN,
            fog=0.0045 * smooth(8, 12, t) * (1 - smooth(18.0, 20.5, t)) + 0.0156 * smooth(11.2, 13.5, t) * (1 - smooth(16.5, 18.6, t)),
            floor=smooth(8.0, 10.0, t) * (1 - smooth(27.0, 28.6, t)), glow=gem,
            exposure=1.0)

    def apply(self, p, jitter=(0, 0)):
        shift = np.eye(4)
        shift[0, 3], shift[1, 3] = 2 * jitter[0] / self.big[0], 2 * jitter[1] / self.big[1]
        viewproj = shift @ p["proj"] @ p["view"]
        self.set(viewproj=viewproj.T, light=p["light"].T, eye=p["eye"], sun=p["sun"], time=p["time"], lit=p["lit"], gap=p["gap"],
                 spread=p["spread"], rise=p["rise"], sink=p["sink"], gather=p["gather"], gemrot=p["gemrot"].T, gempos=p["gempos"],
                 gemquat=p["gemquat"], planes=self.planes, fog=p["fog"], floor=p["floor"], glow=p["glow"],
                 unproject=np.linalg.inv(viewproj).T, exposure=p["exposure"], mirror=0.0)
        self.set(**{"return": p["back"]})
        return viewproj

    def draw(self, program, target, **textures):
        target.use()
        for unit, (name, texture) in enumerate(textures.items()):
            texture.use(unit)
            program[f"u_{name}"].value = unit
        self.quads[program].render(moderngl.TRIANGLE_STRIP)

    def frame(self, index):
        ctx, t = self.ctx, index * 30.0 / (FRAMES - 1)
        self.live.write(self.terminal.buffer(t).tobytes())
        still = t <= 4.9 or t >= FLAT
        passes = 1 if still else self.blur
        p = self.pose(t)
        flat = p["lit"] <= 0

        if not flat:
            viewproj = self.apply(p)
            ctx.enable(moderngl.DEPTH_TEST)
            self.shadow_fbo.use()
            self.shadow_fbo.clear(depth=1.0)
            self.set(viewproj=p["light"].T)
            self.caster.render(instances=ROWS * COLS)
            self.set(viewproj=viewproj.T)
            self.bind(self.cell)
            self.set(mirror=1.0, size=tuple(map(float, self.size)))
            self.mirror_fbo.use()
            ctx.disable(moderngl.DEPTH_TEST)
            self.quads[self.sky].render(moderngl.TRIANGLE_STRIP)
            ctx.enable(moderngl.DEPTH_TEST)
            self.mirror_fbo.clear(0, 0, 0, 1, depth=1.0)
            self.cells.render(instances=ROWS * COLS)
            self.mirror.build_mipmaps(0, 6)

        self.sum.clear()
        for k in range(passes):
            shutter = (k + 0.5) / passes - 0.5 if passes > 1 else 0.0
            p = self.pose(min(max(t + shutter * 0.5 / FPS, 0), 30))
            jitter = (((k * 0.7548777) % 1) - 0.5, ((k * 0.5698403) % 1) - 0.5) if passes > 1 else (0, 0)
            self.apply(p, jitter)
            self.set(size=tuple(map(float, self.big)))
            self.many.use()
            self.many.clear(0, 0, 0, 1, depth=1.0)
            if not flat:
                ctx.disable(moderngl.DEPTH_TEST)
                self.quads[self.sky].render(moderngl.TRIANGLE_STRIP)
                self.bind(self.floor)
                if p["floor"] > 0:
                    self.quads[self.floor].render(moderngl.TRIANGLE_STRIP)
            ctx.enable(moderngl.DEPTH_TEST)
            self.bind(self.cell)
            self.cells.render(instances=ROWS * COLS)
            ctx.disable(moderngl.DEPTH_TEST)
            ctx.copy_framebuffer(self.one, self.many)
            ctx.enable(moderngl.BLEND)
            ctx.blend_func = moderngl.ONE, moderngl.ONE
            self.set(weight=1.0 / passes)
            self.draw(self.copy, self.sum, image=self.one.color_attachments[0])
            ctx.disable(moderngl.BLEND)

        self.set(weight=1.0)
        self.draw(self.copy, self.image, image=self.sum.color_attachments[0])
        source = self.image
        for i, level in enumerate(self.pyramid):
            self.set(first=1.0 if i == 0 else 0.0)
            self.draw(self.down, level, image=source.color_attachments[0])
            source = level
        ctx.enable(moderngl.BLEND)
        ctx.blend_func = moderngl.ONE, moderngl.ONE
        for level, finer in zip(self.pyramid[::-1], self.pyramid[-2::-1]):
            self.draw(self.up, finer, image=level.color_attachments[0])
        ctx.disable(moderngl.BLEND)
        self.draw(self.final, self.out, image=self.image.color_attachments[0], bloom=self.pyramid[0].color_attachments[0])
        pixels = np.frombuffer(self.out.read(components=3, alignment=1), np.uint8)
        return pixels.reshape(self.size[1], self.size[0], 3)[::-1]

    def bind(self, program):
        for unit, (name, texture) in enumerate((("glyphs", self.glyphs), ("shadow", self.shadow_map), ("reflection", self.mirror)), 4):
            if f"u_{name}" in program:
                texture.use(unit)
                program[f"u_{name}"].value = unit


# ---------------------------------------------------------------- output

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("cells")
    parser.add_argument("--still", help="seconds, separated by commas")
    parser.add_argument("--frames", help="frame numbers, separated by commas")
    parser.add_argument("--sheet", type=int, help="contact sheet with one frame every N")
    parser.add_argument("--video", help="lossless Matroska file, for encode.sh")
    parser.add_argument("--size", default="960x720")
    parser.add_argument("--blur", type=int, default=16)
    parser.add_argument("--out", default=".")
    args = parser.parse_args()
    size = tuple(map(int, args.size.split("x")))
    renderer = Renderer(Terminal(args.cells), size, args.blur)
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    started = time.monotonic()

    if args.still or args.frames:
        wanted = [round(float(s) * FPS) for s in args.still.split(",")] if args.still else map(int, args.frames.split(","))
        for index in wanted:
            index = min(index, FRAMES - 1)
            Image.fromarray(renderer.frame(index)).save(out / f"frame_{index:03d}.png")
            print(out / f"frame_{index:03d}.png")
    if args.sheet:
        shots = [renderer.frame(i) for i in range(0, FRAMES, args.sheet)]
        columns = 6
        w, h = size
        sheet = Image.new("RGB", (columns * w, -(-len(shots) // columns) * h))
        for i, shot in enumerate(shots):
            tile = Image.fromarray(shot)
            ImageDraw.Draw(tile).text((6, 4), f"{i * args.sheet / FPS:.1f}s", "white", font_size=h // 14, stroke_width=2, stroke_fill="black")
            sheet.paste(tile, (i % columns * w, i // columns * h))
        sheet.save(out / "sheet.png")
        print(out / "sheet.png")
    if args.video:
        command = ["ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", args.size, "-r", str(FPS),
                   "-i", "-", "-c:v", "libx264rgb", "-preset", "ultrafast", "-qp", "0", args.video]
        with subprocess.Popen(command, stdin=subprocess.PIPE) as encoder:
            for index in range(FRAMES):
                encoder.stdin.write(renderer.frame(index).tobytes())
                if index % 120 == 0:
                    print(f"frame {index}, {time.monotonic() - started:.0f} s", file=sys.stderr, flush=True)
        if encoder.returncode:
            sys.exit("FAIL: ffmpeg")
        print(args.video)
    print(f"PASS in {time.monotonic() - started:.1f} s", file=sys.stderr)


if __name__ == "__main__":
    main()
