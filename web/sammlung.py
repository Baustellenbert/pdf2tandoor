"""Schnittstelle für Rezepte, die schon in Tandoor sind: ansehen, prüfen, Nährwerte ergänzen und Zutaten aufräumen."""
import time
from typing import Annotated, Literal

from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, Field

import auswertung
import mehrzahl
import naehrwerte
import ordnung
import quellen

Nummer = Annotated[int, Field(ge=1)]
Gramm = Annotated[float, Field(gt=0, le=100_000, allow_inf_nan=False)]
Name = Annotated[str, Field(min_length=1, max_length=mehrzahl.LAENGE)]


class Zutat(BaseModel):
    food: Nummer
    fdc_id: Nummer


class Gewicht(BaseModel):
    food: Nummer
    zutaten: list[Nummer] = Field(max_length=200)
    gramm: Gramm


class Umrechnung(BaseModel):
    """einheit ist die, auf die sich das bestätigte Gewicht bezieht. Hat sie sich in Tandoor geändert, bleibt die Zutat unberührt."""
    food: Nummer
    gramm: Gramm
    einheit: Name | None = None


class Naehrwerte(BaseModel):
    zutaten: list[Zutat] = Field(max_length=200)
    gewichte: list[Gewicht] = Field(max_length=200)
    umrechnungen: list[Umrechnung] = Field([], max_length=200)


class Mehrzahl(BaseModel):
    art: Literal["zutat", "einheit"]
    id: Nummer
    name: Name
    plural: Name


class Zusammen(BaseModel):
    art: Literal["zutat", "einheit"]
    ziel: Nummer
    weg: Nummer
    ziel_name: Name
    weg_name: Name
    plural: Name


def routen(speicher, arbeiter, aufgaben, zugang):
    """zugang() öffnet die Verbindung zu Tandoor oder bricht ab, wenn es nicht eingerichtet ist."""
    api = APIRouter(prefix="/tandoor")

    def im_hintergrund(arbeit):
        def ausfuehren(melden):
            with zugang() as tandoor:
                return arbeit(tandoor, melden)
        with zugang():      # nicht eingerichtet: gleich sagen, nicht erst im Hintergrund
            pass
        return {"aufgabe": aufgaben.starten(ausfuehren)}

    def mit_modell(arbeit):
        """arbeit(tandoor, optionen, melden) läuft im Hintergrund, sobald das Modell frei ist."""
        def ausfuehren(tandoor, melden):
            melden("Wartet, bis das Lesen neuer Rezepte fertig ist")
            with arbeiter.modell_frei:
                return arbeit(tandoor, quellen.Optionen(arbeiter.modell(), arbeiter.konfig.lmstudio), melden)
        return im_hintergrund(ausfuehren)

    @api.get("/aufgaben/{kennung}")
    def aufgabe(kennung: str):
        stand = aufgaben.stand(kennung)
        if stand is None:
            raise HTTPException(404, "Die Aufgabe gibt es nicht mehr. Bitte noch einmal starten.")
        return stand

    @api.get("/pruefung")
    def pruefung():
        return speicher.einstellung("pruefung", {})

    @api.post("/pruefung")
    def pruefen():
        def arbeit(tandoor, melden):
            ergebnis = {**ordnung.alle_pruefen(tandoor, melden), "zeit": time.time()}
            speicher.einstellen("pruefung", ergebnis)
            return ergebnis
        return im_hintergrund(arbeit)

    @api.get("/rezepte/{nummer}")
    def rezept(nummer: int):
        with zugang() as tandoor:
            daten = tandoor.rezept(nummer)
            return {**tandoor.uebersicht(daten), "werte": naehrwerte.werte(daten), "funde": ordnung.pruefen(daten, naehrwerte.Grundlage(tandoor))}

    @api.get("/rezepte/{nummer}/bild")
    def bild(nummer: int):
        with zugang() as tandoor:
            daten = tandoor.vorschaubild(nummer)
        if not daten:
            raise HTTPException(404, "Kein Bild")
        return Response(daten, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=3600"})

    @api.post("/rezepte/{nummer}/naehrwerte/vorschlag")
    def vorschlagen(nummer: int):
        return mit_modell(lambda tandoor, optionen, melden: naehrwerte.vorschlagen(tandoor, nummer, optionen, melden))

    @api.post("/rezepte/{nummer}/naehrwerte")
    def setzen(nummer: int, wahl: Naehrwerte):
        def arbeit(tandoor, melden):
            daten = wahl.model_dump()
            werte, hinweise = naehrwerte.setzen(tandoor, nummer, daten["zutaten"], daten["gewichte"], daten["umrechnungen"], melden)
            return {"werte": werte, "hinweise": hinweise}
        return im_hintergrund(arbeit)

    @api.post("/namen")
    def namen():
        """Schlägt fehlende Mehrzahlen und doppelte Zutaten und Einheiten zum Zusammenführen vor."""
        return mit_modell(lambda tandoor, optionen, melden: mehrzahl.namen(tandoor, auswertung.asker(optionen), melden))

    @api.post("/namen/mehrzahl")
    def mehrzahl_setzen(wahl: Mehrzahl):
        with zugang() as tandoor:
            mehrzahl.mehrzahl_setzen(tandoor, wahl.art, wahl.id, wahl.name, wahl.plural)
        return {}

    @api.post("/namen/zusammen")
    def zusammenfuehren(wahl: Zusammen):
        with zugang() as tandoor:
            return {"name": mehrzahl.zusammenfuehren(tandoor, wahl.art, wahl.ziel, wahl.weg, wahl.ziel_name, wahl.weg_name, wahl.plural)}

    return api
