"""Ein Eingang für alles, was sich lesen lässt: Dateien, Kochvideos und Rezeptseiten. Mac-App, Web-App und Terminal nutzen ihn."""
import tempfile
from dataclasses import dataclass
from pathlib import Path

import auswertung
import links
import modell
import videos
import webseiten


@dataclass
class Optionen:
    modell: str
    lmstudio: str = modell.ADRESSE
    seiten: str | None = None               # nur diese Seiten einer PDF
    ablage: Path = Path.home() / ".cache" / "rezept2tandoor"       # hier liegen Whisper-Modell und das neueste yt-dlp
    whisper: str = videos.WHISPER
    cookies: Path | None = None             # cookies.txt für Videos, die eine Anmeldung brauchen
    browser: str | None = None              # oder die Anmeldung aus diesem Browser übernehmen
    max_minuten: int = videos.MAX_MINUTEN
    aktualisieren: bool = True              # yt-dlp einmal am Tag erneuern


def auswerten(quelle, optionen, melden=lambda text: None):
    """quelle ist ein Link oder eine Liste zusammengehöriger Dateien. Rückgabe wie auswertung.process(), dazu, welches Modell gelesen hat."""
    return [{**ergebnis, "modell": optionen.modell} for ergebnis in _lesen(quelle, optionen, melden)]


def _lesen(quelle, optionen, melden):
    if not isinstance(quelle, str):
        return auswertung.process(quelle, optionen, melden)
    if not links.plattform(quelle):
        return webseiten.auswerten(quelle, optionen, melden)
    with tempfile.TemporaryDirectory(prefix="rezeptvideo-", ignore_cleanup_errors=True) as ordner:
        return videos.auswerten(quelle, Path(ordner), optionen, melden)
