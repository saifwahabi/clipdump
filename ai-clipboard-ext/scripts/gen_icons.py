#!/usr/bin/env python3
import math
import os
import struct
import zlib

OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "src", "icons")
SIZES = (16, 32, 48, 128)


def png_chunk(chunk_type, data):
    return (
        struct.pack(">I", len(data))
        + chunk_type
        + data
        + struct.pack(">I", zlib.crc32(chunk_type + data) & 0xFFFFFFFF)
    )


def write_png(path, width, height, rgba_bytes):
    raw_rows = bytearray()
    stride = width * 4
    for y in range(height):
        raw_rows.append(0)
        raw_rows.extend(rgba_bytes[y * stride : (y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw_rows), 9)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(png_chunk(b"IHDR", ihdr))
        f.write(png_chunk(b"IDAT", idat))
        f.write(png_chunk(b"IEND", b""))


def sd_round_rect(px, py, cx, cy, hw, hh, r):
    dx = abs(px - cx) - (hw - r)
    dy = abs(py - cy) - (hh - r)
    ox = max(dx, 0.0)
    oy = max(dy, 0.0)
    return math.hypot(ox, oy) + min(max(dx, dy), 0.0) - r

def sd_squircle(px, py, cx, cy, radius, power=4.6):
    ax = abs(px - cx) / radius
    ay = abs(py - cy) / radius
    return ((ax ** power + ay ** power) ** (1.0 / power) - 1.0) * radius

def clamp01(v):
    return 0.0 if v < 0.0 else (1.0 if v > 1.0 else v)

def blend(dst, src):
    sa = src[3]
    if sa <= 0.0:
        return dst
    da = dst[3]
    out_a = sa + da * (1.0 - sa)
    if out_a <= 1e-6:
        return (0.0, 0.0, 0.0, 0.0)
    r = (src[0] * sa + dst[0] * da * (1.0 - sa)) / out_a
    g = (src[1] * sa + dst[1] * da * (1.0 - sa)) / out_a
    b = (src[2] * sa + dst[2] * da * (1.0 - sa)) / out_a
    return (r, g, b, out_a)

def sample_pixel(u, v):
    # macOS AppKit continuous squircle icon shape
    bg_d = sd_squircle(u, v, 0.5, 0.5, 0.44, 4.6)
    if bg_d > 0.02:
        return (0.0, 0.0, 0.0, 0.0)

    # Apple systemBlue gradient (top bright -> bottom deep)
    t = clamp01(v * 0.9 + u * 0.1)
    r = 0.15 * (1.0 - t) + 0.00 * t
    g = 0.58 * (1.0 - t) + 0.42 * t
    b = 1.00 * (1.0 - t) + 0.90 * t

    bg_alpha = clamp01(0.5 - bg_d * 42.0)
    col = (r, g, b, bg_alpha)

    # Crisp Apple squircle inner rim highlight
    if -0.024 < bg_d < 0.0:
        rim_t = clamp01(1.0 - v * 1.1)
        col = blend(col, (1.0, 1.0, 1.0, (0.14 + 0.24 * rim_t) * bg_alpha))

    # Subtle drop shadow under clipboard card
    sh_d = sd_round_rect(u, v, 0.49, 0.555, 0.20, 0.24, 0.055)
    if sh_d < 0.03:
        sha = clamp01(0.5 - sh_d * 25.0) * 0.22
        col = blend(col, (0.0, 0.08, 0.24, sha))

    # Crisp white clipboard card
    card_d = sd_round_rect(u, v, 0.49, 0.535, 0.20, 0.24, 0.055)
    if card_d < 0.02:
        ca = clamp01(0.5 - card_d * 46.0)
        col = blend(col, (0.98, 0.985, 1.0, ca))

    # Metallic silver/slate clipboard clip bar
    clip_d = sd_round_rect(u, v, 0.49, 0.295, 0.095, 0.042, 0.022)
    if clip_d < 0.02:
        cla = clamp01(0.5 - clip_d * 46.0)
        col = blend(col, (0.18, 0.24, 0.34, cla))

    # Clean SF-style lines on clipboard
    for ly, lhw, lcx in ((0.46, 0.11, 0.49), (0.55, 0.11, 0.49), (0.64, 0.075, 0.455)):
        ld = sd_round_rect(u, v, lcx, ly, lhw, 0.02, 0.01)
        if ld < 0.02:
            la = clamp01(0.5 - ld * 52.0)
            col = blend(col, (0.0, 0.48, 1.0, la * 0.78))

    # Apple systemGreen status indicator dot
    dist_dot = math.hypot(u - 0.70, v - 0.70)
    if dist_dot < 0.135:
        ring_a = clamp01((0.13 - dist_dot) * 52.0)
        col = blend(col, (0.98, 0.985, 1.0, ring_a))
    if dist_dot < 0.098:
        dot_a = clamp01((0.093 - dist_dot) * 52.0)
        col = blend(col, (0.20, 0.78, 0.35, dot_a))

    return col


def render_icon(size):
    sub = 4
    buf = bytearray(size * size * 4)
    for y in range(size):
        for x in range(size):
            ar = ag = ab = aa = 0.0
            for sy in range(sub):
                for sx in range(sub):
                    u = (x + (sx + 0.5) / sub) / size
                    v = (y + (sy + 0.5) / sub) / size
                    r, g, b, a = sample_pixel(u, v)
                    ar += r * a
                    ag += g * a
                    ab += b * a
                    aa += a
            n = sub * sub
            aa /= n
            if aa > 1e-6:
                r = clamp01((ar / n) / aa)
                g = clamp01((ag / n) / aa)
                b = clamp01((ab / n) / aa)
            else:
                r = g = b = 0.0
            idx = (y * size + x) * 4
            buf[idx] = int(round(r * 255))
            buf[idx + 1] = int(round(g * 255))
            buf[idx + 2] = int(round(b * 255))
            buf[idx + 3] = int(round(clamp01(aa) * 255))
    return bytes(buf)


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    for size in SIZES:
        out_path = os.path.join(OUT_DIR, f"icon-{size}.png")
        write_png(out_path, size, size, render_icon(size))
    print(f"Generated icons in {OUT_DIR}")


if __name__ == "__main__":
    main()
