#!/usr/bin/env python3
"""Build the AeroTrace app icon layers from the ChatGPT base image.

Run: python3 Design/AppIcon/make_icon.py  (from the repository root)

Writes into Design/AppIcon/:
  layer-1-background.png  full-bleed navy square with a blueprint grid
  layer-2-lines.png       the flow lines (drawn fresh, behind the wing)
  layer-3-wing.png        the wing, cut out of the base image
  preview.png             all layers flattened (full-bleed, as Icon Composer wants)
  (and Source/App/AeroTrace/AeroTrace.icon, the Icon Composer file the app target uses as its icon)
  preview-light.png, preview-dark.png, preview-clearlight.png, preview-tinteddark.png
                          rendered by Apple's ictool: the real macOS shape and glass
"""
import math
from collections import deque
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
# The app target compiles this bundle as its icon (ASSETCATALOG_COMPILER_APPICON_NAME = AeroTrace).
ICON_BUNDLE = HERE.parent.parent / "Source" / "App" / "AeroTrace" / "AeroTrace.icon"
SOURCE = HERE.parent.parent / "ChatGPT Image Dec 8, 2026, 10_34_53 PM.png"
N = 1024
SS = 4  # supersampling for drawn shapes

# ---------------------------------------------------------------- background
BG_TOP_LEFT = (23, 44, 74)
BG_BOTTOM_RIGHT = (11, 21, 40)
GRID_CELLS = 5           # 5 x 5 squares
GRID_COLOR = (90, 130, 190)
GRID_ALPHA = 70          # of 255
GRID_WIDTH = 3


def background():
    img = Image.new("RGB", (N, N))
    px = img.load()
    for y in range(N):
        for x in range(N):
            t = (x + y) / (2 * (N - 1))
            px[x, y] = tuple(round(a + (b - a) * t) for a, b in zip(BG_TOP_LEFT, BG_BOTTOM_RIGHT))
    big = Image.new("RGBA", (N * SS, N * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(big)
    w = GRID_WIDTH * SS
    for i in range(1, GRID_CELLS):
        c = round(i * N / GRID_CELLS * SS)
        d.rectangle([c - w // 2, 0, c + w // 2, N * SS], fill=GRID_COLOR + (GRID_ALPHA,))
        d.rectangle([0, c - w // 2, N * SS, c + w // 2], fill=GRID_COLOR + (GRID_ALPHA,))
    grid = big.resize((N, N), Image.LANCZOS)
    out = img.convert("RGBA")
    out.alpha_composite(grid)
    return out


# ---------------------------------------------------------------- lines
TEAL = (100, 224, 236)
GOLD = (226, 194, 116)

# (start, control 1, control 2, end, width, colour); cubic Bezier curves in 1024 px space.
# Every line is a swoosh: it dips down as it passes behind the wing, then sweeps up again.
LINES = [
    ((160, 414), (420, 428), (700, 505), (895, 355), 22, TEAL),
    ((140, 500), (400, 506), (720, 600), (890, 470), 14, GOLD),
    ((172, 577), (420, 586), (680, 682), (860, 565), 10, TEAL),
]


def bezier(p0, p1, p2, p3, n=200):
    pts = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        x = u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0]
        y = u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1]
        pts.append((x * SS, y * SS))
    return pts


def lines_layer():
    big = Image.new("RGBA", (N * SS, N * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(big)
    for p0, p1, p2, p3, width, colour in LINES:
        # stamp round discs densely along the curve: smooth stroke with round caps
        pts = bezier(p0, p1, p2, p3, n=3000)
        r = width * SS / 2
        for x, y in pts:
            d.ellipse([x - r, y - r, x + r, y + r], fill=colour + (255,))
    return big.resize((N, N), Image.LANCZOS)


# ---------------------------------------------------------------- wing
def wing_layer():
    src = Image.open(SOURCE).convert("RGB")
    px = src.load()

    # Background of the base image: fit a plane per channel to dark pixels.
    samples = []
    for y in range(80, N - 80, 8):
        for x in range(80, N - 80, 8):
            r, g, b = px[x, y]
            if max(r, g, b) < 80:
                samples.append((x, y, r, g, b))
    # least squares for c = a + bx*x + by*y, solved by normal equations
    def fit(k):
        sx = sy = sxx = syy = sxy = s1 = 0.0
        sc = sxc = syc = 0.0
        for s in samples:
            x, y, c = s[0], s[1], s[2 + k]
            s1 += 1; sx += x; sy += y; sxx += x * x; syy += y * y; sxy += x * y
            sc += c; sxc += x * c; syc += y * c
        import numpy as np
        A = np.array([[s1, sx, sy], [sx, sxx, sxy], [sy, sxy, syy]])
        v = np.array([sc, sxc, syc])
        return np.linalg.solve(A, v)
    planes = [fit(k) for k in range(3)]

    def bg(x, y):
        return [p[0] + p[1] * x + p[2] * y for p in planes]

    # Hard mask: the closed light outline, plus everything it encloses.
    outline = [[min(px[x, y]) > 165 for x in range(N)] for y in range(N)]
    outside = [[False] * N for _ in range(N)]
    q = deque([(0, 0)])
    outside[0][0] = True
    while q:
        x, y = q.popleft()
        for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
            if 0 <= nx < N and 0 <= ny < N and not outside[ny][nx] and not outline[ny][nx]:
                outside[ny][nx] = True
                q.append((nx, ny))

    hard = Image.new("L", (N, N), 0)
    hp = hard.load()
    for y in range(N):
        for x in range(N):
            if not outside[y][x]:
                hp[x, y] = 255

    # Soft edge: just outside the hard mask, unmix the light outline from the background.
    ring = hard.filter(ImageFilter.MaxFilter(7))
    rp = ring.load()
    edge_colour = (228, 232, 252)
    # The base image's leading edge is a lavender outline (about 7 px) with a separate
    # white stripe inside it (about 9 px more), which reads as two lines. Measured along
    # the edge's inward normal (down-right), depth 1-7 is outline and is kept as one solid
    # colour; light pixels at depth 8-18 are the stripe and take the wing colour found
    # just inside it, so the leading edge is a single line like the other edges.
    NX, NY = 0.59, 0.81
    OUTLINE_DEPTH, STRIPE_DEPTH, SAMPLE_DEPTH = 7, 18, 21

    def depth_from_leading_edge(x, y):
        """Distance in px (quarter-px steps) to the outside, walking up-left; None if > stripe."""
        steps = 0
        while steps <= STRIPE_DEPTH * 4:
            steps += 1
            d = steps / 4
            sx, sy = int(x + 0.5 - NX * d), int(y + 0.5 - NY * d)
            if not (0 <= sx < N and 0 <= sy < N and hp[sx, sy]):
                return d
        return None

    def mix(a, b, t):
        return tuple(round(a[k] * (1 - t) + b[k] * t) for k in range(3))

    out = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    op = out.load()
    for y in range(N):
        for x in range(N):
            if hp[x, y]:
                c = px[x, y]
                d = depth_from_leading_edge(x, y)
                if d is None:
                    op[x, y] = c + (255,)
                    continue
                # wing colour just inside the stripe, copied straight across the band
                sx, sy = round(x + NX * (SAMPLE_DEPTH - d)), round(y + NY * (SAMPLE_DEPTH - d))
                inside = px[sx, sy] if (0 <= sx < N and 0 <= sy < N and hp[sx, sy]) else edge_colour
                # 1 inside the outline, 0 past it, with a one-pixel soft step between
                t = max(0.0, min(1.0, OUTLINE_DEPTH + 0.5 - d))
                op[x, y] = mix(inside, edge_colour, t) + (255,)
            elif rp[x, y]:
                b = bg(x, y)
                c = px[x, y]
                num = sum((c[k] - b[k]) * (edge_colour[k] - b[k]) for k in range(3))
                den = sum((edge_colour[k] - b[k]) ** 2 for k in range(3))
                a = max(0.0, min(1.0, num / den))
                # only keep light, unsaturated edge pixels (not the gold or teal lines)
                if a > 0.02 and max(c) - min(c) < 90:
                    op[x, y] = edge_colour + (round(a * 255),)
    return out


def _unused_rounded_mask(size, radius_frac=0.225):
    big = Image.new("L", (size * SS, size * SS), 0)
    ImageDraw.Draw(big).rounded_rectangle(
        [0, 0, size * SS - 1, size * SS - 1], radius=round(size * SS * radius_frac), fill=255)
    return big.resize((size, size), Image.LANCZOS)


def grid_layer():
    big = Image.new("RGBA", (N * SS, N * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(big)
    w = GRID_WIDTH * SS
    for i in range(1, GRID_CELLS):
        c = round(i * N / GRID_CELLS * SS)
        d.rectangle([c - w // 2, 0, c + w // 2, N * SS], fill=GRID_COLOR + (GRID_ALPHA,))
        d.rectangle([0, c - w // 2, N * SS, c + w // 2], fill=GRID_COLOR + (GRID_ALPHA,))
    return big.resize((N, N), Image.LANCZOS)


def write_icon_bundle(grid, lines, wing):
    """AeroTrace.icon for Icon Composer / Xcode: background fill + 3 groups (top first)."""
    import json
    bundle = ICON_BUNDLE
    assets = bundle / "Assets"
    assets.mkdir(parents=True, exist_ok=True)
    wing.save(assets / "wing.png")
    lines.save(assets / "lines.png")
    grid.save(assets / "grid.png")
    r, g, b = (c / 255 for c in BG_TOP_LEFT)
    doc = {
        "fill": {"automatic-gradient": f"extended-srgb:{r:.5f},{g:.5f},{b:.5f},1.00000"},
        "groups": [
            {"name": "Wing",
             "layers": [{"image-name": "wing.png", "name": "wing"}],
             "shadow": {"kind": "neutral", "opacity": 0.5},
             "translucency": {"enabled": True, "value": 0.2}},
            {"name": "Flow lines",
             "layers": [{"image-name": "lines.png", "name": "lines"}],
             "shadow": {"kind": "neutral", "opacity": 0.3},
             "translucency": {"enabled": False, "value": 0.5}},
            {"name": "Grid",
             "layers": [{"image-name": "grid.png", "name": "grid", "glass": False}],
             "shadow": {"kind": "none", "opacity": 0.5},
             "translucency": {"enabled": False, "value": 0.5}},
        ],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    (bundle / "icon.json").write_text(json.dumps(doc, indent=2))


def main():
    bg = background()
    ln = lines_layer()
    wg = wing_layer()
    write_icon_bundle(grid_layer(), ln, wg)
    bg.save(HERE / "layer-1-background.png")
    ln.save(HERE / "layer-2-lines.png")
    wg.save(HERE / "layer-3-wing.png")

    flat = bg.copy()
    flat.alpha_composite(ln)
    flat.alpha_composite(wg)
    flat.convert("RGB").save(HERE / "preview.png")

    # Previews rendered by Apple's own renderer (real shape, corners and Liquid Glass).
    import subprocess
    ictool = "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
    for appearance in ("Light", "Dark", "ClearLight", "TintedDark"):
        subprocess.run([ictool, str(ICON_BUNDLE), "--export-preview", "macOS", appearance,
                        "1024", "1024", "1", "-45", str(HERE / f"preview-{appearance.lower()}.png")],
                       check=True, capture_output=True)


if __name__ == "__main__":
    main()
