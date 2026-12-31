"""Draws the theme artwork in art/. Needs numpy and Pillow.

    python docs/prototypes/themes/draw_art.py               every theme
    python docs/prototypes/themes/draw_art.py enamel ink    only these

Every random choice is seeded, so running it unedited draws the same pictures.
"""

import math
import re
import sys
from pathlib import Path

import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
ART = HERE / "art"

# The painted cards are drawn at about three times their size on a phone.
W, H = 1000, 880
Y, X = np.mgrid[0:H, 0:W].astype(float)
u, v = X / W, Y / H


# ---------- noise and color ----------
def field(h, w, seed, beta, stretch_x=1.0, stretch_y=1.0, cutoff=None):
    """Smooth random relief. Higher beta is softer; cutoff drops finer waves."""
    fy = np.fft.fftfreq(h)[:, None] * h * stretch_y
    fx = np.fft.rfftfreq(w)[None, :] * w * stretch_x
    f = np.sqrt(fx * fx + fy * fy)
    rng = np.random.default_rng(seed)
    waves = (rng.normal(size=f.shape) + 1j * rng.normal(size=f.shape)) / np.maximum(f, 0.6) ** beta
    if cutoff:
        waves = waves * np.exp(-((f / cutoff) ** 2))
    waves[0, 0] = 0
    relief = np.fft.irfft2(waves, (h, w))
    return (relief - relief.mean()) / relief.std()


def warp(img, dy, dx):
    """Bend an image by the given offsets, wrapping at the edges."""
    h, w = img.shape
    y, x = np.mgrid[0:h, 0:w].astype(float)
    y, x = (y + dy) % h, (x + dx) % w
    y0, x0 = np.floor(y).astype(int), np.floor(x).astype(int)
    fy, fx = y - y0, x - x0
    y1, x1 = (y0 + 1) % h, (x0 + 1) % w
    y0, x0 = y0 % h, x0 % w
    top = img[y0, x0] * (1 - fx) + img[y0, x1] * fx
    bottom = img[y1, x0] * (1 - fx) + img[y1, x1] * fx
    return top * (1 - fy) + bottom * fy


def blur(img, sigma):
    h, w = img.shape
    fy, fx = np.fft.fftfreq(h)[:, None], np.fft.rfftfreq(w)[None, :]
    return np.fft.irfft2(np.fft.rfft2(img) * np.exp(-2 * (np.pi * sigma) ** 2 * (fx * fx + fy * fy)), (h, w))


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def from_oklab(lab):
    L, a, b = lab[..., 0], lab[..., 1], lab[..., 2]
    l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    rgb = np.stack([
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    ], -1)
    rgb = np.clip(rgb, 0, 1)
    return np.where(rgb <= 0.0031308, 12.92 * rgb, 1.055 * rgb ** (1 / 2.4) - 0.055)


def to_oklab(hex_color):
    c = np.array([int(hex_color[i:i + 2], 16) / 255 for i in (1, 3, 5)])
    c = np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)
    l, m, s = np.cbrt([
        0.4122214708 * c[0] + 0.5363325363 * c[1] + 0.0514459929 * c[2],
        0.2119034982 * c[0] + 0.6806995451 * c[1] + 0.1073969566 * c[2],
        0.0883024619 * c[0] + 0.2817188376 * c[1] + 0.6299787005 * c[2],
    ])
    return np.array([
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    ])


def ramp(t, stops):
    """Colors for t between 0 and 1, blended evenly to the eye."""
    at = [p for p, _ in stops]
    colors = np.array([to_oklab(c) for _, c in stops])
    return from_oklab(np.stack([np.interp(np.clip(t, 0, 1), at, colors[:, i]) for i in range(3)], -1))


# ---------- saving ----------
def save(name, rgb, quality, alpha=None, size=None, alpha_quality=80):
    # A little noise before rounding keeps soft gradients from banding.
    noise = np.random.default_rng(1).uniform(0, 1, rgb.shape)
    pixels = (np.clip(rgb, 0, 1) * 255 + noise).clip(0, 255).astype(np.uint8)
    if alpha is not None:
        pixels = np.dstack([pixels, (np.clip(alpha, 0, 1) * 255).round().astype(np.uint8)])
    image = Image.fromarray(pixels)
    if size:
        image = image.resize(size, Image.LANCZOS)
    image.save(ART / f"{name}.webp", quality=quality, method=6, alpha_quality=alpha_quality)


def write(name, svg):
    (ART / f"{name}.svg").write_bytes(svg.encode())


# ---------- Pearl: silver first, color only in the thin layers ----------
def nacre(name, seed, dark):
    drift = field(H, W, seed, 2.0, cutoff=3)
    ripple = field(H, W, seed + 1, 1.7, cutoff=6)
    tilt = np.radians(-24)
    along = (u - 0.5) * np.cos(tilt) + (v - 0.5) * np.sin(tilt)
    across = -(u - 0.5) * np.sin(tilt) + (v - 0.5) * np.cos(tilt)
    q = across + 0.105 * drift + 0.030 * ripple + 0.05 * np.sin(3.1 * along + 1)
    layers = np.zeros((H, W))
    rng = np.random.default_rng(seed + 9)
    for waves, strength in ((9, 0.30), (17, 0.26), (31, 0.22), (58, 0.16), (104, 0.10)):
        layers += strength * np.sin(
            2 * np.pi * waves * q + rng.uniform(0, 6.3) + 0.8 * field(H, W, seed + int(waves), 1.8, cutoff=5))
    soft = blur(layers, 1.1)
    band = np.exp(-(((q + 0.13) / 0.17) ** 2)) + 0.55 * np.exp(-(((q - 0.27) / 0.12) ** 2))
    hue = np.sin(2 * np.pi * (q * 1.9 + 0.12 * ripple) + 0.4)
    tints = np.clip(hue, 0, 1) ** 1.3, np.clip(-hue, 0, 1) ** 1.3, np.exp(-((hue / 0.26) ** 2))
    if dark:
        L = 0.232 + 0.150 * band + 0.040 * soft * (0.45 + band) + 0.02 * (1 - v)
        chroma, hues, cast = (0.046, 0.050, 0.018), (334, 186, 95), -0.010
    else:
        L = 0.922 + 0.056 * band + 0.019 * soft * (0.5 + 0.8 * band) + 0.010 * (1 - v)
        chroma, hues, cast = (0.0170, 0.0155, 0.0090), (8, 178, 82), -0.0030
    k = 0.40 + 0.60 * np.clip(band, 0, 1)
    a = k * sum(c * t * np.cos(np.radians(h)) for c, t, h in zip(chroma, tints, hues))
    b = k * sum(c * t * np.sin(np.radians(h)) for c, t, h in zip(chroma, tints, hues)) + cast
    save(name, from_oklab(np.stack([L, a, b], -1)), 90)


def pearl():
    nacre("pearl-light", 311, False)
    nacre("pearl-dark", 318, True)


# ---------- Amber: lit from the upper left, bright enough everywhere for dark text ----------
def resin(name, stops):
    drift = field(H, W, 41, 1.9, cutoff=4)
    dy, dx = 60 * drift, 70 * field(H, W, 43, 1.9, cutoff=4)
    veil = warp(field(H, W, 44, 1.25, 0.4, 1.9, 30), dy, dx)
    thread = np.exp(-((np.abs(warp(field(H, W, 45, 1.35, 0.5, 1.6, 14), dy, dx)) / 0.085) ** 1.2))
    glow = np.exp(-((np.hypot((u - 0.26) * 1.05, (v - 0.14) * 0.80) / 0.72) ** 2))
    rim = 1 - smooth(0, 0.085, np.minimum.reduce([u, 1 - u, v, 1 - v]))
    t = 0.43 + 0.42 * glow + 0.030 * drift + 0.024 * veil + 0.040 * thread * (0.4 + 0.6 * glow) - 0.17 * rim
    rng = np.random.default_rng(8)
    for _ in range(30):  # air bubbles
        cx, cy = rng.uniform(0.05, 0.97) * W, rng.uniform(0.05, 0.95) * H
        size = rng.choice([2.2, 3, 3.8, 5.2, 8.5], p=[0.36, 0.28, 0.2, 0.12, 0.04])
        far = np.hypot(X - cx, (Y - cy) * 1.12)
        glint = np.hypot(X - cx + size * 0.4, Y - cy + size * 0.45)
        t += (0.10 * np.exp(-(((far - size) / 1.15) ** 2)) - 0.05 * np.exp(-((far / (size * 0.72)) ** 2))
              + 0.16 * np.exp(-((glint / (size * 0.32 + 0.4)) ** 2)))
    save(name, ramp(t, stops), 88)


def amber():
    resin("amber-light", [(0, "#8A4207"), (0.18, "#C06E15"), (0.34, "#E5992F"),
                          (0.55, "#F2B14B"), (0.76, "#F9CC78"), (1, "#FEEAB8")])
    resin("amber-dark", [(0, "#4A1E04"), (0.18, "#96500F"), (0.34, "#C97C22"),
                         (0.55, "#DD9434"), (0.76, "#EDAE50"), (1, "#FBD084")])


# ---------- Red Ledger: woven cloth as a seamless tile, and its stitching ----------
def cloth(name, base, light, shade):
    n, thread = 510, 3.0
    y, x = np.mgrid[0:n, 0:n].astype(float)
    rng = np.random.default_rng(5)
    over = ((x // thread).astype(int) + (y // thread).astype(int)) % 2 == 0
    weave = np.where(over, np.sin(2 * np.pi * x / thread), np.sin(2 * np.pi * y / thread))
    t = 0.5 + 0.075 * weave
    t = t + 0.042 * np.repeat(rng.normal(size=(1, n)), n, 0) + 0.042 * np.repeat(rng.normal(size=(n, 1)), n, 1)
    t = t + 0.05 * field(n, n, 51, 0.55, 0.10, 5, 130) + 0.05 * field(n, n, 52, 0.55, 5, 0.10, 130)
    save(name, ramp(t, [(0, shade), (0.5, base), (1, light)]), 74)


def ledger():
    cloth("ledger-light", "#9F2A2C", "#BC4942", "#6C1218")
    cloth("ledger-dark", "#6E1A20", "#8C2E30", "#3C0A10")
    write("ledger-stitch",
          '<svg xmlns="http://www.w3.org/2000/svg" width="100%" height="100%"><style>rect{fill:none;x:7px;y:7px;'
          'width:calc(100% - 14px);height:calc(100% - 14px);rx:8px;stroke-linecap:round;stroke-dasharray:5.2 5}'
          '</style><rect style="stroke:#3E0508;stroke-width:2.6;stroke-opacity:.5;transform:translateY(1px)"/>'
          '<rect style="stroke:#F6DDB6;stroke-width:1.5"/></svg>')


# ---------- Ink: hills on the right, mist where the text is ----------
def hills(name, color, strength):
    wash = np.zeros((H, W))
    grain = field(H, W, 77, 1.0, cutoff=60)
    ridges = [(0.30, 0.050, 3, 0.16), (0.365, 0.058, 4, 0.22), (0.44, 0.050, 6, 0.31), (0.52, 0.042, 8, 0.44)]
    for i, (base, height, waves, density) in enumerate(ridges):
        skyline = field(1, 4096, 90 + i * 7, 1.25, cutoff=waves * 9)[0]
        skyline = np.interp(np.linspace(0, 1, W), np.linspace(0, 1, 4096), skyline)
        rise = smooth(0.30, 0.92, u[0])
        top = base + 0.055 - height * skyline * (0.30 + 0.95 * rise) - 0.185 * rise * (1 - i * 0.20)
        below = v - top[None, :]
        fade = np.exp(-np.maximum(below, 0) / (0.085 + 0.035 * i))
        wet_edge = np.exp(-np.maximum(below, 0) / 0.0055)
        layer = smooth(0, 0.0032, below) * density * (0.10 + 0.90 * fade + 0.24 * wet_edge) * (1 + 0.07 * grain)
        wash = 1 - (1 - wash) * (1 - np.clip(layer, 0, 1))
    alpha = wash * (1 - smooth(0.46, 0.70, v)) * strength
    alpha = np.clip(alpha + np.random.default_rng(2).normal(0, 0.0035, alpha.shape) * (alpha > 0.004), 0, 1)
    save(name, np.ones((H, W, 3)) * np.array(color) / 255, 40, alpha, (760, 669), 94)


def brush_ring(name, ink_color, opacity):
    """One stroke around an icon: thick where it starts, dry where it ends."""
    rng = np.random.default_rng(12)
    n, start, sweep = 90, math.radians(118), math.radians(338)
    outer, inner = [], []
    for i in range(n + 1):
        t = i / n
        a = start + sweep * t
        w = 2.5 * (1 - t) ** 0.9 + 0.7
        r = 17.1 + 0.35 * math.sin(3 * a) - 0.5 * t
        shake = rng.normal(0, 0.10 + 0.10 * t)
        outer.append((20 + (r + w / 2 + shake) * math.cos(a), 20 + (r + w / 2 + shake) * math.sin(a)))
        inner.append((20 + (r - w / 2 + rng.normal(0, 0.12 + 0.12 * t)) * math.cos(a), 20 + (r - w / 2) * math.sin(a)))
    path = "M" + "L".join(f"{x:.2f} {y:.2f}" for x, y in outer + inner[::-1]) + "Z"
    write(name, f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40">'
                f'<path d="{path}" fill="{ink_color}" fill-opacity="{opacity}"/></svg>')


def dry_streaks():
    """Gaps in the ring chart where the brush runs dry.

    Written into themes.css as a data URI: browsers refuse a mask image loaded from file://.
    """
    rng = np.random.default_rng(21)
    degree = math.pi / 180
    streaks = []
    for _ in range(34):
        dryness = rng.beta(1.7, 1.0)
        middle = (175 + 95 * dryness) * degree
        length = rng.uniform(12, 44) * degree * (0.4 + dryness)
        r = rng.uniform(60.5, 75.5)
        a0, a1 = middle - length / 2, min(middle + length / 2, 268 * degree)
        w = max(0.3, rng.uniform(0.3, 1.0) * (0.55 + 0.6 * dryness))
        x0, y0, x1, y1 = (92 + r * f(a) for a in (a0, a1) for f in (math.cos, math.sin))
        streaks.append(f"<path stroke-width='{w:.1f}' d='M{x0:.0f} {y0:.0f}A{r:.1f} {r:.1f} 0 "
                       f"{int(a1 - a0 > math.pi)} 1 {x1:.0f} {y1:.0f}'/>".replace("'0.", "'."))
    svg = ("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 184 184'>"
           f"<g fill='none' stroke='red' stroke-linecap='round'>{''.join(streaks)}</g></svg>")
    uri = "data:image/svg+xml," + svg.replace("<", "%3C").replace(">", "%3E")
    css = HERE / "themes.css"
    text, found = re.subn(r'mask: url\("data:[^"]*"\)', lambda _: f'mask: url("{uri}")', css.read_bytes().decode())
    assert found == 1, "the ink ring mask is missing from themes.css"
    css.write_bytes(text.encode())


def ink():
    hills("ink-light", (20, 20, 22), 0.86)
    hills("ink-dark", (238, 236, 230), 0.42)
    brush_ring("ink-ring-light", "#161616", .30)
    brush_ring("ink-ring-dark", "#F3F1EC", .34)
    dry_streaks()


# ---------- Banknote: guilloche rosettes over engraved waves ----------
def tidy(z):
    return re.sub(r"(\.\d*?)0+$", r"\1", f"{z:.1f}").rstrip(".")


def closed_curve(point, n):
    t = np.linspace(0, 2 * np.pi, n, endpoint=False)
    e = 1e-4
    p = np.array([point(x) for x in t])
    slope = np.array([(point(x + e) - point(x - e)) / (2 * e) for x in t]) * (2 * np.pi / n) / 3
    path = f"M{tidy(p[0][0])} {tidy(p[0][1])}"
    for i in range(n):
        j = (i + 1) % n
        a, b = p[i] + slope[i], p[j] - slope[j]
        path += f"C{tidy(a[0])} {tidy(a[1])} {tidy(b[0])} {tidy(b[1])} {tidy(p[j][0])} {tidy(p[j][1])}"
    return path + "Z"


def ring(name, radius, wobble, petals, wobble2, petals2, copies, width, opacity, cx, cy, samples):
    """One wavy ring and its rotated copies, which weave into lace."""
    def point(t):
        r = radius + wobble * math.sin(petals * t) + wobble2 * math.sin(petals2 * t)
        return np.array([r * math.cos(t), r * math.sin(t)])

    step = 360 / petals / copies
    turns = "".join(f'<use href="#{name}" transform="rotate({i * step:.3f})"/>' for i in range(copies))
    return (f'<path id="{name}" d="{closed_curve(point, samples)}"/>',
            f'<g transform="translate({cx} {cy})" stroke-width="{width}" stroke-opacity="{opacity}">{turns}</g>')


def engraved_waves(width, opacity):
    out = ""
    for i in range(65):
        level, f = -8 + 346 * i / 57, i / 57
        points = []
        for x in np.linspace(-366, 366, 37):
            swell = 9 * math.sin(1.25 * x / 360 * 2 * math.pi + 0.6 + f * 5.2)
            swell *= 0.35 + 0.65 * math.sin(math.pi * x / 360) ** 2
            points.append((x, level + swell + 4.05 * math.sin(2.875 * x / 360 * 2 * math.pi - f * 7)))
        out += f"M{points[0][0]:.0f} {points[0][1]:.1f}"
        before, after = [points[0]] + points[:-2], points[2:] + [points[-1]]
        for a, b, c, d in zip(before, points[:-1], points[1:], after):
            out += (f"C{b[0] + (c[0] - a[0]) / 6:.0f} {b[1] + (c[1] - a[1]) / 6:.1f} "
                    f"{c[0] - (d[0] - b[0]) / 6:.0f} {c[1] - (d[1] - b[1]) / 6:.1f} {c[0]:.0f} {c[1]:.1f}")
    return f'<path d="{out}" stroke-width="{width}" stroke-opacity="{opacity}"/>'


def note(name, stops, wave_opacity):
    rings = [ring("a", 84, 7.5, 16, 0, 1, 9, .5, .60, 287, 98, 96), ring("b", 63.5, 12.5, 12, 3, 36, 10, .5, .60, 287, 98, 144),
             ring("c", 40, 11.5, 9, 0, 1, 12, .5, .60, 287, 98, 72), ring("d", 20, 8, 7, 0, 1, 10, .5, .60, 287, 98, 56)]
    colors = "".join(f'<stop offset="{at}" stop-color="{color}"/>' for at, color in stops)
    # The left half of the drawing only shows on wide cards.
    write(name, '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-360 0 720 380"><defs>'
                f'<linearGradient id="i" gradientUnits="userSpaceOnUse" x1="0" y1="50" x2="360" y2="165">{colors}</linearGradient>'
                f'{"".join(shape for shape, _ in rings)}<mask id="m" maskUnits="userSpaceOnUse" x="-360" y="0" width="720" height="380">'
                f'<g fill="none" stroke="#fff">{engraved_waves(.5, wave_opacity)}{"".join(lace for _, lace in rings)}</g></mask></defs>'
                '<rect x="-360" width="720" height="380" fill="url(#i)" mask="url(#m)"/></svg>')


def rosette(name, color, opacity):
    rings = [ring("a", 17.4, 1.7, 12, 0, 1, 5, .32, opacity, 20, 20, 48),
             ring("b", 13.6, 1.3, 9, 0, 1, 5, .30, opacity * .75, 20, 20, 36)]
    write(name, '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40"><defs>'
                f'{"".join(shape for shape, _ in rings)}</defs><circle cx="20" cy="20" r="18.4" fill="{color}" fill-opacity=".06"/>'
                f'<g fill="none" stroke="{color}">{"".join(lace for _, lace in rings)}</g></svg>')


def banknote():
    note("banknote-light", [(0, "#1C7C76"), (.42, "#3D4F9E"), (.75, "#8A4488"), (1, "#B2505F")], .26)
    note("banknote-dark", [(0, "#5BE7C4"), (.42, "#8EA2FF"), (.75, "#E58BE0"), (1, "#FFB199")], .19)
    rosette("rosette-light", "#2B3270", .50)
    rosette("rosette-dark", "#AAB6FF", .55)


# ---------- Enamel: glaze that pools at the edges, and gold wire scallops ----------
def glaze(name, stops):
    drift, speckle = field(H, W, 61, 1.7, cutoff=8), field(H, W, 62, 0.8, cutoff=140)
    glow = np.exp(-((np.hypot((u - 0.2) * 0.9, (v + 0.05)) / 0.62) ** 2))
    pool = 1 - smooth(0, 0.10, np.minimum.reduce([u, 1 - u, v, 1 - v]))
    t = 0.42 + 0.42 * glow + 0.035 * drift + 0.010 * speckle - 0.22 * pool - 0.10 * v
    save(name, ramp(t, stops), 86, size=(700, 616))


def wire(name, cells, gold, opacity):
    r, out = 27, ""
    rng = np.random.default_rng(4)

    def showing(x, y):
        return ((x / 360 - .28) * .70 - (y / 330 - .62) * .58) / .8264

    for j in range(-1, 15):
        for i in range(-5, 9):
            x, y = i * 2 * r + (r if j % 2 else 0), j * r * .62
            fill, heart = cells[rng.integers(len(cells))], cells[rng.integers(len(cells))]
            if max(showing(x + r, y - r), showing(x - r, y - r), showing(x + r, y + r)) <= 0:
                continue
            out += (f'<g transform="translate({x:.0f} {y:.1f})"><circle r="{r}" fill="{fill}"/><circle r="{r}" class="w"/>'
                    f'<circle r="{r * .70:.1f}" class="w t"/><circle r="{r * .42:.1f}" fill="{heart}" class="w t"/>'
                    f'<circle cy="{-r * .10:.1f}" r="{r * .13:.1f}" class="d"/></g>')
    write(name, '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-360 0 720 380"><defs>'
                f'<linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{gold[0]}"/>'
                f'<stop offset=".5" stop-color="{gold[1]}"/><stop offset="1" stop-color="{gold[2]}"/></linearGradient>'
                '<linearGradient id="f" gradientUnits="userSpaceOnUse" x1="101" y1="205" x2="353" y2="13">'
                '<stop offset="0" stop-color="#fff" stop-opacity="0"/><stop offset=".42" stop-color="#fff" stop-opacity=".16"/>'
                f'<stop offset="1" stop-color="#fff" stop-opacity="{opacity}"/></linearGradient>'
                '<mask id="k" maskUnits="userSpaceOnUse" x="-360" y="0" width="720" height="380">'
                '<rect x="-360" width="720" height="380" fill="url(#f)"/></mask></defs>'
                f'<style>.w{{stroke:{gold[1]};stroke-width:1.05;fill-opacity:.55}}.w:not([fill]){{fill:none}}'
                f'.t{{stroke-width:.7}}.d{{fill:url(#g)}}</style><g mask="url(#k)">{out}</g></svg>')


def enamel():
    glaze("enamel-light", [(0, "#04252F"), (0.35, "#0A4351"), (0.6, "#0E5A69"), (0.85, "#1B7583"), (1, "#3E96A0")])
    glaze("enamel-dark", [(0, "#03181F"), (0.35, "#062C36"), (0.6, "#0A3F4B"), (0.85, "#125360"), (1, "#1D6974")])
    wire("enamel-wire-light", ["#0D5F70", "#0B5163", "#126E78", "#0C4660", "#147A78"], ["#F6DFA6", "#D6AE62", "#9C7430"], .95)
    wire("enamel-wire-dark", ["#0A4856", "#083E4C", "#0D545C", "#08344A", "#0F5E5C"], ["#F0D08A", "#BE9650", "#83602A"], .9)


THEMES = {"pearl": pearl, "enamel": enamel, "banknote": banknote, "ledger": ledger, "ink": ink, "amber": amber}

if __name__ == "__main__":
    chosen = sys.argv[1:] or list(THEMES)
    unknown = [name for name in chosen if name not in THEMES]
    if unknown:
        sys.exit(f"Unknown theme: {', '.join(unknown)}. Choose from {', '.join(THEMES)}.")
    for name in chosen:
        THEMES[name]()
        print("drew", name)
