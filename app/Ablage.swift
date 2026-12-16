import AppKit
import UniformTypeIdentifiers

/// Eine Datei, oder mehrere Bilder, die zusammen ein Dokument ergeben.
struct Auftrag: Identifiable {
    enum Stand {
        case wartet, laeuft, fertig, fehler(String)
    }
    let id = UUID()
    let dateien: [URL]
    let kopien: [URL]
    var stand = Stand.wartet
    var ergebnisse: [Ergebnis] = []

    var titel: String { dateien.map(\.lastPathComponent).joined(separator: " + ") }
    var istFertig: Bool { if case .fertig = stand { true } else { false } }
    var istOffen: Bool {
        switch stand {
        case .wartet, .laeuft: true
        default: false
        }
    }
}

struct WerkzeugFehler: LocalizedError {
    let errorDescription: String?
}

@MainActor
final class Ablage: ObservableObject {
    enum OllamaStand { case unbekannt, bereit, aus, ohneModell }

    static let modell = "gemma4:e4b"
    static let typen: [UTType] = [.pdf, .jpeg, .png, .webP, .heic, .heif, .tiff]

    @Published var auftraege: [Auftrag] = []
    @Published var auswahl: UUID?
    @Published var ollama = OllamaStand.unbekannt
    @Published var tagAuswahl: [TagGruppe] = []
    @Published var meldung: String?
    @Published var gesichert: URL?
    @Published var zugangOffen = false
    @Published var sendet = false
    @Published var gesendet: Importergebnis?
    @Published var bilderFrage: [URL]?
    private(set) var ungesichert = false

    private var prozess: Process?
    private var laufend: UUID?
    private let arbeitsordner = FileManager.default.temporaryDirectory
        .appendingPathComponent("rezept2tandoor-\(UUID().uuidString)")

    var anzahlRezepte: Int { auftraege.reduce(0) { $0 + $1.ergebnisse.count } }
    var offen: Int { auftraege.filter(\.istOffen).count }

    // MARK: Dateien annehmen

    func annehmen(_ urls: [URL]) {
        let passend = urls.filter { url in
            guard let typ = UTType(filenameExtension: url.pathExtension) else { return false }
            return Self.typen.contains { typ.conforms(to: $0) }
        }
        if passend.count < urls.count {
            meldung = "Es gehen nur PDFs und Bilder (JPG, PNG, WebP, HEIC, TIFF). Andere Dateien wurden ausgelassen."
        }
        let bilder = passend.filter { $0.pathExtension.lowercased() != "pdf" }
        for pdf in passend where pdf.pathExtension.lowercased() == "pdf" { hinzufuegen([pdf]) }
        if bilder.count > 1 {
            bilderFrage = (bilderFrage ?? []) + bilder
        } else if !bilder.isEmpty {
            hinzufuegen(bilder)
        }
    }

    func bilderUebernehmen(zusammen: Bool) {
        let bilder = (bilderFrage ?? []).sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        bilderFrage = nil
        if zusammen { hinzufuegen(bilder) } else { bilder.forEach { hinzufuegen([$0]) } }
    }

    private func hinzufuegen(_ dateien: [URL]) {
        // Mit Kopien arbeiten: Das Original darf inzwischen verschoben werden
        let ordner = arbeitsordner.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
            let kopien = try dateien.enumerated().map { nummer, datei in
                let ziel = ordner.appendingPathComponent("\(nummer + 1).\(datei.pathExtension.lowercased())")
                try FileManager.default.copyItem(at: datei, to: ziel)
                return ziel
            }
            auftraege.append(Auftrag(dateien: dateien, kopien: kopien))
        } catch {
            meldung = "Die Datei lässt sich nicht lesen: \(error.localizedDescription)"
            return
        }
        if auswahl == nil { auswahl = auftraege.last?.id }
        weiter()
    }

    func entfernen(_ id: UUID) {
        if laufend == id {
            prozess?.terminate()
        }
        auftraege.removeAll { $0.id == id }
        if auswahl == id { auswahl = auftraege.first?.id }
    }

    func wiederholen(_ id: UUID) {
        guard let i = auftraege.firstIndex(where: { $0.id == id }) else { return }
        auftraege[i].stand = .wartet
        weiter()
    }

    // MARK: Auswertung, immer ein Auftrag nach dem anderen

    private func weiter() {
        guard laufend == nil, let i = auftraege.firstIndex(where: {
            if case .wartet = $0.stand { true } else { false }
        }) else { return }
        let auftrag = auftraege[i]
        laufend = auftrag.id
        auftraege[i].stand = .laeuft
        Task {
            await ollamaPruefen()
            let stand: Auftrag.Stand
            var ergebnisse: [Ergebnis] = []
            do {
                if ollama == .aus { throw WerkzeugFehler(errorDescription: "Ollama läuft nicht. Bitte starten und erneut versuchen.") }
                if ollama == .ohneModell { throw WerkzeugFehler(errorDescription: "In Ollama fehlt das Modell \(Self.modell).") }
                let daten = try await werkzeug(["--json", "--zusammen", "--modell", Self.modell] + auftrag.kopien.map(\.path))
                let antwort = try JSONDecoder().decode(Antwort.self, from: daten)
                if let fehler = antwort.error { throw WerkzeugFehler(errorDescription: fehler) }
                ergebnisse = antwort.results ?? []
                tagAuswahl = antwort.vocabulary ?? tagAuswahl
                stand = .fertig
            } catch is DecodingError {
                stand = .fehler("Die Auswertung wurde unerwartet beendet.")
            } catch {
                stand = .fehler(error.localizedDescription)
            }
            laufend = nil
            if let j = auftraege.firstIndex(where: { $0.id == auftrag.id }) {
                auftraege[j].stand = stand
                auftraege[j].ergebnisse = ergebnisse
                if !ergebnisse.isEmpty { ungesichert = true }
            }
            weiter()
        }
    }

    /// Ruft das mitgelieferte Werkzeug auf und gibt dessen Ausgabe zurück.
    private func werkzeug(_ argumente: [String], eingabe: Data? = nil) async throws -> Data {
        let p = Process()
        p.executableURL = Bundle.main.resourceURL!.appendingPathComponent("werkzeug/rezept2tandoor")
        p.arguments = argumente
        let ausgabe = Pipe(), hinein = Pipe()
        p.standardOutput = ausgabe
        p.standardInput = hinein
        p.standardError = FileHandle.nullDevice
        try p.run()
        if eingabe == nil { prozess = p }
        defer { if eingabe == nil { prozess = nil } }
        return await Task.detached {
            if let eingabe { try? hinein.fileHandleForWriting.write(contentsOf: eingabe) }
            try? hinein.fileHandleForWriting.close()
            let daten = ausgabe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return daten
        }.value
    }

    func aufraeumen() {
        prozess?.terminate()
        try? FileManager.default.removeItem(at: arbeitsordner)
    }

    // MARK: Ollama

    func ollamaPruefen() async {
        struct Liste: Decodable { struct Modell: Decodable { var name: String }; var models: [Modell] }
        var anfrage = URLRequest(url: URL(string: "http://localhost:11434/api/tags")!)
        anfrage.timeoutInterval = 5
        guard let (daten, _) = try? await URLSession.shared.data(for: anfrage),
              let liste = try? JSONDecoder().decode(Liste.self, from: daten) else {
            ollama = .aus
            return
        }
        ollama = liste.models.contains { $0.name == Self.modell } ? .bereit : .ohneModell
    }

    func ollamaStarten() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") else {
            meldung = "Die Ollama-App wurde nicht gefunden. Bitte starte Ollama selbst."
            return
        }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
        Task {
            for _ in 0..<15 where ollama != .bereit {
                try? await Task.sleep(for: .seconds(1))
                await ollamaPruefen()
            }
        }
    }

    // MARK: Export

    func senden() {
        guard !sendet else { return }
        guard let zugang = Zugang.laden() else {
            zugangOffen = true
            return
        }
        sendet = true
        Task {
            defer { sendet = false }
            do {
                let ergebnis = try await Tandoor(zugang).importieren(packen(), namen: auftraege.flatMap(\.ergebnisse).map(\.recipe.name))
                gesendet = ergebnis
                if ergebnis.fehler == nil, ergebnis.vorhanden.isEmpty { ungesichert = false }
            } catch {
                meldung = error.localizedDescription
            }
        }
    }

    private func packen() async throws -> Data {
        let rezepte = auftraege.flatMap(\.ergebnisse).map(\.bereinigt)
        let entwurf = arbeitsordner.appendingPathComponent("export-\(UUID().uuidString).zip")
        _ = try await werkzeug(["--packen", entwurf.path], eingabe: JSONEncoder().encode(rezepte))
        return try Data(contentsOf: entwurf)
    }

    func sichern() {
        let feld = NSSavePanel()
        feld.allowedContentTypes = [.zip]
        feld.nameFieldStringValue = "tandoor-import-\(Date.now.formatted(.iso8601.year().month().day())).zip"
        feld.message = "Diese Datei in Tandoor hochladen: Importieren → App → Tandoor."
        guard feld.runModal() == .OK, let ziel = feld.url else { return }
        Task { await schreiben(nach: ziel) }
    }

    func schreiben(nach ziel: URL) async {
        do {
            try await packen().write(to: ziel, options: .atomic)
            gesichert = ziel
            ungesichert = false
        } catch {
            meldung = "Das ZIP konnte nicht gespeichert werden: \(error.localizedDescription)"
        }
    }
}
