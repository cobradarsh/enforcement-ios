"""Draws the app icon: an open book that is also a check mark. The left page is cream paper with lines of text; the
right page rises out of the spine as a long stroke of gold.

    python tools/make_icon.py            (needs Pillow and numpy; takes a minute or two)

Everything is computed at 4096 pixels (art/icon-4096.png) and scaled down to the 1024 the App Store format wants:
the plain icon, a dark one without its background (iOS puts its own behind it) and a grey one for tinted Home Screens.
"""
import os

import numpy as np
from PIL import Image, ImageFilter

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIZE = 4096
K = SIZE / 1024
rng = np.random.default_rng(7)

Y, X = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)
X = (X + 0.5) / K
Y = (Y + 0.5) / K


def rgb(h):
    return np.array([int(h[i:i + 2], 16) for i in (1, 3, 5)], np.float32) / 255


def ramp(t, stops):
    """Colours along t (0 to 1): stops are (position, "#hex")."""
    pos = [s[0] for s in stops]
    cols = np.array([rgb(s[1]) for s in stops])
    fine = np.linspace(0, 1, 8192)
    table = np.stack([np.interp(fine, pos, cols[:, c]) for c in range(3)], -1).astype(np.float32)
    return table[(np.clip(t, 0, 1) * 8191).astype(np.int32)]


def bezier(points, n=1200):
    t = np.linspace(0, 1, n)[:, None]
    p = np.array(points, np.float64)
    return (1 - t) ** 3 * p[0] + 3 * (1 - t) ** 2 * t * p[1] + 3 * (1 - t) * t * t * p[2] + t ** 3 * p[3]


def edge(points):
    """A curve that runs along x, as the y at every pixel column."""
    b = bezier(points)
    order = np.argsort(b[:, 0])
    return np.interp(X[0], b[order, 0], b[order, 1]).astype(np.float32)


def step(d):
    """A soft edge one output pixel wide."""
    return np.clip(d * K * 0.8 + 0.5, 0, 1)


def blur(mask, radius):
    small = 8
    im = Image.fromarray((np.clip(mask, 0, 1) * 255).astype(np.uint8)).resize((SIZE // small, SIZE // small), Image.BOX)
    im = im.filter(ImageFilter.GaussianBlur(radius * K / small)).resize((SIZE, SIZE), Image.BICUBIC)
    return np.asarray(im, np.float32) / 255


def noise(sx, sy, seed_shape=512):
    n = rng.normal(size=(seed_shape, seed_shape)).astype(np.float32)
    im = Image.fromarray(((np.clip(n, -3, 3) + 3) / 6 * 255).astype(np.uint8)).resize((int(SIZE * sx), int(SIZE * sy)), Image.BICUBIC)
    a = np.asarray(im, np.float32)
    a = np.tile(a, (int(np.ceil(SIZE / a.shape[0])), int(np.ceil(SIZE / a.shape[1]))))[:SIZE, :SIZE]
    return a / 255 - 0.5


class Page:
    """A sheet between two curves, with the position on it: u from the spine (0) to the outer edge (1), v from the top."""

    def __init__(self, x0, x1, top, bottom, corner, dy=0.0, grow=0.0):
        left, right = min(x0, x1), max(x0, x1)
        self.top = edge([(x, y + dy - grow) for x, y in top])
        self.bottom = edge([(x, y + dy + grow) for x, y in bottom])
        outer = x1 + (grow if x1 > x0 else -grow)
        left, right = min(x0, outer), max(x0, outer)
        # Round the two outer corners.
        d = np.abs(outer - X[0])
        lift = np.where(d < corner, corner - np.sqrt(np.maximum(corner ** 2 - (corner - d) ** 2, 0)), 0)
        t, b = self.top + lift, self.bottom - lift
        self.mask = step(Y - t) * step(b - Y) * step(X - left) * step(right - X)
        self.u = np.clip(np.abs(X - x0) / abs(x1 - x0), 0, 1)
        self.v = np.clip((Y - self.top) / np.maximum(self.bottom - self.top, 1), 0, 1)


def over(base, colour, alpha):
    a = alpha[..., None]
    return base * (1 - a) + colour * a


# The two pages. The spine stands at x = 408; the check mark's short stroke is the left page, the long one the right.
SPINE = 404
L_TOP = [(SPINE, 604), (340, 520), (262, 452), (150, 436)]
L_BOTTOM = [(SPINE, 812), (340, 728), (262, 660), (150, 644)]
R_TOP = [(SPINE, 604), (516, 424), (668, 262), (874, 168)]
R_BOTTOM = [(SPINE, 812), (536, 632), (688, 470), (874, 376)]


def book():
    """The book on nothing: colour and coverage."""
    col = np.zeros((SIZE, SIZE, 3), np.float32)
    cov = np.zeros((SIZE, SIZE), np.float32)

    def lay(page, colour):
        nonlocal col, cov
        col = over(col, colour, page.mask)
        cov = cov + page.mask * (1 - cov)

    fibre = noise(0.5, 0.06) * 0.05 + noise(0.05, 0.4) * 0.03

    # The cover: dark leather with a gilt edge, a little larger than the pages.
    for x1, top, bottom in ((150, L_TOP, L_BOTTOM), (874, R_TOP, R_BOTTOM)):
        rim = Page(SPINE, x1, top, bottom, 40, dy=50, grow=17)
        lay(rim, ramp(rim.u, [(0, "#6E4E1F"), (0.5, "#C79A4B"), (1, "#8D6427")]))
        leather = Page(SPINE, x1, top, bottom, 38, dy=50, grow=11)
        lay(leather, ramp(leather.v, [(0, "#4A2F17"), (0.7, "#2B1A0C"), (1, "#1C1007")]) + fibre[..., None])

    # The block of pages under the open one: sheet after sheet.
    sheets = 7
    for n in range(sheets, 0, -1):
        for x1, top, bottom, light, dark in ((150, L_TOP, L_BOTTOM, "#F3E6C9", "#B99F74"), (874, R_TOP, R_BOTTOM, "#F3E6C9", "#A98B5B")):
            s = Page(SPINE, x1, top, bottom, 30, dy=n * 6.0)
            tone = light if n % 2 else dark
            c = ramp(s.u, [(0, "#7D6440"), (0.22, tone), (1, tone)])
            lay(s, c)

    # The left page: paper, darker towards the spine, with lines of text.
    p = Page(SPINE, 150, L_TOP, L_BOTTOM, 30)
    paper = ramp(p.u, [(0, "#A98F68"), (0.10, "#D9C39A"), (0.34, "#FBF2DD"), (0.70, "#FFF9EA"), (1, "#EADBBB")])
    paper = paper * (1.0 - 0.07 * p.v[..., None]) + fibre[..., None]
    lines = np.zeros_like(X)
    for i, end in enumerate((0.17, 0.17, 0.17, 0.44)):
        at = 0.22 + i * 0.175
        lines = np.maximum(lines, step(11 / 2 - np.abs(p.v - at) * (p.bottom - p.top)) * step((p.u - end) * 254) * step((0.88 - p.u) * 254))
    paper = over(paper, np.broadcast_to(rgb("#5B4427"), paper.shape), lines * 0.62)
    lay(p, paper)

    # The right page: gold, bright along a sweep of light, rising out of the spine.
    g = Page(SPINE, 874, R_TOP, R_BOTTOM, 30)
    gold = ramp(g.u, [(0, "#6B4615"), (0.08, "#9A6B26"), (0.30, "#D8A548"), (0.56, "#F3CC78"), (0.80, "#FFE7A9"), (1, "#EDBE62")])
    sweep = np.exp(-((g.u * 1.15 + g.v * 0.42 - 0.86) / 0.13) ** 2)
    gold = over(gold, np.broadcast_to(rgb("#FFF7DC"), gold.shape), sweep * 0.55)
    gold = gold * (1.03 - 0.20 * g.v[..., None] ** 1.5) + fibre[..., None] * 0.6
    # A bevel: light along the top edge, shade along the bottom.
    h = g.bottom - g.top
    gold = over(gold, np.broadcast_to(rgb("#FFF9E4"), gold.shape), np.clip(1 - g.v * h / 7, 0, 1) * 0.85)
    gold = over(gold, np.broadcast_to(rgb("#5A390F"), gold.shape), np.clip(1 - (1 - g.v) * h / 9, 0, 1) * 0.55)
    lay(g, gold)

    # The gutter between the pages.
    gutter = np.exp(-(np.abs(X - SPINE) / 17) ** 1.3) * np.clip((Y - 560) / 90, 0, 1)
    col = col * (1 - 0.60 * gutter[..., None])
    return np.clip(col, 0, 1), np.clip(cov, 0, 1)


def background():
    d = np.sqrt((X - 512) ** 2 + (Y - 430) ** 2) / 760
    bg = ramp(np.clip(d, 0, 1), [(0, "#4A3C27"), (0.38, "#2C2418"), (0.75, "#1A150E"), (1, "#100C08")])
    glow = np.exp(-(((X - 640) / 330) ** 2 + ((Y - 330) / 300) ** 2))
    bg = bg + glow[..., None] * rgb("#E39A3C") * 0.17
    bg = bg + (noise(1, 1, 1024)[..., None] * 0.028)
    top = np.clip(1 - Y / 260, 0, 1) ** 2
    return np.clip(bg + top[..., None] * 0.045, 0, 1)


def save(array, path, size=None):
    im = Image.fromarray((np.clip(array, 0, 1) * 255 + 0.5).astype(np.uint8))
    if size:
        im = im.resize((size, size), Image.LANCZOS)
    im.save(path, optimize=bool(size))


def main():
    col, cov = book()
    bg = background()

    # Shadows: a close one under the book, a wide one on the ground.
    near = np.roll(blur(cov, 12), int(20 * K), 0)
    wide = np.roll(blur(cov, 46), int(62 * K), 0)
    lit = bg * (1 - 0.60 * near[..., None]) * (1 - 0.52 * wide[..., None])
    icon = over(lit, col, cov)

    out = os.path.join(HERE, "App", "Assets.xcassets", "AppIcon.appiconset")
    os.makedirs(os.path.join(HERE, "art"), exist_ok=True)
    os.makedirs(out, exist_ok=True)
    save(icon, os.path.join(HERE, "art", "icon-4096.png"))
    save(icon, os.path.join(out, "AppIcon-1024.png"), 1024)

    alpha = np.clip(cov + (1 - cov) * near * 0.45, 0, 1)
    dark = np.concatenate([np.where(cov[..., None] > 0, col * np.clip(cov / np.maximum(alpha, 1e-4), 0, 1)[..., None], 0), alpha[..., None]], -1)
    save(dark, os.path.join(out, "AppIcon-dark-1024.png"), 1024)

    grey = (col @ np.array([0.30, 0.59, 0.11], np.float32)) * cov
    save(np.clip(grey * 1.08, 0, 1), os.path.join(out, "AppIcon-tinted-1024.png"), 1024)


if __name__ == "__main__":
    main()
