"""Tests für Reste der Texterkennung und für Angaben, die kaum stimmen können. Alle Rezepte sind erfunden."""
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import auswertung  # noqa: E402
import plausibel  # noqa: E402
import vorlagen  # noqa: E402
import zutaten  # noqa: E402


def item(zeile, menge="", einheit="", name="", gruppe=""):
    return {"zeile": zeile, "gruppe": gruppe, "menge": menge, "einheit": einheit, "name": name or zeile, "notiz": ""}


def recipe(items, *schritte, name="Probekuchen", beschreibung=""):
    return {"name": name, "beschreibung": beschreibung, "seiten": [1], "portionen": 4, "portionen_einheit": "", "arbeitszeit_min": 0, "wartezeit_min": 0,
            "zutaten": items, "schritte": [{"titel": "", "anweisung": s} for s in schritte]}


class Saeubern(unittest.TestCase):
    def test_trennstriche(self):
        quelle = "100 g Puder-\nzucker\nbei mittle- | 23\nVanille-\nund Orangenaroma, al-dente"
        for alt, neu in (("Puder-zucker", "Puderzucker"), ("Puder- zucker", "Puderzucker"), ("bei mittle-rer Hitze", "bei mittlerer Hitze"),
                         ("Vanille- und Orangenaroma", "Vanille- und Orangenaroma"), ("al-dente", "al-dente"), ("Butter-Vanille", "Butter-Vanille")):
            self.assertEqual(plausibel.ohne_trennstriche(alt, quelle), neu)

    def test_spaltenstrich_und_kyrillisch(self):
        raw = recipe([item("1 Ei", "1", "", "Ei")], "In die Schüssel geben. | Dann rühren.")
        plausibel.saeubern(raw, "")
        self.assertEqual(raw["schritte"][0]["anweisung"], "In die Schüssel geben. Dann rühren.")
        with mock.patch.object(vorlagen.sys, "platform", "linux"), mock.patch.object(vorlagen, "recognize_rapid", return_value=[(0, 0, 1, 1, "Nach 10 тіп das Меhl")]):
            self.assertEqual(vorlagen.recognize(None)[0][4], "Nach 10 min das Mehl")

    def test_menge_und_einheit_am_falschen_platz(self):
        for zutat, wanted in ((item("3 Eigelb", "", "", "3 Eigelb"), ("3", "", "Eigelb")), (item("250 g Mehl", "", "", "250 g Mehl"), ("250", "g", "Mehl")),
                              (item("½ Apfel", "½", "Apfel", "Apfel"), ("½", "", "Apfel")),
                              (item("1 TL 5 Gewürze", "1", "TL", "5 Gewürze"), ("1", "TL", "5 Gewürze"))):
            raw = recipe([zutat])
            zutaten.clean(raw)
            plausibel.saeubern(raw, "")
            self.assertEqual(tuple(raw["zutaten"][0][k] for k in ("menge", "einheit", "name")), wanted)

    def test_zwischenueberschriften(self):
        raw = recipe([item("Mehl"), item("Gewürze (z.B.)"), item("Zimt"), item("Nelken"), item("Für den Guss"), item("Kakao"), item("Sahne", gruppe="Belag"), item("Nüsse")])
        plausibel.saeubern(raw, "")
        self.assertEqual([(i["gruppe"], i["name"]) for i in raw["zutaten"]],
                         [("", "Mehl"), ("Gewürze", "Zimt"), ("Gewürze", "Nelken"), ("Für den Guss", "Kakao"), ("Belag", "Sahne"), ("", "Nüsse")])
        # Eine Zutat bleibt eine, auch wenn sie ähnlich anfängt oder nichts mehr folgt
        for namen in (["Zum Bestreuen Puderzucker", "Mehl"], ["Mehl", "Zum Garnieren"]):
            raw = recipe([item(n) for n in namen])
            plausibel.saeubern(raw, "")
            self.assertEqual([i["name"] for i in raw["zutaten"]], namen)

    def test_beschreibung(self):
        raw = recipe([], "Den Topf nie ganz füllen.", beschreibung="Den Topf nie\nganz füllen.")
        plausibel.saeubern(raw, "")
        self.assertEqual(raw["beschreibung"], "")
        lang = "Das ist ein Satz mit etwas mehr Inhalt. " * 20
        fertig = auswertung.to_tandoor(recipe([item("Mehl")], "Rühren.", beschreibung=lang))
        self.assertLessEqual(len(fertig["description"]), 512)
        self.assertTrue(fertig["description"].endswith("Inhalt."))
        self.assertEqual(f"{fertig['description']} {fertig['steps'][-1]['instruction']}", lang.strip())
        self.assertEqual(plausibel.beschreibung_teilen("x" * 600), ("x" * 512, "x" * 88))


class Zweifel(unittest.TestCase):
    def mengen(self, *items, foto=True):
        return [h.split("(")[1].rstrip(")") for h in plausibel.zweifel(recipe(list(items), "Rühren."), foto)]

    def test_mengen(self):
        self.assertEqual(self.mengen(item("12 l Milch", "12", "l", "Milch"), item("30 a Zucker", "30", "a", "Zucker"), item("2 Pise Zimt", "2", "Pise", "Zimt"),
                                     item("1/8 Traubensaft", "1/8", "", "Traubensaft"), item("405 g Zucker", "405", "g", "Zucker"), item("8 kg Mehl", "8", "kg", "Mehl")),
                         ["„12“ könnte „1/2“ heißen", "die Einheit „a“ gibt es nicht", "die Einheit „Pise“ gibt es nicht", "die Einheit fehlt",
                          "ungewöhnliche Zahl", "ungewöhnlich viel"])

    def test_richtige_mengen_bleiben_still(self):
        self.assertEqual(self.mengen(*(item(f"{m} {e} {n}", m, e, n) for m, e, n in (
            ("250", "g", "Mehl"), ("425", "ml", "Kokosmilch"), ("1", "Würfel", "Hefe"), ("12", "", "Eier"), ("2", "cl", "Rum"), ("1", "Becher", "Sahne"), ("2", "Pck.", "Backpulver"),
            ("3", "Zweige", "Thymian"), ("1", "Kästchen", "Kresse"), ("1 1/2", "l", "Wasser"), ("", "", "Salz"), ("1", "Tl.", "Salz"), ("2-3", "EL", "Öl")))), [])

    def test_fehlende_zutaten(self):
        raw = recipe([item("200 g Karotten", "200", "g", "Karotten"), item("1 Zwiebel", "1", "", "Zwiebel"), item("1 l Rinderbrühe", "1", "l", "Rinderbrühe")],
                     "Möhren und Zwiebelwürfel in Butter andünsten.", "Mit Brühe und Rotwein ablöschen.", "Form mit Paniermehl ausstreuen. Mit Petersilie garnieren.",
                     "In Salzwasser garen, mit Baguette servieren.")
        self.assertEqual(plausibel.nicht_in_der_liste(raw), ["Rotwein"])
        self.assertEqual(plausibel.zweifel(raw), ["In der Zubereitung genannt, aber nicht bei den Zutaten: Rotwein"])
        self.assertEqual(plausibel.zweifel(raw, einzeln=False), [])

    def test_unvollstaendiges_foto(self):
        nur_zutaten, nur_text = recipe([item("1 Ei", "1", "", "Ei")]), recipe([], "rer Hitze backen.")
        self.assertEqual([h.split(".")[0] for h in plausibel.zweifel(nur_zutaten, True)], ["Das Rezept ist unvollständig"])
        self.assertEqual([h[:7] for h in plausibel.zweifel(nur_text, True)], ["Schritt", "Das Rez"])
        self.assertEqual(plausibel.zweifel(nur_text), [])


if __name__ == "__main__":
    unittest.main()
