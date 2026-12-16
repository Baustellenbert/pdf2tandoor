# Rezept2Tandoor selbst bauen

Diese Anleitung bringt dich von einem Mac ohne Vorkenntnisse bis zur laufenden App. Es gibt keinen fertigen Download: Die App wird aus dem Quellcode gebaut. Dafür gibt es ein Skript, `app/bauen.sh`, das alles Nötige erledigt.

Geprüft wurde auf einem Mac mit Apple-Chip und macOS 27. Was nicht geprüft ist, steht ganz unten unter [Grenzen](#grenzen).

## Inhalt

1. [Voraussetzungen](#1-voraussetzungen)
2. [Quellcode holen](#2-quellcode-holen)
3. [Bauen](#3-bauen)
4. [In „Programme“ legen](#4-in-programme-legen)
5. [Erster Start](#5-erster-start)
6. [Einstellungen des Skripts](#6-einstellungen-des-skripts)
7. [Aktualisieren](#7-aktualisieren)
8. [Fehlerhilfe](#8-fehlerhilfe)
9. [Grenzen](#grenzen)

Alle Befehle in dieser Anleitung gibst du im Terminal ein. Das Terminal findest du mit ⌘ Leertaste, wenn du „Terminal“ eintippst. Jeden Befehl bestätigst du mit der Eingabetaste.

## 1. Voraussetzungen

Du brauchst einen Mac mit **macOS 14 oder neuer**. Die Version zeigt dieser Befehl:

```bash
sw_vers -productVersion
```

### Xcode Command Line Tools

Sie enthalten den Compiler für Swift und `git`. Das vollständige Xcode aus dem App Store brauchst du nicht.

Prüfen:

```bash
xcode-select -p
```

Die Ausgabe `/Library/Developer/CommandLineTools` heißt: vorhanden. Kommt kein Pfad, installieren:

```bash
xcode-select --install
```

Es öffnet sich ein Fenster, das die Installation anbietet. Danach den Befehl `xcode-select -p` noch einmal ausführen.

### Homebrew

Prüfen:

```bash
brew --version
```

Eine Zeile mit `Homebrew` und einer Versionsnummer heißt: vorhanden. Fehlt es, findest du den Installationsbefehl auf [brew.sh](https://brew.sh). Auf einem Mac mit Apple-Chip landet Homebrew unter `/opt/homebrew`, auf einem Intel-Mac unter `/usr/local`.

### Python 3.12

Prüfen:

```bash
/opt/homebrew/bin/python3.12 --version
```

Erwartet wird `Python 3.12.…`. Fehlt es, installieren:

```bash
brew install python@3.12
```

Auf einem Intel-Mac liegt Python unter `/usr/local/bin/python3.12`. Siehe dazu [Einstellungen des Skripts](#6-einstellungen-des-skripts).

### Ollama und das Modell gemma4:e4b

Ollama ist das Programm, das das Sprachmodell ausführt. Die App spricht mit Ollama über `http://localhost:11434`, das Modell läuft also auf deinem Mac.

1. Lade Ollama für den Mac von [ollama.com/download](https://ollama.com/download) herunter, ziehe es in „Programme“ und starte es.
2. Prüfe, ob Ollama antwortet:

   ```bash
   curl -s http://localhost:11434/api/tags
   ```

   Kommt eine Antwort mit `"models"`, läuft Ollama. Kommt nichts zurück, ist Ollama nicht gestartet.

3. Lade das Modell. Das ist einmalig und braucht viel Speicherplatz; auf dem Testmac belegt es 9,6 GB:

   ```bash
   ollama pull gemma4:e4b
   ```

4. Prüfe, ob das Modell da ist:

   ```bash
   ollama list
   ```

   In der Liste muss `gemma4:e4b` stehen.

Findet das Terminal den Befehl `ollama` nicht, starte die Ollama-App einmal und versuche es danach erneut. Ob die App dafür den Befehl anlegt, habe ich nicht geprüft.

## 2. Quellcode holen

```bash
cd ~
git clone https://github.com/Baustellenbert/pdf2tandoor.git
cd pdf2tandoor
```

Der Ordner `pdf2tandoor` liegt danach in deinem Benutzerordner, also unter `~/pdf2tandoor`. Das Repository ist öffentlich, du brauchst kein GitHub-Konto.

## 3. Bauen

Im Ordner `pdf2tandoor` (siehe Schritt 2):

```bash
app/bauen.sh
```

Das Skript läuft in vier Schritten:

| Schritt | Was passiert |
|---|---|
| `1/4 Werkzeug verpacken` | Legt im Ordner `BAU` (standardmäßig ein neuer temporärer Ordner) eine eigene Python-Umgebung an, installiert `requirements.txt` und PyInstaller und packt `rezept2tandoor.py` damit in ein Programm. Dafür lädt es Pakete aus dem Internet. Die Pip-Ausgaben sind unterdrückt, bei diesem Schritt bleibt es deshalb länger still. |
| `2/4 Symbol zeichnen` | Zeichnet das App-Symbol mit `symbol.swift` und erzeugt daraus `AppIcon.icns`. |
| `3/4 App kompilieren` | Übersetzt die Swift-Dateien in `app/` mit `swiftc`. Ziel ist macOS 14.0. |
| `4/4 Zusammensetzen` | Baut das App-Paket `Rezept2Tandoor.app`, legt das Werkzeug unter `Contents/Resources/werkzeug` ab und signiert die App ad hoc. Diese Signatur gilt nur auf diesem Mac, es gibt kein Entwicklerzertifikat. |

Am Ende erscheint diese Ausgabe:

```
1/4 Werkzeug verpacken
2/4 Symbol zeichnen
3/4 App kompilieren
4/4 Zusammensetzen
../Rezept2Tandoor.app: replacing existing signature
Fertig: ../Rezept2Tandoor.app
```

- Die Zeile `replacing existing signature` ist normal.
- Der Pfad `../` ist relativ zum Ordner `app/`. Die fertige App liegt also in `~/pdf2tandoor/Rezept2Tandoor.app`. Prüfen kannst du das mit `ls -d Rezept2Tandoor.app`.
- Beim Test dauerte der ganze Lauf etwa eine halbe Minute.
- Kommt eine Fehlermeldung statt `Fertig`, siehe [Fehlerhilfe](#8-fehlerhilfe).

## 4. In „Programme“ legen

1. Öffne den Ordner mit dem Befehl `open ~/pdf2tandoor`. Er öffnet sich im Finder.
2. Öffne ein zweites Finder-Fenster mit „Programme“: Im Finder ⇧⌘A drücken.
3. Ziehe `Rezept2Tandoor.app` aus `pdf2tandoor` in das Fenster „Programme“.

Fragt macOS nach einem Passwort, ist das dein Passwort für deinen Mac-Benutzer.

## 5. Erster Start

1. Doppelklicke in „Programme“ auf **Rezept2Tandoor**.
2. Beim Test kam keine Warnung. Zeigt macOS trotzdem einen Hinweis, dass die App nicht überprüft werden kann, öffne sie mit Rechtsklick → **Öffnen**.
3. Steht in der App „Ollama läuft nicht“, starte Ollama oder klicke auf **Ollama starten**. Steht dort „In Ollama fehlt das Modell gemma4:e4b“, führe `ollama pull gemma4:e4b` aus.
4. Verbinde die App mit deinem Tandoor. Beim ersten Senden fragt sie nach Adresse und API-Token. Den Token legst du in Tandoor unter **Einstellungen → API → Neu** an, mit dem Scope `read write`. Tandoor zeigt ihn nur direkt nach dem Anlegen. Die App speichert ihn im Schlüsselbund von macOS.

Wie du die App benutzt, steht im [README im Hauptordner](../README.md#benutzung).

## 6. Einstellungen des Skripts

Das Skript liest drei Umgebungsvariablen. Du setzt sie vor den Befehl, ohne `export`:

| Variable | Standard | Wofür | Beispiel |
|---|---|---|---|
| `PYTHON` | `/opt/homebrew/bin/python3.12` | Python, mit dem die Werkzeug-Umgebung angelegt wird | `PYTHON=/usr/local/bin/python3.12 app/bauen.sh` |
| `BAU` | ein neuer temporärer Ordner | Zwischenstand des Baus, also die Python-Umgebung und Zwischenprodukte | `BAU="$HOME/Library/Caches/rezept2tandoor-bau" app/bauen.sh` |
| `ZIEL` | `../Rezept2Tandoor.app`, also `~/pdf2tandoor/Rezept2Tandoor.app` | Ort, an dem die fertige App landet | `ZIEL="$HOME/Desktop/Rezept2Tandoor.app" app/bauen.sh` |

Mehrere Variablen gehen zusammen, zum Beispiel `PYTHON=/usr/local/bin/python3.12 BAU="$HOME/Library/Caches/rezept2tandoor-bau" app/bauen.sh`.

- **`PYTHON`**: Der Standardpfad gilt für Macs mit Apple-Chip. Auf einem Intel-Mac liegt Homebrew unter `/usr/local`, dort musst du den Pfad angeben. Das Skript-Kommentar nennt Python ab 3.10. Den Standard 3.12 habe ich geprüft, andere Versionen nicht.
- **`BAU`**: Das Skript räumt den Ordner nicht auf. Der Standardordner bleibt also nach jedem Bau liegen. Legst du `BAU` selbst fest, wird die Python-Umgebung beim nächsten Bau wiederverwendet, wenn dort schon PyInstaller liegt. Das Skript prüft nicht, ob sich `requirements.txt` geändert hat. Änderst du die Datei, lösche den Ordner `BAU` vorher von Hand. Im Test sparte die Wiederverwendung etwa 8 Sekunden.
- **`ZIEL`**: Das Skript löscht, was am Zielort liegt, bevor es die neue App dorthin schreibt, und fragt nicht nach. Das passiert erst in Schritt 4. Scheitert der Bau vorher, bleibt eine vorhandene App unangetastet. Zeige `ZIEL` deshalb nur dann auf einen Ort mit einer vorhandenen App, wenn du sie ersetzen willst.

## 7. Aktualisieren

Im Ordner `pdf2tandoor`:

```bash
git status
git pull
app/bauen.sh
```

- `git status` sollte nichts Geändertes zeigen. Die gebaute App wird von Git ignoriert.
- Bei `git pull` darf es keine lokalen Änderungen am Quellcode geben. Schlägt er fehl, liste sie mit `git status` auf und frage nach, bevor du etwas verwirfst.

Danach:

1. Beende Rezept2Tandoor mit ⌘Q, falls es läuft.
2. Ziehe die neue `~/pdf2tandoor/Rezept2Tandoor.app` in „Programme“ und bestätige **Ersetzen**.
3. Starte die App.

Nach einem Update fragt macOS eventuell nach dem Zugriff auf den Schlüsselbund. Das kommt daher, dass die App nur lokal signiert ist und jeder Bau eine neue Signatur bekommt. Ob und wie oft das passiert, habe ich nicht geprüft.

## 8. Fehlerhilfe

Diese Fälle habe ich aus dem Skript belegt oder selbst nachgestellt.

**`…/python3.12: No such file or directory` bei `1/4`**
Python 3.12 liegt nicht am Standardpfad. Installiere es mit `brew install python@3.12` oder gib den Pfad an, etwa `PYTHON=/usr/local/bin/python3.12 app/bauen.sh`. Dazu gehört `PYTHON` in [Einstellungen des Skripts](#6-einstellungen-des-skripts). Den Fall habe ich mit einem falschen Pfad nachgestellt.

**Eine Meldung von `xcrun` bei `2/4` oder davor**
Die Command Line Tools fehlen oder sind nicht erreichbar. Installiere sie mit `xcode-select --install` und starte den Bau neu. Ich habe das mit einem ungültigen `DEVELOPER_DIR` nachgestellt, nicht auf einem Mac ohne Tools. Die genaue Meldung dort kann anders aussehen.

**„Ollama läuft nicht. Bitte starten und erneut versuchen.“** (in der App)
Ollama antwortet nicht unter `http://localhost:11434`. Starte Ollama, prüfe mit `curl -s http://localhost:11434/api/tags`, und versuche es erneut. Die App hat dafür den Knopf **Ollama starten**. Die Meldung steht im Quellcode in `app/Ablage.swift`.

**„In Ollama fehlt das Modell gemma4:e4b.“** (in der App)
Lade das Modell mit `ollama pull gemma4:e4b`. Prüfen kannst du es mit `ollama list`.

## Grenzen

**Geprüft:**

- Ein frischer Klon in einem temporären Ordner, gebaut mit dem Standard und mit eigenen Einstellungen (`PYTHON`, `BAU`, `ZIEL`).
- Der Fehlerfall mit falschem Python-Pfad und der Fehlerfall mit ungültigem `DEVELOPER_DIR`.
- Die gebaute App startete mit `open` und lief mehrere Sekunden, danach habe ich sie wieder beendet.
- Die Ollama-Befehle und das Modell `gemma4:e4b` auf dem Testmac.

**Nicht geprüft:**

- **Intel-Macs.** Der Pfad für Homebrew ist dort `/usr/local`, und ich habe den Bau auf einem Intel-Mac nicht versucht.
- **Ältere macOS-Versionen.** Gebaut habe ich auf macOS 27.2 mit Apple-Chip. Das Skript setzt das Mindestsystem auf macOS 14.0. Ob die App auf macOS 14 bis 26 läuft, habe ich nicht geprüft. Ob eine unter macOS 27 gebaute App auf älterem macOS startet, ebenfalls nicht. Baue deshalb am besten auf dem Mac, auf dem die App laufen soll.
- **Einen frischen Mac ohne Vorinstallation.** Der Testmac hatte Homebrew, Python 3.12, Ollama und die Command Line Tools bereits. Die Installationsschritte für Homebrew, Python und Ollama habe ich nicht auf einem leeren Mac nachvollzogen.
- **Python 3.10, 3.11 und 3.13.** Geprüft ist nur 3.12.
- **Der erste Start aus „Programme“.** Ich habe die App aus dem Bauordner gestartet, nicht nach dem Verschieben.
- **Die Schlüsselbund-Abfrage nach einem Update.** Ich habe sie nicht gesehen.
