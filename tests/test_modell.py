"""Tests für die Verbindung zu LM Studio, gegen einen nachgebauten Server."""
import json
import os
import signal
import sys
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from unittest import mock

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import bilder as b  # noqa: E402
import modell as m  # noqa: E402
import auswertung  # noqa: E402

SCHEMA = {"type": "object", "required": ["x"], "properties": {"x": {"type": "integer"}}}


class Server(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def antworten(self, code, daten):
        self.send_response(code)
        self.end_headers()
        self.wfile.write(json.dumps(daten).encode())

    def do_GET(self):
        self.antworten(200, self.server.liste)

    def do_POST(self):
        s = self.server
        daten = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        s.log.append((self.path, daten))
        if self.path.endswith("/load"):
            time.sleep(s.ladezeit)
        eintraege = {e["key"]: e for e in s.liste["models"]}
        if self.path.endswith("/load"):
            liste = eintraege[daten["model"]]["loaded_instances"]
            ident = daten["model"] + (f":{len(liste) + 1}" if liste else "")
            liste.append({"id": ident, "config": {"context_length": daten["context_length"]}})
            return self.antworten(200, {"type": "llm", "instance_id": ident, "status": "loaded"})
        if self.path.endswith("/unload"):
            for e in eintraege.values():
                e["loaded_instances"] = [i for i in e["loaded_instances"] if i["id"] != daten["instance_id"]]
            return self.antworten(200, {"instance_id": daten["instance_id"]})
        if daten["model"] not in [i["id"] for e in eintraege.values() for i in e["loaded_instances"]]:
            return self.antworten(404, {"error": {"message": "model not loaded"}})
        self.antworten(200, {"choices": [s.wahl]})


def eintrag(key, geladen=(), sehen=True, maximal=131072, denken=None, typ="llm"):
    return {"type": typ, "key": key, "max_context_length": maximal,
            "loaded_instances": [{"id": i, "config": {"context_length": k}} for i, k in geladen],
            "capabilities": {"vision": sehen, **({"reasoning": {"allowed_options": denken}} if denken else {})}}


class LMStudio(unittest.TestCase):
    def setUp(self):
        self.server = HTTPServer(("127.0.0.1", 0), Server)
        self.server.ladezeit = 0
        self.server.log, self.server.wahl = [], {"finish_reason": "stop", "message": {"content": '{"x": 1}'}}
        self.host = f"http://127.0.0.1:{self.server.server_port}"
        threading.Thread(target=self.server.serve_forever, args=(0.01,), daemon=True).start()
        m._BEREIT.clear()
        m.GELADEN.clear()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def modelle(self, *liste):
        self.server.liste = {"models": list(liste)}

    def pfade(self):
        return [pfad.rsplit("/", 1)[-1] for pfad, _ in self.server.log]

    def frage(self, key="gemma", **k):
        return m.fragen("p", SCHEMA, key, self.host, **k)

    def test_laedt_nur_einmal(self):
        self.modelle(eintrag("gemma"))
        b.ask_text("p", SCHEMA, "gemma", self.host)
        b.ask_vision("p", [Image.new("RGB", (10, 10))], SCHEMA, "gemma", self.host)
        self.assertEqual(auswertung.ask_model(auswertung.PROMPT + "x" * auswertung.MAX_PART, SCHEMA, "gemma", self.host), {"x": 1})
        self.assertEqual(self.pfade(), ["load", "completions", "completions", "completions"])
        self.assertEqual(self.server.log[0][1], {"model": "gemma", "context_length": m.KONTEXT})
        self.assertTrue(self.server.log[2][1]["messages"][0]["content"][1]["image_url"]["url"].startswith("data:image/jpeg;base64,"))
        m.aufraeumen(self.host)
        self.assertEqual(self.server.liste["models"][0]["loaded_instances"], [])

    def test_meldet_sofort_was_geladen_ist(self):
        self.modelle(eintrag("gemma"), eintrag("offen", [("offen", 20000)]))
        stand = []
        with mock.patch.object(m, "beim_laden", lambda: stand.append((list(m.GELADEN), self.pfade()))):
            self.frage()
            self.frage("offen")
        self.assertEqual(stand, [(["gemma"], ["load"])])        # vor der ersten Frage und nur, was neu geladen ist

    def test_abbruch_beim_laden(self):
        """LM Studio lädt nach einem Abbruch weiter. Dann wüsste niemand, dass das Modell im Speicher liegt."""
        self.modelle(eintrag("gemma"))
        self.server.ladezeit = 0.5
        vorher = signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))
        self.addCleanup(signal.signal, signal.SIGTERM, vorher)
        threading.Timer(0.2, os.kill, (os.getpid(), signal.SIGTERM)).start()
        with self.assertRaises(SystemExit):
            self.frage()
        self.assertEqual(self.pfade(), ["load", "unload"])
        self.assertEqual((self.server.liste["models"][0]["loaded_instances"], m.GELADEN), ([], []))

    def test_geladenes_mit_genug_kontext_wird_genutzt(self):
        self.modelle(eintrag("gemma", [("gemma", 4096), ("gemma:2", 32768)]))
        self.frage()
        self.assertEqual(self.pfade(), ["completions"])
        self.assertEqual(self.server.log[0][1]["model"], "gemma:2")
        m.aufraeumen(self.host)      # hat jemand anderes geladen, bleibt also
        self.assertEqual(len(self.server.liste["models"][0]["loaded_instances"]), 2)

    def test_zu_kleiner_kontext_wird_ersetzt_nicht_verdoppelt(self):
        self.modelle(eintrag("gemma", [("gemma", 4096)]), eintrag("anderes", [("anderes", 4096)]))
        self.frage()
        self.assertEqual(self.pfade(), ["unload", "load", "completions"])
        self.assertEqual([len(e["loaded_instances"]) for e in self.server.liste["models"]], [1, 1])

    def test_anderes_modell_ersetzt_das_eigene_nicht_das_fremde(self):
        self.modelle(eintrag("gemma"), eintrag("qwen"), eintrag("fremd", [("fremd", 20000)]))
        self.frage()
        self.frage("qwen")
        self.assertEqual([len(e["loaded_instances"]) for e in self.server.liste["models"]], [0, 1, 1])
        self.assertEqual(m.GELADEN, ["qwen"])

    def test_inzwischen_entladen(self):
        self.modelle(eintrag("gemma"))
        self.frage()
        self.server.liste["models"][0]["loaded_instances"] = []
        self.assertEqual(self.frage(), {"x": 1})
        self.assertEqual(self.pfade(), ["load", "completions", "completions", "load", "completions"])

    def test_nachdenken(self):
        for denken, wert, token in ((["off", "on"], "none", 600), (["low", "medium", "high"], "low", 2600), (None, None, 600)):
            with self.subTest(denken):
                m._BEREIT.clear()
                self.modelle(eintrag("gemma", [("gemma", 20000)], denken=denken))
                self.frage()
                daten = self.server.log[-1][1]
                self.assertEqual((daten.get("reasoning_effort"), daten["max_tokens"]), (wert, token))

    def test_ohne_bildverstaendnis(self):
        self.modelle(eintrag("gemma", sehen=False))
        with self.assertRaisesRegex(m.ModellFehler, "keine Bilder"):
            b.web_image("Suppe", "gemma", self.host)
        self.assertIsNone(b.original_photo(None, [Path(__file__)], [], "Suppe", "gemma", self.host))
        self.assertEqual(self.frage(), {"x": 1})        # Text geht trotzdem

    def test_verstaendliche_fehler(self):
        self.modelle(eintrag("klein", maximal=4096), eintrag("gemma", [("gemma", 20000)]))
        for key, text in (("fehlt", "fehlt das Modell"), ("klein", "zu kleines Kontextfenster")):
            with self.assertRaisesRegex(m.ModellFehler, text):
                self.frage(key)
        with self.assertRaisesRegex(m.RezeptFehler, "nicht erreichbar"):
            auswertung.ask_model("p", SCHEMA, "gemma", "http://127.0.0.1:9")
        self.server.wahl = {"finish_reason": "length", "message": {"content": '{"x"'}}
        with self.assertRaises(m.ZuLang):
            auswertung.ask_model("p", SCHEMA, "gemma", self.host)
        self.server.wahl = {"finish_reason": "stop", "message": {"content": "hallo"}}
        with self.assertRaisesRegex(m.ModellFehler, "verwertbare"):
            self.frage()
        self.server.liste = {"error": "Unexpected endpoint"}
        with self.assertRaisesRegex(m.ModellFehler, "zu alt"):
            m.modelle(self.host)

    def test_modell_aussuchen(self):
        self.modelle(eintrag("a"), eintrag("b", [("b", 4096)]), eintrag("e", typ="embedding"))
        self.assertEqual(m.aussuchen(self.host + "/v1/"), "b")
        self.modelle(eintrag("a"), eintrag("b"))
        with self.assertRaisesRegex(m.ModellFehler, "a, b"):
            m.aussuchen(self.host)
        self.modelle(eintrag("a"), eintrag("klein", maximal=2048))
        self.assertEqual(m.aussuchen(self.host), "a")


if __name__ == "__main__":
    unittest.main()
