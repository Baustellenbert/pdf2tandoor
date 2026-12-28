"""Tests für die Web-App gegen nachgebaute Server. Brauchen die Pakete aus web/requirements.txt und ffmpeg.

Aufruf im Projektordner: python -m unittest discover tests/web
"""
import copy
import io
import json
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import modell  # noqa: E402
import nachbau  # noqa: E402
import videos  # noqa: E402
from web import tandoor as t  # noqa: E402
from web.server import Konfig, erstellen  # noqa: E402

REEL = "https://www.instagram.com/reel/abc/"


def schrift(groesse=48):
    """Eine Schrift des Systems, die von Pillow kennt keine Umlaute."""
    for name in ("LiberationSans-Regular.ttf", "DejaVuSans.ttf", "Arial.ttf"):
        try:
            return ImageFont.truetype(name, groesse)
        except OSError:
            pass
    raise RuntimeError("Für die Tests der Texterkennung fehlt eine Schrift, z. B. aus dem Paket fonts-liberation")


def jpeg(text="", groesse=(720, 1280)):
    bild = Image.new("RGB", groesse, "white")
    ImageDraw.Draw(bild).multiline_text((40, 300), text, fill="black", font=schrift(), spacing=24)
    puffer = io.BytesIO()
    bild.save(puffer, "JPEG")
    return puffer.getvalue()


class Grundlage(unittest.TestCase):
    arbeiten = True

    def setUp(self):
        modell._BEREIT.clear()
        self.lm, self.tandoor = nachbau.lmstudio(), nachbau.tandoor()
        self.addCleanup(self.lm.server_close)
        self.addCleanup(self.lm.shutdown)
        self.addCleanup(self.tandoor.server_close)
        self.addCleanup(self.tandoor.shutdown)
        ordner = tempfile.TemporaryDirectory()
        self.addCleanup(ordner.cleanup)
        self.daten = Path(ordner.name)
        self.konfig = Konfig(passwort="geheim", daten=self.daten, lmstudio=self.lm.adresse, tandoor_url=self.tandoor.adresse, tandoor_token="token",
                             ytdlp_aktualisieren=False)
        self.app = erstellen(self.konfig, self.arbeiten)
        self.netz = TestClient(self.app)
        self.netz.__enter__()
        self.addCleanup(self.netz.__exit__, None, None, None)

    def anmelden(self):
        self.assertEqual(self.netz.post("/api/anmelden", json={"passwort": "geheim"}).status_code, 200)

    def warten(self, stand="fertig"):
        ende = time.monotonic() + 60
        while time.monotonic() < ende:
            auftraege = self.netz.get("/api/auftraege").json()["auftraege"]
            if auftraege and all(a["stand"] == stand for a in auftraege):
                return auftraege
            time.sleep(0.05)
        self.fail(f"nicht {stand}: {auftraege}")

    def rezept_anlegen(self, name="Suppe", kochbuch=None, foto=None):
        speicher = self.app.state.speicher
        auftrag = speicher.anlegen(name)
        rezept = {"name": name, "description": "", "keywords": [], "working_time": 1, "waiting_time": 0, "internal": True, "nutrition": None, "servings": 2,
                  "servings_text": "", "source_url": REEL, "steps": [{"name": "", "instruction": "Kochen.", "time": 0, "order": 0, "show_as_header": False,
                                                                      "show_ingredients_table": True, "ingredients": []}]}
        kennung = f"r-{name}"
        if foto:
            speicher.bild(auftrag, kennung).write_bytes(foto)
        speicher.setzen(auftrag, stand="fertig", rezepte=[{"id": kennung, "recipe": rezept, "photo_source": None, "hints": [], "tag_info": "",
                                                           "bild": 1 if foto else 0, "versand": None, "kochbuch": kochbuch}])
        return f"/api/rezepte/{auftrag}/{kennung}"


class Zugriff(Grundlage):
    arbeiten = False

    def test_ohne_anmeldung_geht_nichts(self):
        offen = {("POST", "/api/anmelden"), ("POST", "/api/abmelden")}
        geprueft = 0
        for route in self.app.routes:
            for router_route in getattr(getattr(route, "original_router", None), "routes", [route]):
                pfad = getattr(router_route, "path", "")
                for methode in getattr(router_route, "methods", None) or ():
                    if not pfad.startswith("/api/") or (methode, pfad) in offen or methode == "HEAD":
                        continue
                    geprueft += 1
                    with self.subTest(f"{methode} {pfad}"):
                        self.assertEqual(self.netz.request(methode, pfad.replace("{", "").replace("}", "")).status_code, 401)
        self.assertGreaterEqual(geprueft, 15)

    def test_passwort_und_abmelden(self):
        self.assertEqual(self.netz.post("/api/anmelden", json={"passwort": "falsch"}).status_code, 403)
        self.assertEqual(self.netz.get("/api/auftraege").status_code, 401)
        self.anmelden()
        self.assertEqual(self.netz.get("/api/auftraege").status_code, 200)
        self.netz.post("/api/abmelden")
        self.assertEqual(self.netz.get("/api/auftraege").status_code, 401)

    def test_sperre_nach_vielen_versuchen(self):
        for _ in range(10):
            self.netz.post("/api/anmelden", json={"passwort": "falsch"})
        self.assertEqual(self.netz.post("/api/anmelden", json={"passwort": "geheim"}).status_code, 429)

    def test_neues_passwort_beendet_alte_anmeldungen(self):
        self.anmelden()
        anderes = TestClient(erstellen(Konfig(**{**vars(self.konfig), "passwort": "neu"}), False), cookies=dict(self.netz.cookies))
        self.assertEqual(anderes.get("/api/auftraege").status_code, 401)

    def test_teilen_schluessel_darf_nur_hinzufuegen(self):
        kopf = {"Authorization": f"Bearer {self.app.state.speicher.geheimnis('teilen_schluessel')}"}
        self.assertEqual(self.netz.post("/api/links", json={"text": REEL}, headers=kopf).status_code, 200)
        self.assertEqual(self.netz.get("/api/auftraege", headers=kopf).status_code, 401)
        self.assertEqual(self.netz.post("/api/links", json={"text": REEL}, headers={"Authorization": "Bearer falsch"}).status_code, 401)
        self.assertEqual(self.netz.post("/api/links", json={"text": REEL}, headers={"Authorization": "Bearer "}).status_code, 401)

    def test_huelle_ist_ohne_anmeldung_da(self):
        for pfad in ("/", "/app.js", "/sw.js", "/manifest.webmanifest", "/symbol-512.png"):
            self.assertEqual(self.netz.get(pfad).status_code, 200, pfad)
        self.assertEqual(self.netz.get("/manifest.webmanifest").json()["share_target"]["action"], "/teilen")

    def test_teilen_ohne_service_worker(self):
        antwort = self.netz.post("/teilen", data={"text": f"Lecker {REEL}?igsh=1"}, follow_redirects=False)
        self.assertEqual(antwort.status_code, 303)
        self.assertIn("geteilt=https%3A%2F%2Fwww.instagram.com%2Freel%2Fabc%2F", antwort.headers["location"])


class Liste(Grundlage):
    arbeiten = False

    def setUp(self):
        super().setUp()
        self.anmelden()

    def test_link_doppelt_und_fremd(self):
        erster = self.netz.post("/api/links", json={"text": f"Schau: {REEL}?igsh=1"}).json()
        zweiter = self.netz.post("/api/links", json={"text": f"{REEL}?igsh=2"}).json()
        self.assertEqual(erster["id"], zweiter["id"])
        self.assertEqual(self.netz.post("/api/links", json={"text": "https://example.org/reel/1"}).status_code, 422)

    def test_dateien(self):
        bild = ("a.jpg", b"x", "image/jpeg")
        zusammen = self.netz.post("/api/dateien", files=[("dateien", bild), ("dateien", ("../../b.PNG", b"y")), ("dateien", ("c.pdf", b"z"))]).json()
        self.assertEqual(len(zusammen["ids"]), 2)
        einzeln = self.netz.post("/api/dateien", files=[("dateien", bild), ("dateien", bild)], data={"zusammen": "false"}).json()
        self.assertEqual(len(einzeln["ids"]), 2)
        self.assertEqual(self.netz.post("/api/dateien", files=[("dateien", ("x.exe", b"z"))]).status_code, 422)
        auftrag = self.app.state.speicher.auftrag(zusammen["ids"][1])
        self.assertEqual(auftrag["dateien"], ["01.jpg", "02.png"])
        self.assertEqual((self.app.state.speicher.pfad(auftrag["id"]) / "02.png").read_bytes(), b"y")
        self.netz.delete(f"/api/auftraege/{auftrag['id']}")
        self.assertFalse(self.app.state.speicher.pfad(auftrag["id"]).exists())

    def test_aendern_behaelt_quelle_und_nummeriert(self):
        pfad = self.rezept_anlegen()
        rezept = self.netz.get(pfad).json()["recipe"]
        rezept["steps"].append(copy.deepcopy(rezept["steps"][0]))
        rezept["steps"][1]["ingredients"] = [{"food": {"name": "Salz"}, "unit": None, "amount": 1, "note": "", "is_header": False, "no_amount": False}]
        rezept.update(name="Rote Suppe", source_url="https://boese.example")
        self.assertEqual(self.netz.put(pfad, json={"recipe": rezept, "kochbuch": " Omas "}).status_code, 200)
        neu = self.netz.get(pfad).json()
        self.assertEqual((neu["recipe"]["name"], neu["recipe"]["source_url"], neu["kochbuch"]), ("Rote Suppe", REEL, "Omas"))
        self.assertEqual([s["order"] for s in neu["recipe"]["steps"]], [0, 1])
        self.assertEqual(neu["recipe"]["steps"][1]["ingredients"][0]["order"], 0)
        rezept["steps"] = []
        self.assertEqual(self.netz.put(pfad, json={"recipe": rezept}).status_code, 422)

    def test_bild(self):
        pfad = self.rezept_anlegen()
        self.assertEqual(self.netz.get(pfad + "/bild").status_code, 404)
        erste = self.netz.put(pfad + "/bild", files={"datei": ("x.jpg", jpeg())}).json()["bild"]
        self.assertEqual(self.netz.get(pfad + "/bild").headers["content-type"], "image/jpeg")
        self.netz.delete(pfad + "/bild")
        self.assertLess(self.netz.get(pfad).json()["bild"], 0)
        self.assertGreater(self.netz.put(pfad + "/bild", files={"datei": ("x.jpg", jpeg())}).json()["bild"], erste)
        self.assertEqual(self.netz.put(pfad + "/bild", files={"datei": ("x.jpg", b"kein Bild")}).status_code, 422)

    def test_cookies(self):
        self.assertEqual(self.netz.put("/api/cookies", files={"datei": ("c.txt", b"quatsch")}).status_code, 422)
        self.assertEqual(self.netz.put("/api/cookies", files={"datei": ("c.txt", b"# Netscape HTTP Cookie File\n")}).status_code, 200)
        self.assertEqual((self.daten / "cookies.txt").stat().st_mode & 0o777, 0o600)
        self.assertTrue(self.netz.get("/api/einstellungen").json()["cookies"])


class Senden(Grundlage):
    arbeiten = False

    def setUp(self):
        super().setUp()
        self.anmelden()

    def test_senden_mit_kochbuch_und_nur_einmal(self):
        self.rezept_anlegen("Suppe", kochbuch="Omas", foto=jpeg())
        self.rezept_anlegen("Salat")
        antwort = self.netz.post("/api/senden", json={}).json()
        self.assertEqual(antwort, {"neu": 2, "vorhanden": [], "fehler": []})
        namen = {r["name"]: i for i, r in self.tandoor.rezepte.items()}
        self.assertEqual({n: self.tandoor.rezepte[i]["mit_bild"] for n, i in namen.items()}, {"Suppe": True, "Salat": False})
        self.assertEqual(self.tandoor.rezepte[namen["Suppe"]]["source_url"], REEL)
        self.assertEqual((self.tandoor.buecher, self.tandoor.eintraege), ({1: "Omas"}, [(1, namen["Suppe"])]))
        self.netz.post("/api/senden", json={})
        self.assertEqual(self.tandoor.importe, 1)

    def test_vorhandener_name_und_umbenennen(self):
        self.tandoor.rezepte[99] = {"name": "Suppe"}
        pfad = self.rezept_anlegen("Suppe")
        self.assertEqual(self.netz.post("/api/senden", json={}).json()["vorhanden"], ["Suppe"])
        self.assertTrue(self.netz.get(pfad).json()["gesendet"])
        rezept = self.netz.get(pfad).json()["recipe"]
        self.assertFalse(self.netz.put(pfad, json={"recipe": {**rezept, "name": "Neue Suppe"}}).json()["gesendet"])
        self.assertEqual(self.netz.post("/api/senden", json={}).json()["neu"], 1)

    def test_zu_grosses_paket_geht_in_haelften(self):
        rauschen = io.BytesIO()
        Image.effect_noise((600, 600), 90).convert("RGB").save(rauschen, "JPEG")
        self.tandoor.grenze = int(len(rauschen.getvalue()) * 1.5)
        for name in ("A", "B", "C"):
            self.rezept_anlegen(name, foto=rauschen.getvalue())
        self.assertEqual(self.netz.post("/api/senden", json={}).json()["neu"], 3)
        self.assertEqual(self.tandoor.importe, 3)

    def test_falscher_token_und_nicht_eingerichtet(self):
        self.rezept_anlegen()
        self.konfig.tandoor_token = "falsch"
        self.assertIn("Token", self.netz.post("/api/senden", json={}).json()["fehler"][0])
        self.konfig.tandoor_url = ""
        self.assertEqual(self.netz.post("/api/senden", json={}).status_code, 409)

    def test_zip(self):
        self.assertEqual(self.netz.get("/api/zip").status_code, 404)
        self.rezept_anlegen("Käse & Brot")
        with zipfile.ZipFile(io.BytesIO(self.netz.get("/api/zip").content)) as z:
            self.assertEqual(z.namelist(), ["kaese-brot.zip"])

    def test_protokoll(self):
        eintraege, fehler = t.protokoll_lesen("1 - Suppe\n2 - Rote Suppe\nSchon da: Rote Suppe\n1 neu", ["Suppe", "Rote Suppe"])
        self.assertEqual((eintraege, fehler), ([(1, "Suppe", True), (2, "Rote Suppe", False)], ""))
        self.assertEqual(t.protokoll_lesen("2 importiert", ["A", "B"])[0], [(0, "A", True), (0, "B", True)])
        self.assertIn("ERROR x", t.protokoll_lesen("1 - A\nERROR x\n1 importiert", ["A", "B"])[1])

    def test_pakete(self):
        self.assertEqual([len(p) for p in t.pakete([0] * 23)], [10, 10, 3])
        self.assertEqual(t.pakete([6_000_000, 6_000_000, 1]), [[0], [1, 2]])


class Lesen(Grundlage):
    def setUp(self):
        super().setUp()
        self.anmelden()

    def test_foto_wird_gelesen(self):
        """Mit echter Texterkennung, nur das Modell ist nachgebaut."""
        text = "Nudeln mit Tomaten\nZutaten\n250 g Nudeln\n3 EL Olivenöl\nZubereitung\nNudeln 10 Minuten kochen.\nMit Olivenöl mischen."
        self.netz.post("/api/dateien", files={"dateien": ("seite.jpg", jpeg(text))})
        auftrag, = self.warten()
        self.assertEqual(auftrag["rezepte"][0]["name"], "Nudeln mit Tomaten")
        gelesen = next(f for f in self.lm.fragen if "Inhalt des Dokuments" in f)
        self.assertIn("250 g Nudeln", gelesen)
        self.assertIn("3 EL Olivenöl", gelesen)

    def test_video_wird_gelesen(self):
        """Ein echtes Video mit Ton und eingeblendetem Text. Nachgebaut sind Plattform, Whisper und Modell."""
        def laden(link, ordner, *_):
            for i, text in enumerate(["250 g Nudeln", "3 EL Olivenöl"]):
                (ordner / f"{i}.jpg").write_bytes(jpeg(text))
            subprocess.run(["ffmpeg", "-loglevel", "error", "-framerate", "0.5", "-i", str(ordner / "%d.jpg"), "-f", "lavfi", "-i", "sine=duration=4",
                            "-r", "10", "-pix_fmt", "yuv420p", "-shortest", str(ordner / "video.mp4")], check=True)
            return {"title": "Schnelle Nudeln", "description": "Nudeln für 2 #lecker"}, ordner / "video.mp4", ordner / "0.jpg"

        with mock.patch.object(videos, "laden", laden), mock.patch.object(videos, "abhoeren", lambda *_: "Die Nudeln zehn Minuten kochen."):
            self.netz.post("/api/links", json={"text": REEL})
            auftrag, = self.warten()
        gelesen = next(f for f in self.lm.fragen if "Texte aus dem Video" in f)
        for stueck in ("Schnelle Nudeln", "Nudeln für 2", "Die Nudeln zehn Minuten kochen.", "250 g Nudeln", "3 EL Olivenöl"):
            self.assertIn(stueck, gelesen)
        rezept = self.netz.get(f"/api/rezepte/{auftrag['id']}/{auftrag['rezepte'][0]['id']}").json()
        self.assertEqual(rezept["recipe"]["source_url"], REEL)
        self.assertGreater(rezept["bild"], 0)
        self.assertEqual(rezept["hints"], [])
        self.assertFalse((self.app.state.speicher.pfad(auftrag["id"]) / "video").exists())

    def test_video_ohne_rezept(self):
        self.lm.rezepte = []
        with mock.patch.object(videos, "laden", lambda *_: ({"title": "Tanz", "description": "Haha"}, None, None)):
            self.netz.post("/api/links", json={"text": REEL})
            auftrag, = self.warten("fehler")
        self.assertIn("kein Rezept", auftrag["meldung"])

    def test_wartet_auf_lm_studio(self):
        """Der Rechner mit LM Studio ist aus: Der Auftrag scheitert nicht, sondern kommt dran, sobald er läuft."""
        richtig, self.konfig.lmstudio = self.konfig.lmstudio, "http://127.0.0.1:9"
        with mock.patch.object(videos, "laden", lambda *_: ({"title": "Nudeln", "description": "250 g Nudeln, 3 EL Olivenöl"}, None, None)):
            self.netz.post("/api/links", json={"text": REEL})
            time.sleep(0.5)
            auftrag, = self.warten("wartet")
            self.assertIn("Wartet auf LM Studio", auftrag["meldung"])
            self.konfig.lmstudio = richtig
            self.app.state.arbeiter.wecken()
            self.warten()


class Ton(unittest.TestCase):
    def test_ton_eines_videos_laesst_sich_oeffnen(self):
        """Ohne Whisper-Modell, aber mit dem Paket: Passt die Version von PyAV nicht, fiele der Ton sonst still aus."""
        from faster_whisper.audio import decode_audio
        with tempfile.TemporaryDirectory() as ordner:
            video = f"{ordner}/video.mp4"
            subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=duration=2:size=320x240:rate=5", "-f", "lavfi", "-i",
                            "sine=duration=2", "-pix_fmt", "yuv420p", video], check=True)
            self.assertEqual(videos.spuren(video)[1:], (True, True))
            self.assertAlmostEqual(len(decode_audio(video)) / 16000, 2, delta=0.2)


class Herunterladen(unittest.TestCase):
    """yt-dlp selbst, gegen einen Ordner auf einem lokalen Server."""

    def test_laden_und_laenge(self):
        import functools
        import http.server
        import threading

        class Still(http.server.SimpleHTTPRequestHandler):
            def log_message(self, *_):
                pass

        with tempfile.TemporaryDirectory() as quelle, tempfile.TemporaryDirectory() as ziel:
            subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=duration=2:size=320x240:rate=5", f"{quelle}/nudeln.mp4"], check=True)
            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Still, directory=quelle))
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.server_close)
            self.addCleanup(server.shutdown)
            adresse = f"http://127.0.0.1:{server.server_port}/nudeln.mp4"
            with mock.patch.dict("os.environ", {"NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"}):
                angaben, video, _ = videos.laden(adresse, Path(ziel))
                self.assertEqual(angaben["title"], "nudeln")
                dauer, bild, ton = videos.spuren(video)
                self.assertEqual((round(dauer), bild, ton), (2, True, False))
                with self.assertRaises(videos.r.RezeptFehler):
                    videos.laden(adresse.replace("nudeln", "fehlt"), Path(ziel) / "leer")
        json.dumps(angaben)


if __name__ == "__main__":
    unittest.main()
