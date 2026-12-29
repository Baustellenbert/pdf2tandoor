"""Tests für alles rund um Rezepte, die schon in Tandoor sind, und für die Benachrichtigungen."""
import base64
import http.server
import json
import os
import subprocess
import sys
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

import http_ece
import nachbau
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec
from test_web import Grundlage as WebGrundlage

import naehrwerte
import ordnung
from tandoor import Tandoor, aehnlichkeit

WURZEL = Path(__file__).resolve().parent.parent.parent
KALORIEN = {"id": 1, "name": "Calories", "unit": "kcal", "fdc_id": 1008}


class Sammlung(WebGrundlage):
    arbeiten = False

    def setUp(self):
        super().setUp()
        self.anmelden()

    def aufgabe(self, pfad, daten=None):
        antwort = self.netz.post(f"/api/tandoor/{pfad}", json=daten)
        self.assertEqual(antwort.status_code, 200, antwort.text)
        ende = time.monotonic() + 20
        while time.monotonic() < ende:
            stand = self.netz.get(f"/api/tandoor/aufgaben/{antwort.json()['aufgabe']}").json()
            if stand["fertig"]:
                return stand
            time.sleep(0.02)
        self.fail("Aufgabe wird nicht fertig")

    def test_naehrwerte_vorschlagen_aendert_nichts(self):
        self.tandoor.rezepte[1] = nachbau.tandoor_rezept(1, "Nudeln", [nachbau.zutat(1, 11, "Nudeln", 250.0, "g"), nachbau.zutat(2, 12, "Olivenöl", 3.0, "EL")])
        with mock.patch.object(nachbau, "aus_schema", self.antwort):
            stand = self.aufgabe("rezepte/1/naehrwerte/vorschlag")
        self.assertEqual(stand["fehler"], "")
        vorschlag = stand["ergebnis"]
        self.assertEqual([(z["name"], z["fdc_id"]) for z in vorschlag["zutaten"]], [("Nudeln", 4), ("Olivenöl", 3)])
        self.assertEqual([(g["name"], g["einheit"], g["gramm"]) for g in vorschlag["gewichte"]], [("Olivenöl", "EL", 10)])
        self.assertEqual(vorschlag["neue_arten"], ["Kalorien", "Fett", "Kohlenhydrate", "Eiweiß"])
        self.assertEqual((self.tandoor.geschrieben, self.tandoor.arten), ([], []))

    @staticmethod
    def antwort(schema, prompt):
        felder = schema["properties"]["zeilen"]["items"]["properties"]
        if "suche" in felder:
            return {"zeilen": [{"nummer": 1, "suche": "pasta dry"}, {"nummer": 2, "suche": "olive oil"}]}
        return {"zeilen": [{"nummer": n, **({"wahl": 1} if "wahl" in felder else {"gramm": 10})} for n in range(1, schema["properties"]["zeilen"]["minItems"] + 1)]}

    def test_naehrwerte_setzen_laesst_vorhandenes_stehen(self):
        self.tandoor.arten.append(KALORIEN)
        self.tandoor.rezepte[1] = nachbau.tandoor_rezept(1, "Nudeln", [
            nachbau.zutat(1, 11, "Nudeln", 250.0, "g", werte=[1]), nachbau.zutat(2, 12, "Zwiebel", 1.0), nachbau.zutat(3, 13, "Milch", 100.0, "ml", umrechnungen=["g"])])
        stand = self.aufgabe("rezepte/1/naehrwerte", {"zutaten": [{"food": 11, "fdc_id": 4}, {"food": 12, "fdc_id": 3}], "gewichte": [
            {"food": 12, "zutaten": [2], "gramm": 80}, {"food": 13, "zutaten": [3], "gramm": 1}]})
        self.assertEqual(len(stand["ergebnis"]["hinweise"]), 1)
        self.assertIn("Nudeln", stand["ergebnis"]["hinweise"][0])
        self.assertEqual([p for p, _ in self.tandoor.geschrieben], ["/api/food/12/fdc/", "/api/ingredient/2/", "/api/unit-conversion/"])
        umrechnung = self.tandoor.geschrieben[-1][1]
        self.assertEqual((umrechnung["base_unit"]["name"], umrechnung["converted_amount"], umrechnung["converted_unit"]["name"]), ("Stück", 80, "g"))
        self.assertEqual(self.netz.post("/api/tandoor/rezepte/1/naehrwerte", json={"zutaten": [], "gewichte": [{"food": 1, "zutaten": [1], "gramm": 0}]}).status_code, 422)

    def test_grenze_der_datenbank(self):
        self.tandoor.fdc_grenze = True
        self.tandoor.rezepte[1] = nachbau.tandoor_rezept(1, "Nudeln", [nachbau.zutat(1, 11, "Nudeln", 250.0, "g")])
        self.assertIn("FDC_API_KEY", self.aufgabe("rezepte/1/naehrwerte/vorschlag")["fehler"])

    def test_pruefung(self):
        self.tandoor.rezepte.update({
            1: nachbau.tandoor_rezept(1, "Kartoffelsuppe", [nachbau.zutat(1, 1, "2 EL Zucker", 0.0), nachbau.zutat(2, 2, "Zwiebel", 1.0, "Stück")]),
            2: nachbau.tandoor_rezept(2, "Kartoffel-Suppe", [nachbau.zutat(3, 3, "Zwiebeln", 1.0, "Stk")], keywords=[{"name": "Import 1"}]),
            3: nachbau.tandoor_rezept(3, "Tee", [nachbau.zutat(4, 4, "Wasser", None, no_amount=True)], image="/x.jpg", keywords=[{"name": "Getränk"}])})
        stand = self.aufgabe("pruefung")["ergebnis"]
        self.assertEqual(self.netz.get("/api/tandoor/pruefung").json(), stand)
        funde = {r["id"]: {f["art"] for f in r["funde"]} for r in stand["rezepte"]}
        self.assertEqual(stand["anzahl"], 3)
        self.assertEqual(set(funde), {1, 2})
        self.assertLessEqual({"doppelt", "menge", "bild", "tags"}, funde[1])
        self.assertIn("tags", funde[2])     # das Schlagwort setzt Tandoors Import, es zählt nicht
        self.assertEqual((stand["zutaten"], stand["einheiten"]), ([["Zwiebel", "Zwiebeln"]], [["Stk", "Stück"]]))
        self.assertEqual(self.tandoor.geschrieben, [])

    def test_ein_rezept_und_nicht_eingerichtet(self):
        self.tandoor.rezepte[1] = nachbau.tandoor_rezept(1, "Suppe &amp; Brot")
        rezept = self.netz.get("/api/tandoor/rezepte/1").json()
        self.assertIn("zeichen", {f["art"] for f in rezept["funde"]})
        self.assertEqual(self.netz.get("/api/tandoor/rezepte/1/bild").status_code, 404)
        self.konfig.tandoor_url = ""
        self.assertEqual(self.netz.post("/api/tandoor/pruefung").status_code, 409)

    def test_bild_verraet_den_token_nicht(self):
        """Liegt das Bild auf einem fremden Speicher, geht die Anfrage ohne Token hinaus."""
        self.tandoor.rezepte[1] = nachbau.tandoor_rezept(1, "Suppe", image="https://speicher.example/a.jpg")
        with Tandoor(self.tandoor.adresse, "token") as t, mock.patch("tandoor.httpx.get") as fremd:
            fremd.return_value = mock.Mock(status_code=200, content=b"bild")
            self.assertEqual(t.bild(1), b"bild")
        self.assertNotIn("headers", fremd.call_args.kwargs)


class Regeln(unittest.TestCase):
    def test_aehnlichkeit(self):
        self.assertEqual(aehnlichkeit("Kartoffel-Suppe", "kartoffelsuppe"), 1)
        self.assertLess(aehnlichkeit("Kartoffelsuppe", "Karottensuppe"), 0.85)
        self.assertGreater(aehnlichkeit("Omas Kartoffelsuppe", "Kartoffelsuppe"), 0.85)

    def test_vorhandene_naehrwertart_wird_verknuepft_aber_keine_in_kj(self):
        t = mock.Mock()
        t.alle.side_effect = lambda pfad: [{"id": 1, "name": "Energie", "unit": "kJ", "fdc_id": None}, {"id": 2, "name": "Protein", "unit": "g", "fdc_id": None}] if "property" in pfad else []
        g = naehrwerte.Grundlage(t)
        self.assertEqual([a.get("id") for a in g.fehlend], [None, None, 2])
        self.assertEqual([a["id"] for a in g.arten], [2])

    def test_einheiten(self):
        self.assertEqual(ordnung.einheit("Esslöffel"), ordnung.einheit("EL"))
        self.assertNotEqual(ordnung.einheit("TL"), ordnung.einheit("EL"))

    def test_schnittstelle_der_mac_app(self):
        server = nachbau.tandoor()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        server.rezepte[7] = nachbau.tandoor_rezept(7, "Kartoffel-Suppe")

        def fragen(aufgabe, daten, token="token"):
            lauf = subprocess.run([sys.executable, str(WURZEL / "rezept2tandoor.py"), "--tandoor", aufgabe], input=json.dumps(daten), capture_output=True, text=True,
                                  env={**os.environ, "TANDOOR_URL": server.adresse, "TANDOOR_TOKEN": token, "NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"})
            return json.loads(lauf.stdout.splitlines()[-1])

        self.assertEqual([r["id"] for r in fragen("vorhandene", {"namen": ["Kartoffelsuppe"]})["ergebnis"]["Kartoffelsuppe"]], [7])
        self.assertEqual(fragen("pruefung", {})["ergebnis"]["anzahl"], 1)
        self.assertIn("Token", fragen("rezept", {"id": 7}, "falsch")["error"])


class Benachrichtigung(WebGrundlage):
    arbeiten = False

    def test_kommt_an_und_nur_das_handy_kann_sie_lesen(self):
        """Ein echter Versand an einen nachgebauten Zusteller. Danach meldet der, dass das Handy abgemeldet ist."""
        empfangen, codes = [], [201, 410]

        class Zusteller(http.server.BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_POST(self):
                empfangen.append((dict(self.headers), self.rfile.read(int(self.headers["Content-Length"]))))
                self.send_response(codes.pop(0))
                self.end_headers()

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Zusteller)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        handy, geheimnis = ec.generate_private_key(ec.SECP256R1()), os.urandom(16)
        punkt = handy.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
        push = self.app.state.arbeiter.push
        push.anmelden({"endpoint": f"http://127.0.0.1:{server.server_port}/abo", "keys": {
            "p256dh": base64.urlsafe_b64encode(punkt).decode().rstrip("="), "auth": base64.urlsafe_b64encode(geheimnis).decode().rstrip("=")}})
        with mock.patch.dict("os.environ", {"NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"}):
            push.senden("Fertig", "Käsekuchen", "/#/rezept/a/b")
            kopf, inhalt = empfangen[0]
            self.assertNotIn("Käsekuchen".encode(), inhalt)
            self.assertEqual(json.loads(http_ece.decrypt(inhalt, private_key=handy, auth_secret=geheimnis)),
                             {"titel": "Fertig", "text": "Käsekuchen", "ziel": "/#/rezept/a/b"})
            self.assertIn(push.oeffentlicher_schluessel(), next(w for k, w in kopf.items() if k.lower() == "authorization"))
            push.senden("Noch eine", "")
            push.senden("Geht an niemanden mehr", "")
        self.assertEqual(len(empfangen), 2)

    def test_an_und_abmelden(self):
        self.anmelden()
        abo = {"endpoint": "https://zusteller.example/1", "keys": {"p256dh": "a", "auth": "b"}}
        self.assertEqual(self.netz.put("/api/push", json={**abo, "endpoint": "http://zusteller.example"}).status_code, 422)
        for _ in range(2):
            self.netz.put("/api/push", json=abo)
        self.assertEqual(self.app.state.speicher.einstellung("push_abos"), [abo])
        self.assertEqual(self.netz.get("/api/push").json(), self.netz.get("/api/push").json())
        self.netz.post("/api/push/abmelden", json=abo)
        self.assertEqual(self.app.state.speicher.einstellung("push_abos"), [])


if __name__ == "__main__":
    unittest.main()
