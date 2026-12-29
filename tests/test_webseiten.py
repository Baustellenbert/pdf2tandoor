"""Tests für Rezepte von Webseiten und für verlinkte Rezepte unter Videos, ohne Netz und LM Studio."""
import json
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import netz  # noqa: E402
import videos  # noqa: E402
import webseiten  # noqa: E402
import zutaten  # noqa: E402
from modell import KeinInternet, KeinRezept, RezeptFehler  # noqa: E402

REZEPT = {"@context": "https://schema.org", "@type": "Recipe", "name": "Himbeer-Dessert", "description": "Schnell gemacht.", "recipeYield": "4 Portionen",
          "prepTime": "PT20M", "cookTime": "PT15M", "totalTime": "PT35M", "recipeIngredient": ["200 g Kekse", "300 g  Himbeeren"],
          "recipeInstructions": [{"@type": "HowToStep", "text": "Kekse zerbröseln."}, {"@type": "HowToStep", "text": "Mit Himbeeren schichten."}],
          "image": "https://rezepte.example/bild.jpg"}


def seite(rezept):
    return f'<html><head><title>x</title><script type="application/ld+json">{json.dumps(rezept)}</script></head><body></body></html>'.encode()


class Lesen(unittest.TestCase):
    def lesen(self, inhalt):
        with mock.patch.object(netz, "fetch", return_value=inhalt):
            return webseiten.lesen("https://www.rezepte.example/himbeer-dessert")

    def test_angaben_der_seite(self):
        s = self.lesen(seite(REZEPT))
        self.assertEqual((s.name, s.bild), ("Himbeer-Dessert", "https://rezepte.example/bild.jpg"))
        self.assertEqual(s.angaben, {"portionen": 4, "portionen_einheit": "Portionen", "arbeitszeit_min": 20, "wartezeit_min": 15})
        self.assertEqual(zutaten.ingredient_lines(s.text), ["200 g Kekse", "300 g Himbeeren"])
        self.assertTrue(s.text.endswith("Zubereitung\nKekse zerbröseln.\nMit Himbeeren schichten."))

    def test_offene_endungen(self):
        s = self.lesen(seite({**REZEPT, "recipeIngredient": ["1 Zwiebel(n)", "2 Knoblauchzehe(n), gehackt", "300 g Lasagneplatte(n)"]}))
        self.assertEqual(zutaten.ingredient_lines(s.text), ["1 Zwiebel", "2 Knoblauchzehen, gehackt", "300 g Lasagneplatten"])

    def test_fehlende_angaben_bleiben_offen(self):
        s = self.lesen(seite({k: w for k, w in REZEPT.items() if k not in ("recipeYield", "prepTime", "cookTime", "totalTime", "image", "description")}))
        self.assertEqual((s.angaben, s.bild), ({}, None))

    def test_seite_ohne_rezept(self):
        for inhalt in (b"<html><body>Impressum</body></html>", b"", seite({**REZEPT, "recipeIngredient": []})):
            with self.subTest(inhalt[:20]), self.assertRaisesRegex(KeinRezept, "rezepte.example"):
                self.lesen(inhalt)

    def test_seite_weg(self):
        with mock.patch.object(netz, "fetch", side_effect=netz.QuelleFehler("404", 404)), self.assertRaisesRegex(RezeptFehler, "nicht laden"):
            webseiten.lesen("https://www.rezepte.example/x")

    def test_ohne_internet(self):
        ohne = netz.socket.gaierror(8, "nodename nor servname provided, or not known")
        with mock.patch.object(netz.socket, "getaddrinfo", side_effect=ohne), self.assertRaises(KeinInternet) as fehler:
            webseiten.lesen("https://www.rezepte.example/x")
        self.assertNotIn("nodename", str(fehler.exception))

    def test_nicht_ins_eigene_netz(self):
        with mock.patch.object(netz.socket, "getaddrinfo", return_value=[(0, 0, 0, "", ("192.168.1.5", 443))]), self.assertRaises(RezeptFehler):
            webseiten.lesen("https://harmlos.example/rezept")


class UnterVideos(unittest.TestCase):
    def suchen(self, titel, beschreibung):
        self.geladen = []

        def lesen(link, versuche):
            self.geladen.append(link)
            return webseiten.Seite(link, "Himbeer-Dessert", "")
        with mock.patch.object(webseiten, "lesen", lesen):
            return videos.verlinktes_rezept(titel, beschreibung)

    def test_passendes_rezept(self):
        s = self.suchen("Himbeer-Dessert im Glas", "Rezept: https://rezepte.example/himbeer-dessert\nShop: https://amzn.example/abc")
        self.assertEqual(s.link, "https://rezepte.example/himbeer-dessert")

    def test_anderes_gericht(self):
        self.assertIsNone(self.suchen("Schnelle Nudeln", "Mehr: https://rezepte.example/rezepte/neu"))
        self.assertEqual(len(self.geladen), 1)

    def test_werbung_wird_nicht_abgerufen(self):
        self.assertIsNone(self.suchen("Himbeer-Dessert", "https://amzn.example/abc https://www.instagram.com/rezepte"))
        self.assertEqual(self.geladen, [])


if __name__ == "__main__":
    unittest.main()
