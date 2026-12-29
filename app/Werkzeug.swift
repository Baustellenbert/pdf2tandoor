import Foundation

struct WerkzeugFehler: LocalizedError {
    static let abgestuerzt = WerkzeugFehler(errorDescription: "Die Auswertung wurde unerwartet beendet.")
    let errorDescription: String?
    var art: FehlerArt?
}

/// Die mitgelieferte Engine: rezept2tandoor.py mit eigenem Python, beides gebaut von bauen.sh.
enum Werkzeug {
    static let protokoll = Protokoll((FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory)
        .appendingPathComponent("Logs/Rezept2Tandoor/engine.log"))

    static func prozess(_ argumente: [String], umgebung: [String: String] = [:]) -> Process {
        let ordner = Bundle.main.resourceURL!
        // Ohne die Python-Einstellungen des Nutzers (-E, -s) und ohne in die signierte App zu schreiben (-B)
        return prozess(ordner.appendingPathComponent("python/bin/python3"),
                       ["-E", "-s", "-B", ordner.appendingPathComponent("engine/rezept2tandoor.py").path] + argumente, umgebung: umgebung, protokoll: protokoll)
    }

    static func prozess(_ programm: URL, _ argumente: [String], umgebung: [String: String], protokoll: Protokoll) -> Process {
        let p = Process()
        p.executableURL = programm
        p.arguments = argumente
        if !umgebung.isEmpty { p.environment = ProcessInfo.processInfo.environment.merging(umgebung) { $1 } }
        p.standardError = protokoll.leitung(geheim: Array(umgebung.values))
        p.terminationHandler = { fertig in alle.vergessen(fertig) }
        alle.merken(p)
        return p
    }

    // MARK: Beenden

    private static let alle = Prozesse()

    /// Schreiben an einen beendeten Prozess soll einen Fehler geben, nicht die App beenden. Einmal beim Start aufrufen.
    static func sigpipeIgnorieren() { signal(SIGPIPE, SIG_IGN) }

    static func alleAbbrechen() { alle.laufende.forEach { $0.terminate() } }

    /// Beendet alles und wartet darauf. Was nach der Frist noch läuft, wird hart beendet. Sie ist so lang, weil die Engine
    /// ein Modell, das sie gerade lädt, erst fertig laden und dann wieder aus dem Speicher nehmen muss.
    static func alleBeenden(frist: TimeInterval = 10) async {
        let laufende = alle.laufende, bis = Date().addingTimeInterval(frist)
        laufende.forEach { $0.terminate() }
        while laufende.contains(where: \.isRunning), Date() < bis { try? await Task.sleep(for: .milliseconds(20)) }
        for p in laufende where p.isRunning {
            kill(p.processIdentifier, SIGKILL)
            _ = await ende(p)
        }
    }

    /// Wartet auf das Ende, ohne den Hauptthread aufzuhalten.
    static func ende(_ p: Process) async -> Int32 {
        while p.isRunning { try? await Task.sleep(for: .milliseconds(20)) }
        return p.terminationStatus
    }
}

/// Alle gestarteten Prozesse, damit beim Beenden der App keiner weiterläuft.
private final class Prozesse: @unchecked Sendable {
    private let schloss = NSLock()
    private var liste: [Process] = []

    var laufende: [Process] { schloss.withLock { liste.filter(\.isRunning) } }
    func merken(_ p: Process) { schloss.withLock { liste.append(p) } }
    func vergessen(_ p: Process) { schloss.withLock { liste.removeAll { $0 === p } } }
}

/// Was die Engine an Meldungen schreibt, für die Fehlersuche. Bleibt klein und enthält keine Zugangsdaten.
final class Protokoll: @unchecked Sendable {
    let datei: URL
    private let hoechstens: Int
    private let schloss = NSLock()

    init(_ datei: URL, hoechstens: Int = 200_000) {
        self.datei = datei
        self.hoechstens = hoechstens
    }

    /// Eine Leitung für standardError. Zeilenweise, damit ein Geheimnis nicht auf zwei Stücke verteilt durchrutscht.
    func leitung(geheim: [String]) -> Pipe {
        final class Puffer: @unchecked Sendable { var rest = Data() }       // die Aufrufe kommen nacheinander
        let leitung = Pipe(), puffer = Puffer()
        leitung.fileHandleForReading.readabilityHandler = { [self] griff in
            let neu = griff.availableData
            puffer.rest += neu
            if neu.isEmpty { griff.readabilityHandler = nil } else if puffer.rest.last != UInt8(ascii: "\n"), puffer.rest.count < 10_000 { return }
            if !puffer.rest.isEmpty { schreiben(String(decoding: puffer.rest, as: UTF8.self), geheim: geheim) }
            puffer.rest = Data()
        }
        return leitung
    }

    func schreiben(_ text: String, geheim: [String] = []) {
        var text = text
        for wort in geheim where wort.count > 3 { text = text.replacingOccurrences(of: wort, with: "…") }
        text = text.replacing(#/(?i)(bearer\s+|(?:token|secret|password|authorization|cookie)["']?\s*[:=]\s*["']?(?:bearer\s+)?)[^\s"',;]+/#) { "\($0.1)…" }
        schloss.withLock {
            var inhalt = (try? Data(contentsOf: datei)) ?? Data()
            inhalt += Data(text.utf8)
            if inhalt.count > hoechstens {
                inhalt = inhalt.suffix(hoechstens / 2)
                inhalt = inhalt.suffix(from: inhalt.firstIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? inhalt.startIndex)
            }
            try? FileManager.default.createDirectory(at: datei.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? inhalt.write(to: datei, options: .atomic)
        }
    }
}

/// Warum die Engine nichts gelesen hat. Unbekanntes bleibt nil.
enum FehlerArt: String, Codable { case anmeldung, netz, modell, kein_rezept }

/// Die Antwort der Engine nach dem Lesen.
struct Antwort: Decodable {
    var results: [Ergebnis]?
    var vocabulary: [TagGruppe]?
    var error: String?
    var art: String?
    var geladen: [String]?           // Modelle, die die Engine in LM Studio geladen hat

    /// Ohne vollständige Antwort und sauberes Ende ist etwas schiefgegangen, auch wenn die letzte Zeile lesbar ist.
    func rezepte(ende: Int32) throws -> [Ergebnis] {
        if let error { throw WerkzeugFehler(errorDescription: error, art: art.flatMap(FehlerArt.init)) }
        guard let results, ende == 0 else { throw WerkzeugFehler.abgestuerzt }
        guard !results.isEmpty else { throw WerkzeugFehler(errorDescription: "Darin wurde kein Rezept gefunden.", art: .kein_rezept) }
        return results
    }
}

/// Eine Zeile, die die Engine vor ihrer Antwort schreibt: {"fortschritt": …, "anteil": …} oder nur {"geladen": […]}.
struct Zwischenzeile: Decodable {
    var fortschritt: String?
    var anteil: Double?
    var geladen: [String]?

    /// nil bei der Antwort selbst. Auch sie nennt geladene Modelle, hat aber noch andere Felder.
    init?(_ zeile: String) {
        guard zeile.utf8.count < 5000, let felder = try? JSONDecoder().decode([String: Beliebig].self, from: Data(zeile.utf8)),
              felder["fortschritt"] != nil || Array(felder.keys) == ["geladen"], let gelesen = try? JSONDecoder().decode(Self.self, from: Data(zeile.utf8)) else { return nil }
        self = gelesen
    }
    private struct Beliebig: Decodable { init(from decoder: Decoder) throws {} }
}
