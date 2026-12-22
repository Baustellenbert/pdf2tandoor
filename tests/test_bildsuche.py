"""Tests für die Bildersuche bei Netzfehlern und für das gleichbleibende Kontextfenster, ohne Netz und Ollama."""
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
import rezept2tandoor as r  # noqa: E402

_buffer = io.BytesIO()
Image.new("RGB", (800, 600), "red").save(_buffer, "JPEG")
JPEG = _buffer.getvalue()


def treffer(host, n=1):
    return [{"titel": f"{host}{i}", "bild_url": f"https://{host}{i}/x", "quelle": host} for i in range(n)]


class Netzfehler(unittest.TestCase):
    def suche(self, commons, openverse, tot=()):
        self.geladen = []

        def fetch(url, *a, **k):
            self.geladen.append(url)
            if any(host in url for host in tot):
                raise b.OhneNetz("Zeitüberschreitung")
            return JPEG

        with mock.patch.multiple(b, search_terms=lambda *a: ["soup", "Suppe"], search_commons=mock.Mock(side_effect=commons),
                                 search_openverse=mock.Mock(side_effect=openverse), fetch=fetch, judge_web=lambda *a: (True, 4, "Suppe")):
            return b.web_image("Suppe", "m", "h")

    def test_ein_toter_bildserver(self):
        photo, source = self.suche(lambda t: treffer("c", 3), lambda t: [], tot=("c0",))
        self.assertTrue(photo)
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
        with mock.patch.object(b, "check_address"), mock.patch.object(b.time, "sleep"), \
                mock.patch.object(b._OPENER, "open", return_value=antwort), self.assertRaises(b.OhneNetz):
            b.fetch("https://example.org/x")


class Kontextfenster(unittest.TestCase):
    def test_immer_gleich(self):
        """Ollama lädt das Modell bei jedem Wechsel von num_ctx neu."""
        gesehen = []
        schema = {"required": ["x"]}

        def urlopen(request, timeout=0):
            gesehen.append(json.loads(request.data)["options"]["num_ctx"])
            return io.BytesIO(json.dumps({"message": {"content": '{"x": 1}'}}).encode())

        with mock.patch.object(b.urllib.request, "urlopen", urlopen):
            b.ask_text("p", schema, "m", "http://h")
            b.ask_vision("p", [Image.new("RGB", (10, 10))], schema, "m", "http://h")
            r.ask_model(r.PROMPT + "x" * r.MAX_PART, schema, "m", "http://h")
        self.assertEqual(gesehen, [b.KONTEXT] * 3)


if __name__ == "__main__":
    unittest.main()
