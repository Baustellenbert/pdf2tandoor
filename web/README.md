# Rezept2Tandoor als Web-App

Läuft als Docker-Container auf dem eigenen Server, wird im Browser bedient und lässt sich auf dem Handy als App installieren. Sie liest:

- **Videos** von Instagram (Reels), YouTube (Shorts und normale Videos), TikTok und Facebook: Link einfügen oder aus der App heraus teilen, der Rest geht von selbst
- **Rezeptseiten** im Netz, ebenfalls per Link
- **Fotos und PDFs**, auch direkt mit der Handykamera

Die gelesenen Rezepte kann man durchsehen, ändern und an Tandoor senden. Dazu kommt:

- **Mehrere Links auf einmal:** in das Feld einfügen, am besten je Zeile einen.
- **Benachrichtigung aufs Handy**, wenn ein Rezept fertig ist oder nicht gelesen werden konnte (siehe [unten](#benachrichtigungen))
- **[Gibt es das Rezept schon?](../README.md#gibt-es-das-rezept-schon)** Dann zeigt die App das vorhandene aus Tandoor.
- **[Mit einem anderen Modell noch einmal lesen](../README.md#mit-einem-anderen-modell-noch-einmal-lesen)**
- **[Vorhandene Rezepte prüfen und Nährwerte ergänzen](../README.md#vorhandene-rezepte-prüfen)**
  - Gelten Angaben einer Zutat je Stück oder Packung (etwa ein Preis), zeigt die App, was daraus je 100 g wird, und rechnet erst nach deiner Bestätigung um. Tandoor nimmt Nährwerte nur je 100 g an.
- **Zutaten und Einheiten aufräumen:** unter „Rezepte in Tandoor prüfen“ fehlende Mehrzahlen eintragen und Doppeltes wie „Zwiebel“ und „Zwiebeln“ zusammenführen. Jedes Paar bestätigst du einzeln, denn das Zusammenführen lässt sich nicht rückgängig machen.

## So liest sie Videos

1. Sie lädt das Video mit [yt-dlp](https://github.com/yt-dlp/yt-dlp) auf den Server.
2. Sie sammelt den Text: die Beschreibung, das Gesprochene ([Whisper](https://github.com/SYSTRAN/faster-whisper), auf dem Server) und eingeblendeten Text (Texterkennung auf Einzelbildern, auf dem Server).
3. Versteht das Modell Bilder, sieht es sich Einzelbilder an, damit auch Handgriffe in der Zubereitung stehen, die nur gezeigt werden.
4. Das Modell in LM Studio macht daraus ein Rezept. Steht in der Beschreibung ein Link zum Rezept, nimmt die App das Rezept von dort.
5. Sie vergleicht Zutaten und Mengen mit dem Text und nennt, was darin nicht vorkommt.
6. Versteht das Modell Bilder, sucht es im Video ein Foto des fertigen Gerichts. Danach wird das Video gelöscht.

Nach außen geht dabei nur der Abruf des Videos bei der Plattform und gegebenenfalls der verlinkten Rezeptseite. Der Link steht später in Tandoor als Quelle.

## Installation mit Portainer

1. **LM Studio** auf dem Rechner mit dem Modell: im Bereich „Developer“ den Server starten und in den Server-Einstellungen „Serve on Local Network“ einschalten. Sonst ist er nur auf dem Rechner selbst erreichbar.
2. **Portainer:** Stacks → Add stack → „Repository“, Adresse `https://github.com/Baustellenbert/pdf2tandoor`, Reference `refs/heads/main`, Compose path `docker-compose.yml`.
3. **Umgebungsvariablen** eintragen:

   | Variable | Bedeutung | Standard |
   |---|---|---|
   | `APP_PASSWORT` | Passwort für die App, **nötig** | |
   | `LMSTUDIO_URL` | Adresse von LM Studio, z. B. `http://192.168.1.20:1234` | `http://host.docker.internal:1234` (derselbe Rechner) |
   | `LM_API_TOKEN` | nur, wenn LM Studio einen Token verlangt | |
   | `TANDOOR_URL` | Adresse von Tandoor | |
   | `TANDOOR_TOKEN` | Token aus Tandoor: Einstellungen → API → Neu, Scope `read write` | |
   | `PORT` | Port der App | `8095` |
   | `WHISPER_MODELL` | `base` ist schneller, `medium` genauer | `small` |
   | `VIDEO_MAX_MINUTEN` | längere Videos lehnt die App ab | `20` |
   | `YTDLP_AKTUALISIEREN` | `0` schaltet das tägliche Aktualisieren von yt-dlp ab | `1` |
   | `OPENVERSE_CLIENT_ID`, `OPENVERSE_CLIENT_SECRET` | freiwillig, siehe [Openverse-Konto](../README.md#openverse-konto-freiwillig) | |

   Ohne die Angaben zu Tandoor lassen sich die Rezepte als ZIP sichern.
4. **HTTPS:** Android installiert die App und zeigt sie beim Teilen nur an, wenn sie über `https://` läuft. Richte also in deinem Reverse Proxy eine Adresse ein, die auf den Port zeigt, und erlaube dort große Uploads (z. B. 100 MB).

Rezepte, Einstellungen und das Whisper-Modell liegen im Volume `daten`. Das Whisper-Modell (bei `small` etwa 500 MB) lädt die App beim ersten Video von Hugging Face.

Ohne Portainer: `APP_PASSWORT=… docker compose up -d --build`.

## Aufs Handy

**Android:** Adresse in Chrome öffnen, anmelden, „Installieren“ antippen. Danach steht „Rezepte“ beim Teilen aus Instagram, YouTube, TikTok und der Galerie zur Wahl.

**iPhone:** Adresse in Safari öffnen, Teilen → „Zum Home-Bildschirm“. Apple lässt Web-Apps nicht ins Teilen-Menü, deshalb übernimmt das ein Kurzbefehl. Die Schritte mit fertiger Adresse und Schlüssel stehen in der App unter Einstellungen → „Teilen vom Handy“. Der Schlüssel darf nur Rezepte hinzufügen, nichts lesen oder ändern.

## Benachrichtigungen

In den Einstellungen unter „Benachrichtigungen“ einschalten, auf jedem Gerät einzeln. Die App schickt gleich eine Probe.

- Nötig ist `https://`. Auf dem iPhone muss die App außerdem auf dem Home-Bildschirm liegen und von dort geöffnet sein.
- Zugestellt werden sie über den Dienst des Browsers, also Google, Apple oder Mozilla. Der Inhalt ist bis zum Gerät verschlüsselt. Der Server braucht dafür Zugang zum Internet.
- Der Schlüssel dafür entsteht von selbst und liegt im Volume `daten`. Geht es verloren, schaltet man die Benachrichtigungen neu ein.

## Gut zu wissen

- **LM Studio ist aus?** Geteilte Videos warten in der Liste. Die App sieht alle 30 Sekunden nach und liest sie, sobald der Rechner läuft.
- **Instagram verlangt eine Anmeldung?** Dann in den Einstellungen eine `cookies.txt` aus einem angemeldeten Browser hinterlegen. Sie enthält deine Anmeldung und bleibt auf dem Server. Besser ist ein Zweitkonto, weil Plattformen Konten wegen automatischer Abrufe sperren können.
- **Ein Video lässt sich plötzlich nicht mehr laden?** Die Plattformen ändern sich oft. yt-dlp aktualisiert sich höchstens einmal am Tag, oft hilft es, einen Tag zu warten.
- **Sprache:** Rezepte bleiben in der Sprache des Videos. Tags und Zuordnung der Zutaten sind auf Deutsch ausgelegt.
- **Ohne Rezept im Video:** Steht es nur in den Kommentaren oder hinter einer Anmeldung, findet die App nichts und sagt das.
- Mengen aus gesprochenem Text immer kurz prüfen, Whisper verhört sich.
- Steht eine Zutat nur im Fließtext („in etwas Kokosöl ausbacken“), fehlt sie manchmal in der Liste. Auch Arbeits- und Wartezeit schätzt das Modell gelegentlich falsch.
- **Teststand:** Geprüft auf einem Mac mit LM Studio und Gemma 4 12B: ein YouTube Short und ein TikTok mit Rezept, ein Instagram-Reel ohne Rezept (wird geladen und abgelehnt) und ein Foto. Zutaten und Mengen stimmten. Was im Video nur gezeigt und nicht gesagt oder geschrieben wird, fehlt in der Zubereitung. Senden, Dubletten, Prüfung, Nährwerte, Umrechnen, Mehrzahl und Zusammenführen sind an einem Tandoor 2.7.9 getestet, die Datenbank für Nährwerte und die Antworten des Modells waren dabei nachgebaut. Android, iPhone, Benachrichtigungen auf einem echten Handy und der Container zusammen mit LM Studio sind noch nicht getestet.

## Entwickeln

```bash
python3 -m venv .venv && .venv/bin/pip install -r web/requirements.txt    # Python ab 3.11
APP_PASSWORT=test DATEN=/tmp/rezepte .venv/bin/uvicorn --factory web.server:aus_umgebung --port 8095
.venv/bin/python -m unittest discover tests
.venv/bin/python -m unittest discover tests/web
```
