#!/usr/bin/env python3
"""Writes the pear of AppIcon.icon, Apple's format for Liquid Glass icons. The colours are in
its icon.json, and iOS draws the glass itself.

Needs NumPy. Usage: Icon/make-icon.py
"""
import pathlib
import re

import numpy as np

FOLDER = pathlib.Path(__file__).parent
SIZE = 1024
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


def placed():
    """The outlines at their place on the icon."""
    lines = list(outlines())
    low, high = np.min([l.min(0) for l in lines], 0), np.max([l.max(0) for l in lines], 0)
    scale = SIZE * PEAR_HEIGHT / (high - low)[1]
    # A little higher, because the pear is heavy at the bottom.
    middle = np.array([SIZE / 2, SIZE * 0.49])
    return [(line - (low + high) / 2) * scale + middle for line in lines]


def layer():
    """The pear without the tiny kinks of its outline. Glass would show them."""
    path = ""
    for line in placed():
        # The same distance between all points, so that every part is smoothed equally.
        line = line[np.r_[True, np.hypot(*np.diff(line, axis=0).T) > 1e-6]]
        line = np.vstack([line, line[:1]])
        along = np.r_[0, np.cumsum(np.hypot(*np.diff(line, axis=0).T))]
        count = round(along[-1])
        even = np.stack([np.interp(np.arange(count) / count * along[-1], along, line[:, i]) for i in (0, 1)], 1)
        steps = np.arange(-36, 37)
        weights = np.exp(-((steps / 9) ** 2) / 2)
        smooth = sum(np.roll(even, step, 0) * weight for step, weight in zip(steps, weights / weights.sum()))
        # Curves through every sixth point, with the direction of its neighbours.
        points = smooth[::6]
        ahead = (np.roll(points, -1, 0) - np.roll(points, 1, 0)) / 6
        curves = np.hstack([points + ahead, np.roll(points - ahead, -1, 0), np.roll(points, -1, 0)])
        path += "M{:.2f} {:.2f}".format(*points[0])
        path += "".join("C{:.2f} {:.2f} {:.2f} {:.2f} {:.2f} {:.2f}".format(*curve) for curve in curves) + "Z"
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" viewBox="0 0 {SIZE} {SIZE}">\n'
        f'  <path fill="#fff" d="{path}"/>\n</svg>\n'
    )


if __name__ == "__main__":
    (FOLDER / "AppIcon.icon/Assets/pear.svg").write_text(layer())
