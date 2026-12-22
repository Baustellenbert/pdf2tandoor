"""Tests für die Fotosuche auf einer Seite, ohne LM Studio: python -m unittest discover tests"""
import sys
import unittest
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import bilder as b  # noqa: E402

FOTO = (100, 400, 400, 700)     # Lage des Fotos auf der Testseite


def seite(papier=(250, 248, 244), licht=(1, 1, 1), foto=True):
    page = Image.new("RGB", (600, 800), papier)
    draw = ImageDraw.Draw(page)
    for y in range(40, 300, 20):        # Textzeilen
        for x in range(60, 520, 14):
            draw.rectangle([x, y, x + 5, y + 3], fill=(60, 60, 60))
    if foto:
        draw.rectangle(FOTO, fill=(200, 60, 80))
        for i in range(0, 300, 12):
            draw.line([100 + i, 400, 400 - i // 2, 700], fill=(120, 30 + i // 3, 40), width=3)
    return Image.merge("RGB", [c.point(lambda v, k=k: round(v * k)) for c, k in zip(page.split(), licht)])


class FotoAufDerSeite(unittest.TestCase):
    def check(self, page):
        regions = b.photo_regions(page)
        self.assertEqual(len(regions), 1, regions)
        for got, want in zip(regions[0], (FOTO[0] / 600, FOTO[1] / 800, FOTO[2] / 600, FOTO[3] / 800)):
            self.assertAlmostEqual(got, want, delta=0.03)

    def test_licht(self):
        for name, licht in (("weiß", (1, 1, 1)), ("dunkel", (.45, .45, .45)), ("Lampe", (1, .86, .58)), ("kalt", (.75, .88, 1))):
            with self.subTest(name):
                self.check(seite(licht=licht))

    def test_ohne_foto(self):
        self.assertEqual(b.photo_regions(seite(foto=False, licht=(1, .86, .58))), [])

    def test_ganze_seite_ist_kein_foto(self):
        page = Image.effect_noise((600, 800), 90).convert("RGB")
        self.assertEqual(b.photo_candidates(page, None), [])

    def test_gezeigte_stelle_und_flaeche_zusammen(self):
        erste = b.photo_candidates(seite(), (0.1, 0.4, 0.6, 0.8))[0]
        self.assertLess(erste[0], 0.11)
        self.assertGreater(erste[2], FOTO[2] / 600)
        self.assertGreater(erste[3], FOTO[3] / 800)


if __name__ == "__main__":
    unittest.main()
