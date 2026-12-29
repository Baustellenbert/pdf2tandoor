#!/usr/bin/env python3
"""Liest Rezepte aus PDFs, Bildern, Kochvideos und Rezeptseiten und schreibt sie als Importdatei für Tandoor.

Das Lesen läuft lokal: Fotos und Scans liest die Texterkennung von macOS (auf anderen Systemen RapidOCR), ein Modell
in LM Studio ordnet den Text. Das Modell bekommt die Bilder nie zum Lesen, weil es bei Bildern ohne lesbaren Text Rezepte
erfindet, sondern nur, um Fotos des Gerichts zu prüfen und Handgriffe in Videos zu beschreiben.
Fehlt ein Foto, sucht bilder.py ein freies im Netz. Dabei geht nur der Gerichtsname hinaus. Tandoor (Importieren > App > Tandoor)
erwartet ein ZIP, das pro Rezept ein weiteres ZIP mit recipe.json und optional einem Bild enthält. Eine einzelne JSON-Datei nimmt
dieser Import nicht an.

Diese Datei ist der Eingang für das Terminal und die Mac-App. Gelesen wird in quellen.py, geschrieben in ausgabe.py.
"""
import argparse
import base64
import json
import os
import signal
import sys
import traceback
from pathlib import Path

import ausgabe
import auswertung
import bilder
import links
import mehrzahl
import modell
import naehrwerte
import ordnung
import quellen
import tags
from modell import RezeptFehler
from tandoor import Tandoor
from vorlagen import IMAGE_TYPES


def main():
    parser = argparse.ArgumentParser(description="Wandelt Rezepte aus PDFs, Bildern, Kochvideos und Webseiten in eine Importdatei für Tandoor um.")
    parser.add_argument("quellen", nargs="*", metavar="QUELLE",
                        help="PDF, Bild (JPG, PNG, WebP, HEIC, TIFF), Text (TXT) oder Link zu einem Reel, Short, TikTok oder einer Rezeptseite")
    parser.add_argument("--zusammen", action="store_true",
                        help="alle angegebenen Bilder gehören zusammen, z. B. Vorder- und Rückseite")
    parser.add_argument("-o", "--ausgabe", type=Path, default=Path("ausgabe"), help="Zielordner (Standard: ausgabe)")
    parser.add_argument("--seiten", help="bei PDFs nur diese Seiten auswerten, z. B. 1-3,7 (ein ganzes Kochbuch dauert lange)")
    parser.add_argument("--modell", help="Modell in LM Studio (Standard: das gerade geladene)")
    parser.add_argument("--modelle", action="store_true", help="zeigt die Modelle in LM Studio")
    parser.add_argument("--lmstudio", default=modell.ADRESSE, metavar="URL", help=f"Adresse von LM Studio (Standard: {modell.ADRESSE})")
    parser.add_argument("--whisper", default=quellen.Optionen.whisper, metavar="NAME",
                        help=f"Whisper-Modell für Gesprochenes (Standard: {quellen.Optionen.whisper}, am genauesten: large-v3-turbo)")
    parser.add_argument("--browser", metavar="NAME", help="übernimmt für Videos die Anmeldung aus diesem Browser, z. B. firefox, chrome oder safari")
    parser.add_argument("--ohne-netz", action="store_true",
                        help="keine Bilder im Netz suchen (sonst geht der Name des Gerichts an Wikimedia Commons und Openverse)")
    parser.add_argument("--ablage", type=Path, default=quellen.Optionen.ablage, help=argparse.SUPPRESS)
    parser.add_argument("--json", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--tandoor", choices=sorted(TANDOOR), help=argparse.SUPPRESS)
    parser.add_argument("--bildsuche", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--openverse-pruefen", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--ausfuehrlich", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--packen", type=Path, help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.packen:
        return pack_for_app(args.packen)
    if args.openverse_pruefen:
        print(json.dumps(bilder.openverse_check()))
        return 0
    if args.modelle:
        return show_models(args.lmstudio)
    if args.bildsuche:
        exit_on_sigterm()
        bilder.run_batch(args.modell, args.lmstudio, True, sys.stdin, sys.stdout, args.ausfuehrlich)
        return 0
    if args.tandoor:
        return ask_tandoor(args)
    if not args.quellen:
        parser.error("Bitte mindestens eine Datei oder einen Link angeben")

    jobs = split_jobs(args.quellen, args.zusammen)
    if args.json:
        return run_for_app(jobs, args)
    try:
        args.modell = args.modell or modell.aussuchen(args.lmstudio)
        return run_in_terminal(jobs, args)
    except modell.ModellFehler as e:
        print(f"Fehler: {e}", file=sys.stderr)
        return 1
    finally:
        modell.aufraeumen(args.lmstudio)


def split_jobs(sources, together):
    """Ein Auftrag je Rezeptquelle: ein Link oder eine Liste von Dateien, die zusammengehören."""
    jobs, pictures = [], []
    for source in sources:
        if source.startswith(("http://", "https://")):
            jobs.append(source)
        elif together and Path(source).suffix.lower() in IMAGE_TYPES:
            pictures.append(Path(source))
        else:
            jobs.append([Path(source)])
    return jobs + [pictures] * bool(pictures)


def read(job, args, report):
    if isinstance(job, str):
        link = links.finden(job)
        if not link:
            raise RezeptFehler("Das ist kein Link zu einem Video oder einer Rezeptseite im Netz")
        job = link
    options = quellen.Optionen(modell=args.modell, lmstudio=args.lmstudio, seiten=args.seiten, ablage=args.ablage, whisper=args.whisper,
                               browser=args.browser)
    return quellen.auswerten(job, options, report)


def run_for_app(jobs, args):
    def work(report):
        results = [result for job in jobs for result in read(job, args, report)]
        return {"results": [{**r, "photo": base64_text(r["photo"])} for r in results], "vocabulary": tags.VOKABULAR}
    return answer_app(work)


def base64_text(data):
    return base64.b64encode(data).decode() if data else None


def exit_on_sigterm():
    """Beendet die Mac-App die Engine, räumt sie noch auf: angefangene Downloads, Zwischendateien und ein halb geladenes Modell."""
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))


def answer_app(work):
    """Schnittstelle für die Mac-App: je Schritt eine JSON-Zeile {"fortschritt": …}, zuletzt eine mit dem Ergebnis oder einem Fehler.
    Hat die Engine ein Modell geladen, steht das sofort in einer eigenen Zeile {"geladen": […]}."""
    def send(**line):
        print(json.dumps(line), flush=True)

    def report(text, share=None):
        send(fortschritt=text, **({} if share is None else {"anteil": share}))
    exit_on_sigterm()
    modell.beim_laden = lambda: send(geladen=modell.GELADEN)
    try:
        answer = work(report)
    except RezeptFehler as e:
        answer = {"error": str(e), **({"art": e.art} if e.art else {})}
    except SystemExit:
        answer = {"error": "Abgebrochen"}
    except Exception as e:      # die App soll auch unerwartete Fehler anzeigen
        traceback.print_exc()
        answer = {"error": f"Unerwarteter Fehler: {type(e).__name__}: {e}"}
    send(**answer, geladen=modell.GELADEN)
    return 1 if "error" in answer else 0


def existing(tandoor, data, args, report):
    """Zu jedem Namen die Rezepte in Tandoor, die so oder so ähnlich heißen."""
    return {name: [{**r, "bild_daten": base64_text(tandoor.vorschaubild(r["id"]))} for r in tandoor.vorhandene(name)] for name in data["namen"]}


def one_recipe(tandoor, data, args, report):
    recipe = tandoor.rezept(data["id"])
    return {**tandoor.uebersicht(recipe), "bild_daten": base64_text(tandoor.vorschaubild(data["id"])), "werte": naehrwerte.werte(recipe),
            "funde": ordnung.pruefen(recipe, naehrwerte.Grundlage(tandoor))}


def add_nutrition(tandoor, data, args, report):
    values, hints = naehrwerte.setzen(tandoor, data["id"], data["zutaten"], data["gewichte"], data.get("umrechnungen", ()), report)
    return {"werte": values, "hinweise": hints}


def set_plural(tandoor, data, args, report):
    mehrzahl.mehrzahl_setzen(tandoor, data["art"], data["id"], data["name"], data["plural"])
    return {"ok": True}


def merge(tandoor, data, args, report):
    return {"ok": True, "name": mehrzahl.zusammenfuehren(tandoor, data["art"], data["ziel"], data["weg"], data["ziel_name"], data["weg_name"], data["plural"])}


def match_names(tandoor, data, args, report):
    """Vor dem Senden: Rezepte, in denen Zutaten so heißen, wie Tandoor sie schon kennt."""
    known = mehrzahl.vorhandene(tandoor)
    for recipe in data["rezepte"]:
        mehrzahl.angleichen(recipe, known)
    return {"rezepte": data["rezepte"]}


# Was die Mac-App über Rezepte erfragen kann, die schon in Tandoor sind
TANDOOR = {"vorhandene": existing, "rezept": one_recipe, "setzen": add_nutrition, "mehrzahl_setzen": set_plural, "zusammenfuehren": merge, "angleichen": match_names,
           "namen": lambda tandoor, data, args, report: mehrzahl.namen(tandoor, auswertung.asker(args), report),
           "pruefung": lambda tandoor, data, args, report: ordnung.alle_pruefen(tandoor, report),
           "vorschlag": lambda tandoor, data, args, report: naehrwerte.vorschlagen(tandoor, data["id"], args, report)}


def ask_tandoor(args):
    """Die Angaben kommen als JSON über die Standardeingabe, der Zugang über die Umgebung: In den Argumenten könnte ihn jedes Programm lesen."""
    def work(report):
        with Tandoor(os.environ["TANDOOR_URL"], os.environ["TANDOOR_TOKEN"]) as tandoor:
            return {"ergebnis": TANDOOR[args.tandoor](tandoor, json.load(sys.stdin), args, report)}
    return answer_app(work)


def pack_for_app(target):
    """Liest die (in der App bearbeiteten) Rezepte von der Standardeingabe und schreibt das ZIP."""
    results = json.load(sys.stdin)
    for result in results:
        result["photo"] = base64.b64decode(result["photo"]) if result.get("photo") else None
    ausgabe.limit_edits(results)
    ausgabe.write_zip(results, target)
    return 0


def show_models(host):
    try:
        found = modell.modelle(host)
    except modell.ModellFehler as e:
        print(f"Fehler: {e}", file=sys.stderr)
        return 1
    for entry in found:
        notes = ["geladen"] * bool(entry.get("loaded_instances")) + ["mit Bildverständnis" if modell.kann_sehen(entry) else "nur Text"]
        notes += [] if modell.geeignet(entry) else ["Kontextfenster zu klein"]
        print(f"{entry['key']}  ({', '.join(notes)})")
    return 0


def print_progress(text, share=None):
    """Bei einem Download zählt eine einzige Zeile hoch."""
    print(f"\r  {text}", end="\n" if share is None or share >= 1 else "", flush=True)


def run_in_terminal(jobs, args):
    results, failed = [], 0
    for job in jobs:
        print(f"\n--- {job if isinstance(job, str) else ' + '.join(p.name for p in job)} wird gelesen ...", flush=True)
        try:
            found = read(job, args, print_progress)
        except RezeptFehler as e:
            failed += 1
            print(f"  Fehler: {e}", file=sys.stderr)
            continue
        if not args.ohne_netz:
            search_missing(found, args)
        for result in found:
            ausgabe.print_recipe(result)
        results += found
    if results:
        target = ausgabe.write_output(results, args.ausgabe)
        print(f"\n{len(results)} Rezept(e) geschrieben: {target}")
    if failed:
        print(f"{failed} Eingabe(n) nicht verarbeitet.", file=sys.stderr)
    return 1 if failed else 0


def search_missing(results, args):
    """Sucht im Netz ein Bild für Rezepte ohne eines. Fehlschläge werden als Hinweis vermerkt."""
    state = {}
    for result in (r for r in results if not r["photo"]):
        try:
            photo, info = bilder.web_image(result["recipe"]["name"], args.modell, args.lmstudio, True, state)
        except bilder.OhneNetz:
            result["hints"].append("Bild im Netz nicht gesucht: keine Verbindung zu den Bildquellen")
            continue
        except (bilder.QuelleFehler, modell.ModellFehler) as e:
            result["hints"].append(f"Bild im Netz nicht gesucht: {e}")
            continue
        if photo:
            result["photo"], result["photo_source"] = photo, info
            ausgabe.add_credit(result)


if __name__ == "__main__":
    sys.exit(main())
