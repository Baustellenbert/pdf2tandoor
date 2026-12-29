"""Verbindung zu LM Studio: Modelle auflisten, laden und befragen.

Die Größe des Kontextfensters legt LM Studio beim Laden fest, nicht je Anfrage. Voreingestellt ist sie oft zu klein für
eine ganze Rezeptseite, und ein weiteres Laden ersetzt das Modell nicht, sondern legt eine zweite Kopie in den Speicher.
Darum prüft bereit(), was geladen ist, und lädt nur, wenn es nötig ist.
"""
import http.client
import json
import os
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ADRESSE = "http://localhost:1234"
KONTEXT = 16384            # so viel braucht ein Durchgang: Anweisung, Rezeptseiten und Antwort


class RezeptFehler(Exception):
    """Fehler, der dem Nutzer ohne Traceback gezeigt wird. An art erkennt die Mac-App, was sie dazu anbieten kann."""
    art = None


class KeinRezept(RezeptFehler):
    """In der Quelle steht kein Rezept oder kein lesbarer Text."""
    art = "kein_rezept"


class KeinInternet(RezeptFehler):
    """Die Quelle ist nicht erreichbar."""
    art = "netz"


class AnmeldungNoetig(RezeptFehler):
    """Die Plattform zeigt das Video nur angemeldeten Nutzern."""
    art = "anmeldung"


class ModellFehler(RezeptFehler):
    """LM Studio antwortet nicht oder nicht brauchbar."""
    art = "modell"


class ZuLang(ModellFehler):
    """Der Text oder die Antwort passt nicht ins Kontextfenster."""
    art = None


_BEREIT = {}        # (Adresse, Modell) -> {"id", "kontext", "eintrag"}, einmal je Programmlauf geprüft
GELADEN = []        # Instanzen, die dieses Programm geladen hat und die am Ende wieder aus dem Speicher dürfen
beim_laden = None   # wird aufgerufen, sobald GELADEN gewachsen ist: Die Mac-App muss davon wissen, auch wenn die Engine danach abbricht


def _wurzel(host):
    host = host.strip().rstrip("/")
    for ende in ("/api/v1", "/v1"):       # wer die Adresse aus LM Studio kopiert, hat das oft dabei
        host = host[:-len(ende)] if host.endswith(ende) else host
    return host


def _anfrage(host, pfad, daten=None, timeout=1800):
    kopf = {"Content-Type": "application/json"}
    if os.environ.get("LM_API_TOKEN"):
        kopf["Authorization"] = f"Bearer {os.environ['LM_API_TOKEN']}"
    request = urllib.request.Request(_wurzel(host) + pfad, headers=kopf, data=None if daten is None else json.dumps(daten).encode())
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return json.load(response)
    except urllib.error.HTTPError as e:
        if e.code in (401, 403):
            raise ModellFehler("LM Studio verlangt einen API-Token. Schalte die Anmeldung in den Server-Einstellungen von LM Studio aus "
                               "(im Terminal geht auch die Umgebungsvariable LM_API_TOKEN).")
        fehler = ModellFehler(f"LM Studio meldet: {_fehlertext(e.read().decode(errors='replace'))}")
        fehler.code = e.code
        raise fehler
    except (json.JSONDecodeError, UnicodeDecodeError):
        raise ModellFehler("LM Studio hat keine verwertbare Antwort geliefert.")
    except (OSError, ValueError, http.client.HTTPException) as e:
        raise ModellFehler(f"LM Studio ist unter {_wurzel(host)} nicht erreichbar ({getattr(e, 'reason', e)}). Läuft dort der Server?")


def _fehlertext(text):
    try:
        fehler = json.loads(text)["error"]
        return str(fehler.get("message") or fehler) if isinstance(fehler, dict) else str(fehler)
    except (ValueError, KeyError, TypeError):
        return text[:300]


def modelle(host=ADRESSE):
    """Die Sprachmodelle in LM Studio, geladene zuerst."""
    antwort = _anfrage(host, "/api/v1/models", timeout=20)
    liste = antwort.get("models") if isinstance(antwort, dict) else None
    if not isinstance(liste, list):
        raise ModellFehler("Dieses LM Studio ist zu alt. Die App braucht Version 0.4 oder neuer.")
    return sorted((m for m in liste if m.get("type") == "llm" and m.get("key")), key=lambda m: not m.get("loaded_instances"))


def kann_sehen(eintrag):
    return bool((eintrag.get("capabilities") or {}).get("vision"))


def geeignet(eintrag):
    return (eintrag.get("max_context_length") or KONTEXT) >= KONTEXT


def aussuchen(host):
    """Ohne Angabe: das geladene Modell, sonst das einzige vorhandene."""
    liste = [m for m in modelle(host) if geeignet(m)]
    if liste and (liste[0].get("loaded_instances") or len(liste) == 1):
        return liste[0]["key"]
    if not liste:
        raise ModellFehler("In LM Studio gibt es noch kein passendes Modell. Lade dort zuerst eins herunter.")
    raise ModellFehler("Bitte ein Modell wählen, mit --modell und einem von diesen Namen: " + ", ".join(m["key"] for m in liste))


def unterbrechbar(arbeit, bei_abbruch):
    """Lässt arbeit() in einem eigenen Faden laufen und wartet darauf. Soll das Programm vorher enden (SIGTERM, Strg-C),
    kommt erst noch bei_abbruch(auftrag) dran."""
    with ThreadPoolExecutor(1) as faden:
        auftrag = faden.submit(arbeit)
        try:
            return auftrag.result()
        except (SystemExit, KeyboardInterrupt):
            bei_abbruch(auftrag)
            raise


def _laden(model, host, kontext):
    """Lädt das Modell und gibt den Namen der Instanz zurück."""
    def wieder_entladen(auftrag):       # LM Studio lädt weiter, auch wenn niemand mehr wartet
        try:
            entladen(auftrag.result(), host)
        except ModellFehler:
            pass
    daten = {"model": model, "context_length": kontext}
    return unterbrechbar(lambda: _anfrage(host, "/api/v1/models/load", daten, timeout=900).get("instance_id") or model, wieder_entladen)


def bereit(model, host, kontext=KONTEXT):
    """Sorgt dafür, dass das Modell mit genug Kontext geladen ist, und gibt {"id", "kontext", "eintrag"} zurück."""
    bekannt = _BEREIT.get((host, model))
    if bekannt and bekannt["kontext"] >= kontext:
        return bekannt
    alle = modelle(host)
    da = {i.get("id") for m in alle for i in m.get("loaded_instances") or []}
    GELADEN[:] = [ident for ident in GELADEN if ident in da]        # LM Studio entlädt auch von selbst
    eintrag = next((m for m in alle if m["key"] == model), None)
    if eintrag is None:
        raise ModellFehler(f"In LM Studio fehlt das Modell „{model}“.")
    if not geeignet(eintrag):
        raise ModellFehler(f"Das Modell „{model}“ hat ein zu kleines Kontextfenster ({eintrag['max_context_length']}). Nötig sind {KONTEXT} Token.")
    if kontext > (eintrag.get("max_context_length") or kontext):
        raise ZuLang("Auf einer Seite steht zu viel Text für dieses Modell")
    instanzen = [(i["id"], (i.get("config") or {}).get("context_length") or 0) for i in eintrag.get("loaded_instances") or [] if i.get("id")]
    passend = max(instanzen, key=lambda i: i[1], default=("", 0))
    if passend[1] < kontext:
        for ident, _ in instanzen:       # sonst läge das Modell doppelt im Speicher
            entladen(ident, host)
        aufraeumen(host)                    # und ein anderes, das dieses Programm geladen hat, bliebe daneben liegen
        passend = (_laden(model, host, kontext), kontext)
        GELADEN.append(passend[0])
        if beim_laden:
            beim_laden()
    _BEREIT[(host, model)] = {"id": passend[0], "kontext": passend[1], "eintrag": eintrag}
    return _BEREIT[(host, model)]


def entladen(ident, host):
    _anfrage(host, "/api/v1/models/unload", {"instance_id": ident}, timeout=60)
    if ident in GELADEN:
        GELADEN.remove(ident)
    for schluessel in [k for k, stand in _BEREIT.items() if stand["id"] == ident]:      # sonst gilt es weiter als geladen
        del _BEREIT[schluessel]


def aufraeumen(host, behalten=()):
    """Nimmt aus dem Speicher, was dieses Programm geladen hat."""
    for ident in [i for i in GELADEN if i not in behalten]:
        try:
            entladen(ident, host)
        except ModellFehler:
            pass


def _denken(eintrag):
    """Nachdenken kostet hier nur Zeit. Gibt den Wert für reasoning_effort zurück, None, wenn das Modell den Schalter nicht kennt."""
    denken = (eintrag.get("capabilities") or {}).get("reasoning")
    if not isinstance(denken, dict):
        return None
    erlaubt = denken.get("allowed_options") or []
    return "none" if {"off", "none"} & set(erlaubt) else "low" if "low" in erlaubt else None


def fragen(prompt, schema, model, host, bilder=(), antwort_token=600, kontext=KONTEXT):
    """Stellt eine Frage und gibt die Antwort passend zum Schema zurück. bilder sind JPEGs als Base64."""
    for versuch in (1, 2):
        stand = bereit(model, host, kontext)
        if bilder and not kann_sehen(stand["eintrag"]):
            raise ModellFehler(f"Das Modell „{model}“ kann keine Bilder ansehen. Wähle dafür eins mit Bildverständnis.")
        denken = _denken(stand["eintrag"])
        denkt = denken != "none" and bool((stand["eintrag"].get("capabilities") or {}).get("reasoning"))
        inhalt = [{"type": "text", "text": prompt}] + [
            {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{bild}"}} for bild in bilder] if bilder else prompt
        daten = {
            "model": stand["id"], "messages": [{"role": "user", "content": inhalt}], "stream": False, "temperature": 0,
            "max_tokens": antwort_token + (2000 if denkt else 0),       # das Nachdenken zählt mit
            "response_format": {"type": "json_schema", "json_schema": {"name": "antwort", "strict": True, "schema": schema}},
            **({"reasoning_effort": denken} if denken else {}),
        }
        try:
            antwort = _anfrage(host, "/v1/chat/completions", daten)
            break
        except ModellFehler as e:
            # In LM Studio kann das Modell inzwischen entladen worden sein: neu nachsehen und einmal wiederholen
            _BEREIT.pop((host, model), None)
            if versuch == 2 or not 400 <= getattr(e, "code", 0) < 600:
                raise
    try:
        wahl = antwort["choices"][0]
        if wahl.get("finish_reason") == "length":
            raise ZuLang("Die Antwort des Modells wurde abgeschnitten, weil auf einer Seite zu viel steht oder das Modell zu lange nachdenkt")
        # Manche Versionen legen die Antwort denkender Modelle in reasoning_content ab
        text = wahl["message"].get("content") or wahl["message"].get("reasoning_content") or ""
        content = json.loads(text)
        return {key: content[key] for key in schema["required"]}
    except (KeyError, IndexError, TypeError, AttributeError, json.JSONDecodeError):
        raise ModellFehler("Das Modell hat keine verwertbare Antwort geliefert.")
