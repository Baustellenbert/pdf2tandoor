# Rezept2Tandoor

Liest Rezepte aus PDFs, Scans, Fotos, kurzen Kochvideos und Rezeptseiten im Netz und importiert sie in das eigene [Tandoor](https://github.com/TandoorRecipes/recipes). Es gibt zwei Fassungen, die dieselbe Engine nutzen:

| | Mac-App | Web-App (PWA) |
|---|---|---|
| läuft | auf dem Mac | auf dem eigenen Server (Docker), bedient im Browser oder als App auf dem Handy |
| PDFs, Scans, Fotos | ja, auch direkt vom iPhone | ja |
| Reels, YouTube Shorts, TikToks und Rezeptseiten per Link | ja, auch über das Menü „Dienste“ | ja, auch über „Teilen“ auf dem Handy |
| Gesprochenes in Videos | großes Whisper-Modell (genauer) | kleines Whisper-Modell (schont den Server) |
| Vorhandene Rezepte in Tandoor prüfen, Nährwerte ergänzen | ja | ja |
| Bilder für Rezepte nachrüsten, die schon in Tandoor sind | ja | nein |
| Benachrichtigung aufs Handy, wenn ein Rezept fertig ist | nein | ja |
| Anleitung | diese Seite und [app/README.md](app/README.md) | [web/README.md](web/README.md) |

**Der Rest dieser Seite beschreibt die Mac-App.** Schlagwörter, Zutaten je Schritt, die Bildersuche und die Grenzen beim Lesen gelten auch für die Web-App.

Das Lesen läuft komplett auf dem eigenen Mac: Die Texterkennung von macOS liest die Seiten, ein lokales Sprachmodell in [LM Studio](https://lmstudio.ai) ordnet den Text. Danach vergleicht die App das Ergebnis mit dem erkannten Text und markiert, was man prüfen sollte.

Ins Netz geht die App nur für die **Bildersuche**, und zwar mit dem Namen des Gerichts (siehe [Bilder](#bilder), lässt sich ausschalten), für **Links**, die du ihr gibst (siehe [Videos und Rezeptseiten](#videos-und-rezeptseiten)), und wenn du **Nährwerte** ergänzen lässt (siehe [Vorhandene Rezepte prüfen](#vorhandene-rezepte-prüfen)). Alles andere bleibt auf dem Mac, bis man Rezepte an das eigene Tandoor sendet.

Dies ist ein privates Projekt und kein Teil von Tandoor.

## Voraussetzungen

- macOS 14 oder neuer (getestet auf einem Mac mit Apple-Chip)
- [LM Studio](https://lmstudio.ai) ab Version 0.4 mit einem Modell deiner Wahl (siehe [Modell wählen](#modell-wählen))

## Installation

**Schritt für Schritt von einem frischen Mac bis zur laufenden App: [app/README.md](app/README.md).**

Es gibt keinen fertigen Download, die App wird aus dem Quellcode gebaut. Das braucht nur die Xcode Command Line Tools, das Python für die App holt das Skript selbst:

```bash
git clone https://github.com/Baustellenbert/pdf2tandoor.git
cd pdf2tandoor
app/bauen.sh
```

Die fertige `Rezept2Tandoor.app` liegt danach neben dieser Anleitung und gehört in den Ordner „Programme“.

Am besten baut man sie auf dem Mac, auf dem sie laufen soll: Auf einem Mac mit älterem macOS als dem des Build-Macs startet sie unter Umständen nicht.

## Benutzung

1. Stammen die Rezepte aus einem Kochbuch, oben links das Kochbuch wählen (siehe unten).
2. PDFs, Bilder, Textdateien oder Links ins Fenster ziehen (weitere Wege [siehe unten](#rezepte-hinzufügen)). Bei mehreren Bildern fragt die App, ob sie zusammengehören, bei PDFs mit mehr als 10 Seiten, welche Seiten sie lesen soll.
3. Rezepte durchsehen, vor allem die mit dem orangen Dreieck. „Bitte prüfen“ steht ganz oben, jeden Hinweis kannst du mit „Geprüft“ abhaken. Alle Felder lassen sich ändern. Über das Menü an jeder Zutat (…) kommt sie in einen anderen Schritt oder an eine andere Stelle.
4. „An Tandoor senden“ (⌘⏎) importiert alle Rezepte direkt, die noch nicht dort sind. Das geht auch, während andere noch gelesen werden, dann heißt der Knopf „Fertige senden“. Ein einzelnes Rezept schickt „Dieses senden“.

Pro Rezept aus einem PDF mit Text dauert es etwa 1 bis 2 Minuten, bei Fotos und Scans etwa 2 bis 4 je Seite. Dort liest das Modell jede Zeile am Foto gegen, wenn es Bildverständnis hat, und berichtigt verlesene Wörter. Was es berichtigt hat, steht am Ende des Rezepts unter „Automatisch berichtigt“. Bei unsicheren Zahlen siehst du den Ausschnitt aus dem Foto und wählst die richtige, die App trägt sie ein. Die Bildersuche läuft danach im Hintergrund weiter.

Die Liste bleibt nach dem Beenden erhalten, auch mit deinen Änderungen. Was noch nicht gelesen war, liest die App beim nächsten Start weiter. Beim Start verschwinden nur Einträge, die ganz in Tandoor angekommen sind. Die Daten liegen samt Kopien der Originale in `~/Library/Application Support/local.rezept2tandoor/liste/`. Entfernst du einen Eintrag (Rechtsklick oder ⌫), holt ⌘Z ihn zurück. Endgültig gelöscht wird er beim Beenden der App.

Das Lesen lässt sich jederzeit abbrechen. Der Eintrag bleibt dann als „Angehalten“ stehen, bis du „Jetzt lesen“ wählst. Antwortet LM Studio nicht, warten die Rezepte und die App liest von selbst weiter, sobald es wieder da ist.

### Rezepte hinzufügen

| Weg | Was geht |
|---|---|
| ins Fenster ziehen | PDFs, Bilder, Textdateien (`.txt`), Links |
| ⌘O | Dateien auswählen |
| ⌘L | ein oder mehrere Links, oder ein ganzes Rezept als Text |
| ⌘V | alles Kopierte: Dateien, Bilder, PDFs, Links, Rezepttext. Steht der Cursor in einem Textfeld, fügt ⌘V dort normal ein. Dann hilft ⇧⌘V |
| Menü „Ablage“ → Eintrag für das iPhone | Foto aufnehmen oder Seiten scannen, wenn iPhone und Mac mit demselben Apple Account angemeldet sind |
| Menü „Dienste“ in anderen Apps | markierter Link oder Text |

### Die wichtigsten Tasten

| Taste | Wirkung |
|---|---|
| ⌘⏎ | an Tandoor senden |
| ⌘S | als ZIP sichern |
| ⌫ und ⌘Z | Eintrag entfernen und zurückholen |
| ⌘K | Kochbuch wählen |
| ⌘B, ⇧⌘P | Bilder für Tandoor, Rezepte in Tandoor prüfen |
| ⌘, | Einstellungen |

Im Menü „Ablage“ stehen außerdem „Alle fehlgeschlagenen erneut versuchen“ und „Gesendete entfernen“.

### Originale aufheben

Ist ein Rezept gesendet, hebt die App die Dateien oder den Link auf, aus denen es stammt. So lässt sich später nachsehen. Das Archiv liegt in `~/Library/Application Support/local.rezept2tandoor/archiv/`, nichts davon verlässt den Mac. In den Einstellungen (⌘,) siehst du, wie viel Platz es belegt, kannst es leeren und das Aufheben ausschalten.

### Wenn etwas nicht klappt

Bei einem Fehler steht der Grund rechts im Fenster, dazu „Erneut versuchen“ und bei Links „Link öffnen“. Mehr Einzelheiten schreibt die App in `~/Library/Logs/Rezept2Tandoor/engine.log`. Die Datei bleibt klein, Token und Passwörter ersetzt die App darin durch „…“.

### Videos und Rezeptseiten

⌘L oder das Ketten-Symbol öffnet das Feld für Links, mehrere gehen auf einmal. Schneller geht es so:

- Link aus dem Browser ins Fenster ziehen oder kopieren und mit ⌘V einfügen.
- In einer anderen App einen Link oder Text markieren, dann Menü der App → „Dienste“ → „Mit Rezept2Tandoor lesen“.
- Für Kurzbefehle: `rezept2tandoor://lesen?link=https://…` öffnen.

**Videos** von Instagram, YouTube, TikTok und Facebook lädt die App mit [yt-dlp](https://github.com/yt-dlp/yt-dlp). Sie liest die Beschreibung, das Gesprochene und eingeblendeten Text. Versteht das Modell Bilder, sieht es sich dazu Einzelbilder an und ergänzt Handgriffe, die nur gezeigt werden. Steht in der Beschreibung ein Link zum Rezept, nimmt die App das Rezept von dort. Danach löscht sie das Video.

**Rezeptseiten** liest sie mit [recipe-scrapers](https://github.com/hhursev/recipe-scrapers). Zutaten, Zeiten und Portionen kommen dann direkt von der Seite.

- Beim ersten Video lädt die App einmalig das Whisper-Modell von Hugging Face (etwa 1,5 GB). Es liegt in `~/Library/Application Support/local.rezept2tandoor/` und läuft auf dem Mac.
- Nach außen geht nur der Abruf des Videos oder der Seite, dazu höchstens einmal am Tag die Frage nach einer neuen Version von yt-dlp. Der Link steht später in Tandoor als Quelle.
- Zeigt eine Plattform das Video nur nach Anmeldung, kannst du einen Browser wählen, aus dem yt-dlp die Anmeldung übernimmt. Die Auswahl steht im Fenster für Links und direkt beim Fehler. Ein Zweitkonto ist besser, weil Plattformen Konten wegen automatischer Abrufe sperren können.
- Mengen aus gesprochenem Text immer kurz prüfen, Whisper verhört sich.

### Gibt es das Rezept schon?

Ist die App mit Tandoor verbunden, sucht sie dort nach jedem Lesen und Umbenennen Rezepte mit gleichem oder ähnlichem Namen. Findet sie etwas, steht das vorhandene Rezept mit Bild, Zutaten und Zubereitung oben beim neuen, und vor dem Senden fragt die App nach. Tandoor selbst überspringt nur genau gleiche Namen. Solche Rezepte stehen danach orange mit „Übersprungen“ in der Liste. Mit einem anderen Namen lassen sie sich senden.

### Mit einem anderen Modell noch einmal lesen

Ist ein Rezept schlecht gelesen, geht es ganz unten über „Mit anderem Modell lesen“ noch einmal, mit jedem passenden Modell aus LM Studio. Alle bisherigen Fassungen bleiben samt deinen Änderungen erhalten, unter „Gelesen mit“ wechselst du zwischen ihnen. Gesendet wird die gewählte. Scheitert der zweite Versuch, bleibt alles, wie es war.

### Vorhandene Rezepte prüfen

⇧⌘P oder das Symbol mit der Liste öffnet „Rezepte in Tandoor prüfen“ (in der Web-App unter der Liste). Die App geht alle Rezepte in Tandoor durch und **ändert dabei nichts**. Sie nennt:

- fehlende Bilder, Schlagwörter, Zeiten, Zutaten, Zubereitung und Nährwerte
- wahrscheinlich doppelte Rezepte (fast gleicher Name oder dieselbe Quelle)
- Mengen, die im Namen der Zutat stehen („2 EL Zucker“), fehlende Mengen, kaputte Zeichen und HTML-Reste
- Rezepte, bei denen alle Zutaten in einem einzigen Schritt stehen
- Zutaten und Einheiten in mehreren Schreibweisen („Zwiebel“ und „Zwiebeln“, „EL“ und „Esslöffel“)

**Nährwerte ergänzen.** Tandoor rechnet Nährwerte selbst aus, wenn sie bei den Zutaten stehen, und kann sie aus der [Datenbank des US-Landwirtschaftsministeriums](https://fdc.nal.usda.gov) holen. Die App nimmt dir die Handarbeit ab: „Fehlendes ergänzen“ sucht zu jeder Zutat ohne Werte den passenden Eintrag und schätzt mit dem Modell, was ein Stück oder ein Esslöffel wiegt. Du siehst beides, kannst es ändern und trägst es erst dann ein.

- Die Nährwerte kommen aus der Datenbank, nie vom Modell. Nur die Gewichte sind geschätzt.
- Zutaten, die schon Nährwerte haben, bekommen keine neuen, auch wenn nur ein Teil eingetragen ist.
- **Alles gilt je 100 g.** Tandoor kennt je Zutat nur eine Bezugsmenge für Preis und Nährwerte zusammen. Gilt bei dir etwas je Stück oder Packung, zeigt die App die Umrechnung vorher und nachher: 0,30 € je Zwiebel werden bei 80 g zu 0,375 € je 100 g, ein Rezept mit einer Zwiebel kostet weiter 0,30 €. Umgerechnet wird nur, was du bestätigst. Ohne Bestätigung oder ohne Gewicht bleibt die Zutat, wie sie ist.
- Damit Tandoor mit „3 Eier“ rechnen kann, trägt die App ein, was ein Stück wiegt. Fehlt im Rezept die Einheit, setzt sie dort „Stück“ ein.
- Fehlen in Tandoor die Nährwertarten Kalorien, Fett, Kohlenhydrate oder Eiweiß, legt die App sie dabei an.
- Die Angaben hängen in Tandoor an der Zutat und gelten damit für alle Rezepte, in denen sie vorkommt.
- **Schlüssel:** Ohne eigenen Schlüssel erlaubt die Datenbank nur etwa 30 Anfragen in der Stunde, das reicht für ein bis zwei Rezepte. Einen kostenlosen gibt es unter [fdc.nal.usda.gov/api-key-signup](https://fdc.nal.usda.gov/api-key-signup). Er gehört als Umgebungsvariable `FDC_API_KEY` in den Stack von **Tandoor**, nicht in diese App.
- An die Datenbank gehen nur die Namen der Zutaten auf Englisch. Die Anfrage stellt dein Tandoor-Server.

**Einzahl und Mehrzahl.** Tandoor führt zu jeder Zutat und Einheit eine Mehrzahl und ordnet damit „2 Zwiebeln“ der Zutat „Zwiebel“ zu. Oft ist das Feld leer, dann entstehen zwei Zutaten.

- Neue Rezepte sendet die App gleich mit beiden Formen. Kennt dein Tandoor nur „Zwiebeln“, nimmt sie diese Zutat.
- Für vorhandene Zutaten und Einheiten schlägt die App fehlende Mehrzahlen vor. Eingetragen wird, was du auswählst.
- Gibt es beide Formen schon als eigene Einträge, lassen sie sich einzeln zusammenführen. **Das lässt sich nicht rückgängig machen.** Hätte der Eintrag, der wegfällt, Angaben, die dem anderen fehlen, führt die App die beiden nicht zusammen und sagt, was vorher nachzutragen ist.

### Modell wählen

Unten links steht, welches Modell die Rezepte liest. Ein Klick darauf zeigt alle Sprachmodelle, die in LM Studio heruntergeladen sind. Die Wahl bleibt gespeichert.

- **Bildverständnis** braucht das Modell, um Fotos des Gerichts in der Vorlage zu finden und Bilder aus dem Netz zu prüfen. Ohne liest die App die Rezepte trotzdem, sucht aber keine Bilder. Modelle ohne sind in der Auswahl gekennzeichnet.
- **Kontextfenster:** Nötig sind 16.384 Token. Die App lädt das Modell selbst passend. Hast du es in LM Studio schon mit weniger geladen, ersetzt sie es, damit es nicht doppelt im Speicher liegt. Andere geladene Modelle bleiben unberührt.
- **Speicher:** Was die App geladen hat, entlädt sie beim Modellwechsel und beim Beenden wieder. Von dir in LM Studio Geladenes bleibt.
- **Nachdenken** („Reasoning“) schaltet die App ab, wenn das Modell das zulässt, weil es hier nur Zeit kostet.
- **Server:** In LM Studio muss der lokale Server laufen (Bereich „Developer“). „LM Studio starten“ in der App versucht, ihn einzuschalten. Eine andere Adresse als `http://localhost:1234` trägst du im selben Menü ein. Läuft LM Studio auf einem anderen Rechner, gehen Rezepttexte und Fotos dorthin.
- Verlangt der Server einen API-Token, geht das nur im Terminal mit der Umgebungsvariable `LM_API_TOKEN`. Für die App muss die Anmeldung in LM Studio aus sein.

Wie gut Rezepte gelesen werden, hängt vom Modell ab. Die Erfahrungswerte in dieser Anleitung stammen von Gemma 4 E4B unter Ollama, mit dem frühere Versionen arbeiteten. Mit LM Studio und anderen Modellen sind sie nicht nachgemessen.

### Zutaten je Schritt

Die App legt jede Zutat in den Schritt, in dem sie zuerst genannt wird. Tandoor zeigt sie dann direkt beim Schritt. Nirgends genannte Zutaten kommen zum Rest ihrer Gruppe („Für den Teig“) oder in den ersten Schritt. Findet die App weniger als die Hälfte der Zutaten im Text, bleiben alle zusammen im ersten Schritt. Umsortieren geht über das Menü (…), „Alle Zutaten in den ersten Schritt legen“ macht die Aufteilung rückgängig.

### Lange PDFs

Lange Dokumente liest die App in Teilen, die sich eine Seite teilen, damit ein Rezept über zwei Seiten vollständig bleibt. Lässt sich ein Teil nicht lesen, kommen die übrigen Rezepte trotzdem, und ein Hinweis nennt die fehlenden Seiten.

### Schlagwörter

Jedes Rezept bekommt automatisch Schlagwörter aus einer festen Liste. In der App lassen sie sich entfernen, aus der Liste ergänzen oder frei eintippen.

| Bereich | Schlagwörter |
|---|---|
| Ernährung | vegan, vegetarisch, vegetarisch möglich, mit Fleisch, mit Fisch, glutenfrei, laktosefrei, mit Alkohol |
| Gericht | Vorspeise, Suppe, Salat, Hauptgericht, Beilage, Dessert, Kuchen & Gebäck, Brot, Frühstück, Snack, Dressing, Soße & Dip, Getränk |
| Küche | Deutsch, Österreichisch, Italienisch, Französisch, Spanisch, Griechisch, Osteuropäisch, Orientalisch, Indisch, Asiatisch, Mexikanisch, Amerikanisch |
| Saison | Frühling, Sommer, Herbst, Winter (nur bei typischen Zutaten wie Spargel oder Kürbis) |
| Alltag | schnell (laut Rezept höchstens 30 Minuten), für viele (ab 8 Personen) |

- **Ernährung** entscheidet nicht das Sprachmodell, sondern ein Abgleich mit einer Zutatenliste in `tags.py`. „vegan“, „vegetarisch“, „glutenfrei“ und „laktosefrei“ gibt es nur, wenn jede Zutat bekannt und unbedenklich ist. Im Zweifel fehlt das Schlagwort, und die App nennt den Grund.
- Parmesan, Pecorino und ähnliche Käse gelten wegen des tierischen Labs nicht als vegetarisch.
- **vegetarisch möglich** heißt: Das Fleisch lässt sich gut ersetzen. Am Ende des Rezepts steht dann ein eigener Schritt mit dem Vorschlag, zum Beispiel Räuchertofu statt Speck. Das Originalrezept bleibt unverändert. Braten, Steaks und Ähnliches bekommen das Schlagwort nicht. Fisch nur, wenn er bloß würzt, etwa Sardellen oder Fischsauce.

### Bilder

Jedes Rezept soll ein Bild bekommen, damit man in Tandoor beim Stöbern etwas sieht. Die App geht so vor:

1. **Foto in der Vorlage.** Ist in der PDF-Seite, im Scan oder auf dem Foto der Kochbuchseite ein Foto des Gerichts, schneidet die App es aus und nimmt es, nicht die ganze Textseite. Ob der Ausschnitt wirklich ein Foto von Essen zeigt, prüft das Modell, wenn es Bilder versteht. Logos, Finger, Zierschrift, Anzeigen und Personen fallen dabei durch. Das gilt auch für Bilder, die schon in einer PDF stecken. Ein ganzer Scan oder eine ganze Textseite wird nie als Bild genommen. Das Foto darf auch eine eigene Datei oder eigene PDF-Seite sein: Bilder zusammen hineinziehen und „Alle zusammen sind eins“ wählen.
2. **Sonst Suche im Netz.** Das Modell denkt sich Suchbegriffe zum Gericht aus (zum Beispiel „Pulposalat“ → „octopus salad“) und die App sucht damit auf [Wikimedia Commons](https://commons.wikimedia.org) und, falls dort nichts passt, auf [Openverse](https://openverse.org). Beide haben eine offizielle Schnittstelle, brauchen weder Konto noch Schlüssel und führen nur Bilder mit freier Lizenz. Genommen werden nur CC0, Public Domain, CC BY und CC BY-SA, keine Bilder mit NC oder ND. Das Modell sieht sich bis zu 8 Treffer an und nimmt nur eines, das wirklich das Gericht zeigt. Findet es keines, bleibt das Rezept ohne Bild.
3. **Von Hand.** In der App steht bei jedem Rezept das Bild. Man kann es ersetzen, entfernen oder ein eigenes hinzufügen: „Bild wählen …“, eine Datei hineinziehen oder „Einfügen“ für ein kopiertes Bild (HEIC geht auch). „Anderes Bild suchen“ sucht im Netz weiter und lässt die Bilder aus, die du schon abgelehnt hast.

Bei einem Bild aus dem Netz zeigt die App „Aus dem Netz“ mit Titel, Urheber, Lizenz und Link zur Quelle. Beim Senden steht diese Namensnennung zusätzlich am Ende der Beschreibung des Rezepts in Tandoor.

**Was dabei nach außen geht:** die Suchbegriffe, also der Name des Gerichts, vom lokalen Modell ins Englische übersetzt und verallgemeinert, dazu wie bei jedem Webzugriff die IP-Adresse des Macs und der User-Agent `Rezept2Tandoor/1.6 (+https://github.com/Baustellenbert/pdf2tandoor)`. Die gewählten Bilder lädt die App von den Servern der Quelle (bei Openverse etwa Flickr). **Nie** gehen Rezepttext, Zutaten, die Tandoor-Adresse, der Token oder dein Name hinaus. Heißt ein Rezept „Omas Geburtstagskuchen von Anna“, steht das aber im Suchbegriff: Der Name des Gerichts ist ein Teil davon.

Die Suche fragt die Quellen nacheinander mit Pausen und beachtet deren Grenzen (Wikimedia: User-Agent mit Kontakt, höchstens ein Zugriff gleichzeitig; Openverse ohne Konto: 100 Anfragen pro Minute und 1000 am Tag, bei einer Sperre ruht Openverse bis zum nächsten Start). Diese App nutzt die Openverse-API, wird von Openverse aber weder unterstützt noch zertifiziert.

**Ausschalten:** Menü „Ablage“ → „Bilder im Netz suchen“ (Haken weg), im Fenster „Bilder für Tandoor“, oder im Terminal mit `--ohne-netz`. Bei der ersten Suche fragt die App einmal nach. Ohne Internet gibt es einfach kein Bild aus dem Netz, das Lesen der Rezepte geht trotzdem.

#### Openverse-Konto (freiwillig)

Anonym darf die App Openverse nur begrenzt fragen (100 Anfragen pro Minute, 1000 am Tag, geteilt mit allen im selben Netz). Das reicht für einzelne Rezepte, beim Nachrüsten vieler Rezepte in Tandoor kann es knapp werden, dann ruht Openverse bis zum nächsten Start und Commons bleibt übrig. Ein kostenloses Konto bringt höhere Grenzen. Commons braucht kein Konto.

1. App bei Openverse registrieren, im Terminal (Name und E-Mail-Adresse trägst du selbst ein, sie gehen an Openverse):

   ```bash
   curl -X POST https://api.openverse.org/v1/auth_tokens/register/ \
     -H "Content-Type: application/json" \
     -d '{"name": "MEIN-NAME-Rezept2Tandoor", "description": "Bilder für meine eigenen Rezepte", "email": "ich@example.org"}'
   ```

   Die Antwort enthält `client_id` und `client_secret`. Openverse schickt außerdem eine Mail, deren Link man bestätigen muss. Das Secret zeigt Openverse nur diesmal, also gleich notieren.
2. In der App: Menü „Ablage“ → „Openverse-Konto …“ (oder im Fenster „Bilder für Tandoor“). Client-ID und Secret eintragen, „Anmelden“. Die App holt ein Token und merkt sich die Zugangsdaten erst, wenn das klappt. Sie liegen im Schlüsselbund.
3. Im Terminal geht dasselbe mit den Umgebungsvariablen `OPENVERSE_CLIENT_ID` und `OPENVERSE_CLIENT_SECRET`.

Client-ID, Secret und das Token gehen **nur an `api.openverse.org`**, nie an Commons, Tandoor oder sonst wohin. Lehnt Openverse die Anmeldung ab (falsche Daten, Mail nicht bestätigt, Konto gesperrt), sagt die App das einmal und sucht ohne Konto weiter. „Abmelden“ im selben Fenster löscht die Zugangsdaten aus dem Schlüsselbund.

#### Bilder für Rezepte, die schon in Tandoor sind

Tandoor überspringt beim Import gleichnamige Rezepte, neue Bilder kämen dort also nie an. Deshalb gibt es das Fenster „Bilder für Tandoor“ (Symbol in der Symbolleiste oder ⌘B):

- „Rezepte ohne Bild laden“ liest die Liste aus Tandoor. Dabei wird nichts geändert.
- „Suche starten“ sucht im Hintergrund zu jedem ein Bild. Man kann jederzeit anhalten und später weitermachen, der Stand bleibt auch nach einem Neustart erhalten. Das Lesen neuer Rezepte hat Vorrang: Sobald eine Datei ansteht, pausiert die Suche von selbst.
- Gefundene Bilder erscheinen als Vorschlag mit Quelle und Lizenz. „Übernehmen“ setzt das Bild über die Schnittstelle in Tandoor, „Ablehnen“ verwirft es. Für Rezepte ohne Treffer fügt man ein eigenes Bild hinzu (Datei wählen, hineinziehen, einfügen).
- Die App setzt **nur** das Bild und nur, wenn das Rezept noch keines hat. Vorhandene Bilder werden nie überschrieben, am Rezept sonst nichts geändert. In Tandoor bleibt die Namensnennung außen vor, weil das Rezept sonst geändert würde. Sie steht in der Datei `bildnachweis.json` im Ordner `~/Library/Application Support/local.rezept2tandoor/`.

### Mit Tandoor verbinden

Beim ersten Senden fragt die App nach Adresse und API-Token. Später geht das über „Tandoor verbinden …“ im App-Menü.

Den Token gibt es in Tandoor unter **Einstellungen → API → Neu**. Der Scope bleibt auf `read write`. Tandoor zeigt den Token nur direkt nach dem Anlegen.

- Der Token liegt im Schlüsselbund von macOS und geht nur an die eingetragene Adresse.
- Die App sendet in Paketen von höchstens 10 Rezepten oder etwa 10 MB. Lehnt der Webserver ein Paket als zu groß ab, versucht sie es mit kleineren.
- Angekommene Rezepte stehen in der Liste mit „In Tandoor“ und werden nicht noch einmal gesendet. Bricht die Verbindung ab, schickt ein weiterer Klick nur den Rest. Änderungen nach dem Senden kommen nicht mehr in Tandoor an, die Felder sind darum gesperrt. Hast du ein Rezept dort gelöscht, gibt „Noch einmal senden“ es wieder frei, danach lässt es sich ändern und senden.
- Rezepte, deren Namen es in Tandoor schon gibt, überspringt Tandoor. Die App nennt sie danach. Neue Schlagwörter kommen so also nicht an vorhandene Rezepte. Fehlende Bilder lassen sich dort nachholen (siehe Bilder).
- Tandoor hängt jedem importierten Rezept ein Schlagwort wie „Import 1“ an, bei mehreren Paketen also mehrere.
- Steht vor Tandoor eine eigene Anmeldeseite (z. B. Authelia), klappt das Senden nur, wenn `/api/` davon ausgenommen ist.

### Kochbuch wählen

Oben links steht immer, in welches Kochbuch neue Rezepte kommen. Ein Klick darauf zeigt die eigenen Kochbücher aus Tandoor, dazu „Kein Kochbuch“ und ein Feld für ein neues.

- Die Wahl gilt für alles, was man danach hinzufügt, auch nach einem Neustart, bis man sie ändert. Für Dateien, die schon in der Liste stehen, lässt sie sich mit übernehmen. Das Kochbuch steht in der Liste unter jedem Eintrag.
- Beim Senden legt die App das Kochbuch in Tandoor an, falls es fehlt, und ordnet die Rezepte ein. Gibt es ein Rezept mit genau diesem Namen schon, kommt das vorhandene ins Kochbuch, auch wenn es aus einer anderen Quelle stammt.
- Die App löscht und ändert dabei nichts in Tandoor. Klappt das Einordnen nicht, einfach noch einmal senden: Doppelte Einträge entstehen nicht.
- Kochbücher, die andere mit einem teilen, fehlen in der Auswahl, weil Tandoor dort nur den Besitzer Rezepte hineinlegen lässt.

### Ohne Verbindung

⌘S oder das Symbol neben „An Tandoor senden“ sichert alle fertig gelesenen Rezepte als ZIP. In Tandoor dann auf „Importieren“ gehen, „App“ und in der Liste „Tandoor“ wählen und das ZIP hochladen, ohne es zu entpacken.

Das ZIP-Format von Tandoor kennt keine Kochbücher. Die Rezepte bekommen darin stattdessen ein Schlagwort wie „Kochbuch: Omas Backbuch“. Danach kann man sie in Tandoor suchen. Wer daraus ein Kochbuch machen will, speichert die Suche nach dem Schlagwort und trägt sie beim Kochbuch als „Gespeicherte Suche“ ein.

## Grenzen

- Verglichen wird mit dem erkannten Text. Verliest sich schon die Texterkennung, fällt das nicht immer auf. Bei Fotos deshalb kurz gegen das Original schauen.
- Die Zuordnung der Zutaten zu den Schritten vergleicht nur Wörter. Steht im Text „das Gemüse“ statt „Karotten“, landet die Zutat im ersten Schritt.
- Bei „2-3 EL“ steht die kleinere Zahl als Menge, die Spanne in der Notiz.
- „glutenfrei“ und „laktosefrei“ beruhen nur auf den Zutatennamen. Bei einer Allergie immer selbst prüfen, auch wegen Spuren in gekauften Produkten.
- Die Küche schätzt das Sprachmodell, sie liegt manchmal daneben.
- Die Schlagwörter entstehen beim Lesen. Wer danach in der App Zutaten ändert, sollte sie selbst anpassen.
- **Handschrift liest die App unzuverlässig.** Mengen können falsch sein und ganze Zutaten fehlen. Vergleich solche Rezepte immer Zeile für Zeile mit dem Original.
- Was so kaum stimmen kann, meldet die App unter „Bitte prüfen“: unbekannte oder fehlende Einheiten, auffällige Mengen („12 l“ statt „1/2 l“) und Zutaten, die nur in der Zubereitung vorkommen. Eine falsche, aber mögliche Menge wie 40 statt 400 g fällt dabei nicht auf.
- Geht ein Rezept über mehrere Fotos, füge sie zusammen als ein Rezept hinzu. Einzeln gelesen wird aus jeder Seite ein eigenes, unvollständiges.
- **Bilder aus dem Netz sind Vorschläge, keine Garantie.** Im eigenen Test mit 10 Gerichten (Maronensuppe, Pulposalat, Albondigas, Kohlrabi Salat, Bruschetta, Caesar's Salad, Königsberger Klopse, Apfel-Tarte, Rote Linsensuppe, Gurkensalat) fand die App bei 9 ein Bild. Bei 7 davon zeigte es eindeutig das Gericht. Bei 2 war es nur ähnlich: Zum Pulposalat kam ein Garnelensalat statt Oktopus, zur Apfel-Tarte ein Apple Pie mit Vanillesauce. Für Kohlrabi Salat fand die App nichts, und ein erfundenes Gericht bekam erwartungsgemäß kein Bild. Es sind wenige Gerichte, die Quote ist also nur ein Anhaltspunkt. Auch die Prüfung durch das Modell ist nicht fehlerfrei: Bei 11 von Hand bewerteten Treffern ließ es von 5 falschen (Werbung, Person, leere Schüssel, …) eine durch, eine leere Schüssel, und lehnte 2 von 7 passenden ab. Deshalb kommen Bilder für Tandoor erst als Vorschlag und werden nicht ohne Zutun gesetzt.
- Sagt der Name des Rezepts nicht, was für ein Gericht es ist („Omas Sonntagsschmaus“, „Überraschung“), sucht die App kein Bild. Ein Test mit so einem Namen brachte zuerst ein beliebiges Gebäck, deshalb fragt die App vorher das Modell, ob der Name ein Gericht nennt.
- Ein Foto in der Vorlage erkennt die App auch bei Lampenlicht, Schatten und schiefen Seiten. Sehr kleine oder sehr blasse Fotos und Collagen findet sie eher nicht, und am Rand des Ausschnitts kann etwas Text stehen. Getestet mit einer echten Kochbuchseite in 20 Varianten (Licht, Abstand, Lage, Farbe) und mit Seiten ohne Foto.
- Die Suche im Netz braucht Zeit, je nach Rechner und Modell eine bis mehrere Minuten pro Rezept. Sie läuft im Hintergrund, das Lesen neuer Rezepte hat Vorrang.
- Wikimedia Commons meldet manchmal „zu viel los“. Die App versucht es dann ein paar Mal. Klappt es nicht, steht beim Rezept ein Hinweis statt „kein Bild gefunden“, und man kann es später noch einmal versuchen.
- Das Senden ist mit Tandoor 2.7.9 getestet. Tandoor 1.5 hat dieselbe Schnittstelle, ist aber nicht getestet.

## Terminal

Dasselbe ohne App, das Ergebnis landet als ZIP im Ordner `ausgabe`. Braucht Python ab 3.10. Außerhalb von macOS brauchen Fotos und Scans zusätzlich das Paket `rapidocr`.

```bash
./rezept2tandoor rezept.pdf foto.heic https://www.instagram.com/reel/…
```

| Option | Bedeutung |
|---|---|
| `--zusammen` | alle angegebenen Bilder gehören zu einem Rezept |
| `--seiten 1-3,7` | bei PDFs nur diese Seiten, sinnvoll bei Kochbüchern, ein ganzes dauert Stunden |
| `-o ORDNER` | Zielordner |
| `--whisper MODELL` | Modell für Gesprochenes in Videos, z. B. `large-v3-turbo` |
| `--browser NAME` | Anmeldung für Videos aus diesem Browser übernehmen, z. B. `firefox` |
| `--modelle` | zeigt die Modelle in LM Studio |
| `--modell NAME` | dieses Modell nehmen, Standard: das gerade geladene oder das einzige vorhandene |
| `--lmstudio URL` | Adresse von LM Studio, Standard `http://localhost:1234` |
| `--ohne-netz` | keine Bilder im Netz suchen (Standard: suchen, dabei geht der Name des Gerichts an Wikimedia Commons und Openverse) |

## Lizenz

[AGPL-3.0](LICENSE)
