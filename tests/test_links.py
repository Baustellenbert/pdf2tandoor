"""Tests für das Finden von Links in geteilten Texten."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import links  # noqa: E402


class Links(unittest.TestCase):
    def test_geteilte_texte(self):
        for text, link in [
            ("https://www.instagram.com/reel/AbC123/?igsh=xyz==", "https://www.instagram.com/reel/AbC123/"),
            ("Schau mal: https://vm.tiktok.com/ZGabc/ Diese Seite teilen", "https://vm.tiktok.com/ZGabc/"),
            ("https://youtube.com/shorts/abc_-1?si=geheim", "https://youtube.com/shorts/abc_-1"),
            ("https://www.youtube.com/watch?v=abc&t=3s&si=x", "https://www.youtube.com/watch?v=abc"),
            ("Lecker!\nhttps://youtu.be/abc.", "https://youtu.be/abc"),
            ("https://www.chefkoch.de/rezepte/1/Suppe.html?utm_source=x&seite=2#kommentare", "https://www.chefkoch.de/rezepte/1/Suppe.html?seite=2"),
            ("https://example.org/x https://www.facebook.com/reel/12?fs=e", "https://www.facebook.com/reel/12"),
        ]:
            with self.subTest(text):
                self.assertEqual(links.finden(text), link)

    def test_andere_adressen(self):
        for text in ["", None, "kein Link", "file:///etc/passwd", "http://192.168.1.5/youtube.com", "https://youtube.com@192.168.1.5/x", "https://www.instagram.com/",
                     "http://rezepte.fritz.box/x", "http://localhost/x", "https://youtube.com:8080/shorts/1", "https://[kaputt/x"]:
            with self.subTest(text):
                self.assertIsNone(links.finden(text))

    def test_plattform(self):
        for link, name in [("https://m.youtube.com/shorts/1", "YouTube"), ("https://notyoutube.com/shorts/1", None), ("https://instagram.com.boese.example/reel/1", None)]:
            with self.subTest(link):
                self.assertEqual(links.plattform(link), name)

    def test_quelle(self):
        self.assertEqual(links.quelle("https://youtu.be/abc"), "Video von YouTube")
        self.assertEqual(links.quelle("https://www.chefkoch.de/rezepte/1"), "Rezept von chefkoch.de")


if __name__ == "__main__":
    unittest.main()
