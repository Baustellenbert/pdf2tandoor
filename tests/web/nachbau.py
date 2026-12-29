"""Nachgebautes LM Studio und Tandoor für die Tests der Web-App, dazu kleine Videos."""
import io
import json
import threading
import urllib.parse
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import av
import numpy

REZEPT = {"name": "Nudeln mit Tomaten", "beschreibung": "", "seiten": [], "portionen": 2, "portionen_einheit": "Portionen", "arbeitszeit_min": 0,
          "wartezeit_min": 0, "zutaten": [
              {"zeile": "250 g Nudeln", "gruppe": "", "menge": "250", "einheit": "g", "name": "Nudeln", "notiz": ""},
              {"zeile": "3 EL Olivenöl", "gruppe": "", "menge": "3", "einheit": "EL", "name": "Olivenöl", "notiz": ""}],
          "schritte": [{"titel": "", "anweisung": "Nudeln 10 Minuten kochen."}, {"titel": "", "anweisung": "Mit Olivenöl mischen."}]}


def aus_schema(schema, prompt=""):
    """Irgendeine Antwort, die zum Schema passt."""
    if "enum" in schema:
        return schema["enum"][0]
    art = schema["type"]
    if art == "object":
        werte = {k: aus_schema(s, prompt) for k, s in schema["properties"].items()}
        return werte
    if art == "array":
        teile = [aus_schema(schema["items"], prompt) for _ in range(schema.get("minItems", 0))]
        for n, teil in enumerate(teile, 1):
            if isinstance(teil, dict) and "nummer" in teil:
                teil["nummer"] = n
        return teile
    return {"integer": 1 if "wahl" in prompt else 4, "number": 10}.get(art, "Nudeln")


class _Basis(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def antworten(self, code, daten):
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(daten).encode())

    def inhalt(self):
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))


class _LMStudio(_Basis):
    def do_GET(self):
        self.antworten(200, {"models": [{"type": "llm", "key": "probe", "max_context_length": 32768, "capabilities": {"vision": True},
                                         "loaded_instances": [{"id": "probe", "config": {"context_length": 32768}}]}]})

    def do_POST(self):
        daten = json.loads(self.inhalt())
        frage = daten["messages"][0]["content"]
        text = frage if isinstance(frage, str) else frage[0]["text"]
        self.server.fragen.append(text)
        schema = daten["response_format"]["json_schema"]["schema"]
        antwort = {"rezepte": self.server.rezepte} if "rezepte" in schema["properties"] else aus_schema(schema, text)
        self.antworten(200, {"choices": [{"finish_reason": "stop", "message": {"content": json.dumps(antwort)}}]})


FDC = {"olive": (3, "Oil, olive"), "pasta": (4, "Pasta, dry")}


GRAMM = {"id": 1, "name": "g", "plural_name": "g", "base_unit": "g"}
PREIS = {"id": 90, "name": "Preis", "unit": "€", "fdc_id": None}


def tandoor_einheit(name):
    return {"id": 1000 + sum(map(ord, name)), "name": name, "plural_name": name, "base_unit": None}


def lebensmittel(nummer, name, plural=None, preis=None, je=(100, GRAMM), werte=()):
    """werte: Nummern der eingetragenen Nährwertarten. je ist die Bezugsmenge für sie und den Preis."""
    eigenschaften = [{"id": 10 * nummer + w, "property_amount": 1, "property_type": {"id": w, "name": f"Art {w}", "unit": "g"}} for w in werte]
    eigenschaften += [{"id": 10 * nummer, "property_amount": preis, "property_type": PREIS}] if preis is not None else []
    return {"id": nummer, "name": name, "plural_name": plural, "recipe": None, "properties": eigenschaften,
            "properties_food_amount": je[0], "properties_food_unit": je[1] if eigenschaften else None}


def zutat(nummer, food, name, menge, einheit=None, werte=(), umrechnungen=(), preis=None, je=(100, GRAMM), **felder):
    """Eine Zutat, wie Tandoor sie in einem Rezept ausgibt."""
    return {"id": nummer, "amount": menge, "no_amount": False, "is_header": False, "note": "", "unit": einheit and tandoor_einheit(einheit),
            "food": lebensmittel(food, name, preis=preis, je=je, werte=werte), "conversions": [{"unit": u, "amount": 1} for u in (einheit, *umrechnungen)], **felder}


def tandoor_rezept(nummer, name, zutaten=(), **felder):
    return {"id": nummer, "name": name, "description": "", "image": None, "keywords": [], "servings": 2, "working_time": 5, "waiting_time": 0, "source_url": "",
            "food_properties": {}, "steps": [{"instruction": "Kochen.", "ingredients": list(zutaten)}], **felder}


class _Tandoor(_Basis):
    def liste(self, pfad):
        s = self.server
        return {"/api/property-type/": s.arten, "/api/unit/": s.einheiten, "/api/food/": s.foods, "/api/unit-conversion/": s.umrechnungen}.get(pfad)

    def eintrag(self):
        """Ein Lebensmittel, eine Einheit oder eine Umrechnung nach seiner Adresse. Lebensmittel stecken auch in den Rezepten."""
        _, _, art, nummer, *_ = self.path.split("/")
        in_rezepten = [z["food"] for r in self.server.rezepte.values() for s in r.get("steps", ()) for z in s["ingredients"] if z["food"]] if art == "food" else []
        return next((e for e in [*(self.liste(f"/api/{art}/") or []), *in_rezepten] if str(e.get("id")) == nummer), None)

    def do_GET(self):
        s = self.server
        if self.headers.get("Authorization") != "Bearer token":
            return self.antworten(401, {})
        ort = urllib.parse.urlsplit(self.path)
        if self.liste(ort.path) is not None:
            return self.antworten(200, {"next": None, "results": self.liste(ort.path)})
        if ort.path.startswith(("/api/food/", "/api/unit/")):
            return self.antworten(200 if self.eintrag() else 404, self.eintrag() or {})
        if ort.path == "/api/fdc-search/":
            s.fdc_suchen += 1
            if s.fdc_suchen > s.fdc_grenze:
                return self.antworten(429, {})
            suche = urllib.parse.parse_qs(ort.query)["query"][0]
            return self.antworten(200, {"foods": [{"fdcId": i, "description": text} for wort, (i, text) in FDC.items() if wort in suche]})
        nummer = ort.path.removeprefix("/api/recipe/").strip("/")
        if nummer.isdigit() and int(nummer) in s.rezepte:
            return self.antworten(200, {**tandoor_rezept(int(nummer), ""), **s.rezepte[int(nummer)]})
        if self.path.startswith("/api/import-log/"):
            return self.antworten(200, {"running": False, "msg": s.protokoll, "imported_recipes": len(s.rezepte)})
        if self.path.startswith("/api/user-preference/"):
            return self.antworten(200, [{"user": {"id": 1}}])
        if self.path.startswith("/api/recipe-book/"):
            return self.antworten(200, {"next": None, "results": [{"id": i, "name": n, "created_by": {"id": 1}} for i, n in s.buecher.items()]})
        if self.path.startswith("/api/recipe-book-entry/"):
            return self.antworten(200, {"count": 1})
        if self.path.startswith("/api/recipe/flat/"):
            return self.antworten(200, [{"id": i, "name": r["name"]} for i, r in s.rezepte.items()])
        self.antworten(404, {})

    def do_POST(self):
        s, daten = self.server, self.inhalt()
        if self.headers.get("Authorization") != "Bearer token":
            return self.antworten(401, {})
        if self.path == "/api/import/":
            if len(daten) > s.grenze:
                return self.antworten(413, {})
            anfang = daten.index(b"PK\x03\x04")
            zeilen, vorhanden, neu = [], [], 0
            with zipfile.ZipFile(io.BytesIO(daten[anfang:daten.rindex(b"\r\n--")])) as aussen:
                for name in aussen.namelist():
                    with zipfile.ZipFile(io.BytesIO(aussen.read(name))) as innen:
                        rezept = json.loads(innen.read("recipe.json"))
                        rezept["mit_bild"] = "image.jpg" in innen.namelist()
                    nummer = s.naechste = s.naechste + 1
                    zeilen.append(f"{nummer} - {rezept['name']}")
                    if any(r["name"] == rezept["name"] for r in s.rezepte.values()):
                        vorhanden.append(rezept["name"])
                    else:
                        s.rezepte[nummer] = rezept
                        neu += 1
            s.importe += 1
            s.protokoll = "\n".join(zeilen + ([f"Übersprungen, schon vorhanden: {', '.join(vorhanden)}"] if vorhanden else []) + [f"{neu} Rezepte importiert"])
            return self.antworten(200, {"import_id": s.importe})
        werte = json.loads(daten)
        if self.path in ("/api/property-type/", "/api/unit/"):
            liste = self.liste(self.path)
            liste.append({"id": 100 + len(liste), "base_unit": None, "fdc_id": None, **werte})
            return self.antworten(201, liste[-1])
        if self.path.endswith("/fdc/") or self.path == "/api/unit-conversion/":
            s.geschrieben.append((self.path, werte))
            if self.path.endswith("/fdc/"):     # wie in Tandoor: Die Bezugsmenge ändert sich, ein Preis bleibt stehen
                self.eintrag().update(properties_food_amount=100, properties_food_unit=GRAMM)
            return self.antworten(200, {})
        if self.path == "/api/recipe-book/":
            nummer = len(s.buecher) + 1
            s.buecher[nummer] = werte["name"]
            return self.antworten(201, {"id": nummer, "name": werte["name"]})
        s.eintraege.append((werte["book"], werte["recipe"]))
        self.antworten(201, {})


    def do_PATCH(self):
        werte = json.loads(self.inhalt())
        self.server.geschrieben.append((self.path, werte))
        if eintrag := self.eintrag():
            eintrag.update(werte)
            if bezug := werte.get("properties_food_unit"):
                eintrag["properties_food_unit"] = next(e for e in self.server.einheiten if e["id"] == bezug["id"])
        self.antworten(200, {})

    def do_PUT(self):
        """Zusammenführen: /api/food/9/merge/3/"""
        self.server.geschrieben.append((self.path, None))
        self.liste("/".join(self.path.split("/")[:3]) + "/").remove(self.eintrag())
        self.antworten(200, {})


def _starten(art, **felder):
    server = ThreadingHTTPServer(("127.0.0.1", 0), art)
    for name, wert in felder.items():
        setattr(server, name, wert)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    server.adresse = f"http://127.0.0.1:{server.server_port}"
    return server


def lmstudio():
    return _starten(_LMStudio, fragen=[], rezepte=[REZEPT])


def tandoor():
    return _starten(_Tandoor, rezepte={}, buecher={}, eintraege=[], protokoll="", importe=0, naechste=0, grenze=10**9,
                    arten=[], einheiten=[dict(GRAMM)], foods=[], umrechnungen=[], geschrieben=[], fdc_grenze=100, fdc_suchen=0)


def video(pfad, bilder, ton=True, sekunden=2):
    """Schreibt ein echtes Video, in dem jedes Bild (Pillow) so viele Sekunden zu sehen ist, auf Wunsch mit einem Pfeifton."""
    with av.open(str(pfad), "w") as datei:
        spur = datei.add_stream("h264", rate=5)
        spur.width, spur.height, spur.pix_fmt = *bilder[0].size, "yuv420p"
        tonspur = datei.add_stream("aac", rate=16000, layout="mono") if ton else None
        for bild in bilder:
            for _ in range(5 * sekunden):
                datei.mux(spur.encode(av.VideoFrame.from_image(bild)))
        datei.mux(spur.encode())
        if ton:
            welle = numpy.sin(numpy.arange(16000 * sekunden * len(bilder)) * 0.2).astype("float32")[None] * 0.3
            rahmen = av.AudioFrame.from_ndarray(welle, format="fltp", layout="mono")
            rahmen.sample_rate = 16000
            datei.mux(tonspur.encode(rahmen))
            datei.mux(tonspur.encode())
