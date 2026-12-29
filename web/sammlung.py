"""Schnittstelle für Rezepte, die schon in Tandoor sind: ansehen, prüfen und Nährwerte ergänzen."""
import time
from typing import Annotated

from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, Field

import naehrwerte
import ordnung
import quellen

Nummer = Annotated[int, Field(ge=1)]


class Zutat(BaseModel):
    food: Nummer
    fdc_id: Nummer


class Gewicht(BaseModel):
    food: Nummer
    zutaten: list[Nummer] = Field(max_length=200)
    gramm: float = Field(gt=0, le=100_000, allow_inf_nan=False)


class Naehrwerte(BaseModel):
    zutaten: list[Zutat] = Field(max_length=200)
    gewichte: list[Gewicht] = Field(max_length=200)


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
        def arbeit(tandoor, melden):
            melden("Wartet, bis das Lesen neuer Rezepte fertig ist")
            with arbeiter.modell_frei:
                return naehrwerte.vorschlagen(tandoor, nummer, quellen.Optionen(arbeiter.modell(), arbeiter.konfig.lmstudio), melden)
        return im_hintergrund(arbeit)

    @api.post("/rezepte/{nummer}/naehrwerte")
    def setzen(nummer: int, wahl: Naehrwerte):
        def arbeit(tandoor, melden):
            werte, hinweise = naehrwerte.setzen(tandoor, nummer, [z.model_dump() for z in wahl.zutaten], [g.model_dump() for g in wahl.gewichte], melden)
            return {"werte": werte, "hinweise": hinweise}
        return im_hintergrund(arbeit)

    return api
