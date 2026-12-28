"""Liest die Aufträge der Reihe nach im Hintergrund. Ist LM Studio nicht erreichbar, warten sie, bis der Rechner wieder läuft."""
import shutil
import sys
import threading
import traceback
import uuid
from types import SimpleNamespace

import bilder
import modell
import rezept2tandoor as r
import videos

WARTEN = 30             # Sekunden bis zum nächsten Versuch, wenn LM Studio nicht erreichbar ist
ENTLADEN_NACH = 300     # so lange bleibt das Modell nach dem letzten Rezept im Speicher


class Arbeiter(threading.Thread):
    def __init__(self, speicher, konfig):
        super().__init__(daemon=True, name="arbeiter")
        self.speicher, self.konfig = speicher, konfig
        self._signal, self._ende = threading.Event(), False

    def wecken(self):
        self._signal.set()

    def beenden(self):
        self._ende = True
        self._signal.set()

    def run(self):
        while not self._ende:
            self._signal.clear()
            try:
                auftrag = self.speicher.naechster()
                pause = self.bearbeiten(auftrag) if auftrag else ENTLADEN_NACH
            except Exception:       # der Hintergrund darf nicht stehen bleiben
                traceback.print_exc()
                pause = WARTEN
            if pause and not self._ende and not self._signal.wait(pause) and not auftrag:
                modell.aufraeumen(self.konfig.lmstudio)
        modell.aufraeumen(self.konfig.lmstudio)

    def modellfehler(self):
        """Warum LM Studio gerade nicht hilft, sonst ein leerer Text."""
        try:
            modell.modelle(self.konfig.lmstudio)
            return ""
        except modell.ModellFehler as e:
            return str(e)

    def bearbeiten(self, auftrag):
        """Gibt zurück, wie lange bis zum nächsten Auftrag zu warten ist."""
        kennung = auftrag["id"]
        fehler = self.modellfehler()
        if fehler:
            self.speicher.setzen(kennung, meldung=f"Wartet auf LM Studio. {fehler}")
            return WARTEN
        self.speicher.setzen(kennung, stand="laeuft", meldung="Wird gelesen")
        try:
            ergebnisse = self.lesen(auftrag)
        except r.RezeptFehler as e:
            fehler = self.modellfehler()
            if fehler:      # mittendrin ausgegangen: später noch einmal
                self.speicher.setzen(kennung, stand="wartet", meldung=f"Wartet auf LM Studio. {fehler}")
                return WARTEN
            self.speicher.setzen(kennung, stand="fehler", meldung=str(e))
            return 0
        except Exception as e:
            traceback.print_exc()
            self.speicher.setzen(kennung, stand="fehler", meldung=f"Unerwarteter Fehler: {type(e).__name__}: {e}")
            return 0
        finally:
            shutil.rmtree(self.speicher.pfad(kennung) / "video", ignore_errors=True)
        if not self.speicher.pfad(kennung).is_dir():        # inzwischen gelöscht
            return 0
        rezepte = []
        for ergebnis in ergebnisse:
            foto, eintrag = ergebnis.pop("photo"), {**ergebnis, "id": uuid.uuid4().hex, "bild": 0, "versand": None,
                                                    "kochbuch": auftrag["optionen"].get("kochbuch")}
            if foto:
                self.speicher.bild(kennung, eintrag["id"]).write_bytes(foto)
                eintrag["bild"] = 1
            rezepte.append(eintrag)
        self.speicher.setzen(kennung, stand="fertig", meldung="", rezepte=rezepte)
        return 0

    def lesen(self, auftrag):
        kennung, ordner = auftrag["id"], self.speicher.pfad(auftrag["id"])

        def melden(text):
            self.speicher.setzen(kennung, meldung=text)

        try:
            name = self.speicher.einstellung("modell") or modell.aussuchen(self.konfig.lmstudio)
        except modell.ModellFehler as e:
            raise r.RezeptFehler(str(e).replace("mit --modell und einem von diesen Namen", "in den Einstellungen. Zur Wahl stehen"))
        daten = self.konfig.daten
        args = SimpleNamespace(modell=name, lmstudio=self.konfig.lmstudio, seiten=auftrag["optionen"].get("seiten"),
                               whisper=self.konfig.whisper, whisper_ablage=daten / "whisper", cookies=daten / "cookies.txt",
                               ytdlp=daten / "yt-dlp", max_minuten=self.konfig.max_minuten)
        if auftrag["link"]:
            if self.konfig.ytdlp_aktualisieren:
                melden("Video wird geladen")
                videos.aktualisieren(args.ytdlp)
            (ordner / "video").mkdir(exist_ok=True)
            ergebnisse = videos.auswerten(auftrag["link"], ordner / "video", args, melden)
        else:
            ergebnisse = r.process([ordner / d for d in auftrag["dateien"]], args)
        if self.speicher.einstellung("bildersuche", False):
            self.bilder_suchen(ergebnisse, args, melden)
        return ergebnisse

    def bilder_suchen(self, ergebnisse, args, melden):
        gebremst = {}
        for ergebnis in (e for e in ergebnisse if not e["photo"]):
            melden("Bild wird im Netz gesucht")
            try:
                foto, quelle = bilder.web_image(ergebnis["recipe"]["name"], args.modell, args.lmstudio, True, gebremst)
            except (bilder.OhneNetz, bilder.QuelleFehler, modell.ModellFehler) as e:
                print(f"Bildersuche: {e}", file=sys.stderr, flush=True)
                continue
            if foto:
                ergebnis["photo"], ergebnis["photo_source"] = foto, quelle
