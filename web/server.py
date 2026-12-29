"""Web-App (PWA): nimmt Links, Fotos und PDFs an, zeigt die gelesenen Rezepte und sendet sie an Tandoor.

Start: uvicorn --factory web.server:aus_umgebung. Einstellungen kommen aus Umgebungsvariablen (siehe web/README.md).
"""
import copy
import hashlib
import hmac
import os
import tempfile
import threading
import time
from contextlib import asynccontextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Depends, FastAPI, File, Form, HTTPException, Request, Response, UploadFile
from fastapi.responses import FileResponse, JSONResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles
from itsdangerous import BadSignature, URLSafeTimedSerializer
from PIL import Image, ImageOps
from pydantic import BaseModel, Field

import ausgabe
import bilder
import links
import mehrzahl
import modell
import tags
import videos
from vorlagen import IMAGE_TYPES
from tandoor import Tandoor, TandoorFehler, pakete
from web import sammlung
from web.arbeiter import Arbeiter
from web.aufgaben import Aufgaben
from web.push import Push
from web.speicher import Speicher
from zutaten import clip

STATISCH = Path(__file__).parent / "static"
KEKS = "rezept2tandoor"
ANGEMELDET_BLEIBEN = 180 * 24 * 3600
MAX_DATEI = 60_000_000
MAX_DATEIEN = 30
MAX_LINKS = 50
MAX_FEHLVERSUCHE, SPERRZEIT = 10, 300      # falsche Passwörter, dann so viele Sekunden Pause für alle


@dataclass
class Konfig:
    passwort: str
    daten: Path
    lmstudio: str = modell.ADRESSE
    tandoor_url: str = ""
    tandoor_token: str = ""
    whisper: str = videos.WHISPER
    max_minuten: int = videos.MAX_MINUTEN
    ytdlp_aktualisieren: bool = True


# --- Was die App schickt -----------------------------------------------------

Minuten = Annotated[int, Field(ge=0, le=100_000)]
Mehrzahl = Annotated[str | None, Field(max_length=mehrzahl.LAENGE)]


class Benannt(BaseModel):
    name: str = Field(max_length=500)
    description: str | None = ""


class Lebensmittel(BaseModel):
    name: str = Field(max_length=500)
    plural_name: Mehrzahl = None
    ignore_shopping: bool = False
    supermarket_category: None = None


class Einheit(BaseModel):
    name: str = Field(max_length=500)
    plural_name: Mehrzahl = None
    description: None = None


class Zutat(BaseModel):
    food: Lebensmittel | None
    unit: Einheit | None
    amount: float = Field(ge=0, le=1e9, allow_inf_nan=False)
    note: str = Field(max_length=2000)
    is_header: bool
    no_amount: bool


class Schritt(BaseModel):
    name: str = Field(max_length=500)
    instruction: str = Field(max_length=50_000)
    ingredients: list[Zutat] = Field(max_length=500)
    show_as_header: bool
    show_ingredients_table: bool


class Rezept(BaseModel):
    name: str = Field(max_length=500)
    description: str = Field(max_length=5000)
    keywords: list[Benannt] = Field(max_length=200)
    steps: list[Schritt] = Field(min_length=1, max_length=200)
    working_time: Minuten
    waiting_time: Minuten
    servings: int = Field(ge=1, le=10_000)
    servings_text: str = Field(max_length=200)


class RezeptAenderung(BaseModel):
    """erledigt sind Hinweise auf unsichere Zahlen, die der Nutzer beantwortet hat."""
    recipe: Rezept
    erledigt: list[Annotated[str, Field(max_length=2000)]] = Field([], max_length=200)
    kochbuch: str | None = Field(None, max_length=128)


class Anmeldung(BaseModel):
    passwort: str = Field(max_length=1000)


class GeteilterText(BaseModel):
    """liste heißt: Der Text ist eine eingefügte Liste, jeder Link darin zählt. Beim Teilen steht oft Werbung mit im Text."""
    text: str = Field(max_length=20_000)
    liste: bool = False


class PushSchluessel(BaseModel):
    p256dh: str = Field(max_length=200)
    auth: str = Field(max_length=100)


class PushAbo(BaseModel):
    endpoint: str = Field(max_length=2000, pattern="^https://")
    keys: PushSchluessel


class ModellWahl(BaseModel):
    modell: str = Field(min_length=1, max_length=500)


class Einstellungen(BaseModel):
    modell: str | None = Field(None, max_length=500)
    bildersuche: bool = False
    kochbuch: str | None = Field(None, max_length=128)


class Auswahl(BaseModel):
    """Welche Rezepte gesendet werden, None für alle, die noch nicht in Tandoor sind."""
    rezepte: list[str] | None = None


# --- App ---------------------------------------------------------------------

def aus_umgebung():
    env = os.environ.get
    if not env("APP_PASSWORT"):
        raise SystemExit("APP_PASSWORT fehlt. Ohne Passwort startet die App nicht.")
    return erstellen(Konfig(
        passwort=env("APP_PASSWORT"), daten=Path(env("DATEN") or "daten"), lmstudio=env("LMSTUDIO_URL") or modell.ADRESSE,
        tandoor_url=env("TANDOOR_URL") or "", tandoor_token=env("TANDOOR_TOKEN") or "", whisper=env("WHISPER_MODELL") or videos.WHISPER,
        max_minuten=int(env("VIDEO_MAX_MINUTEN") or videos.MAX_MINUTEN), ytdlp_aktualisieren=env("YTDLP_AKTUALISIEREN", "1") != "0"))


def erstellen(konfig, arbeiten=True):
    speicher = Speicher(konfig.daten)
    push, aufgaben = Push(speicher), Aufgaben()
    arbeiter = Arbeiter(speicher, konfig, push)

    @asynccontextmanager
    async def leben(_):
        if arbeiten:
            arbeiter.start()
        yield
        aufgaben.beenden()
        arbeiter.beenden()
        if arbeiten:
            arbeiter.join(5)        # liest er noch, kommt der Auftrag nach dem Start noch einmal dran
        if not arbeiter.is_alive():
            speicher.schliessen()

    app = FastAPI(title="Rezept2Tandoor", lifespan=leben, docs_url=None, redoc_url=None, openapi_url=None)

    # --- Anmeldung ---

    # Das Passwort steckt im Salz: Wird es geändert, gelten alte Anmeldungen nicht mehr
    siegel = URLSafeTimedSerializer(speicher.geheimnis("sitzungsschluessel"), salt=hashlib.sha256(konfig.passwort.encode()).hexdigest())
    fehlversuche, senden_sperre = [], threading.Lock()

    def ist_angemeldet(request):
        try:
            return siegel.loads(request.cookies.get(KEKS, ""), max_age=ANGEMELDET_BLEIBEN) == "ja"
        except BadSignature:
            return False

    def angemeldet(request: Request):
        if not ist_angemeldet(request):
            raise HTTPException(401, "Bitte anmelden")

    def darf_teilen(request: Request):
        """Der Kurzbefehl auf dem iPhone hat keine Anmeldung, sondern einen Schlüssel, der nur zum Hinzufügen taugt."""
        art, _, schluessel = request.headers.get("authorization", "").partition(" ")
        if art.lower() == "bearer" and hmac.compare_digest(schluessel.strip().encode(), speicher.geheimnis("teilen_schluessel").encode()):
            return
        angemeldet(request)

    offen = APIRouter(prefix="/api")
    teilen = APIRouter(prefix="/api", dependencies=[Depends(darf_teilen)])
    api = APIRouter(prefix="/api", dependencies=[Depends(angemeldet)])

    @offen.post("/anmelden")
    def anmelden(eingabe: Anmeldung, request: Request, response: Response):
        fehlversuche[:] = [t for t in fehlversuche if time.monotonic() - t < SPERRZEIT]
        if len(fehlversuche) >= MAX_FEHLVERSUCHE:
            raise HTTPException(429, "Zu viele falsche Versuche. Bitte warte fünf Minuten.")
        if not hmac.compare_digest(eingabe.passwort.encode(), konfig.passwort.encode()):
            fehlversuche.append(time.monotonic())
            raise HTTPException(403, "Das Passwort stimmt nicht")
        response.set_cookie(KEKS, siegel.dumps("ja"), max_age=ANGEMELDET_BLEIBEN, httponly=True, samesite="lax", secure=request.url.scheme == "https")
        return {}

    @offen.post("/abmelden")
    def abmelden(response: Response):
        response.delete_cookie(KEKS)
        return {}

    # --- Hinzufügen ---

    def optionen(**mehr):
        return {"kochbuch": speicher.einstellung("kochbuch"), **mehr}

    @teilen.post("/links")
    def link_annehmen(eingabe: GeteilterText):
        gefunden = links.liste(eingabe.text) if eingabe.liste else [links.finden(eingabe.text)]
        if not any(gefunden):
            raise HTTPException(422, "Darin steckt kein Link zu einem Video oder einer Rezeptseite")
        if len(gefunden) > MAX_LINKS:
            raise HTTPException(422, f"Höchstens {MAX_LINKS} Links auf einmal")
        antworten = [link_anlegen(link) for link in gefunden]
        if len(antworten) == 1:
            return antworten[0]
        neu = sum(a["neu"] for a in antworten)
        return {"id": antworten[0]["id"], "meldung": f"{neu} Links werden gelesen" + (f", {len(antworten) - neu} standen schon in der Liste" if neu < len(antworten) else "")}

    def link_anlegen(link):
        vorhanden = speicher.mit_link(link)
        if vorhanden:
            if vorhanden["stand"] == "fehler":
                nochmal(vorhanden["id"])
                return {"id": vorhanden["id"], "neu": True, "meldung": "Der Link wird noch einmal gelesen"}
            return {"id": vorhanden["id"], "neu": False, "meldung": "Das Rezept ist schon in der Liste"}
        kennung = speicher.anlegen(links.quelle(link), link=link, optionen=optionen())
        arbeiter.wecken()
        return {"id": kennung, "neu": True, "meldung": "Das Rezept wird gelesen"}

    @teilen.post("/dateien")
    def dateien_annehmen(dateien: Annotated[list[UploadFile], File()], zusammen: Annotated[bool, Form()] = True,
                         seiten: Annotated[str, Form(max_length=200)] = ""):
        if not 1 <= len(dateien) <= MAX_DATEIEN:
            raise HTTPException(422, f"Höchstens {MAX_DATEIEN} Dateien auf einmal")
        endungen = [Path(d.filename or "").suffix.lower() for d in dateien]
        falsch = [d.filename for d, e in zip(dateien, endungen) if e != ".pdf" and e not in IMAGE_TYPES]
        if falsch:
            raise HTTPException(422, f"„{falsch[0]}“ ist weder PDF noch Bild")
        fotos = [i for i, e in enumerate(endungen) if e != ".pdf"]
        gruppen = [[i] for i, e in enumerate(endungen) if e == ".pdf"] + ([fotos] if zusammen and fotos else [[i] for i in fotos])
        kennungen = []
        with tempfile.TemporaryDirectory(dir=konfig.daten) as zwischen:     # erst alles annehmen, dann anlegen
            for i, datei in enumerate(dateien):
                groesse = 0
                with open(Path(zwischen) / str(i), "wb") as ziel:
                    while stueck := datei.file.read(1 << 20):
                        groesse += len(stueck)
                        if groesse > MAX_DATEI:
                            raise HTTPException(413, f"„{datei.filename}“ ist größer als {MAX_DATEI // 1_000_000} MB")
                        ziel.write(stueck)
            for gruppe in gruppen:
                kennung = os.urandom(16).hex()
                speicher.pfad(kennung).mkdir()
                namen = [f"{n:02}{endungen[i]}" for n, i in enumerate(gruppe, 1)]
                for i, name in zip(gruppe, namen):
                    (Path(zwischen) / str(i)).rename(speicher.pfad(kennung) / name)
                titel = clip(" + ".join(dateien[i].filename for i in gruppe), 200)
                pdf_seiten = seiten.strip() if endungen[gruppe[0]] == ".pdf" else ""
                kennungen.append(speicher.anlegen(titel, dateien=namen, optionen=optionen(seiten=pdf_seiten or None), kennung=kennung))
        arbeiter.wecken()
        return {"ids": kennungen, "meldung": "Wird gelesen"}

    # --- Liste und Rezepte ---

    def in_tandoor(eintrag):
        """In Tandoor angekommen, oder dort übersprungen und seitdem nicht umbenannt."""
        versand = eintrag["versand"]
        return bool(versand) and (versand["neu"] or versand["name"] == tandoor_name(eintrag))

    def tandoor_name(eintrag):
        return clip(eintrag["recipe"]["name"], 128) or "Unbenanntes Rezept"

    def kurz(auftrag):
        return {k: auftrag[k] for k in ("id", "erstellt", "titel", "link", "stand", "meldung")} | {"rezepte": [
            {"id": e["id"], "name": e["recipe"]["name"], "bild": e["bild"], "hinweise": len(e["hints"]), "gesendet": in_tandoor(e), "schon_da": e.get("schon_da", False)}
            for e in auftrag["rezepte"]]}

    @api.get("/auftraege")
    def liste():
        return {"auftraege": [kurz(a) for a in speicher.auftraege()], "tandoor": bool(konfig.tandoor_url and konfig.tandoor_token)}

    @api.delete("/auftraege/{auftrag}")
    def loeschen(auftrag: str):
        if not speicher.loeschen(auftrag):
            raise HTTPException(404, "Den Eintrag gibt es nicht mehr")
        return {}

    @api.post("/auftraege/{auftrag}/nochmal")
    def nochmal(auftrag: str):
        stand = speicher.auftrag(auftrag)
        if not stand or stand["stand"] != "fehler":
            raise HTTPException(409, "Der Eintrag wartet schon oder ist fertig")
        speicher.setzen(auftrag, stand="wartet", meldung="")
        arbeiter.wecken()
        return {}

    @api.post("/auftraege/{auftrag}/neu-lesen")
    def neu_lesen(auftrag: str, wahl: ModellWahl):
        """Liest noch einmal mit einem anderen Modell. Die bisherige Fassung bleibt und lässt sich zurückholen."""
        stand = speicher.auftrag(auftrag)
        if not stand or stand["stand"] != "fertig":
            raise HTTPException(409, "Der Eintrag wird gerade gelesen")
        speicher.setzen(auftrag, stand="wartet", meldung="", optionen={**stand["optionen"], "modell": wahl.modell, "vorher": stand["rezepte"]})
        arbeiter.wecken()
        return {}

    @api.post("/auftraege/{auftrag}/tauschen")
    def tauschen(auftrag: str):
        """Wechselt zwischen den Fassungen der beiden Modelle."""
        stand = speicher.auftrag(auftrag)
        vorher = stand and stand["optionen"].get("vorher")
        if not vorher or stand["stand"] != "fertig":
            raise HTTPException(409, "Es gibt keine andere Fassung")
        speicher.setzen(auftrag, rezepte=vorher, optionen={**stand["optionen"], "vorher": stand["rezepte"]})
        return {"rezept": vorher[0]["id"]}

    def finden(auftrag, rezept):
        stand = speicher.auftrag(auftrag)
        eintrag = next((e for e in stand["rezepte"] if e["id"] == rezept), None) if stand else None
        if not eintrag:
            raise HTTPException(404, "Das Rezept gibt es nicht mehr")
        return stand, eintrag

    @api.get("/rezepte/{auftrag}/{rezept}")
    def rezept_lesen(auftrag: str, rezept: str):
        stand, eintrag = finden(auftrag, rezept)
        nachweis = bilder.credit_text(eintrag["photo_source"]) if eintrag["photo_source"] else ""
        andere = (stand["optionen"].get("vorher") or [{}])[0].get("modell")
        return {**eintrag, "andere_fassung": andere, "link": stand["link"], "titel": stand["titel"], "gesendet": in_tandoor(eintrag), "nachweis": nachweis, "tags": tags.VOKABULAR}

    @api.get("/rezepte/{auftrag}/{rezept}/vorhandene")
    def vorhandene(auftrag: str, rezept: str):
        """Rezepte in Tandoor, die genauso oder fast genauso heißen."""
        _, eintrag = finden(auftrag, rezept)
        if in_tandoor(eintrag) or not (konfig.tandoor_url and konfig.tandoor_token):
            return []
        with zugang() as tandoor:
            gefunden = tandoor.vorhandene(tandoor_name(eintrag))
        if bool(gefunden) != eintrag.get("schon_da"):
            speicher.rezept_aendern(auftrag, rezept, schon_da=bool(gefunden))
        return gefunden

    @api.put("/rezepte/{auftrag}/{rezept}")
    def rezept_aendern(auftrag: str, rezept: str, aenderung: RezeptAenderung):
        _, eintrag = finden(auftrag, rezept)
        neu = aenderung.recipe.model_dump()
        for i, schritt in enumerate(neu["steps"]):
            schritt.update(order=i, time=0)
            for k, zutat in enumerate(schritt["ingredients"]):
                zutat["order"] = k
        # Was die App nicht zeigt (Quelle, Nährwerte), bleibt, wie es ist
        geaendert = speicher.rezept_aendern(
            auftrag, rezept, recipe={**eintrag["recipe"], **neu}, kochbuch=(aenderung.kochbuch or "").strip() or None,
            hints=[t for t in eintrag["hints"] if t not in aenderung.erledigt],
            stellen=[s for s in eintrag.get("stellen", []) if s["hinweis"] not in aenderung.erledigt])
        if not geaendert:
            raise HTTPException(404, "Das Rezept gibt es nicht mehr")
        return {"gesendet": in_tandoor(geaendert)}

    @api.get("/rezepte/{auftrag}/{rezept}/bild")
    def bild_lesen(auftrag: str, rezept: str):
        finden(auftrag, rezept)
        pfad = speicher.bild(auftrag, rezept)
        if not pfad.exists():
            raise HTTPException(404, "Kein Bild")
        return FileResponse(pfad, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=31536000"})     # ?v= ändert sich mit dem Bild

    @api.get("/rezepte/{auftrag}/{rezept}/ausschnitt/{nummer}")
    def ausschnitt_lesen(auftrag: str, rezept: str, nummer: int):
        """Der Bildausschnitt zu einer unsicheren Zahl."""
        finden(auftrag, rezept)
        pfad = speicher.ausschnitt(auftrag, rezept, nummer)
        if not pfad.exists():
            raise HTTPException(404, "Kein Bild")
        return FileResponse(pfad, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=31536000"})

    @api.put("/rezepte/{auftrag}/{rezept}/bild")
    def bild_setzen(auftrag: str, rezept: str, datei: Annotated[UploadFile, File()]):
        _, eintrag = finden(auftrag, rezept)
        try:
            with Image.open(datei.file) as quelle:
                foto = bilder.encode_jpeg(bilder.shrink(ImageOps.exif_transpose(quelle).convert("RGB")))
        except (OSError, ValueError, Image.DecompressionBombError):
            raise HTTPException(422, "Das Bild lässt sich nicht öffnen")
        speicher.bild(auftrag, rezept).write_bytes(foto)
        return {"bild": speicher.rezept_aendern(auftrag, rezept, bild=max(1, abs(eintrag["bild"]) + 1), photo_source=None)["bild"]}

    @api.delete("/rezepte/{auftrag}/{rezept}/bild")
    def bild_entfernen(auftrag: str, rezept: str):
        _, eintrag = finden(auftrag, rezept)
        speicher.bild(auftrag, rezept).unlink(missing_ok=True)
        speicher.rezept_aendern(auftrag, rezept, bild=-abs(eintrag["bild"]), photo_source=None)     # negativ: keines, die Zählung geht weiter
        return {}

    # --- Senden und Sichern ---

    def auswaehlen(kennungen):
        """[(Auftrag, Rezept)] in der Reihenfolge der Liste."""
        alle = [(a["id"], e) for a in speicher.auftraege() for e in a["rezepte"]]
        return [(a, e) for a, e in alle if (not in_tandoor(e) if kennungen is None else e["id"] in kennungen)]

    def packen(auswahl, bekannt=None):
        """bekannt sind die Namen in Tandoor, mit denen die Zutaten übereinstimmen sollen."""
        ergebnisse = [{**copy.deepcopy(e), "photo": speicher.bild(a, e["id"]).read_bytes() if e["bild"] > 0 else None} for a, e in auswahl]
        for ergebnis in ergebnisse if bekannt else ():
            mehrzahl.angleichen(ergebnis["recipe"], bekannt)
        ausgabe.limit_edits(ergebnisse)
        with tempfile.TemporaryDirectory(dir=konfig.daten) as ordner:
            ausgabe.write_zip(ergebnisse, Path(ordner) / "rezepte.zip")
            return (Path(ordner) / "rezepte.zip").read_bytes(), [e["recipe"]["name"] for e in ergebnisse]

    def paket_senden(tandoor, paket, bekannt):
        """Gibt [(Auftrag, Rezept, id, ob neu)] und Fehler zurück. Ist das Paket zu groß, geht es in Hälften."""
        try:
            daten, namen = packen(paket, bekannt)
            angekommen, fehler = tandoor.importieren(daten, namen)
        except TandoorFehler as e:
            if not e.zu_gross:
                raise
            if len(paket) == 1:
                return [], [f"„{tandoor_name(paket[0][1])}“ ist zu groß für den Webserver vor Tandoor. Ohne Bild klappt es vielleicht."]
            mitte = len(paket) // 2
            vorn, hinten = paket_senden(tandoor, paket[:mitte], bekannt), paket_senden(tandoor, paket[mitte:], bekannt)
            return vorn[0] + hinten[0], vorn[1] + hinten[1]
        ergebnis = []
        for (auftrag, eintrag), name in zip(paket, namen):
            treffer = next((x for x in angekommen if x[1] == name), None)
            if treffer:
                angekommen.remove(treffer)
                speicher.rezept_aendern(auftrag, eintrag["id"], versand={"id": treffer[0], "name": name, "neu": treffer[2]})
                ergebnis.append((auftrag, eintrag, treffer[0], treffer[2]))
        return ergebnis, [fehler] if fehler else []

    def zugang():
        if not (konfig.tandoor_url and konfig.tandoor_token):
            raise HTTPException(409, "Tandoor ist nicht eingerichtet. Es fehlen TANDOOR_URL und TANDOOR_TOKEN.")
        return Tandoor(konfig.tandoor_url, konfig.tandoor_token)

    @api.post("/senden")
    def senden(auswahl: Auswahl):
        with senden_sperre, zugang() as tandoor:        # nie zweimal gleichzeitig, sonst käme ein Rezept doppelt an
            rezepte = auswaehlen(auswahl.rezepte)
            rezepte = [(a, e) for a, e in rezepte if not in_tandoor(e)]
            if not rezepte:
                return {"neu": 0, "vorhanden": [], "fehler": ["Alle Rezepte sind schon in Tandoor"]}
            angekommen, fehler = [], []
            groessen = [speicher.bild(a, e["id"]).stat().st_size if e["bild"] > 0 else 0 for a, e in rezepte]
            try:
                bekannt = mehrzahl.vorhandene(tandoor)
                for stellen in pakete(groessen):
                    teil, probleme = paket_senden(tandoor, [rezepte[i] for i in stellen], bekannt)
                    angekommen += teil
                    fehler += probleme
                buecher = {}
                for _, eintrag, nummer, _ in angekommen:
                    if eintrag["kochbuch"]:
                        buecher.setdefault(eintrag["kochbuch"], []).append((nummer, tandoor_name(eintrag)))
                for name, eintraege in buecher.items():
                    nicht = tandoor.einsortieren(eintraege, name)
                    if nicht:
                        fehler.append(f"Nicht ins Kochbuch „{name}“ einsortiert: {', '.join(nicht)}")
            except TandoorFehler as e:
                fehler.append(str(e))
            return {"neu": sum(neu for *_, neu in angekommen), "vorhanden": [tandoor_name(e) for _, e, _, neu in angekommen if not neu], "fehler": fehler}

    @api.get("/zip")
    def als_zip(rezept: str | None = None):
        rezepte = auswaehlen([rezept] if rezept else None)
        if not rezepte:
            raise HTTPException(404, "Es gibt nichts zu sichern")
        daten, _ = packen(rezepte)
        return Response(daten, media_type="application/zip", headers={"Content-Disposition": 'attachment; filename="tandoor-import.zip"'})

    # --- Einstellungen ---

    @api.get("/modelle")
    def modelle():
        try:
            return [{"name": m["key"], "geladen": bool(m.get("loaded_instances")), "sieht": modell.kann_sehen(m), "geeignet": modell.geeignet(m)}
                    for m in modell.modelle(konfig.lmstudio)]
        except modell.ModellFehler as e:
            raise HTTPException(502, str(e))

    @api.get("/push")
    def push_schluessel():
        return {"schluessel": push.oeffentlicher_schluessel()}

    @api.put("/push")
    def push_anmelden(abo: PushAbo):
        push.anmelden(abo.model_dump())
        return {}

    @api.post("/push/probe")
    def push_probe():
        push.senden("Benachrichtigungen sind an", "So meldet sich die App, wenn ein Rezept fertig ist.")
        return {}

    @api.post("/push/abmelden")
    def push_abmelden(abo: PushAbo):
        push.abmelden(abo.endpoint)
        return {}

    @api.get("/einstellungen")
    def einstellungen():
        stand = {"modelle": [], "modellfehler": "", "modell": speicher.einstellung("modell"), "bildersuche": speicher.einstellung("bildersuche", False),
                 "kochbuch": speicher.einstellung("kochbuch"), "kochbuecher": [], "tandoorfehler": "", "tandoor": konfig.tandoor_url,
                 "cookies": (konfig.daten / "cookies.txt").exists(), "teilen_schluessel": speicher.geheimnis("teilen_schluessel")}
        try:
            stand["modelle"] = modelle()
        except HTTPException as e:
            stand["modellfehler"] = e.detail
        if konfig.tandoor_url and konfig.tandoor_token:
            try:
                with zugang() as tandoor:
                    stand["kochbuecher"] = [b["name"] for b in tandoor.kochbuecher()]
            except TandoorFehler as e:
                stand["tandoorfehler"] = str(e)
        return stand

    @api.put("/einstellungen")
    def einstellungen_setzen(neu: Einstellungen):
        speicher.einstellen("modell", neu.modell or None)
        speicher.einstellen("bildersuche", neu.bildersuche)
        speicher.einstellen("kochbuch", (neu.kochbuch or "").strip() or None)
        arbeiter.wecken()
        return {}

    @api.post("/teilen-schluessel")
    def teilen_schluessel():
        return {"teilen_schluessel": speicher.geheimnis("teilen_schluessel", neu=True)}

    @api.put("/cookies")
    def cookies_setzen(datei: Annotated[UploadFile, File()]):
        text = datei.file.read(1_000_000).decode("utf-8", errors="replace")
        if not text.startswith(("# Netscape HTTP Cookie File", "# HTTP Cookie File")):
            raise HTTPException(422, "Das ist keine cookies.txt im Netscape-Format")
        ziel = konfig.daten / "cookies.txt"
        ziel.touch(mode=0o600)
        ziel.write_text(text, encoding="utf-8")
        return {}

    @api.delete("/cookies")
    def cookies_loeschen():
        (konfig.daten / "cookies.txt").unlink(missing_ok=True)
        return {}

    api.include_router(sammlung.routen(speicher, arbeiter, aufgaben, zugang))
    for router in (offen, teilen, api):
        app.include_router(router)

    @app.get("/gesund")
    def gesund():
        return {"arbeitet": arbeiter.is_alive() or not arbeiten}

    @app.post("/teilen")
    async def geteilt(request: Request):
        """Nur für den Fall, dass der Service Worker (static/sw.js) nicht läuft, der das Teilen sonst übernimmt."""
        formular = await request.form()
        link = links.finden(" ".join(str(formular.get(k) or "") for k in ("url", "text", "title")))
        return RedirectResponse(str(request.url.replace(path="/", query="").include_query_params(geteilt=link or "")), 303)

    @app.middleware("http")
    async def kopfzeilen(request: Request, weiter):
        antwort = await weiter(request)
        antwort.headers["X-Content-Type-Options"] = "nosniff"
        antwort.headers["Referrer-Policy"] = "no-referrer"
        antwort.headers["Content-Security-Policy"] = "default-src 'self'; img-src 'self' blob: data:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
        if not request.url.path.startswith("/api/"):
            antwort.headers["Cache-Control"] = "no-cache"
        elif "cache-control" not in antwort.headers:
            antwort.headers["Cache-Control"] = "no-store"
        return antwort

    @app.exception_handler(TandoorFehler)
    async def tandoor_fehler(_, e):
        return JSONResponse({"detail": str(e)}, 502)

    app.mount("/", StaticFiles(directory=STATISCH, html=True))
    app.state.speicher, app.state.arbeiter = speicher, arbeiter
    return app
