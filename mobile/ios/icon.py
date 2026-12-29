#!/usr/bin/env python3
"""Draws the app icon, a blood-red drop on near-black, into App/Assets.xcassets.
    python3 mobile/ios/icon.py
The App Store takes a single 1024x1024 image without transparency."""
import json
import math
import struct
import zlib
from pathlib import Path

SIZE, SAMPLES = 1024, 4
BACK, DROP = (0x11, 0x11, 0x11), (0xff, 0x59, 0x65)
# The drop: a circle, and the two lines that touch it from the tip.
CX, TIP, CY, R = 512, 160, 610, 244
D = CY - TIP
TOUCH_Y, TOUCH_W = CY - R * R / D, R * math.sqrt(D * D - R * R) / D


def half_width(y):
    if TIP <= y < TOUCH_Y:
        return TOUCH_W * (y - TIP) / (TOUCH_Y - TIP)
    if TOUCH_Y <= y <= CY + R:
        return math.sqrt(R * R - (y - CY) ** 2)
    return 0


def row(y):
    covered = [0.0] * SIZE
    for s in range(SAMPLES):
        w = half_width(y + (s + 0.5) / SAMPLES)
        left, right = CX - w, CX + w
        for x in range(int(left), math.ceil(right)):
            covered[x] += max(0, min(x + 1, right) - max(x, left)) / SAMPLES
    return bytes(round(b + (f - b) * c) for c in covered for b, f in zip(BACK, DROP))


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


assets = Path(__file__).resolve().parent / "App" / "Assets.xcassets"
info = {"author": "xcode", "version": 1}
image = {"filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}
pixels = b"".join(b"\0" + row(y) for y in range(SIZE))
write(assets / "AppIcon.appiconset" / "icon.png",
      b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
      + chunk(b"IDAT", zlib.compress(pixels, 9)) + chunk(b"IEND", b""))
write(assets / "Contents.json", (json.dumps({"info": info}, indent=2) + "\n").encode())
write(assets / "AppIcon.appiconset" / "Contents.json",
      (json.dumps({"images": [image], "info": info}, indent=2) + "\n").encode())
