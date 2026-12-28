"""Tests für Rezepte aus Videos. Brauchen weder Netz noch LM Studio noch ein Video.

Aufruf im Projektordner: python -m unittest discover tests
"""
import sys
import tempfile
import unittest
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import videos as v  # noqa: E402


def zutat(menge, einheit, name):
    return {"zeile": f"{menge} {einheit} {name}", "gruppe": "", "menge": menge, "einheit": einheit, "name": name, "notiz": ""}


def rezept(*zutaten):
    return {"name": "Test", "beschreibung": "", "portionen": 2, "zutaten": list(zutaten), "schritte": [{"titel": "", "anweisung": "Kochen."}]}


class Links(unittest.TestCase):
    def test_geteilte_texte(self):
        for text, link in [
            ("https://www.instagram.com/reel/AbC123/?igsh=xyz==", "https://www.instagram.com/reel/AbC123/"),
            ("Schau mal: https://vm.tiktok.com/ZGabc/ Diese Seite teilen", "https://vm.tiktok.com/ZGabc/"),
            ("https://youtube.com/shorts/abc_-1?si=geheim", "https://youtube.com/shorts/abc_-1"),
            ("https://www.youtube.com/watch?v=abc&t=3s&si=x", "https://www.youtube.com/watch?v=abc"),
            ("Lecker!\nhttps://youtu.be/abc.", "https://youtu.be/abc"),
            ("https://example.org/x https://www.facebook.com/reel/12?fs=e", "https://www.facebook.com/reel/12"),
        ]:
            with self.subTest(text):
                self.assertEqual(v.link_finden(text), link)

    def test_andere_adressen(self):
        for text in ["", None, "kein Link", "https://example.org/reel/1", "https://instagram.com.boese.example/reel/1", "https://notyoutube.com/shorts/1",
                     "file:///etc/passwd", "http://192.168.1.5/youtube.com", "https://youtube.com@192.168.1.5/x", "https://www.instagram.com/",
                     "https://youtube.com:8080/shorts/1", "https://[kaputt/x"]:
            with self.subTest(text):
                self.assertIsNone(v.link_finden(text))


class Eingeblendet(unittest.TestCase):
    def lesen(self, *rahmen, gesprochen=""):
        with tempfile.TemporaryDirectory() as ordner:
            pfade = []
            for i in range(len(rahmen)):
                pfade.append(Path(ordner) / f"{i}.jpg")
                Image.new("RGB", (100, 200)).save(pfade[-1])
            folge = iter(rahmen)
            return v.eingeblendet(pfade, gesprochen, lambda _: [(0.1, 0.8 - 0.1 * k, 0.9, 0.85 - 0.1 * k, t) for k, t in enumerate(next(folge))]).splitlines()

    def test_wiederholungen_nur_einmal(self):
        self.assertEqual(self.lesen(["200 g Mehl"], ["200 g Mehl"], ["200 g Mehl", "3 Eier"]), ["200 g Mehl", "3 Eier"])

    def test_text_der_nach_und_nach_erscheint(self):
        self.assertEqual(self.lesen(["200 g"], ["200 g Me"], ["200 g Mehl"]), ["200 g Mehl"])

    def test_andere_zahl_ist_eine_andere_zeile(self):
        self.assertEqual(self.lesen(["200 g Mehl"], ["300 g Mehl"]), ["200 g Mehl", "300 g Mehl"])

    def test_untertitel_fallen_weg(self):
        self.assertEqual(self.lesen(["jetzt das Mehl"], ["1 TL Salz"], gesprochen="So, jetzt das Mehl dazu."), ["1 TL Salz"])


class Quelltext(unittest.TestCase):
    def test_leeres_fehlt_und_hinten_wird_gekuerzt(self):
        text = v.quelltext({"Beschreibung": "a" * 60, "Gesprochen": " ", "Eingeblendet": "b" * 60}, 100)
        self.assertNotIn("Gesprochen", text)
        self.assertEqual((text.count("a" * 60), text.count("b")), (1, 40 + "=== Beschreibung ===".count("b") + "=== Eingeblendet ===".count("b")))


class Zweifel(unittest.TestCase):
    QUELLE = "Dann kommen zweihundert, also 200 Gramm Mehl rein, zwei Eier und eine halbe Zwiebel. Dazu Olivenöl und ein Teelöffel Salz."

    def test_was_dasteht_ist_in_ordnung(self):
        self.assertEqual(v.zweifel(rezept(zutat("200", "g", "Mehl"), zutat("2", "", "Eier"), zutat("1/2", "", "Zwiebel"), zutat("", "", "Olivenöl"),
                                          zutat("1", "TL", "Salz")), self.QUELLE), [])

    def test_erfundene_menge(self):
        hinweise = v.zweifel(rezept(zutat("300", "g", "Mehl")), self.QUELLE)
        self.assertEqual(len(hinweise), 1)
        self.assertIn("300 g Mehl", hinweise[0])

    def test_menge_einer_weit_entfernten_zutat_zaehlt_nicht(self):
        self.assertEqual(len(v.zweifel(rezept(zutat("200", "ml", "Olivenöl")), self.QUELLE)), 1)

    def test_erfundene_zutat(self):
        hinweise = v.zweifel(rezept(zutat("200", "g", "Mehl"), zutat("1", "Prise", "Muskat")), self.QUELLE)
        self.assertEqual(len(hinweise), 1)
        self.assertIn("Muskat", hinweise[0])

    def test_ohne_mengen(self):
        self.assertEqual(v.zweifel(rezept(zutat("", "", "Mehl")), self.QUELLE), ["Im Video werden keine Mengen genannt"])


class Fehlertexte(unittest.TestCase):
    def test_verstaendlich(self):
        self.assertIn("Cookies", v.ladefehler("ERROR: [Instagram] abc: Requested content is not available, rate-limit reached or login required"))
        self.assertIn("Cookies", v.ladefehler("ERROR: [youtube] abc: Sign in to confirm you’re not a bot"))
        self.assertIn("privat", v.ladefehler("ERROR: [youtube] abc: Private video"))
        self.assertIn("Kaputt", v.ladefehler("WARNING: x\nERROR: [TikTok] 12: Kaputt"))


class Umgebung(unittest.TestCase):
    def test_geheimnisse_bleiben_in_der_app(self):
        from unittest import mock
        with mock.patch.dict("os.environ", {"APP_PASSWORT": "x", "TANDOOR_TOKEN": "y", "LM_API_TOKEN": "z"}):
            self.assertFalse({"APP_PASSWORT", "TANDOOR_TOKEN", "LM_API_TOKEN"} & set(v._umgebung()))


if __name__ == "__main__":
    unittest.main()
