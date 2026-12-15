"""Zeichnet das Symbol der Menüleiste: ein kleiner Geist, schwarz auf
durchsichtig (macOS färbt die Vorlage selbst). 36 px = 18 pt auf Retina."""
from pathlib import Path
from PIL import Image, ImageDraw

F = 16  # Überabtastung
b = Image.new("L", (36 * F, 36 * F), 0)
d = ImageDraw.Draw(b)
k = lambda *p: [v * F for v in p]
d.pieslice(k(6, 3, 30, 27), 180, 360, fill=255)
d.rectangle(k(6, 15, 30, 29), fill=255)
for x in (6, 14, 22):
    d.ellipse(k(x, 25, x + 8, 33), fill=255)
for x in (12, 20):
    d.ellipse(k(x, 12, x + 4.4, 18), fill=0)
maske = b.resize((36, 36), Image.LANCZOS)
aus = Image.new("RGBA", (36, 36), (0, 0, 0, 0))
aus.putalpha(maske)
aus.save(Path(__file__).parent.parent / "crates/ghost/icons/leiste.png")
