"""Tests für die Bildersuche bei Netzfehlern, ohne Netz und LM Studio."""
import http.client
import io
import json
import sys
import unittest
from pathlib import Path
from unittest import mock

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import bilder as b  # noqa: E402
import netz  # noqa: E402

_buffer = io.BytesIO()
Image.new("RGB", (800, 600), "red").save(_buffer, "JPEG")
JPEG = _buffer.getvalue()


def treffer(host, n=1):
    return [{"titel": f"{host}{i}", "bild_url": f"https://{host}{i}/x", "seite": f"https://{host}{i}/seite", "quelle": host} for i in range(n)]


class Netzfehler(unittest.TestCase):
    def suche(self, commons, openverse, tot=(), ohne=()):
        self.geladen = []

        def fetch(url, *a, **k):
            self.geladen.append(url)
            if any(host in url for host in tot):
                raise b.OhneNetz("Zeitüberschreitung")
            return JPEG

        with mock.patch.object(b.modell, "bereit", return_value={"eintrag": {"capabilities": {"vision": True}}}), \
                mock.patch.multiple(b, search_terms=lambda *a: ["soup", "Suppe"], search_commons=mock.Mock(side_effect=commons),
                                 search_openverse=mock.Mock(side_effect=openverse), fetch=fetch, judge_web=lambda *a: (True, 4, "Suppe")):
            return b.web_image("Suppe", "m", "h", ohne=ohne)

    def test_ein_toter_bildserver(self):
        photo, source = self.suche(lambda t: treffer("c", 3), lambda t: [], tot=("c0",))
        self.assertTrue(photo)
        self.assertEqual(source["titel"], "c1")

    def test_abgelehnte_bilder_kommen_nicht_wieder(self):
        _, source = self.suche(lambda t: treffer("c", 3), lambda t: [], ohne=["https://c0/seite"])
        self.assertEqual(source["titel"], "c1")

    def test_commons_weg_openverse_da(self):
        photo, source = self.suche(b.OhneNetz("weg"), lambda t: treffer("o"))
        self.assertTrue(photo)
        self.assertEqual(source["quelle"], "o")

    def test_alle_bilder_von_commons_tot(self):
        photo, source = self.suche(lambda t: treffer("c", 10), lambda t: treffer("o"), tot=("c",))
        self.assertEqual(source["quelle"], "o")
        self.assertEqual(len([u for u in self.geladen if "//c" in u]), b.MAX_AUSFAELLE)      # nicht alle zehn abwarten

    def test_ganz_ohne_netz(self):
        with self.assertRaises(b.OhneNetz):
            self.suche(b.OhneNetz("weg"), b.OhneNetz("weg"))

    def test_eine_quelle_weg_die_andere_ohne_treffer(self):
        with self.assertRaises(b.QuelleFehler):     # später noch einmal versuchen, aber nicht die ganze Suche anhalten
            self.suche(lambda t: [], b.OhneNetz("weg"))

    def test_abgebrochene_uebertragung(self):
        antwort = mock.MagicMock()
        antwort.__enter__.return_value.read.side_effect = http.client.IncompleteRead(b"x")
        with mock.patch.object(netz, "check_address"), mock.patch.object(netz.time, "sleep"), \
                mock.patch.object(netz._OPENER, "open", return_value=antwort), self.assertRaises(b.OhneNetz):
            netz.fetch("https://example.org/x")


class FuerDieApp(unittest.TestCase):
    def lauf(self, *folge):
        """Je Rezept: (danach geladene Modelle, Ausnahme). Gibt (Antworten, was am Ende noch geladen ist) zurück."""
        schritte = iter(folge)

        def suche(*_):
            geladen, fehler = next(schritte)
            b.modell.GELADEN += geladen
            raise fehler
        ausgabe = io.StringIO()
        with mock.patch.object(b.modell, "GELADEN", []), mock.patch.object(b.modell, "_anfrage"), mock.patch.object(b, "web_image", suche):
            try:
                b.run_batch("m", "h", True, ['{"id": "1", "name": "Suppe"}'] * len(folge), ausgabe)
            except SystemExit:
                pass
            return [json.loads(zeile) for zeile in ausgabe.getvalue().splitlines()], list(b.modell.GELADEN)

    def test_ohne_netz_verstaendlich(self):
        (antwort,), _ = self.lauf(([], b.OhneNetz("[Errno 8] nodename nor servname")))
        self.assertEqual(antwort["fehler"], "netz")
        self.assertNotIn("Errno", antwort["grund"])

    def test_abgelehnte_bilder_gehen_mit(self):
        with mock.patch.object(b, "web_image", return_value=(None, "nichts")) as suche:
            b.run_batch("m", "h", True, ['{"id": "1", "name": "Suppe", "ohne": ["https://c0/seite"]}'], io.StringIO())
        self.assertEqual(suche.call_args.args[-1], ["https://c0/seite"])

    def test_abbruch_laesst_nur_gemeldete_modelle_liegen(self):
        antworten, geladen = self.lauf((["gemeldet"], b.OhneNetz("")), (["neu"], SystemExit()))
        self.assertEqual((antworten[0]["geladen"], len(antworten), geladen), (["gemeldet"], 1, ["gemeldet"]))


if __name__ == "__main__":
    unittest.main()
