# Rezept2Tandoor

Mac-App, die Rezepte aus PDFs, Scans und Fotos liest und in das eigene [Tandoor](https://github.com/TandoorRecipes/recipes) importiert.

Das Lesen läuft komplett auf dem eigenen Mac: Die Texterkennung von macOS liest die Seiten, ein lokales Sprachmodell in [Ollama](https://ollama.com) ordnet den Text. Danach vergleicht die App das Ergebnis mit dem erkannten Text und markiert, was man prüfen sollte.

Dies ist ein privates Projekt und kein Teil von Tandoor.

## Voraussetzungen

- macOS 14 oder neuer (getestet auf einem Mac mit Apple-Chip)
- Ollama mit dem Modell `gemma4:e4b`:

```bash
ollama pull gemma4:e4b
```

## Installation

Es gibt keinen fertigen Download, die App wird aus dem Quellcode gebaut. Das braucht die Xcode Command Line Tools und Python ab 3.10:

```bash
app/bauen.sh
```

Das Skript erwartet Python 3.12 von Homebrew. Ein anderes gibt man mit `PYTHON=/pfad/zu/python3 app/bauen.sh` an.
Die fertige `Rezept2Tandoor.app` liegt danach neben dieser Anleitung und gehört in den Ordner „Programme“.

## Benutzung

1. PDFs oder Bilder ins Fenster ziehen. Bei mehreren Bildern fragt die App, ob sie zusammengehören.
2. Rezepte durchsehen, vor allem die mit dem orangen Dreieck. Alle Felder lassen sich ändern.
3. „An Tandoor senden“ importiert alle Rezepte direkt.

Pro Rezept dauert es etwa 1 bis 2 Minuten.

### Mit Tandoor verbinden

Beim ersten Senden fragt die App nach Adresse und API-Token. Später geht das über „Tandoor verbinden …“ im App-Menü.

Den Token gibt es in Tandoor unter **Einstellungen → API → Neu**. Der Scope bleibt auf `read write`. Tandoor zeigt den Token nur direkt nach dem Anlegen.

- Der Token liegt im Schlüsselbund von macOS und geht nur an die eingetragene Adresse.
- Rezepte, deren Namen es in Tandoor schon gibt, überspringt Tandoor. Die App nennt sie danach.
- Tandoor hängt jedem importierten Rezept ein Schlagwort wie „Import 1“ an.
- Steht vor Tandoor eine eigene Anmeldeseite (z. B. Authelia), klappt das Senden nur, wenn `/api/` davon ausgenommen ist.

### Ohne Verbindung

Das Symbol neben „An Tandoor senden“ sichert alle Rezepte als ZIP. In Tandoor dann auf „Importieren“ gehen, „App“ und in der Liste „Tandoor“ wählen und das ZIP hochladen, ohne es zu entpacken.

## Grenzen

- Verglichen wird mit dem erkannten Text. Verliest sich schon die Texterkennung, fällt das nicht immer auf. Bei Fotos deshalb kurz gegen das Original schauen.
- Alle Zutaten hängen am ersten Schritt. Bei „2-3 EL“ steht die kleinere Zahl als Menge, die Spanne in der Notiz.
- Handschrift ist nicht getestet.
- Das Senden ist mit Tandoor 2.7.9 getestet. Tandoor 1.5 hat dieselbe Schnittstelle, ist aber nicht getestet.

## Terminal

Dasselbe ohne App, das Ergebnis landet als ZIP im Ordner `ausgabe`. Braucht Python ab 3.9.

```bash
./rezept2tandoor rezept.pdf foto.heic
```

| Option | Bedeutung |
|---|---|
| `--zusammen` | alle angegebenen Bilder gehören zu einem Rezept |
| `--seiten 1-3,7` | bei PDFs nur diese Seiten, nötig bei langen PDFs wie Kochbüchern |
| `-o ORDNER` | Zielordner |
| `--modell NAME` | anderes Ollama-Modell |
| `--ollama URL` | Adresse von Ollama, Standard `http://localhost:11434` |

## Lizenz

[AGPL-3.0](LICENSE)
