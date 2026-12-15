#!/usr/bin/env python3
"""Zeichnet das Ghost-Icon: dunkler Grund, türkiser Schein, der Pfeil aus dem
quiver-browser-Zeiger (schwarzer Körper, weißer Rand). Ergibt
assets/icon-dunkel-innen.png (randloses Quadrat, macOS maskiert selbst)."""
import os
from PIL import Image, ImageDraw, ImageFilter

W = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
S = 1024

PFEIL = [(4, 3), (4, 18.5), (7.3, 16.9), (9.4, 19.9), (9.9, 20.4), (10.4, 20.7),
         (10.9, 20.8), (11.4, 20.7), (11.9, 20.4), (11.75, 19), (11.5, 15), (15, 13.95)]

def farbe(c, a=255):
    return (c[0], c[1], c[2], a)

img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(img)
# Verlauf von #0B1020 nach #1A2242
for y in range(S):
    t = y / (S - 1)
    r = int(0x0B + (0x1A - 0x0B) * t)
    g = int(0x10 + (0x22 - 0x10) * t)
    b = int(0x20 + (0x42 - 0x20) * t)
    d.line([(0, y), (S, y)], fill=(r, g, b, 255))

# Türkiser Schein hinter dem Pfeil
schein = Image.new("RGBA", (S, S), (0, 0, 0, 0))
sd = ImageDraw.Draw(schein)
skal = 32.0
ox, oy = 208.0, 131.0
pts = [(ox + x * skal, oy + y * skal) for x, y in PFEIL]
sd.ellipse([300, 240, 724, 784], fill=(46, 230, 200, 110))
schein = schein.filter(ImageFilter.GaussianBlur(70))
img.alpha_composite(schein)

# Pfeil: weißer Rand (Strich), schwarzer Körper
d = ImageDraw.Draw(img)
d.line(pts + [pts[0]], fill=(255, 255, 255, 255), width=30, joint="curve")
d.polygon(pts, fill=(5, 7, 10, 255))

img.save(os.path.join(W, "assets/icon-dunkel-innen.png"))
print("Icon gezeichnet.")
