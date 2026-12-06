"""Colour map -> 1 bit (True = black), ported from probes/bw-preview/preview.py.

Every method takes an RGB image and the global pixel origin of its top-left corner (patterns are aligned to
global pixels so neighbouring tiles join) and returns a bool array.
"""
import numpy as np
from PIL import Image, ImageFilter
from scipy import ndimage


def luminance(rgb):
    a = np.asarray(rgb, dtype=np.float32) / 255
    return a[..., 0] * 0.299 + a[..., 1] * 0.587 + a[..., 2] * 0.114


def m_lines(rgb, origin):
    """Adaptive threshold: black where darker than the 11x11 neighbourhood. Keeps casings, contours, text."""
    L = luminance(rgb)
    mean = np.asarray(Image.fromarray((L * 255).astype(np.uint8)).filter(ImageFilter.BoxBlur(5)),
                      np.float32) / 255
    return (L < mean - 0.07) | (L < 0.32)


def _grid(rgb, origin):
    w, h = rgb.size
    return np.meshgrid(np.arange(w) + origin[0], np.arange(h) + origin[1])


def m_carto(rgb, origin):
    """`lines` + sparse dots on green fills (forest) and a hatch on blue fills (water)."""
    lines = m_lines(rgb, origin)
    hsv = np.asarray(rgb.convert("HSV"), np.float32) / 255
    hue, sat, val = hsv[..., 0], hsv[..., 1], hsv[..., 2]
    gx, gy = _grid(rgb, origin)
    green = (hue > 0.17) & (hue < 0.46) & (sat > 0.10) & (val > 0.4)
    blue = (hue >= 0.46) & (hue < 0.72) & (sat > 0.12) & (val > 0.4)
    dots = ((gx % 4 == 0) & (gy % 8 == 0)) | ((gx % 4 == 2) & (gy % 8 == 4))
    return lines | (green & dots) | (blue & (gy % 3 == 0))


METHODS = {"lines": m_lines, "carto": m_carto}
