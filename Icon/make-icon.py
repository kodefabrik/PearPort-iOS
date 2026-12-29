#!/usr/bin/env python3
"""Draws AppIcon.png: the pear of the desktop version as a piece of glass.

Apple's own format for such icons can only be built on a Mac, so the glass is drawn here.
Needs NumPy and Pillow. Usage: Icon/make-icon.py
"""
import pathlib
import re

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

FOLDER = pathlib.Path(__file__).parent
# In an asset catalog, because Xcode expects it there.
APP_ICON = FOLDER / "Assets.xcassets/AppIcon.appiconset/AppIcon.png"
SIZE = 1024
# Drawn larger, for smooth edges.
CANVAS = SIZE * 2
PEAR_HEIGHT = 0.75


def outlines():
    """The lines of the SVG, which only has curves with absolute coordinates."""
    path = re.search(r' d="([^"]+)"', (FOLDER / "pear.svg").read_text()).group(1)
    for part in re.findall(r"M([^MZ]+)", path):
        start, curves = part.split("C")
        points = np.array(re.findall(r"-?[\d.]+", start + curves), dtype=float).reshape(-1, 2)
        line = [points[0]]
        for a, b, end in points[1:].reshape(-1, 3, 2):
            t = np.linspace(0, 1, 17)[1:, None]
            line.extend((1 - t) ** 3 * line[-1] + 3 * (1 - t) ** 2 * t * a + 3 * (1 - t) * t**2 * b + t**3 * end)
        yield np.array(line)


def pear():
    """The shape, from 0 outside to 1 inside."""
    lines = list(outlines())
    low, high = np.min([l.min(0) for l in lines], 0), np.max([l.max(0) for l in lines], 0)
    # Four times as large again, because Pillow draws hard edges.
    scale = CANVAS * 4 * PEAR_HEIGHT / (high - low)[1]
    # A little higher, because the pear is heavy at the bottom.
    middle = np.array([CANVAS * 2, CANVAS * (2 - 0.04)])
    canvas = Image.new("L", (CANVAS * 4, CANVAS * 4))
    for line in lines:
        ImageDraw.Draw(canvas).polygon([tuple(p) for p in (line - (low + high) / 2) * scale + middle], fill=255)
    shape = np.asarray(canvas.resize((CANVAS, CANVAS), Image.BOX), dtype=np.float32) / 255
    # Glass has no sharp corners, and the outline has a few tiny kinks.
    return np.clip((blur(shape, 0.004) - 0.5) * 8 + 0.5, 0, 1)


def blur(values, radius):
    """`radius` is a share of the icon's size."""
    low, high = float(values.min()), float(values.max())
    if high <= low:
        return values
    image = Image.fromarray(((values - low) / (high - low) * 255).astype(np.uint8))
    image = image.filter(ImageFilter.GaussianBlur(radius * CANVAS))
    return np.asarray(image, dtype=np.float32) / 255 * (high - low) + low


def shifted(values, right, down):
    return np.roll(values, (round(down * CANVAS), round(right * CANVAS)), axis=(0, 1))


def mix(picture, color, amount):
    amount = np.clip(amount, 0, 1)[..., None]
    return picture * (1 - amount) + np.asarray(color, dtype=np.float32) / 255 * amount


def background():
    """The greens of a pear, lighter at the top like Apple's icons."""
    down, right = np.mgrid[0:CANVAS, 0:CANVAS].astype(np.float32) / CANVAS
    along = down * 0.92 + right * 0.08
    colors = np.array([(190, 236, 84), (104, 206, 72), (34, 160, 78)], dtype=np.float32) / 255
    return np.stack([np.interp(along, [0, 0.45, 1], colors[:, i]) for i in range(3)], axis=-1), down


def main():
    shape = pear()
    plain, down = background()

    # The shadow has the colour of the light that falls through the glass.
    picture = mix(plain, (0, 92, 48), blur(shifted(shape, 0, 0.02), 0.022) * 0.42)
    picture = mix(picture, (0, 80, 44), blur(shifted(shape, 0, 0.004), 0.004) * 0.22)

    # Frosted glass: white at the top, and the green shows through more towards the bottom.
    glass = mix(plain, (255, 255, 255), np.interp(down, [0.1, 0.45, 0.85], [0.98, 0.92, 0.66]))
    # It is thicker at the edge, where it bends the light.
    edge = np.clip(1 - blur(shape, 0.012), 0, 1) * 2
    glass = mix(glass, (120, 210, 100), np.clip(edge, 0, 1) ** 1.5 * 0.3)
    # Light from the top left leaves a bright rim there, and a weaker one across from it.
    near = np.clip(shape - shifted(shape, 0.003, 0.004), 0, 1)
    far = np.clip(shape - shifted(shape, -0.0025, -0.0035), 0, 1)
    glass = mix(glass, (255, 255, 255), blur(near, 0.0008))
    glass = mix(glass, (255, 255, 255), blur(far, 0.0008) * 0.8)
    # A soft reflection inside.
    inside = np.clip(shape - blur(shifted(shape, 0.018, 0.028), 0.016), 0, 1)
    glass = mix(glass, (255, 255, 255), inside * 0.55)

    picture = picture * (1 - shape[..., None]) + glass * shape[..., None]
    icon = Image.fromarray((np.clip(picture, 0, 1) * 255).round().astype(np.uint8))
    # Without transparency, which iOS would fill with black. It rounds the corners itself.
    icon.resize((SIZE, SIZE), Image.LANCZOS).save(APP_ICON, optimize=True)


if __name__ == "__main__":
    main()
