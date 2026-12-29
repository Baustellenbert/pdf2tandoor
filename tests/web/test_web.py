"""Tests für die Web-App gegen nachgebaute Server. Brauchen die Pakete aus web/requirements.txt.

Aufruf im Projektordner: python -m unittest discover tests/web
"""
import base64
import copy
import io
import json
import re
import sys
import tempfile
import time
import unittest
import zipfile
from pathlib import Path
from unittest import mock

import av
import numpy
from fastapi.testclient import TestClient
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import modell  # noqa: E402
import nachbau  # noqa: E402
import quellen  # noqa: E402
import videos  # noqa: E402
import webseiten  # noqa: E402
from modell import RezeptFehler  # noqa: E402
import tandoor as t  # noqa: E402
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
        for pfad, methoden in self.app.openapi()["paths"].items():
            for methode in methoden:
                if not pfad.startswith("/api/") or (methode.upper(), pfad) in offen:
                    continue
                geprueft += 1
                with self.subTest(f"{methode} {pfad}"):
                    self.assertEqual(self.netz.request(methode, re.sub(r"{\w+}", "1", pfad)).status_code, 401)
        self.assertGreaterEqual(geprueft, 30)
        self.assertTrue(any("/tandoor/" in p for p in self.app.openapi()["paths"]))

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
        self.assertEqual(self.netz.post("/api/links", json={"text": "http://192.168.1.5/reel/1"}).status_code, 422)

    def test_mehrere_links(self):
        text = f"{REEL}\nhttps://youtu.be/abcdefghijk, https://www.tiktok.com/@a/video/123\nSchau mal: https://rezepte.example/suppe"
        self.assertIn("4 Links", self.netz.post("/api/links", json={"text": text, "liste": True}).json()["meldung"])
        self.assertIn("schon in der Liste", self.netz.post("/api/links", json={"text": text + "\nhttps://rezepte.example/b", "liste": True}).json()["meldung"])
        self.assertEqual(len(self.netz.get("/api/auftraege").json()["auftraege"]), 5)
        viele = "\n".join(f"https://rezepte.example/{n}" for n in range(51))
        self.assertEqual(self.netz.post("/api/links", json={"text": viele, "liste": True}).status_code, 422)

    def test_geteilt_zaehlt_nur_ein_link(self):
        self.netz.post("/api/links", json={"text": f"{REEL} https://werbung.example/x"})
        self.assertEqual(len(self.netz.get("/api/auftraege").json()["auftraege"]), 1)

    def test_vorhandenes_rezept_wird_gezeigt(self):
        self.tandoor.rezepte[7] = nachbau.tandoor_rezept(7, "Kartoffel-Suppe", [nachbau.zutat(1, 1, "Kartoffeln", 500.0, "g")])
        self.tandoor.rezepte[8] = {"name": "Karottensuppe"}
        pfad = self.rezept_anlegen("Kartoffelsuppe")
        gefunden, = self.netz.get(pfad + "/vorhandene").json()
        self.assertEqual((gefunden["id"], gefunden["gleich"], gefunden["zutaten"], gefunden["schritte"]), (7, False, ["500 g Kartoffeln"], ["Kochen."]))
        self.assertEqual(gefunden["adresse"], f"{self.tandoor.adresse}/recipe/7")
        self.assertTrue(self.netz.get("/api/auftraege").json()["auftraege"][0]["rezepte"][0]["schon_da"])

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

    def test_beantwortete_hinweise(self):
        """Ist eine unsichere Zahl beantwortet, verschwinden Hinweis und Ausschnitt. Der Rest bleibt."""
        pfad = self.rezept_anlegen()
        _, _, _, auftrag, kennung = pfad.split("/")
        stellen = [{"hinweis": h, "alt": "1", "neu": "7", "zeile": "1 EL Öl", "nummer": 0} for h in ("A", "B")]
        self.app.state.speicher.rezept_aendern(auftrag, kennung, hints=["A", "B", "C"], berichtigt=["D"], stellen=stellen)
        rezept = self.netz.get(pfad).json()["recipe"]
        self.assertEqual(self.netz.put(pfad, json={"recipe": rezept, "erledigt": ["A"]}).status_code, 200)
        neu = self.netz.get(pfad).json()
        self.assertEqual((neu["hints"], neu["berichtigt"], neu["stellen"]), (["B", "C"], ["D"], stellen[1:]))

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

    def test_protokoll_mit_gleichen_namen(self):
        """So schreibt es Tandoor 2.7.9. Von gleichen Namen im Paket legt es den ersten an, wenn es ihn noch nicht gab."""
        text = ("4 - A \n5 - Doppelt \n6 - Doppelt \n7 - Kartoffelsuppe \n8 - Suppe, klar \n9 - Suppe, klar \n10 - Suppe \n\n"
                "The following recipes were ignored because they already existed: Doppelt, Kartoffelsuppe, Suppe, klar\n\nImported 4 recipes.\n")
        namen = ["A", "Doppelt", "Doppelt", "Kartoffelsuppe", "Suppe, klar", "Suppe, klar", "Suppe"]
        self.assertEqual([neu for _, _, neu in t.protokoll_lesen(text, namen)[0]], [True, True, False, False, True, False, True])
        self.assertEqual([neu for *_, neu in t.protokoll_lesen("1 - A\n2 - A\nSchon da: A, A\n0 neu", ["A", "A"])[0]], [False, False])

    def test_zwei_gleichnamige_rezepte(self):
        for _ in range(2):
            self.rezept_anlegen("Suppe", kochbuch="Omas")
        antwort = self.netz.post("/api/senden", json={}).json()
        self.assertEqual(antwort, {"neu": 1, "vorhanden": ["Suppe"], "fehler": []})

    def test_mehrzahl_kommt_an(self):
        """Kennt Tandoor nur „Zwiebeln“, bleibt es dabei, sonst entstünde dort eine zweite Zutat."""
        pfad = self.rezept_anlegen("Salat")
        rezept = self.netz.get(pfad).json()["recipe"]
        rezept["steps"][0]["ingredients"] = [{"food": {"name": n, "plural_name": m}, "unit": {"name": "Dose", "plural_name": "Dosen"}, "amount": 2, "note": "", "is_header": False,
                                              "no_amount": False} for n, m in (("Zwiebel", "Zwiebeln"), ("Gurke", "Gurken"))]
        self.assertEqual(self.netz.put(pfad, json={"recipe": rezept}).status_code, 200)
        gespeichert = self.netz.get(pfad).json()["recipe"]["steps"][0]["ingredients"]
        self.assertEqual([(z["food"]["name"], z["food"]["plural_name"], z["unit"]["plural_name"]) for z in gespeichert], [("Zwiebel", "Zwiebeln", "Dosen"), ("Gurke", "Gurken", "Dosen")])
        self.tandoor.foods.append(nachbau.lebensmittel(1, "Zwiebeln"))
        self.assertEqual(self.netz.post("/api/senden", json={}).json()["neu"], 1)
        zutaten = next(iter(self.tandoor.rezepte.values()))["steps"][0]["ingredients"]
        self.assertEqual([(z["food"]["name"], z["food"]["plural_name"]) for z in zutaten], [("Zwiebeln", None), ("Gurke", "Gurken")])
        self.assertEqual(self.netz.get(pfad).json()["recipe"]["steps"][0]["ingredients"][0]["food"]["name"], "Zwiebel")
        rezept["steps"][0]["ingredients"][0]["food"]["plural_name"] = "x" * 129
        self.assertEqual(self.netz.put(pfad, json={"recipe": rezept}).status_code, 422)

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
        rezept = self.netz.get(f"/api/rezepte/{auftrag['id']}/{auftrag['rezepte'][0]['id']}").json()
        self.assertEqual((rezept["berichtigt"], rezept["stellen"]), ([], []))

    def test_ausschnitte_liegen_neben_der_datenbank(self):
        stelle = {"hinweis": "Zahl bitte prüfen", "alt": "125", "neu": "175", "zeile": "125 g Mehl", "bild": base64.b64encode(jpeg("125 g Mehl")).decode()}
        ergebnis = {"recipe": {"name": "Kuchen", "steps": []}, "photo": None, "photo_source": None, "hints": [stelle["hinweis"]], "berichtigt": [],
                    "stellen": [stelle], "tag_info": "", "modell": "gemma"}
        with mock.patch("quellen.auswerten", return_value=[ergebnis]):
            self.netz.post("/api/dateien", files={"dateien": ("seite.jpg", jpeg("x"))})
            auftrag, = self.warten()
        pfad = f"/api/rezepte/{auftrag['id']}/{auftrag['rezepte'][0]['id']}"
        self.assertEqual(self.netz.get(pfad).json()["stellen"], [{"hinweis": "Zahl bitte prüfen", "alt": "125", "neu": "175", "zeile": "125 g Mehl", "nummer": 0}])
        self.assertEqual(self.netz.get(pfad + "/ausschnitt/0").content, jpeg("125 g Mehl"))
        self.assertEqual(self.netz.get(pfad + "/ausschnitt/1").status_code, 404)
        self.netz.cookies.clear()
        self.assertEqual(self.netz.get(pfad + "/ausschnitt/0").status_code, 401)

    def test_video_wird_gelesen(self):
        """Ein echtes Video mit Ton und eingeblendetem Text. Nachgebaut sind Plattform, Whisper und Modell."""
        def laden(link, ordner, *_):
            (ordner / "vorschau.jpg").write_bytes(jpeg("250 g Nudeln"))
            nachbau.video(ordner / "video.mp4", [Image.open(io.BytesIO(jpeg(text))) for text in ("250 g Nudeln", "3 EL Olivenöl")])
            return {"title": "Schnelle Nudeln", "description": "Nudeln für 2 #lecker"}, [ordner / "video.mp4"], ordner / "vorschau.jpg"

        with mock.patch.object(videos, "laden", laden), mock.patch.object(videos, "abhoeren", lambda *_: "Die Nudeln zehn Minuten kochen."):
            self.netz.post("/api/links", json={"text": REEL})
            auftrag, = self.warten()
        gelesen = next(f for f in self.lm.fragen if "Texte aus dem Video" in f)
        for stueck in ("Schnelle Nudeln", "Nudeln für 2", "Die Nudeln zehn Minuten kochen.", "250 g Nudeln", "3 EL Olivenöl", "=== Im Bild ==="):
            self.assertIn(stueck, gelesen)
        rezept = self.netz.get(f"/api/rezepte/{auftrag['id']}/{auftrag['rezepte'][0]['id']}").json()
        self.assertEqual(rezept["recipe"]["source_url"], REEL)
        self.assertGreater(rezept["bild"], 0)
        self.assertEqual(rezept["hints"], [])
        self.assertEqual([p.name for p in self.app.state.speicher.pfad(auftrag["id"]).iterdir()], [f"{auftrag['rezepte'][0]['id']}.jpg"])

    def test_rezeptseite_wird_gelesen(self):
        seite = webseiten.Seite("https://rezepte.example/nudeln", "Nudeln mit Tomaten", "Nudeln mit Tomaten\n\nZutaten\n250 g Nudeln\n3 EL Olivenöl\n\nZubereitung\n"
                                "Nudeln 10 Minuten kochen.\nMit Olivenöl mischen.", {"portionen": 6, "portionen_einheit": "Portionen"})
        with mock.patch.object(webseiten, "lesen", return_value=seite):
            self.netz.post("/api/links", json={"text": "Lecker: https://rezepte.example/nudeln?utm_source=x"})
            auftrag, = self.warten()
        rezept = self.netz.get(f"/api/rezepte/{auftrag['id']}/{auftrag['rezepte'][0]['id']}").json()
        self.assertEqual((auftrag["titel"], rezept["recipe"]["source_url"], rezept["recipe"]["servings"]), ("Rezept von rezepte.example", seite.link, 6))
        self.assertEqual(rezept["hints"], [])

    def test_nur_zu_sehen_ist_kein_rezept(self):
        """Was allein das Modell im Bild zu sehen glaubt, belegt keine Zutat."""
        with mock.patch.object(videos, "laden", lambda *_: ({"title": "Tanz", "description": "Haha"}, [], None)):
            self.netz.post("/api/links", json={"text": REEL})
            auftrag, = self.warten("fehler")
        self.assertIn("kein Rezept", auftrag["meldung"])

    def test_video_ohne_rezept(self):
        self.lm.rezepte = []
        with mock.patch.object(videos, "laden", lambda *_: ({"title": "Tanz", "description": "Haha"}, [], None)):
            self.netz.post("/api/links", json={"text": REEL})
            auftrag, = self.warten("fehler")
        self.assertIn("kein Rezept", auftrag["meldung"])

    def test_neu_lesen_und_tauschen(self):
        self.tandoor.rezepte[1] = {"name": "Nudeln mit Tomaten"}
        with mock.patch.object(videos, "laden", lambda *_: ({"title": "Nudeln", "description": "250 g Nudeln, 3 EL Olivenöl"}, [], None)), \
                mock.patch.object(self.app.state.arbeiter.push, "senden") as nachricht:
            self.netz.post("/api/links", json={"text": REEL})
            auftrag, = self.warten()
            self.assertTrue(auftrag["rezepte"][0]["schon_da"])
            self.assertEqual(nachricht.call_args.args[0], "Rezept ist fertig")
            erste = auftrag["rezepte"][0]["id"]
            self.assertEqual(self.netz.get(f"/api/rezepte/{auftrag['id']}/{erste}").json()["modell"], "probe")
            self.netz.post(f"/api/auftraege/{auftrag['id']}/neu-lesen", json={"modell": "probe"})
            auftrag, = self.warten()
            zweite = auftrag["rezepte"][0]["id"]
            self.assertNotEqual(erste, zweite)
            self.assertEqual(self.netz.get(f"/api/rezepte/{auftrag['id']}/{zweite}").json()["andere_fassung"], "probe")
            self.assertEqual(self.netz.post(f"/api/auftraege/{auftrag['id']}/tauschen").json()["rezept"], erste)
            # Findet das andere Modell nichts, bleibt die bisherige Fassung
            self.lm.rezepte = []
            self.netz.post(f"/api/auftraege/{auftrag['id']}/neu-lesen", json={"modell": "probe"})
            auftrag, = self.warten()
        self.assertEqual(auftrag["rezepte"][0]["id"], erste)
        self.assertIn("Neu lesen hat nicht geklappt", auftrag["meldung"])

    def test_wartet_auf_lm_studio(self):
        """Der Rechner mit LM Studio ist aus: Der Auftrag scheitert nicht, sondern kommt dran, sobald er läuft."""
        richtig, self.konfig.lmstudio = self.konfig.lmstudio, "http://127.0.0.1:9"
        with mock.patch.object(videos, "laden", lambda *_: ({"title": "Nudeln", "description": "250 g Nudeln, 3 EL Olivenöl"}, [], None)):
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
            video = Path(ordner) / "video.mp4"
            nachbau.video(video, [Image.new("RGB", (320, 240), "red")])
            self.assertEqual(videos.spuren([video])[1:], (video, video))
            self.assertAlmostEqual(len(decode_audio(str(video))) / 16000, 2, delta=0.2)

    def test_getrennte_dateien(self):
        """YouTube liefert Bild und Ton getrennt. Hat das Video selbst Ton, zählt der und nicht die Musik daneben."""
        with tempfile.TemporaryDirectory() as ordner:
            musik, stumm, laut = (Path(ordner) / f"video.{name}.mp4" for name in ("a", "b", "c"))
            rot = [Image.new("RGB", (320, 240), "red")]
            nachbau.video(stumm, rot, ton=False)
            nachbau.video(laut, rot)
            with av.open(str(musik), "w") as datei:
                spur = datei.add_stream("aac", rate=16000, layout="mono")
                rahmen = av.AudioFrame.from_ndarray(numpy.zeros((1, 16000), "float32"), format="fltp", layout="mono")
                rahmen.sample_rate = 16000
                datei.mux(spur.encode(rahmen))
                datei.mux(spur.encode())
            self.assertEqual(videos.spuren([musik, stumm])[1:], (stumm, musik))
            self.assertEqual(videos.spuren([musik, laut])[1:], (laut, laut))
            self.assertEqual(len(videos.einzelbilder(stumm, Path(ordner) / "bilder", 2)), 2)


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
            nachbau.video(f"{quelle}/nudeln.mp4", [Image.new("RGB", (320, 240), "red")], ton=False)
            args = quellen.Optionen("m", ablage=Path(ziel))
            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Still, directory=quelle))
            threading.Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.server_close)
            self.addCleanup(server.shutdown)
            adresse = f"http://127.0.0.1:{server.server_port}/nudeln.mp4"
            with mock.patch.dict("os.environ", {"NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"}):
                angaben, dateien, _ = videos.laden(adresse, Path(ziel), args)
                self.assertEqual(angaben["title"], "nudeln")
                dauer, bild, ton = videos.spuren(dateien)
                self.assertEqual((round(dauer), bild, ton), (2, dateien[0], None))
                with self.assertRaises(RezeptFehler):
                    videos.laden(adresse.replace("nudeln", "fehlt"), Path(ziel) / "leer", args)
        json.dumps(angaben)


if __name__ == "__main__":
    unittest.main()
