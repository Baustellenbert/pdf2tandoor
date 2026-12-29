"""Tests für den Prüfdurchgang: Gegenlesen am Foto, Fremdtext, Zuordnung und Zeiten, ohne LM Studio."""
import sys
import unittest
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import pruefen as p  # noqa: E402
import auswertung  # noqa: E402
import zutaten  # noqa: E402


class Fehler(Exception):
    pass


def item(name, gruppe="", menge="1", zeile=None):
    return {"zeile": zeile or f"{menge} {name}".strip(), "gruppe": gruppe, "menge": menge, "einheit": "", "name": name, "notiz": ""}


def recipe(zutaten, *schritte, name="Kuchen"):
    return {"name": name, "beschreibung": "", "seiten": [1], "portionen": 0, "portionen_einheit": "", "arbeitszeit_min": 0,
            "wartezeit_min": 0, "zutaten": zutaten, "schritte": [{"titel": "", "anweisung": s} for s in schritte]}


class Gegenlesen(unittest.TestCase):
    def text(self, alt, neu):
        return p.berichtigen(alt, neu)[0]

    def test_verlesene_woerter(self):
        self.assertEqual(p.berichtigen("ihm eine zeitlang kelt stellen.", "ihm eine Zeitlang kalt stellen."),
                         ("ihm eine Zeitlang kalt stellen.", [("kelt", "kalt")], []))
        self.assertEqual(self.text("Zucker und Van", "Zucker und Vanillezucker"), "Zucker und Vanillezucker")
        self.assertEqual(self.text("Für den Te1ig:", "Für den Teig:"), "Für den Teig:")

    def test_zahlen_bleiben(self):
        self.assertEqual(p.berichtigen("bei 180 Grad", "bei 200 Grad"), ("bei 180 Grad", [], [("180", "200")]))
        self.assertEqual(self.text("20-25 Minuten", "2025 Minuten"), "20-25 Minuten")
        self.assertEqual(self.text("½ Eigelb", "1/2 Eigelb"), "½ Eigelb")
        self.assertEqual(self.text("125g Butter", "12g Butter"), "125g Butter")

    def test_beugung_bleibt(self):
        self.assertEqual(self.text("mit Äpfeln oder", "mit Äpfel oder"), "mit Äpfeln oder")
        self.assertEqual(self.text("1 Zwiebel", "1 Zwiebeln"), "1 Zwiebel")
        self.assertEqual(self.text("auf dem Backblec", "auf dem Backblech"), "auf dem Backblech")

    def test_nichts_umschreiben(self):
        for neu in ("Zucker dazugeben", "Mehl und Salz dazugeben", "Mehl", "", "Das Bild zeigt eine Schüssel"):
            self.assertEqual(self.text("Mehl dazugeben", neu), "Mehl dazugeben")

    def test_zeilen_und_fehler(self):
        bild, kaesten = Image.new("RGB", (400, 400)), [(0.1, 0.8, 0.9, 0.85, "glatten feig"), (0.1, 0.5, 0.2, 0.55, "2"), (0.1, 0.2, 0.9, 0.25, "kelt")]
        antworten, funde = iter(["glatten Teig"]), []

        def fragen(prompt, schema, bilder):
            self.assertNotIn("feig", prompt)        # sonst schreibt das Modell den Fehler ab
            try:
                return {"text": next(antworten)}
            except StopIteration:
                raise Fehler
        got = p.gegenlesen(bild, kaesten, lambda b: "x", fragen, funde, Fehler)
        self.assertEqual([k[4] for k in got], ["glatten Teig", "2", "kelt"])
        self.assertEqual(funde, [("wort", "feig", "Teig"), ("fehler", "", "")])
        hinweise = p.hinweise_zum_lesen(recipe([], "Zu einem glatten Teig kneten."), funde + [("wort", "Wester", "Western")])
        self.assertEqual(len(hinweise), 2)          # "Western" kommt im Rezept nicht vor


class Pruefen(unittest.TestCase):
    def pruefen(self, raw, *antworten, quelle="", bilder=(), added=(), gedruckt=True, foto=False):
        antworten = iter(antworten)

        def fragen(prompt, schema, bilder):
            antwort = next(antworten)
            if antwort is None:
                raise Fehler
            return {"zeilen": [{"nummer": n, **e} for n, e in enumerate(antwort, 1)]}
        return p.pruefen(raw, quelle, list(bilder), list(added), gedruckt, fragen, zutaten.mentions, Fehler, foto)

    def test_verdecktes_wort(self):
        def raw():
            return recipe([item("Zucker"), item("Vanillezucker"), item("Butter-Vanille-Aroma"), item("Buttermilch")], "Zucker und Van schaumig rühren, Butter dazu.")
        quelle = "1 Zucker\n1 Vanillezucker\n1 Buttermilch\nZucker und Van\nschaumig rühren, Butter dazu."
        a = raw()
        self.assertEqual(len(self.pruefen(a, [{"wort": "Vanillezucker"}], quelle=quelle, foto=True)), 1)
        self.assertEqual(a["schritte"][0]["anweisung"], "Zucker und Vanillezucker schaumig rühren, Butter dazu.")
        for antwort in ([{"wort": "Van"}], None):       # nicht bestätigt: bleibt
            b = raw()
            self.assertEqual(self.pruefen(b, antwort, quelle=quelle, foto=True), [])
            self.assertIn("Van schaumig", b["schritte"][0]["anweisung"])

    def test_spruch_des_vorigen_rezepts(self):
        quelle = "Kinder können helfen.\nZutaten:\n1 Mehl\nMohnkuchen | 49\nMehl sieben.\nImmer ein Hit!"
        for spruch, bleibt in (("Kinder könen helfen.", ""), ("Immer ein Hit!", "Immer ein Hit!"),
                               ("Kinder können helfen. Immer ein Hit!", "Immer ein Hit!")):
            raw = recipe([item("Mehl")], "Mehl sieben.", name="Mohnkuchen")
            raw["beschreibung"] = spruch
            self.assertEqual(len(self.pruefen(raw, quelle=quelle, foto=True)), 0 if bleibt == spruch else 1)
            self.assertEqual(raw["beschreibung"], bleibt)

    def test_aehnliche_sprueche(self):
        quelle = "schnell & einfach zubereitet,\nbei kindern sehr beliebt.\n1 Mehl\nZitronenkuchen\nMehl sieben.\nsehr schnell zubereitet.\nKinder lieben ihn."
        raw = recipe([item("Mehl")], "Mehl sieben.", name="Zitronenkuchen")
        raw["beschreibung"] = "schnell & einfach zubereitet, bei Kindern sehr beliebt. Sehr schnell zubereitet. Kinder lieben ihn."
        self.assertEqual(len(self.pruefen(raw, quelle=quelle, foto=True)), 1)
        self.assertEqual(raw["beschreibung"], "Sehr schnell zubereitet. Kinder lieben ihn.")

    def test_hintergrund(self):
        raw = recipe([item("Mehl"), item("MALI", menge=""), item("Salz", menge="")], "Mehl mit Salz mischen.")
        hinweise = self.pruefen(raw, [{"in_der_zutatenliste": "nein"}, {"in_der_zutatenliste": "ja"}], bilder=["x"], added=["MALI", "Salz"])
        self.assertEqual([i["name"] for i in raw["zutaten"]], ["Mehl", "Salz"])
        self.assertIn("MALI", hinweise[0])

    def test_schritt_des_vorigen_rezepts(self):
        quelle = "2 Eier\nAuf einem Gitter auskühlen lassen.\nBienenstich\nTeig rühren.\nBacken."
        raw = recipe([], "Teig rühren.", "Backen.", "Auf einem Gitter auskühlen lassen.", name="Bienenstich")
        self.assertEqual(len(self.pruefen(raw, quelle=quelle)), 1)
        self.assertEqual([s["anweisung"] for s in raw["schritte"]], ["Teig rühren.", "Backen."])
        # Steht der Titel unten oder zweimal da, bleibt alles
        for andere in ("Teig rühren.\nBacken.\nBienenstich", "Backen.\nBienenstich\nTeig rühren.\nBienenstich"):
            raw = recipe([], "Teig rühren.", "Backen.", name="Bienenstich")
            self.assertEqual((self.pruefen(raw, quelle=andere), len(raw["schritte"])), ([], 2))

    def schritte(self, raw):
        return [[i["food"]["name"] for i in s["ingredients"] if not i["is_header"]] for s in auswertung.to_tandoor(raw)["steps"]]

    def test_zuordnung(self):
        # Guss steht in keinem Schritt: Da zählt das Modell. Schokolade nennt nur der zweite Schritt: Da zählt der Text.
        raw = recipe([item("Blockschokolade", "Teig"), item("Zucker", "Teig"), item("Puderzucker", "Guss")],
                     "Ofen vorheizen.", "Schokolade und Zucker schmelzen.", "Backen.")
        self.pruefen(raw, [{"stelle": "", "schritt": 1}, {"stelle": "", "schritt": 2}, {"stelle": "", "schritt": 3}])
        self.assertEqual(self.schritte(raw), [[], ["Blockschokolade", "Zucker"], ["Puderzucker"]])

    def test_zutat_vorn_im_wort(self):
        # "Spekulatiuskekse" ist Spekulatius, wenn das Modell das sagt. "Tomatenmark" macht aus dem ersten Schritt keinen mit Tomaten.
        for wahl, wanted in ((1, [["Spekulatius"], []]), (2, [[], ["Spekulatius"]])):
            raw = recipe([item("Spekulatius")], "Die Spekulatiuskekse zerdrücken.", "Mit Spekulatius dekorieren.")
            self.pruefen(raw, [{"stelle": "", "schritt": wahl}])
            self.assertEqual(self.schritte(raw), wanted)
        raw = recipe([item("Tomaten")], "Tomatenmark anrösten.", "Tomaten zugeben.", "Kochen.")
        self.pruefen(raw, [{"stelle": "", "schritt": 3}])
        self.assertEqual(self.schritte(raw), [[], ["Tomaten"], []])

    def test_ohne_antwort_zaehlen_die_stichwoerter(self):
        for antwort in (None, [{"stelle": "", "schritt": 2}], [{"stelle": "", "schritt": 9}] * 2):
            raw = recipe([item("Mehl"), item("Sahne")], "Mehl sieben.", "Sahne schlagen.")
            self.pruefen(raw, antwort)
            self.assertEqual(self.schritte(raw), [["Mehl"], ["Sahne"]])

    def test_zeiten(self):
        raw = recipe([], "5 Minuten rühren, 1½ Stunden gehen lassen. 20-25 Min. backen, nach 15 Minuten abdecken.")
        self.pruefen(raw, [{"art": a} for a in ("arbeiten", "warten", "warten", "enthalten")], gedruckt=False)
        self.assertEqual((raw["arbeitszeit_min"], raw["wartezeit_min"]), (5, 115))
        self.pruefen(raw)       # gedruckte Zeiten fasst die Prüfung nicht an
        self.assertEqual(raw["wartezeit_min"], 115)


class Bereinigen(unittest.TestCase):
    def test_einheit_und_andere_menge(self):
        zeile = "400 ml Sahne oder 200 ml Sahne und 200 ml Milch"
        raw = recipe([item("Sahne oder 200 ml Sahne und 200 ml Milch", menge="400", zeile=zeile)], "Rühren.")
        zutaten.clean(raw)
        got = raw["zutaten"][0]
        self.assertEqual((got["einheit"], got["name"], got["notiz"]), ("ml", "Sahne", "oder 200 ml Sahne und 200 ml Milch"))

    def test_gruppe_wie_gedruckt(self):
        raw = recipe([item("Mehl", "Für den Te1ig:"), item("Ei", "Für den Teig:"), item("Salz", "Ganz anders")])
        zutaten.fix_groups(raw, "Für den Teig:\n1 Mehl")
        self.assertEqual([i["gruppe"] for i in raw["zutaten"]], ["Für den Teig:", "Für den Teig:", "Ganz anders"])

    def test_seitenzahl_am_rand(self):
        raw = recipe([item("Ei")], "Ei bestreichen, danach backen.")
        self.assertEqual([d for d in zutaten.find_doubts(raw, "1 Ei\nEi bestreichen, | 23\ndanach backen.") if "Schritt" in d], [])


if __name__ == "__main__":
    unittest.main()
