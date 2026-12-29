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
        for meldung, art, text in (
                ("ERROR: [Instagram] abc: Requested content is not available, rate-limit reached or login required", "anmeldung", "deine Anmeldung"),
                ("ERROR: [youtube] abc: Sign in to confirm you’re not a bot", "anmeldung", "angemeldet"),
                ("ERROR: [Instagram] abc: Unable to download webpage: Failed to perform, curl: (6) Could not resolve host: www.instagram.com "
                 "(caused by TransportError('Failed to perform, curl: (6) Could not resolve host'))", "netz", "im Internet"),
                ("ERROR: [youtube] abc: Unable to download API page: HTTP Error 404: Not Found (caused by <HTTPError 404: Not Found>)", None, "gelöscht"),
                ("ERROR: [youtube] abc: Private video", None, "privat"),
                ("WARNING: x\nERROR: [TikTok] 12: Kaputt", None, "Kaputt")):
            with self.subTest(meldung):
                fehler = v.ladefehler(meldung)
                self.assertEqual(fehler.art, art)
                self.assertIn(text, str(fehler))


class Umgebung(unittest.TestCase):
    def test_geheimnisse_bleiben_in_der_app(self):
        from unittest import mock
        with mock.patch.dict("os.environ", {"APP_PASSWORT": "x", "TANDOOR_TOKEN": "y", "LM_API_TOKEN": "z"}):
            self.assertFalse({"APP_PASSWORT", "TANDOOR_TOKEN", "LM_API_TOKEN"} & set(v._umgebung()))


if __name__ == "__main__":
    unittest.main()
