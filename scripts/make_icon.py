#!/usr/bin/env python3
"""MG Müzik uygulama ikonunu (1024x1024 PNG) harici kütüphane kullanmadan üretir.

Tasarım: canlı mor-pembe gradyan, plak (vinil) dokusu, parlak beyaz çift nota,
yumuşak gölge ve üst yansıma.
"""
import math
import os
import struct
import zlib

SIZE = 1024
OUT = os.path.join("MGMuzik", "Assets.xcassets", "AppIcon.appiconset", "icon.png")

STOPS = [
    (0.00, (62, 36, 214)),
    (0.50, (150, 52, 205)),
    (1.00, (255, 88, 138)),
]
CX, CY = 512.0, 520.0
DISC_R = 440.0


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else hi if v > hi else v


def mix(a, b, t):
    return a + (b - a) * t


def gradient(t):
    for i in range(len(STOPS) - 1):
        t0, c0 = STOPS[i]
        t1, c1 = STOPS[i + 1]
        if t <= t1:
            k = clamp((t - t0) / (t1 - t0))
            return tuple(mix(c0[j], c1[j], k) for j in range(3))
    return STOPS[-1][1]


# --- Nota geometrisi (çift sekizlik) ---
H1 = (352.0, 712.0)
H2 = (668.0, 632.0)
RX, RY, ANG = 128.0, 94.0, -0.38
CA, SA = math.cos(ANG), math.sin(ANG)
STEM_W = 36.0
S1X = H1[0] + RX - 30
S2X = H2[0] + RX - 30
TOP1, TOP2 = 330.0, 250.0
BEAM_T = 84.0


def head(x, y, h, soft):
    dx, dy = x - h[0], y - h[1]
    u = (dx * CA + dy * SA) / RX
    v = (-dx * SA + dy * CA) / RY
    d = math.sqrt(u * u + v * v)
    return clamp((1.0 - d) * min(RX, RY) / soft + 0.5)


def box(x, y, x0, y0, x1, y1, soft):
    return clamp(min(x - x0, x1 - x, y - y0, y1 - y) / soft + 0.5)


def note(x, y, soft=1.5):
    c = max(head(x, y, H1, soft), head(x, y, H2, soft))
    if c >= 1.0:
        return 1.0
    c = max(c, box(x, y, S1X, TOP1, S1X + STEM_W, H1[1], soft))
    c = max(c, box(x, y, S2X, TOP2, S2X + STEM_W, H2[1], soft))
    xa, xb = S1X, S2X + STEM_W
    if xa <= x <= xb:
        t = (x - xa) / (xb - xa)
        top = TOP1 + (TOP2 - TOP1) * t
        d = min(y - top, top + BEAM_T - y)
        c = max(c, clamp(d / soft + 0.5))
    return c


def render_pixel(x, y):
    # 1) Zemin gradyanı
    t = (x + y) / (2.0 * SIZE)
    r, g, b = gradient(t)

    # 2) Sol üstte yumuşak ışık
    dist = math.hypot(x - 260, y - 190)
    glow = clamp(1.0 - dist / 760.0) ** 2 * 0.30
    r, g, b = mix(r, 255, glow), mix(g, 255, glow), mix(b, 255, glow)

    # 3) Plak: koyu disk, oluklar, parlama, kenar
    rr = math.hypot(x - CX, y - CY)
    if rr < DISC_R + 3:
        inside = clamp((DISC_R - rr) + 0.5)
        shade = 0.30 * inside
        r, g, b = mix(r, 12, shade), mix(g, 6, shade), mix(b, 28, shade)
        if 120 < rr < DISC_R - 14:
            dd = abs(((rr - 120) % 22.0) - 11.0)
            line = clamp(1.6 - dd) * 0.085
            r, g, b = mix(r, 255, line), mix(g, 255, line), mix(b, 255, line)
            ang = math.atan2(y - CY, x - CX)
            sheen = max(0.0, math.cos(2.0 * (ang - 0.75))) ** 8 * 0.10
            r, g, b = mix(r, 255, sheen), mix(g, 255, sheen), mix(b, 255, sheen)
        rim = clamp(2.5 - abs(rr - DISC_R)) * 0.35
        r, g, b = mix(r, 255, rim), mix(g, 255, rim), mix(b, 255, rim)

    # 4) Nota gölgesi
    if 130 < x < 900 and 180 < y < 930:
        sh = note(x - 10, y - 30, soft=46.0) * 0.50
        if sh > 0:
            r, g, b = mix(r, 10, sh), mix(g, 0, sh), mix(b, 30, sh)

    # 5) Nota (hafif pembe-beyaz geçişli)
    if 200 < x < 900 and 220 < y < 860:
        c = note(x, y)
        if c > 0:
            k = clamp((y - 250) / 560.0)
            nr, ng, nb = 255, mix(255, 222, k), mix(255, 240, k)
            r, g, b = mix(r, nr, c), mix(g, ng, c), mix(b, nb, c)

    # 6) Üst cam yansıması
    if y < 560:
        gl = clamp(1.0 - y / 560.0) * 0.13
        r, g, b = mix(r, 255, gl), mix(g, 255, gl), mix(b, 255, gl)

    return int(clamp(r, 0, 255)), int(clamp(g, 0, 255)), int(clamp(b, 0, 255))


def main():
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)
        for x in range(SIZE):
            rows.extend(render_pixel(x + 0.5, y + 0.5))

    def chunk(tag, data):
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(rows), 9))
    png += chunk(b"IEND", b"")

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "wb") as f:
        f.write(png)
    print("İkon yazıldı:", OUT)


if __name__ == "__main__":
    main()
