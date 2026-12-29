"""Tests für die Zuordnung der Zutaten zu den Schritten und das Lesen langer Dokumente in Teilen, ohne LM Studio."""
import re
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import auswertung  # noqa: E402
import modell  # noqa: E402
import zutaten  # noqa: E402


def item(name, gruppe=""):
    return {"zeile": f"1 {name}", "gruppe": gruppe, "menge": "1", "einheit": "", "name": name, "notiz": ""}


def step(anweisung, titel=""):
    return {"titel": titel, "anweisung": anweisung}


def recipe(name, zutaten, schritte, seiten=(1,)):
    return {"name": name, "beschreibung": "", "seiten": list(seiten), "portionen": 4, "portionen_einheit": "", "arbeitszeit_min": 0,
            "wartezeit_min": 0, "zutaten": zutaten, "schritte": schritte}


class Zuordnung(unittest.TestCase):
    def places(self, names, *texts):
        return zutaten.assign_steps([item(n) for n in names], [step(t) for t in texts])

    def test_erster_schritt_mit_der_zutat(self):
        self.assertEqual(self.places(["Zwiebeln", "Olivenöl", "rote Linsen", "Salz", "Pfeffer", "Petersilie"],
                                     "Die Zwiebel schälen und in Öl anbraten.", "Linsen zugeben und kochen.",
                                     "Salzen und pfeffern, mit Petersilie bestreuen. Zwiebel dazu reichen."), [0, 0, 1, 2, 2, 2])

    def test_wortformen(self):
        self.assertEqual(self.places(["Apfel", "Ei", "Knoblauchzehen", "Weizenmehl", "Zitrone"],
                                     "Backofen vorheizen.", "Äpfel schneiden, Eier trennen, Knoblauch hacken.",
                                     "Mehl und Zitronensaft unterrühren."), [1, 1, 1, 2, 2])

    def test_genauer_treffer_geht_vor(self):
        # Buttermilch ist keine Butter, und das Weizenmehl kommt erst später
        self.assertEqual(self.places(["Butter", "Milch", "Kokosmilch"], "Buttermilch und Milch verrühren.",
                                     "Butter schmelzen, Kokosmilch dazu."), [1, 0, 1])

    def test_alle_zutaten(self):
        self.assertEqual(self.places(["Mehl", "Zucker", "Butter"], "Ofen vorheizen.", "Alle Zutaten verkneten.", "Mit Zucker bestreuen."), [1, 1, 1])
        self.assertEqual(self.places(["Mehl", "Puderzucker"], "Alle Zutaten für den Teig verkneten, das Mehl zuletzt.", "Mit Puderzucker bestäuben."), [0, 1])

    def test_zu_wenig_treffer_bleibt_alles_zusammen(self):
        self.assertEqual(self.places(["Mehl", "Zucker", "Butter"], "Verrühren.", "Mit Zucker bestreuen."), [0, 0, 0])

    def test_gruppe_und_ueberschrift(self):
        items = [item("Mehl", "Für den Teig"), item("Butter", "Für den Teig"), item("Butter", "Für die Soße"), item("Chili", "Für die Soße")]
        steps = [step("Mehl und Butter kneten.", "Teig"), step("Butter schmelzen.", "Soße"), step("Abschmecken.")]
        self.assertEqual(zutaten.assign_steps(items, steps), [0, 0, 1, 1])

    def test_gruppen_ohne_ueberschrift(self):
        # Zucker, Wasser, Eigelb und Milch gibt es in mehreren Gruppen, "alle Zutaten" meint nur den Teig
        items = ([item(n, "Für den Teig") for n in ("Weizenmehl", "Zucker", "Milch", "Wasser", "Butter", "Salz")]
                 + [item(n, "Für die Füllung") for n in ("Haselnusskerne", "Zucker", "Eigelb", "Wasser")]
                 + [item(n, "Zum Bestreichen") for n in ("Eigelb", "Milch")])
        steps = [step("Mehl sieben, Zucker, Milch oder Wasser hineingeben."), step("Butter darauf geben, alle Zutaten schnell verkneten."),
                 step("Haselnusskerne mit Zucker, Eigelb und Wasser verrühren."), step("Eigelb mit Milch verschlagen, Kranz bestreichen.")]
        self.assertEqual(zutaten.assign_steps(items, steps), [0, 0, 0, 0, 1, 1, 2, 2, 2, 2, 3, 3])

    def test_gruppe_beginnt_mit_eigener_zutat(self):
        # Die Zwiebel gehört zum ersten Schritt der Soße, auch wenn im nächsten mehr Zutaten stehen
        items = [item("Mehl", "Teig"), item("Butter", "Teig"), item("Zwiebel", "Soße"), item("Butter", "Soße"), item("Sahne", "Soße")]
        steps = [step("Mehl und Butter kneten."), step("Zwiebel in Butter anbraten."), step("Zwiebel, Butter und Sahne pürieren.")]
        self.assertEqual(zutaten.assign_steps(items, steps), [0, 0, 1, 1, 2])

    def test_zutat_vor_beginn_der_gruppe(self):
        # Die Butter der Soße kommt nur im ersten Schritt vor, sie darf nicht verloren gehen
        items = [item("Mehl", "Teig"), item("Butter", "Teig"), item("Sahne", "Soße"), item("Butter", "Soße")]
        steps = [step("Mehl mit Butter kneten."), step("Sahne aufkochen.")]
        self.assertEqual(zutaten.assign_steps(items, steps), [0, 0, 1, 0])

    def test_gruppe_ohne_eigene_zutat(self):
        # Alles aus dem Guss gibt es auch im Teig: Es zählt der Schritt mit den meisten Treffern
        items = [item(n, "Teig") for n in ("Mehl", "Ei", "Milch")] + [item(n, "Guss") for n in ("Ei", "Milch")]
        steps = [step("Mehl und Ei mischen."), step("Milch zugeben."), step("Ei mit Milch verrühren.")]
        self.assertEqual(zutaten.assign_steps(items, steps), [0, 0, 1, 2, 2])

    def test_nichts_geht_verloren(self):
        items = [item("Mehl", "Für den Teig"), item("Vanille", "Für den Teig"), item("Sahne", "Für den Guss"), item("Salz")]
        got = auswertung.to_tandoor(recipe("Kuchen", items, [step("Ofen vorheizen."), step(""), step("Mehl sieben."), step("Sahne schlagen.")]))["steps"]
        listen = [[i["note"] if i["is_header"] else i["food"]["name"] for i in s["ingredients"]] for s in got]
        self.assertEqual(listen, [["Salz"], ["Für den Teig", "Mehl", "Vanille"], ["Für den Guss", "Sahne"]])
        self.assertEqual([i["order"] for i in got[1]["ingredients"]], [0, 1, 2])
        self.assertEqual([s["order"] for s in got], [0, 1, 2])

    def test_ohne_schritte(self):
        got = auswertung.to_tandoor(recipe("Salat", [item("Gurke")], []))["steps"]
        self.assertEqual((len(got), len(got[0]["ingredients"])), (1, 1))


class LangeDokumente(unittest.TestCase):
    def test_kurz_bleibt_ein_teil(self):
        pages = [(1, "a" * 5000), (2, "b" * 5000)]
        self.assertEqual(auswertung.split_document(pages), [pages])

    def test_teile_teilen_sich_eine_seite(self):
        parts = auswertung.split_document([(n, "x" * 3000) for n in range(1, 11)])
        self.assertEqual([[n for n, _ in part] for part in parts], [[1, 2, 3, 4], [4, 5, 6, 7], [7, 8, 9, 10]])

    def test_riesige_seiten(self):
        parts = auswertung.split_document([(1, "x" * 20000), (2, "x" * 20000), (3, "x")])
        self.assertEqual([[n for n, _ in part] for part in parts], [[1], [2], [3]])

    def read(self, pages, answer):
        with mock.patch.object(auswertung, "read_recipes", side_effect=lambda text, *a: answer([int(n) for n in re.findall(r"=== Seite (\d+)", text)])):
            return auswertung.read_document(pages, "m", "h")

    def test_rezept_ueber_den_umbruch_kommt_einmal(self):
        full = recipe("Kartoffelsuppe", [item("Kartoffeln"), item("Lauch")], [step("Kochen."), step("Pürieren.")], (4, 5))
        half = recipe("Kartoffelsuppe", [item("Kartoffeln"), item("Lauch")], [step("Kochen.")], (4,))
        other = recipe("Salat", [item("Gurke")], [step("Schneiden.")], (1,))
        found, hints = self.read([(n, "x" * 3000) for n in range(1, 7)], lambda n: [other, half] if 1 in n else [full])
        self.assertEqual([(f["name"], len(f["schritte"])) for f in found], [("Salat", 1), ("Kartoffelsuppe", 2)])
        self.assertEqual(hints, [])

    def test_zwei_rezepte_auf_der_doppelten_seite_bleiben(self):
        a = recipe("Tomatensuppe", [item("Tomaten"), item("Salz")], [step("Kochen.")], (4,))
        b = recipe("Gurkensalat", [item("Gurke"), item("Salz")], [step("Schneiden.")], (4,))
        found, _ = self.read([(n, "x" * 3000) for n in range(1, 7)], lambda n: [a, b])
        self.assertEqual([f["name"] for f in found], ["Tomatensuppe", "Gurkensalat"])

    def test_abgeschnittene_antwort_wird_geteilt(self):
        def answer(n):
            if len(n) > 2:
                raise modell.ZuLang("abgeschnitten")
            return [recipe(f"Rezept {k}", [item(f"Zutat{'abcd'[k]}")], [step(f"Schritt {k}.")], (k,)) for k in n]
        found, hints = self.read([(n, "x") for n in range(1, 4)], answer)
        self.assertEqual([f["name"] for f in found], ["Rezept 1", "Rezept 2", "Rezept 3"])
        self.assertEqual(hints, [])

    def test_ein_teil_scheitert(self):
        def answer(n):
            if 1 in n:
                raise modell.RezeptFehler("kaputt")
            return [recipe("Suppe", [item("Lauch")], [step("Kochen.")], (5,))]
        found, hints = self.read([(n, "x" * 3000) for n in range(1, 7)], answer)
        self.assertEqual((len(found), hints), (1, ["Seiten 1 bis 4 nicht gelesen: kaputt"]))
        with self.assertRaises(modell.RezeptFehler):
            self.read([(1, "x")], answer)


if __name__ == "__main__":
    unittest.main()
