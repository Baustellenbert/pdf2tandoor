"""Tests für die Engine, wie die Mac-App sie startet: als eigenes Programm, das je Zeile ein JSON ausgibt. Nur LM Studio und der Hub sind nachgebaut."""
import base64
import hashlib
import io
import json
import os
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

from PIL import Image

ENGINE = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ENGINE))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import nachbau  # noqa: E402
import videos  # noqa: E402
import vorlagen  # noqa: E402
from test_web import jpeg  # noqa: E402

TEXT = "Nudeln mit Tomaten\nZutaten\n250 g Nudeln\n3 EL Olivenöl\nZubereitung\nNudeln 10 Minuten kochen.\nMit Olivenöl mischen."


class _LMStudio(nachbau._LMStudio):
    """Lädt das Modell erst auf Anfrage und schreibt Bildausschnitte wirklich ab, wie abschreiben(Text) sie lesen soll."""
    def do_GET(self):
        s = self.server
        self.antworten(200, {"models": [{"type": "llm", "key": "probe", "max_context_length": 32768, "capabilities": {"vision": True},
                                         "loaded_instances": [{"id": i, "config": {"context_length": 32768}} for i in s.geladen]}]})

    def do_POST(self):
        s = self.server
        if self.path.endswith("/load"):
            s.laedt.set()
            time.sleep(s.ladezeit)
            s.geladen.append("probe")
            return self.antworten(200, {"instance_id": "probe"})
        if self.path.endswith("/unload"):
            s.geladen.remove(json.loads(self.inhalt())["instance_id"])
            return self.antworten(200, {})
        super().do_POST()

    def inhalt(self):
        daten = super().inhalt()
        self.frage = json.loads(daten)
        return daten

    def antworten(self, code, daten):
        frage = getattr(self, "frage", {})
        if "messages" in frage and list(frage["response_format"]["json_schema"]["schema"]["properties"]) == ["text"]:
            bild = base64.b64decode(frage["messages"][0]["content"][1]["image_url"]["url"].partition(",")[2])
            gelesen = " ".join(k[4] for k in sorted(vorlagen.recognize(Image.open(io.BytesIO(bild)))))
            daten = {"choices": [{"finish_reason": "stop", "message": {"content": json.dumps({"text": self.server.abschreiben(gelesen)})}}]}
        super().antworten(code, daten)


class Engine(unittest.TestCase):
    def setUp(self):
        self.lm = nachbau._starten(_LMStudio, fragen=[], rezepte=[nachbau.REZEPT], geladen=[], laedt=threading.Event(), ladezeit=0, abschreiben=lambda text: text)
        self.addCleanup(self.lm.server_close)
        self.addCleanup(self.lm.shutdown)
        ordner = tempfile.TemporaryDirectory()
        self.addCleanup(ordner.cleanup)
        self.ordner = Path(ordner.name)

    def starten(self, *quellen, lmstudio=None):
        return subprocess.Popen([sys.executable, "-B", str(ENGINE / "rezept2tandoor.py"), "--json", "--zusammen", "--modell", "probe",
                                 "--lmstudio", lmstudio or self.lm.adresse, "--ablage", str(self.ordner), "--", *map(str, quellen)],
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def lesen(self, *quellen, **angaben):
        lauf = self.starten(*quellen, **angaben)
        zeilen = [json.loads(zeile) for zeile in lauf.communicate(timeout=120)[0].splitlines()]
        self.assertEqual(lauf.returncode, 1 if "error" in zeilen[-1] else 0)
        return zeilen

    def datei(self, name, inhalt):
        pfad = self.ordner / name
        pfad.write_bytes(inhalt.encode() if isinstance(inhalt, str) else inhalt)
        return pfad

    def test_text(self):
        *davor, antwort = self.lesen(self.datei("eingefügt.txt", "\ufeff" + TEXT.replace("\n", "\r\n")))
        self.assertEqual([s["name"] for s in (r["recipe"] for r in antwort["results"])], ["Nudeln mit Tomaten"])
        self.assertEqual(antwort["results"][0]["hints"], [])
        self.assertIn(TEXT, self.lm.fragen[0])
        # Das geladene Modell steht sofort da, vor der ersten Frage, und am Ende noch einmal
        self.assertEqual([z for z in davor if "geladen" in z], [{"geladen": ["probe"]}])
        self.assertEqual(antwort["geladen"], ["probe"])

    def test_fehler_haben_eine_art(self):
        gut = self.datei("gut.txt", TEXT)
        for quelle, lmstudio, art, text in ((self.datei("kurz.txt", "Nudeln kochen."), None, "kein_rezept", "zu kurz"),
                                            (gut, "http://127.0.0.1:9", "modell", "nicht erreichbar"),
                                            (self.datei("leer.jpg", jpeg("")), None, "kein_rezept", "Kein lesbarer Text"),
                                            (self.ordner / "fehlt.txt", None, None, "lässt sich nicht lesen")):
            with self.subTest(quelle.name, art=art):
                antwort = self.lesen(quelle, lmstudio=lmstudio)[-1]
                self.assertEqual(antwort.get("art"), art)
                self.assertIn(text, antwort["error"])
        self.lm.rezepte = []
        antwort = self.lesen(gut)[-1]
        self.assertEqual((antwort["art"], "results" in antwort), ("kein_rezept", False))

    def test_abbruch_waehrend_das_modell_laedt(self):
        self.lm.ladezeit = 1
        lauf = self.starten(self.datei("gut.txt", TEXT))
        self.assertTrue(self.lm.laedt.wait(60))
        lauf.send_signal(signal.SIGTERM)
        letzte = json.loads(lauf.communicate(timeout=30)[0].splitlines()[-1])
        self.assertEqual((letzte, lauf.returncode), ({"error": "Abgebrochen", "geladen": []}, 1))
        self.assertEqual(self.lm.geladen, [])

    def test_im_terminal(self):
        self.lm.abschreiben = lambda text: text.replace("250", "260").replace("mischem", "mischen")
        lauf = subprocess.run([sys.executable, "-B", str(ENGINE / "rezept2tandoor.py"), "--lmstudio", self.lm.adresse, "--ohne-netz", "-o", str(self.ordner),
                               str(self.datei("gut.txt", TEXT)), str(self.datei("seite.jpg", jpeg(TEXT.replace("mischen", "mischem")))),
                               str(self.datei("kurz.txt", "Nudeln"))], capture_output=True, text=True, timeout=120)
        self.assertEqual(lauf.returncode, 1)        # eine der drei Dateien ging nicht
        for zeile in ("2 Rezept(e) geschrieben", "  Lesefehler berichtigt: „mischem“ zu „mischen“", "  ! Zahl bitte prüfen: „250“ könnte auch „260“ heißen"):
            self.assertIn(zeile, lauf.stdout)
        self.assertNotIn("geladen", lauf.stdout)
        self.assertIn("zu kurz", lauf.stderr)
        self.assertEqual(self.lm.geladen, [])       # am Ende aufgeräumt

    def test_foto_mit_unsicherer_zahl(self):
        """Ein gezeichnetes Foto mit echter Texterkennung. Das Modell liest eine Zahl anders und ein Wort besser."""
        self.lm.abschreiben = lambda text: text.replace("250", "260").replace("mischem", "mischen")
        ergebnis, = self.lesen(self.datei("seite.jpg", jpeg(TEXT.replace("mischen", "mischem"))))[-1]["results"]
        self.assertEqual(ergebnis["hints"], ["Zahl bitte prüfen: „250“ könnte auch „260“ heißen"])
        self.assertEqual(ergebnis["berichtigt"], ["Lesefehler berichtigt: „mischem“ zu „mischen“"])
        stelle, = ergebnis["stellen"]
        bild = Image.open(io.BytesIO(base64.b64decode(stelle.pop("bild"))))
        self.assertEqual(stelle, {"hinweis": ergebnis["hints"][0], "alt": "250", "neu": "260", "zeile": "250 g Nudeln"})
        self.assertEqual(bild.format, "JPEG")
        self.assertLessEqual(bild.width, 900)
        self.assertIn("250 g Nudeln", " ".join(k[4] for k in sorted(vorlagen.recognize(bild))))


class _Hub(nachbau._Basis):
    """So viel von Hugging Face, wie ein Download braucht."""
    protocol_version = "HTTP/1.1"
    DATEIEN = {"config.json": b"{}", "model.bin": bytes(40_000_000), "README.md": b"x"}

    def do_GET(self, nur_kopf=False):
        pfad = self.path.partition("?")[0]
        if pfad.startswith("/api/"):
            inhalt = json.dumps([{"type": "file", "path": n, "size": len(d), "oid": hashlib.sha1(d).hexdigest()} for n, d in self.DATEIEN.items()]
                                if "/tree/" in pfad else {"id": "a/b", "sha": "a" * 40, "siblings": []}).encode()
        else:
            inhalt = self.DATEIEN[pfad.rpartition("/")[2]]
            self.server.geholt.append(pfad.rpartition("/")[2])
        self.send_response(200)
        for name, wert in (("Content-Type", "application/json"), ("Content-Length", len(inhalt)), ("X-Repo-Commit", "a" * 40),
                           ("ETag", f'"{hashlib.sha1(inhalt).hexdigest()}"')):
            self.send_header(name, str(wert))
        self.end_headers()
        for anfang in range(0, 0 if nur_kopf else len(inhalt), 5_000_000):
            try:
                self.wfile.write(inhalt[anfang:anfang + 5_000_000])
            except ConnectionError:         # abgebrochen
                return
            time.sleep(self.server.pause if len(inhalt) > 100 else 0)

    def do_HEAD(self):
        self.do_GET(nur_kopf=True)


class WhisperLaden(unittest.TestCase):
    def setUp(self):
        self.hub = nachbau._starten(_Hub, geholt=[], pause=0.6)
        self.addCleanup(self.hub.server_close)
        self.addCleanup(self.hub.shutdown)
        ordner = tempfile.TemporaryDirectory()
        self.addCleanup(ordner.cleanup)
        self.ordner = ordner.name
        for flicken in (mock.patch("huggingface_hub.constants.ENDPOINT", self.hub.adresse),
                        mock.patch("huggingface_hub.constants.HUGGINGFACE_CO_URL_TEMPLATE", self.hub.adresse + "/{repo_id}/resolve/{revision}/{filename}"),
                        mock.patch.dict(os.environ, {"NO_PROXY": "127.0.0.1", "no_proxy": "127.0.0.1"})):
            flicken.start()
            self.addCleanup(flicken.stop)

    def laden(self):
        self.stand = []
        return Path(videos.whisper_laden("a/b", self.ordner, lambda text, anteil=None: self.stand.append((text, anteil))))

    def test_fortschritt_nur_beim_ersten_mal(self):
        ordner = self.laden()
        self.assertEqual((ordner / "model.bin").stat().st_size, 40_000_000)
        self.assertNotIn("README.md", self.hub.geholt)
        anteile = [anteil for _, anteil in self.stand]
        self.assertGreater(len(anteile), 2)
        self.assertEqual((anteile, anteile[-1]), (sorted(anteile), 1))
        self.assertTrue(self.stand[-1][0].endswith("40 von 40 MB"))
        self.assertEqual((self.laden(), self.stand), (ordner, []))
        self.assertEqual(videos.whisper_laden(str(ordner), None, None), str(ordner))        # ein eigener Ordner bleibt, wie er ist

    def test_ohne_netz_reicht_was_da_ist(self):
        ordner = self.laden()
        with mock.patch("huggingface_hub.constants.ENDPOINT", "http://127.0.0.1:9"):
            self.assertEqual(self.laden(), ordner)

    def test_abbruch_laedt_nicht_bis_zum_ende(self):
        self.hub.pause = 2
        vorher = signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))
        self.addCleanup(signal.signal, signal.SIGTERM, vorher)
        threading.Timer(1, os.kill, (os.getpid(), signal.SIGTERM)).start()
        anfang = time.monotonic()
        with self.assertRaises(SystemExit):
            self.laden()
        self.assertLess(time.monotonic() - anfang, 10)      # bis zum Ende wären es 16 Sekunden


if __name__ == "__main__":
    unittest.main()
