"""Rezepte von Webseiten. recipe-scrapers versteht mehrere hundert Rezeptseiten und alle, die ihre Rezepte für Suchmaschinen auszeichnen.

Was die Seite selbst angibt (Portionen, Zeiten), gilt. Das Modell zerlegt nur noch die Zutaten und wird wie bei Dokumenten geprüft.
Nach außen geht nur der Abruf der Seite und ihres Bildes.
"""
import io
import re
from dataclasses import dataclass, field

from PIL import Image

import auswertung
import bilder
import links
import netz
from modell import KeinInternet, KeinRezept, RezeptFehler
from zutaten import written_out

BROWSER = {"User-Agent": "Mozilla/5.0 (compatible; Rezept-Import)"}
MAX_SEITE = 8_000_000       # Bytes
EINHEITEN = {"servings": "Portionen", "serving": "Portionen", "items": "Stück", "item": "Stück"}


@dataclass
class Seite:
    link: str
    name: str
    text: str
    angaben: dict = field(default_factory=dict)     # Felder wie in auswertung.SCHEMA, die die Seite selbst nennt
    bild: str | None = None


def auswerten(link, args, melden=lambda text: None):
    """Liest das Rezept einer Webseite. Rückgabe wie auswertung.process()."""
    melden("Seite wird geladen")
    return als_rezept(lesen(link), args, melden)


def lesen(link, versuche=2):
    from recipe_scrapers import scrape_html
    name = links.host(link).removeprefix("www.")
    try:
        html = netz.fetch(link, MAX_SEITE, versuche, BROWSER).decode(errors="replace")
    except netz.OhneNetz:
        raise KeinInternet(f"Keine Verbindung zu {name}. Prüf, ob du im Internet bist und der Link stimmt, und versuch es dann noch einmal.")
    except netz.QuelleFehler as e:
        raise RezeptFehler(f"Die Seite {name} lässt sich nicht laden: {e}")
    try:
        inhalt = scrape_html(html, org_url=link, supported_only=False)
    except Exception:       # die Bibliothek wirft je nach Seite ganz verschiedene Fehler
        inhalt = None
    zutaten, schritte = _feld(inhalt, "ingredients", []), _feld(inhalt, "instructions_list", [])
    if not zutaten or not schritte:
        raise KeinRezept(f"Auf der Seite von {name} steht kein lesbares Rezept. Siehst du dort eins, mach ein Bildschirmfoto davon und füge es ein.")
    titel = _feld(inhalt, "title", "Rezept")
    angaben = _angaben(inhalt)
    gruppen = [(g.purpose, g.ingredients) for g in _feld(inhalt, "ingredient_groups", [])] or [(None, zutaten)]
    zeilen = [titel, "", _feld(inhalt, "description", ""), "",
              *([f"{angaben['portionen']} {angaben['portionen_einheit']}"] if "portionen" in angaben else []),
              *(f"{art}: {angaben[feld]} min" for art, feld in (("Arbeitszeit", "arbeitszeit_min"), ("Wartezeit", "wartezeit_min")) if angaben.get(feld)),
              "", "Zutaten"]
    for zweck, eintraege in gruppen:
        zeilen += ([f"{zweck.strip(': ')}:"] if zweck else []) + [written_out(" ".join(z.split())) for z in eintraege]
    zeilen += ["", "Zubereitung", *(s.strip() for s in schritte if s.strip())]
    return Seite(link, titel, re.sub(r"\n{3,}", "\n\n", "\n".join(zeilen)), angaben, _feld(inhalt, "image"))


def _feld(inhalt, name, sonst=None):
    """Eine Angabe der Seite. Fehlt sie, meldet recipe-scrapers das je nach Seite mit ganz verschiedenen Fehlern."""
    try:
        return getattr(inhalt, name)() or sonst
    except Exception:
        return sonst


def _angaben(inhalt):
    angaben = {}
    portionen = re.match(r"(\d+)\s*(\w*)", _feld(inhalt, "yields", ""))
    if portionen and int(portionen[1]):
        angaben |= {"portionen": int(portionen[1]), "portionen_einheit": EINHEITEN.get(portionen[2], portionen[2])}
    arbeit, garen, gesamt = (_feld(inhalt, f"{art}_time", 0) for art in ("prep", "cook", "total"))
    if arbeit or garen or gesamt:
        arbeit = arbeit or max(0, gesamt - garen)
        angaben |= {"arbeitszeit_min": int(arbeit), "wartezeit_min": int(max(garen, gesamt - arbeit))}
    return angaben


def als_rezept(seite, args, melden=lambda text: None, ersatzfoto=lambda name: None):
    """ersatzfoto(Name) springt ein, wenn die Seite kein Bild hat."""
    ergebnisse = auswertung.process_text([(1, seite.text)], args, melden, known=seite.angaben,
                                         photo=lambda raw, single: foto(seite) or ersatzfoto(raw["name"]))
    for ergebnis in ergebnisse:
        ergebnis["recipe"]["source_url"] = seite.link
    return ergebnisse


def foto(seite):
    if not seite.bild:
        return None
    try:
        with Image.open(io.BytesIO(netz.fetch(seite.bild, bilder.MAX_DOWNLOAD, 1, BROWSER))) as bild:
            return bilder.encode_jpeg(bilder.shrink(bild))
    except (netz.OhneNetz, netz.QuelleFehler, OSError, Image.DecompressionBombError):
        return None
