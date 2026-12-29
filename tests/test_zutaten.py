"""Tests für die Nachbearbeitung der Zutaten. Brauchen weder LM Studio noch Bilder.

Aufruf im Projektordner: python -m unittest discover tests
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import auswertung  # noqa: E402
import vorlagen  # noqa: E402
import zutaten  # noqa: E402


def item(zeile, menge="", einheit="", name="", notiz="", gruppe=""):
    return {"zeile": zeile, "gruppe": gruppe, "menge": menge, "einheit": einheit, "name": name, "notiz": notiz}


def recipe(name, items):
    return {"name": name, "beschreibung": "", "portionen": 4, "portionen_einheit": "", "arbeitszeit_min": 0, "wartezeit_min": 0,
            "zutaten": items, "schritte": []}


def names(raw):
    return [i["name"] for i in raw["zutaten"]]


class Brueche(unittest.TestCase):
    def test_mengen(self):
        for text, amount, extra in [
            ("1/2", 0.5, ""), ("1 1/2", 1.5, ""), ("½", 0.5, ""), ("1½", 1.5, ""), ("1 ½", 1.5, ""), ("1⁄2", 0.5, ""),
            ("1 1⁄2", 1.5, ""), ("1 / 2", 0.5, ""), ("1 /2", 0.5, ""), ("1/ 2", 0.5, ""), ("1-1/2", 1.5, ""),
            ("0,5", 0.5, ""), ("3/4", 0.75, ""), ("⅓", 0.3333, ""), ("ca. 1/2", 0.5, ""),
            ("1/2-1", 0.5, "1/2-1"), ("½-1", 0.5, "½-1"), ("1½-2", 1.5, "1½-2"), ("2-3", 2.0, "2-3"),
        ]:
            with self.subTest(text):
                self.assertEqual(zutaten.parse_amount(text), (amount, extra))

    def test_nenner_null_und_text(self):
        self.assertEqual(zutaten.parse_amount("1/0"), (None, "1/0"))
        self.assertEqual(zutaten.parse_amount("nach Belieben"), (None, "nach Belieben"))

    def test_verlesene_brueche(self):
        for read, fixed in [("V2", "1/2"), ("V/2 Zitrone", "1/2 Zitrone"), ("l/2 l Milch", "1/2 l Milch"), ("Zitrone | V2", "Zitrone | 1/2"),
                            ("1/z", "1/2"), ("1 / 2", "1/2"), ("1 V2 Tassen", "1 1/2 Tassen"), ("Y4 l", "1/4 l")]:
            with self.subTest(read):
                self.assertEqual(vorlagen.fix_fractions(read), fixed)

    def test_echter_text_bleibt(self):
        for text in ["V2A Stahl", "12 Eier", "2 Eier", "1/2 kg", "0,5 l", "Tel. 1/2", "Zimt"]:
            with self.subTest(text):
                self.assertEqual(vorlagen.fix_fractions(text), text)

    def test_zutat_mit_bruch_wird_gewandelt(self):
        raw = recipe("Kuchen", [item("½ Eigelb", "½", "", "Eigelb")])
        amount = auswertung.to_tandoor(raw)["steps"][0]["ingredients"][0]
        self.assertEqual((amount["amount"], amount["no_amount"]), (0.5, False))


class Zeilen(unittest.TestCase):
    def parts(self, line):
        return [(i["menge"], i["einheit"], i["name"]) for i in zutaten.segments(line)]

    def test_zwei_zutaten_mit_komma(self):
        self.assertEqual(self.parts("5 Eigelb, 5 Eiweiß"), [("5", "", "Eigelb"), ("5", "", "Eiweiß")])
        self.assertEqual(self.parts("½ Eigelb, 1 EL Milch"), [("½", "", "Eigelb"), ("1", "EL", "Milch")])

    def test_zwei_zutaten_in_einer_zeile(self):
        self.assertEqual(self.parts("1 Zwiebel 2 Knoblauchzehen"), [("1", "", "Zwiebel"), ("2", "", "Knoblauchzehen")])
        self.assertEqual(self.parts("200 g Mehl 100 g Zucker"), [("200", "g", "Mehl"), ("100", "g", "Zucker")])
        self.assertEqual(self.parts("2 Zwiebeln und 3 Knoblauchzehen"), [("2", "", "Zwiebeln"), ("3", "", "Knoblauchzehen")])
        self.assertEqual(self.parts("Mehl 200 g Zucker 100 g"), [("200", "g", "Mehl"), ("100", "g", "Zucker")])

    def test_zusammengelaufene_tabellenzeilen(self):
        self.assertEqual(self.parts("Zwiebel | 1 Stck. Knoblauch | 2 Zehen"), [("1", "Stck.", "Zwiebel"), ("2", "Zehen", "Knoblauch")])
        got = zutaten.segments("Zwiebel (gewürfelt) | 1 Stck. (groß) Knoblauch (gehackt) | 2 Zehen")
        self.assertEqual([i["notiz"] for i in got], ["gewürfelt, groß", "gehackt"])

    def test_eine_zutat_bleibt_eine(self):
        self.assertEqual(self.parts("1 1/2 l Milch"), [("1 1/2", "l", "Milch")])
        self.assertEqual(self.parts("500g Mehl"), [("500", "g", "Mehl")])
        self.assertEqual(self.parts("Knoblauch | 1/2 Knolle"), [("1/2", "Knolle", "Knoblauch")])
        self.assertEqual(self.parts("1 Zwiebel, fein gehackt"), [("1", "", "Zwiebel")])

    def test_keine_zutaten(self):
        for line in ["Saft von 1 Zitrone", "für 10 Personen", "20 Minuten backen", "Salz", "48"]:
            with self.subTest(line):
                self.assertEqual(zutaten.segments(line), [])


class OffeneEndungen(unittest.TestCase):
    def test_passend_zur_menge(self):
        for line, wanted in (("1 Zwiebel(n)", "1 Zwiebel"), ("2 Zwiebel(n), rot", "2 Zwiebeln, rot"), ("½ Gurke(n)", "½ Gurke"), ("1-2 Ei(er)", "1-2 Eier"),
                             ("1 große Tomate(n)", "1 große Tomate"), ("1 Dose(n) Tomate(n)", "1 Dose Tomaten"), ("1 EL Kaper(n)", "1 EL Kapern"),
                             ("300 g Lasagneplatte(n)", "300 g Lasagneplatten"), ("Lorbeerblatt (n. B.)", "Lorbeerblatt (n. B.)"), ("Salz", "Salz")):
            with self.subTest(line):
                self.assertEqual(zutaten.written_out(line), wanted)


class Rezeptname(unittest.TestCase):
    def test_titel_erkannt(self):
        for text in ["Maronensuppe", "MARONENSUPPE", "Für die Maronensuppe", "Zitronenkuchen | 49", "Maronensuppe 2"]:
            with self.subTest(text):
                self.assertTrue(zutaten.is_title(text, "Maronensuppe") or "Zitronen" in text)
        self.assertTrue(zutaten.is_title("Zitronenkuchen | 49", "Zitronenkuchen"))
        self.assertTrue(zutaten.is_title("Freuselkrichen ohne Hofe", "Streuselkuchen ohne Hefe"))      # verlesene Handschrift

    def test_zutaten_sind_kein_titel(self):
        self.assertFalse(zutaten.is_title("Maronen", "Maronensuppe"))
        self.assertFalse(zutaten.is_title("Zucker", "Zuckerguss"))
        self.assertFalse(zutaten.is_title("Schokolade", "Schokoladenkuchen"))

    def test_clean_entfernt_titel_aber_keine_zutat(self):
        raw = recipe("Maronensuppe", [item("Maronensuppe", name="Maronensuppe"), item("Maronen | 1 kg", "1", "kg", "Maronen"),
                                      item("Zucker und Zimt", name="Zucker"), item("Crème fraîche", name="Crème fraîche")])
        zutaten.clean(raw)
        self.assertEqual(names(raw), ["Maronen", "Zucker", "Zimt", "Crème fraîche"])

    def test_clean_behaelt_zutat_mit_menge(self):
        raw = recipe("Pesto", [item("1 Pesto", "1", "Glas", "Pesto")])
        zutaten.clean(raw)
        self.assertEqual(names(raw), ["Pesto"])

    def test_clean_gruppe_ist_nicht_der_titel(self):
        raw = recipe("Gemüsepfanne", [item("1 Zwiebel", "1", "", "Zwiebel", gruppe="Gemüsepfanne")])
        zutaten.clean(raw)
        self.assertEqual(raw["zutaten"][0]["gruppe"], "")

    def test_titel_vor_so_gehts_wird_nicht_nachgetragen(self):
        source = "Rezept von X\nZutaten\n200 g Mehl\n4 Eier\n48\n\nZebrakuchen\nSo geht's: Alles mischen."
        raw = recipe("Zebrakuchen", [item("200 g Mehl", "200", "g", "Mehl"), item("4 Eier", "4", "", "Eier")])
        self.assertEqual(zutaten.add_missed(raw, source), [])
        self.assertEqual(names(raw), ["Mehl", "Eier"])

    def test_titel_mit_seitenzahl_und_bildrauschen(self):
        source = "Zutaten:\n350 g Zucker\n1 Becher süße Sahne\n\nMAI\nZitronenkuchen | 49\nSo geht's: Alles mischen."
        raw = recipe("Zitronenkuchen", [item("350 g Zucker", "350", "g", "Zucker"), item("1 Becher süße Sahne", "1", "Becher", "süße Sahne")])
        self.assertEqual(zutaten.add_missed(raw, source), [])

    def test_portionsangabe_ist_keine_uebersehene_zutat(self):
        source = "Zutaten\n1 Zwiebel\nfür 4 Personen\n2 Paprika\nZubereitung\nx"
        raw = recipe("Suppe", [item("1 Zwiebel", "1", "", "Zwiebel"), item("2 Paprika", "2", "", "Paprika")])
        self.assertEqual(zutaten.find_missed([raw], source), [])

    def test_seitenkopf_mitten_in_der_liste(self):
        source = "Gemüsepfanne\nZutaten\nZwiebel | 1 Stck.\nGemüsepfanne\nReis | 200 g\nZubereitung\nKochen."
        raw = recipe("Gemüsepfanne", [item("Zwiebel | 1 Stck.", "1", "Stck.", "Zwiebel"), item("Reis | 200 g", "200", "g", "Reis")])
        self.assertEqual(zutaten.add_missed(raw, source), [])
        self.assertEqual(zutaten.find_missed([raw], source), [])


class Nachtragen(unittest.TestCase):
    def test_zweite_zutat_einer_zeile(self):
        source = "Zutaten\n5 Eigelb, 5 Eiweiß\n2 EL Kakaopulver\nSo geht's: x"
        raw = recipe("Kuchen", [item("5 Eigelb", "5", "", "Eigelb"), item("2 EL Kakaopulver", "2", "EL", "Kakaopulver")])
        self.assertEqual(zutaten.add_missed(raw, source), ["5 Eiweiß"])
        self.assertEqual(names(raw), ["Eigelb", "Eiweiß", "Kakaopulver"])      # an der richtigen Stelle
        self.assertEqual(zutaten.find_missed([raw], source), [])

    def test_zeile_gilt_nicht_als_beleg_fuer_die_zweite(self):
        # Das Modell nennt die ganze Zeile als zeile, macht aber nur die erste Zutat daraus
        source = "Zutaten:\n500 g Mehl\n5 Eigelb, 5 Eiweiß\nSo geht's: x"
        raw = recipe("Mohnkuchen", [item("500 g Mehl", "500", "g", "Mehl"), item("5 Eigelb, 5 Eiweiß", "5", "Stück", "Eigelb")])
        self.assertEqual(zutaten.add_missed(raw, source), ["5 Eiweiß"])
        self.assertEqual([(i["menge"], i["einheit"], i["name"]) for i in raw["zutaten"]],
                         [("500", "g", "Mehl"), ("5", "", "Eigelb"), ("5", "", "Eiweiß")])      # erfundene Einheit "Stück" entfällt

    def test_zweite_zutat_mit_falscher_zeile(self):
        source = "Zutaten:\n½ Eigelb, 3 Eiweiß\nSo geht's: x"
        raw = recipe("Kranz", [item("½ Eigelb, 3 Eiweiß", "½", "", "Eigelb"), item("3", "3", "Stück", "Eiweiß")])
        self.assertEqual(zutaten.add_missed(raw, source), [])
        self.assertEqual([(i["zeile"], i["einheit"]) for i in raw["zutaten"]], [("½ Eigelb", ""), ("3 Eiweiß", "")])

    def test_gleiche_zutat_in_anderer_zeile_bleibt_unberuehrt(self):
        source = "Zutaten:\n2 EL Milch oder Wasser\n½ Eigelb, 1 EL Milch\nSo geht's: x"
        raw = recipe("Kranz", [item("2 EL Milch oder Wasser", "2", "EL", "Milch", "oder Wasser"), item("½ Eigelb, 1 EL Milch", "½", "", "Eigelb")])
        self.assertEqual(zutaten.add_missed(raw, source), ["1 EL Milch"])
        self.assertEqual([(i["menge"], i["name"]) for i in raw["zutaten"]], [("2", "Milch"), ("½", "Eigelb"), ("1", "Milch")])

    def test_komplett_fehlende_bruchzutat(self):
        source = "Zutaten\nZutat | 200 g\nZitrone | 1/2\nSalz\nZubereitung\nx"
        raw = recipe("Kuchen", [item("Zutat | 200 g", "200", "g", "Zutat"), item("Salz", name="Salz")])
        self.assertEqual(zutaten.add_missed(raw, source), ["Zitrone | 1/2"])
        self.assertEqual(names(raw), ["Zutat", "Zitrone", "Salz"])
        self.assertEqual(raw["zutaten"][1]["menge"], "1/2")

    def test_zusammengelaufene_zeile(self):
        source = "Zutaten\nZwiebel | 1 Stck. Knoblauch | 2 Zehen\nSalz\nZubereitung\nx"
        raw = recipe("Suppe", [item("Zwiebel | 1 Stck.", "1", "Stck.", "Zwiebel"), item("Salz", name="Salz")])
        self.assertEqual(zutaten.add_missed(raw, source), ["Knoblauch | 2 Zehen"])

    def test_nichts_doppelt(self):
        source = "Zutaten\n1 Zwiebel 2 Knoblauchzehen\nZubereitung\nx"
        raw = recipe("Suppe", [item("1 Zwiebel", "1", "", "Zwiebel"), item("2 Knoblauchzehen", "2", "", "Knoblauchzehe")])
        self.assertEqual(zutaten.add_missed(raw, source), [])
        self.assertEqual(zutaten.find_missed([raw], source), [])

    def test_gruppe_wird_uebernommen(self):
        source = "Zutaten\nFür den Teig:\n200 g Mehl\nFür den Guss:\n150 g Puderzucker, 3 EL Saft\nSo geht's: x"
        raw = recipe("Kuchen", [item("200 g Mehl", "200", "g", "Mehl", gruppe="Für den Teig"),
                                item("150 g Puderzucker", "150", "g", "Puderzucker", gruppe="Für den Guss")])
        zutaten.add_missed(raw, source)
        self.assertEqual([(i["name"], i["gruppe"]) for i in raw["zutaten"]],
                         [("Mehl", "Für den Teig"), ("Puderzucker", "Für den Guss"), ("Saft", "Für den Guss")])

    def test_zeile_ohne_menge_wie_bisher(self):
        source = "Zutaten\nMehl | 200 g\nCroûtons\nZubereitung\nx"
        raw = recipe("Salat", [item("Mehl | 200 g", "200", "g", "Mehl")])
        self.assertEqual(zutaten.add_missed(raw, source), ["Croûtons"])


class Spalten(unittest.TestCase):
    def box(self, x, y, text, width=100):
        return (x, y, x + width, y + 10, text)

    def test_ueberschrift_unter_der_linken_spalte(self):
        # links Namen, rechts Namen; "ZUBEREITUNG" steht links unter der Liste, darunter Fließtext über die ganze Breite
        boxes = [self.box(50, 700, "Gericht", 150), self.box(50, 650, "Zutaten")]
        boxes += [self.box(70, 620 - 20 * i, f"linke Zutat {i}") for i in range(4)] + [self.box(320, 620 - 20 * i, f"rechte Zutat {i}") for i in range(4)]
        boxes += [self.box(50, 520, "ZUBEREITUNG"), self.box(50, 480, "Alles mischen und backen und", 450), self.box(50, 460, "danach servieren", 450)]
        texts = [" ".join(b[4] for b in sorted(block, key=lambda b: (-b[1], b[0]))) for block in vorlagen.split_columns(boxes)]
        joined = " | ".join(texts)
        self.assertLess(joined.index("rechte Zutat 3"), joined.index("ZUBEREITUNG"))
        self.assertLess(joined.index("linke Zutat 3"), joined.index("rechte Zutat 0"))


if __name__ == "__main__":
    unittest.main()
