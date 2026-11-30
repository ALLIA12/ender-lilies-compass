"""Draws the mod's white icons (tinted in game) as PNGs. Standard library only.

    python tools/make_icons.py
"""
import math
import os
import struct
import zlib

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'Mods', 'EnderLiliesCompass', 'assets')
SS = 4  # supersampling for smooth edges


def png(path, size, shade):
    """shade(x, y) -> (rgb 0..1 brightness, alpha 0..1) in unit coords centred on 0."""
    rows = []
    for py in range(size):
        row = bytearray([0])
        for px in range(size):
            acc_a = acc_c = 0.0
            for sy in range(SS):
                for sx in range(SS):
                    x = ((px + (sx + 0.5) / SS) / size) * 2 - 1
                    y = ((py + (sy + 0.5) / SS) / size) * 2 - 1
                    c, a = shade(x, y)
                    acc_a += a
                    acc_c += c * a
            a = acc_a / (SS * SS)
            c = (acc_c / acc_a) if acc_a else 0
            v = int(round(c * 255))
            row += bytes([v, v, v, int(round(a * 255))])
        rows.append(bytes(row))
    raw = zlib.compress(b''.join(rows), 9)

    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)

    data = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 6, 0, 0, 0)) \
        + chunk(b'IDAT', raw) + chunk(b'IEND', b'')
    with open(path, 'wb') as f:
        f.write(data)


def dot(x, y):
    r = math.hypot(x, y)
    if r <= 0.62:
        return 1.0, 1.0       # white fill (tinted in game)
    if r <= 0.9:
        return 0.0, 1.0       # dark outline so dots read on any background
    return 0.0, 0.0


def ring(x, y):
    r = math.hypot(x, y)
    if 0.72 <= r <= 0.86:
        return 1.0, 1.0
    if 0.62 <= r <= 0.96:
        return 0.0, 0.9
    return 0.0, 0.0


def arrow(x, y):
    """Arrow pointing right: shaft + head, with a dark outline."""
    def inside(x, y, grow):
        shaft = -0.85 - grow <= x <= 0.15 and abs(y) <= 0.16 + grow
        head = x >= -0.05 - grow and x <= 0.9 + grow and abs(y) <= (0.9 + grow - x) * 0.62 + grow * 0.5
        return shaft or head
    if inside(x, y, 0):
        return 1.0, 1.0
    if inside(x, y, 0.1):
        return 0.0, 1.0
    return 0.0, 0.0


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    for name, size, fn in (('dot', 32, dot), ('ring', 64, ring), ('arrow', 64, arrow)):
        png(os.path.join(OUT, name + '.png'), size, fn)
        print('wrote', name + '.png')
