"""Schreibt Rezepte als Importdatei für Tandoor und zeigt sie im Terminal."""
import io
import json
import re
import time
import unicodedata
import zipfile

import bilder
from zutaten import clip


def slug(name):
    name = name.lower().translate(str.maketrans({"ä": "ae", "ö": "oe", "ü": "ue", "ß": "ss"}))
    name = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", name).strip("-")[:60] or "rezept"


def format_ingredient(i):
    if i["is_header"]:
        return f"  [{i['note']}]"
    amount = "" if i["no_amount"] else f"{i['amount']:g}"
    unit = i["unit"]["name"] if i["unit"] else ""
    note = f" ({i['note']})" if i["note"] else ""
    return f"  {amount:>7} {unit:<8} {i['food']['name']}{note}"


def bild_text(result):
    if not result["photo"]:
        return "ohne Bild"
    return f"mit Bild aus dem Netz ({bilder.credit_text(result['photo_source'])})" if result["photo_source"] else "mit Bild aus der Vorlage"


def add_credit(result):
    """Hängt die Namensnennung für ein Bild aus dem Netz an die Beschreibung, die CC-Lizenzen verlangen."""
    if not (result["photo"] and result.get("photo_source")):
        return
    recipe, credit = result["recipe"], bilder.credit_text(result["photo_source"])
    if credit not in recipe["description"]:
        recipe["description"] = f"{clip(recipe['description'], 510 - len(credit))}\n\n{credit}" if recipe["description"] else credit


def print_recipe(result):
    recipe = result["recipe"]
    print(f"\n{recipe['name']}")
    print(f"  {recipe['servings']} {recipe['servings_text']} | Arbeitszeit {recipe['working_time']} min | "
          f"Wartezeit {recipe['waiting_time']} min | {len(recipe['steps'])} Schritte | "
          f"{bild_text(result)}")
    print(f"  Tags: {', '.join(k['name'] for k in recipe['keywords'])}")
    if result["tag_info"]:
        print(f"  {result['tag_info']}")
    filled = [step for step in recipe["steps"] if step["ingredients"]]
    for step in filled:
        if len(filled) > 1:
            print(f"  Zu Schritt {step['order'] + 1}{': ' + step['name'] if step['name'] else ''}")
        for ingredient in step["ingredients"]:
            print(format_ingredient(ingredient))
    for text in result.get("berichtigt", []):
        print(f"  {text}")
    for hint in result["hints"]:
        print(f"  ! {hint}")


def write_zip(results, target):
    """Schreibt das Import-ZIP. Gibt die Namen der enthaltenen Rezeptdateien zurück."""
    names = []
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as outer:
        for result in results:
            base = name = slug(result["recipe"]["name"])
            n = 2
            while name in names:
                name, n = f"{base}-{n}", n + 1
            names.append(name)
            inner = io.BytesIO()
            with zipfile.ZipFile(inner, "w", zipfile.ZIP_DEFLATED) as z:
                z.writestr("recipe.json", json.dumps(result["recipe"], ensure_ascii=False, indent=2))
                if result["photo"]:
                    z.writestr("image.jpg", result["photo"])
            outer.writestr(f"{name}.zip", inner.getvalue())
    return names


def write_output(results, folder):
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / f"tandoor-import-{time.strftime('%Y%m%d-%H%M%S')}.zip"
    for name, result in zip(write_zip(results, target), results):
        (folder / f"{name}.json").write_text(
            json.dumps(result["recipe"], ensure_ascii=False, indent=2), encoding="utf-8")
    return target


def limit_edits(results):
    """Begrenzt, was in der App geändert wurde, auf das, was Tandoor annimmt."""
    for result in results:
        recipe = result["recipe"]
        recipe["name"] = clip(recipe["name"], 128) or "Unbenanntes Rezept"
        recipe["servings"] = max(1, recipe["servings"])
        recipe["servings_text"] = clip(recipe["servings_text"], 32)
        for key in ("working_time", "waiting_time"):
            recipe[key] = max(0, recipe[key])
        add_credit(result)
        names = dict.fromkeys(clip(k["name"], 64) for k in recipe["keywords"])
        recipe["keywords"] = [{"name": name, "description": ""} for name in names if name]
        # In der App geleerte Schritte weglassen, der erste trägt die Zutaten
        recipe["steps"] = [step for step in recipe["steps"] if step["instruction"].strip() or step["ingredients"]] \
            or recipe["steps"][:1]
        for ingredient in (i for step in recipe["steps"] for i in step["ingredients"]):
            ingredient["note"] = clip(ingredient["note"], 256)
            for key in ("food", "unit"):
                if ingredient[key]:
                    ingredient[key]["name"] = clip(ingredient[key]["name"], 128)
                    if not ingredient[key]["name"]:
                        ingredient[key] = None
