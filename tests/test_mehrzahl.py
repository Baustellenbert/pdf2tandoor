"""Tests für Einzahl und Mehrzahl, ohne LM Studio und ohne Tandoor."""
import sys
import types
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import auswertung  # noqa: E402
import mehrzahl  # noqa: E402
import ordnung  # noqa: E402
from modell import ModellFehler  # noqa: E402

FORMEN = {"Zwiebeln": ("Zwiebel", "Zwiebeln"), "Dose": ("Dose", "Dosen"), "Mehl": ("Mehl", ""), "Äpfel": ("Apfel", "Äpfel"),
          "rote Linsen": ("Linse", "rote Linsen"), "Sahne": ("Schlagsahne", "Sahne"), "Brötchen": ("Brötchen", "Brötchen"), "Ei": ("Ei", "Eier")}


def modell(gefragt=None):
    """Antwortet nach FORMEN, sonst mit dem Namen ohne Mehrzahl."""
    def fragen(prompt, schema, bilder):
        zeilen = [z.partition(". ") for z in prompt.splitlines() if z.partition(". ")[0].isdigit()]
        if gefragt is not None:
            gefragt.append([name for _, _, name in zeilen])
        return {"zeilen": [{"nummer": int(n), **dict(zip(("einzahl", "mehrzahl"), FORMEN.get(name, (name, ""))))} for n, _, name in zeilen]}
    return fragen


def rezept(*zutaten):
    return {"steps": [{"ingredients": [{"food": {"name": z, "plural_name": None}, "unit": {"name": e, "plural_name": None} if e else None} for e, z in zutaten]}]}


def namen(rezept):
    return [((z["unit"]["name"], z["unit"]["plural_name"]) if z["unit"] else None, (z["food"]["name"], z["food"]["plural_name"])) for z in rezept["steps"][0]["ingredients"]]


class Formen(unittest.TestCase):
    def test_nur_dasselbe_wort(self):
        for paar in (("Zwiebel", "Zwiebeln"), ("Apfel", "Äpfel"), ("Nuss", "Nüsse"), ("roter Apfel", "rote Äpfel"), ("Ei", "Eier"), ("Zucchino", "Zucchini")):
            self.assertTrue(mehrzahl.gehoeren_zusammen(*paar), paar)
        for paar in (("Zwiebel", "rote Zwiebeln"), ("Zwiebeln", "Zwiebel"), ("Brötchen", "Brötchen"), ("Stk", "Stück"), ("", ""), ("Linse", "Bohnen"), ("Zitrone", "Zitronensaft")):
            self.assertFalse(mehrzahl.gehoeren_zusammen(*paar), paar)

    def test_was_gleich_ist(self):
        self.assertEqual(mehrzahl.zutat("rote Zwiebeln"), mehrzahl.zutat("Rote Zwiebel"))
        self.assertNotEqual(mehrzahl.zutat("Zwiebel"), mehrzahl.zutat("rote Zwiebel"))
        self.assertEqual(ordnung.gruppen({"Zitrone", "Zitronensaft", "Zitronenschale", "Zitronen"}), [["Zitrone", "Zitronen"]])
        self.assertEqual(ordnung.gruppen({"Tasse", "Tassen", "Stk.", "Stück"}, mehrzahl.einheit), [["Stk.", "Stück"], ["Tasse", "Tassen"]])


class NeueRezepte(unittest.TestCase):
    def test_einzahl_und_mehrzahl(self):
        r, gefragt = rezept((None, "Zwiebeln"), ("Dose", "Mehl"), ("EL", "rote Linsen"), ("g", "Sahne"), ("Pck.", "Brötchen"), (None, "Zwiebeln")), []
        mehrzahl.eintragen(r, modell(gefragt))
        self.assertEqual(namen(r), [(None, ("Zwiebel", "Zwiebeln")), (("Dose", "Dosen"), ("Mehl", None)), (("EL", None), ("rote Linsen", None)),
                                    (("g", None), ("Sahne", None)), (("Pck.", None), ("Brötchen", None)), (None, ("Zwiebel", "Zwiebeln"))])
        self.assertEqual(gefragt, [["Zwiebeln", "Mehl", "Dose", "rote Linsen", "Sahne", "Brötchen"]])     # ein Aufruf, ohne Abkürzungen

    def test_ohne_modell_bleibt_alles(self):
        r = rezept((None, "Zwiebeln"))
        mehrzahl.eintragen(r, mock.Mock(side_effect=ModellFehler("aus")))
        self.assertEqual(namen(r), [(None, ("Zwiebeln", None))])

    def test_zuletzt_beim_lesen(self):
        """Die Tags sehen noch den gedruckten Namen."""
        raw = {"name": "Kuchen", "beschreibung": "", "portionen": 1, "portionen_einheit": "", "arbeitszeit_min": 0, "wartezeit_min": 0,
               "zutaten": [{"zeile": "2 Äpfel", "gruppe": "", "menge": "2", "einheit": "", "name": "Äpfel", "notiz": ""}], "schritte": [{"titel": "", "anweisung": "Äpfel schneiden."}]}
        r = auswertung.to_tandoor(raw)
        with mock.patch.object(auswertung, "classify", return_value={"gericht": "Kuchen", "kueche": "keine"}), \
                mock.patch.object(auswertung, "asker", return_value=modell()):
            auswertung.add_tags(r, raw, "", True, True, types.SimpleNamespace(modell="", lmstudio=""))
        self.assertEqual(namen(r), [(None, ("Apfel", "Äpfel"))])

    def test_angleichen_an_tandoor(self):
        r = rezept((None, "Zwiebel"), (None, "Ei"), (None, "Gurke"))
        for z, m in zip(r["steps"][0]["ingredients"], ("Zwiebeln", "Eier", "Gurken")):
            z["food"]["plural_name"] = m
        mehrzahl.angleichen(r, {"food": {"zwiebeln", "ei", "eier"}, "unit": set()})
        self.assertEqual([z["food"] for z in r["steps"][0]["ingredients"]], [
            {"name": "Zwiebeln", "plural_name": None}, {"name": "Ei", "plural_name": "Eier"}, {"name": "Gurke", "plural_name": "Gurken"}])


if __name__ == "__main__":
    unittest.main()
