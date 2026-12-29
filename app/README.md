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

### LM Studio und ein Modell

LM Studio ist das Programm, das das Sprachmodell ausführt. Die App spricht mit ihm über `http://localhost:1234`, das Modell läuft also auf deinem Mac.

1. Lade LM Studio ab Version 0.4 von [lmstudio.ai](https://lmstudio.ai) herunter, ziehe es in „Programme“ und starte es.
2. Lade in LM Studio ein Modell herunter, am besten eins mit Bildverständnis („Vision“), das in deinen Arbeitsspeicher passt, zum Beispiel Gemma 4 E4B.
3. Schalte im Bereich „Developer“ den Server ein und prüfe, ob er antwortet:

   ```bash
   curl -s http://localhost:1234/api/v1/models
   ```

   Kommt eine Antwort mit `"models"`, läuft der Server.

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
| `1/4 Engine mit eigenem Python zusammenstellen` | Holt mit [uv](https://docs.astral.sh/uv/) ein eigenständiges Python 3.12 in den Ordner `BAU` (standardmäßig ein neuer temporärer Ordner) und installiert dort `requirements-links.txt`. An dem Python auf deinem Mac ändert sich nichts. Alles kommt aus dem Internet, bei diesem Schritt bleibt es deshalb länger still. |
| `2/4 Symbol zeichnen` | Zeichnet das App-Symbol mit `symbol.swift` und erzeugt daraus `AppIcon.icns`. |
| `3/4 App kompilieren` | Übersetzt die Swift-Dateien in `app/` mit `swiftc`. Ziel ist macOS 14.0. |
| `4/4 Zusammensetzen` | Baut das App-Paket `Rezept2Tandoor.app`, legt Python und Engine unter `Contents/Resources` ab und signiert die App ad hoc. Diese Signatur gilt nur auf diesem Mac, es gibt kein Entwicklerzertifikat. |

Am Ende erscheint diese Ausgabe:

```
1/4 Engine mit eigenem Python zusammenstellen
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
3. Wähle unten links in der App das Modell. Antwortet LM Studio nicht, steht dort der Knopf **LM Studio starten**, oder **LM Studio herunterladen**, falls es noch fehlt.
4. Verbinde die App mit deinem Tandoor. Beim ersten Senden fragt sie nach Adresse und API-Token. Den Token legst du in Tandoor unter **Einstellungen → API → Neu** an, mit dem Scope `read write`. Tandoor zeigt ihn nur direkt nach dem Anlegen. Die App speichert ihn im Schlüsselbund von macOS.

Wie du die App benutzt, steht im [README im Hauptordner](../README.md#benutzung).

## 6. Einstellungen des Skripts

Das Skript liest zwei Umgebungsvariablen. Du setzt sie vor den Befehl, ohne `export`:

| Variable | Standard | Wofür | Beispiel |
|---|---|---|---|
| `BAU` | ein neuer temporärer Ordner | Zwischenstand des Baus, also Python, heruntergeladene Pakete und Zwischenprodukte | `BAU="$HOME/Library/Caches/rezept2tandoor-bau" app/bauen.sh` |
| `ZIEL` | `../Rezept2Tandoor.app`, also `~/pdf2tandoor/Rezept2Tandoor.app` | Ort, an dem die fertige App landet | `ZIEL="$HOME/Desktop/Rezept2Tandoor.app" app/bauen.sh` |

- **`BAU`**: Das Skript räumt den Ordner nicht auf. Der Standardordner bleibt also nach jedem Bau liegen. Legst du `BAU` selbst fest, muss der nächste Bau die Pakete nicht noch einmal laden.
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

**Eine Meldung von `xcrun` bei `2/4` oder davor**
Die Command Line Tools fehlen oder sind nicht erreichbar. Installiere sie mit `xcode-select --install` und starte den Bau neu. Ich habe das mit einem ungültigen `DEVELOPER_DIR` nachgestellt, nicht auf einem Mac ohne Tools. Die genaue Meldung dort kann anders aussehen.

**„LM Studio antwortet nicht“** (in der App)
Der Server läuft nicht unter der eingestellten Adresse. Schalte ihn in LM Studio im Bereich „Developer“ ein und prüfe ihn mit `curl -s http://localhost:1234/api/v1/models`. Benutzt LM Studio einen anderen Port, trag die Adresse in der App unten links im Menü des Modells ein.

**„LM Studio ist zu alt“** (in der App)
Die App braucht die Schnittstelle, die es ab LM Studio 0.4 gibt. Aktualisiere LM Studio.

**LM Studio meldet beim Laden zu wenig Speicher**
Wähle ein kleineres Modell oder entlade in LM Studio andere Modelle.

**Ein Rezept lässt sich nicht lesen, und der Grund ist unklar**
Die App schreibt mit, was beim Lesen passiert. Die Datei öffnest du so:

```bash
open ~/Library/Logs/Rezept2Tandoor/engine.log
```

Token und Passwörter ersetzt die App darin durch „…“. Sieh die Datei trotzdem durch, bevor du sie weitergibst, es können Links und Dateinamen darin stehen.

## Grenzen

**Geprüft** mit Version 1.6 und 1.7 auf einem Mac mini (M4 Pro) mit macOS 27.3:

- Bau aus einem frischen Klon mit eigenem `BAU`. Die fertige App ist etwa 530 MB groß, weil sie ihr eigenes Python mitbringt.
- Die Swift-Tests und die Python-Tests mit dem Python der App.
- Lesen mit LM Studio und Gemma 4 12B: ein eingefügter Rezepttext, ein unscharfes und schiefes Foto, ein YouTube Short und ein TikTok samt Download der Spracherkennung. Mit Version 1.5 auch eine Rezeptseite und ein Instagram-Reel ohne Rezept, Short, TikTok und Rezeptseite dazu mit Qwen 3.5 4B.
- Mit Version 1.7 nur ein Testfoto mit absichtlichen Fehlern: Trennstriche und Zwischenüberschrift berichtigt, unmögliche Menge und fehlende Zutat gemeldet.
- Das Ersetzen der vorigen Version in „Programme“. Die App startet von dort und läuft.

Zwei Fehler, die beim Rezepttext auffielen (eine Zutat im falschen Schritt, eine fehlende Backzeit), sind behoben. Mit der neu gebauten App liest Gemma denselben Text richtig.

**Nicht geprüft:**

- **Echte Handschrift.** Dass Version 1.7 Reste der Texterkennung aufräumt und auffällige Mengen meldet, ist nur mit einem gedruckten Testfoto geprüft.
- **Die Fenster von Version 1.6 von Hand.** Das betrifft vor allem Einfügen mit ⌘V, Fotos und Scans vom iPhone, Entfernen mit ⌘Z, das Beenden, die Einstellungen und das Archiv.
- **Ein Instagram-Reel mit Rezept.** Das getestete wurde geladen und richtig als „kein Rezept“ erkannt.
- **Die neuen Fenster von Hand**, also „Rezepte in Tandoor prüfen“, Dubletten und Neulesen in der App. Ihre Funktionen sind über die Engine an einem Tandoor 2.7.9 getestet, die Datenbank für Nährwerte war dabei nachgebaut.
- **Intel-Macs.**
- **Ältere macOS-Versionen.** Das Skript setzt das Mindestsystem auf macOS 14.0. Ob die App auf macOS 14 bis 26 läuft, ist nicht geprüft. Baue sie am besten auf dem Mac, auf dem sie laufen soll.
- **Einen frischen Mac ohne Vorinstallation.** Der Testmac hatte die Command Line Tools und LM Studio schon.
- **Die Schlüsselbund-Abfrage nach einem Update.** Ich habe sie nicht gesehen.
