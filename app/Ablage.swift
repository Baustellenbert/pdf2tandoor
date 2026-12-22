import AppKit
import Combine
import PDFKit
import UniformTypeIdentifiers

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
    @Published var kochbuch = Kochbuch.gemerkt { didSet { Kochbuch.merken(kochbuch) } }
    @Published var kochbuchOffen = false
    @Published var sendet = false
    @Published var gesendet: Importergebnis?
    @Published var bilderFrage: [URL]?
    @Published var sendeStand: (fertig: Int, gesamt: Int)?
    @Published var seitenFragen: [SeitenFrage] = []
    lazy var bilder = BildSucher(ablage: self)
    lazy var nachruesten = NachruestListe(sucher: bilder)

    private var prozess: Process?
    private var laufend: UUID?
    private let arbeitsordner = FileManager.default.temporaryDirectory
        .appendingPathComponent("rezept2tandoor-\(UUID().uuidString)")
    private let speicher = ListenSpeicher(NachruestListe.ordner.appendingPathComponent("liste"))
    private var beobachter: AnyCancellable?
    private var letzteAdresse = Zugang.gemerkteAdresse

    init() {
        auftraege = speicher.laden()
        auswahl = auftraege.first?.id
        beobachter = $auftraege.dropFirst().debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.listeSichern() }
    }

    /// Schreibt die Liste auf die Platte. Sonst passiert das eine Sekunde nach jeder Änderung von selbst.
    @discardableResult
    func listeSichern() -> Bool {
        do {
            try speicher.sichern(auftraege)
            return true
        } catch {
            if !sicherungGemeldet { meldung = "Die Liste lässt sich nicht sichern und geht beim Beenden verloren: \(error.localizedDescription)" }
            sicherungGemeldet = true
            return false
        }
    }
    private var sicherungGemeldet = false

    /// Liest weiter, was beim letzten Beenden noch nicht fertig war.
    func fortsetzen() { weiter() }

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
        for pdf in passend where pdf.pathExtension.lowercased() == "pdf" {
            // Ein ganzes Kochbuch dauert Stunden, meist sind nur ein paar Seiten gemeint
            if let anzahl = PDFDocument(url: pdf)?.pageCount, anzahl > SeitenFrage.abSeiten {
                seitenFragen.append(SeitenFrage(datei: pdf, anzahl: anzahl))
            } else {
                hinzufuegen([pdf])
            }
        }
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

    /// seiten: nil liest die ganze PDF.
    func seitenBeantwortet(_ frage: SeitenFrage, seiten: String?) {
        seitenFragen.removeAll { $0 == frage }
        hinzufuegen([frage.datei], seiten: seiten)
    }

    private func hinzufuegen(_ dateien: [URL], seiten: String? = nil) {
        // Mit Kopien arbeiten: Das Original darf inzwischen verschoben werden
        let id = UUID()
        let ordner = speicher.ordner(id)
        do {
            try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
            let kopien = try dateien.enumerated().map { nummer, datei in
                let ziel = ordner.appendingPathComponent("\(nummer + 1).\(datei.pathExtension.lowercased())")
                try FileManager.default.copyItem(at: datei, to: ziel)
                return ziel
            }
            auftraege.append(Auftrag(id: id, dateien: dateien, kopien: kopien, seiten: seiten, kochbuch: kochbuch))
            listeSichern()
        } catch {
            meldung = "Die Datei lässt sich nicht lesen: \(error.localizedDescription)"
            try? FileManager.default.removeItem(at: ordner)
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

    func gesendeteEntfernen() {
        for auftrag in auftraege where auftrag.erledigt { entfernen(auftrag.id) }
    }

    func wiederholen(_ id: UUID) {
        guard let i = auftraege.firstIndex(where: { $0.id == id }) else { return }
        auftraege[i].stand = .wartet
        weiter()
    }

    // MARK: Auswertung, immer ein Auftrag nach dem anderen

    private func weiter() {
        defer { bilder.vorrang(offen > 0) }       // Das Lesen geht vor der Bildsuche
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
                let daten = try await werkzeug(["--json", "--zusammen", "--modell", Self.modell] + (auftrag.seiten.map { ["--seiten", $0] } ?? []) + auftrag.kopien.map(\.path))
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
                bilder.neueRezepte(auftraege[j].ergebnisse)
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
        beobachter = nil        // Das abgebrochene Lesen soll nicht als Fehler gesichert werden
        prozess?.terminate()
        bilder.beenden()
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

    // MARK: Kochbuch

    func kochbuchWaehlen(_ buch: Kochbuch?, auchListe: Bool) {
        kochbuch = buch
        if auchListe { for i in auftraege.indices { auftraege[i].kochbuch = buch } }
    }

    /// Ein anderes Tandoor vergibt andere ids, dort zählt nur noch der Name.
    func verbindungGeaendert() {
        kochbuch?.id = nil
        for i in auftraege.indices { auftraege[i].kochbuch?.id = nil }
        guard let adresse = Zugang.gemerkteAdresse, adresse != letzteAdresse else { return }
        letzteAdresse = adresse
        for auftrag in auftraege { erneutSenden(auftrag.id) }
    }

    private func ersetzen(_ alt: Kochbuch, durch neu: Kochbuch) {
        if kochbuch == alt { kochbuch = neu }
        for i in auftraege.indices where auftraege[i].kochbuch == alt { auftraege[i].kochbuch = neu }
    }

    // MARK: Export

    /// Sendet, was noch nicht in Tandoor ist, je Kochbuch in kleinen Paketen, und legt es dort ins Kochbuch.
    func senden() {
        guard !sendet else { return }
        guard let zugang = Zugang.laden() else {
            zugangOffen = true
            return
        }
        let fertige = auftraege.filter { !$0.ergebnisse.isEmpty }
        let offene = fertige.reduce(0) { $0 + $1.ergebnisse.filter(\.mussGesendetWerden).count }
        guard offene > 0 || fertige.contains(where: { a in a.ergebnisse.contains { $0.mussEinsortiertWerden(in: a.kochbuch) } }) else {
            meldung = "Alle Rezepte in der Liste sind schon in Tandoor. Hast du eins dort gelöscht, geht es mit Rechtsklick auf den Eintrag → „Noch einmal senden“."
            return
        }
        var buecher: [Kochbuch?] = []
        for auftrag in fertige where !buecher.contains(auftrag.kochbuch) { buecher.append(auftrag.kochbuch) }
        sendet = true
        sendeStand = (0, offene)
        Task {
            defer { sendet = false; sendeStand = nil }
            let tandoor = Tandoor(zugang)
            var gesamt = Importergebnis(), davor = 0, abbruch: Error?
            for buch in buecher where abbruch == nil {
                let rezepte = auftraege.filter { $0.kochbuch == buch }.flatMap(\.ergebnisse).filter(\.mussGesendetWerden)
                let teil = await Paketversand().senden(rezepte) { paket in
                    try await tandoor.importieren(packen(paket), namen: paket.map(\.tandoorName))
                } angekommen: { versand, anzahl in
                    versandMerken(versand)
                    sendeStand = (davor + anzahl, offene)
                }
                davor += rezepte.count
                gesamt.dazu(teil.ergebnis)
                abbruch = teil.abbruch
                if let buch, let stand = await einsortieren(in: buch, tandoor) { gesamt.kochbuecher.append(stand) }
            }
            if let abbruch {
                // Erst melden, was schon angekommen ist
                guard gesamt != Importergebnis() else {
                    meldung = abbruch.localizedDescription
                    return
                }
                gesamt.fehlerDazu("\(abbruch.localizedDescription)\nWas angekommen ist, steht in der Liste mit „In Tandoor“. „An Tandoor senden“ schickt nur noch den Rest.")
            }
            gesendet = gesamt
        }
    }

    private func versandMerken(_ versand: [UUID: Versand]) {
        for a in auftraege.indices {
            for e in auftraege[a].ergebnisse.indices {
                if let neu = versand[auftraege[a].ergebnisse[e].id] { auftraege[a].ergebnisse[e].versand = neu }
            }
        }
        listeSichern()      // sofort, damit nach einem Absturz nichts doppelt gesendet wird
    }

    /// Legt alle gesendeten Rezepte dieses Kochbuchs hinein, die dort noch fehlen. nil, wenn es nichts zu tun gibt.
    private func einsortieren(in buch: Kochbuch, _ tandoor: Tandoor) async -> Einsortiert? {
        let fehlend = auftraege.filter { $0.kochbuch == buch }.flatMap(\.ergebnisse)
            .filter { $0.mussEinsortiertWerden(in: buch) }
        guard !fehlend.isEmpty else { return nil }
        let stand = await tandoor.einsortieren(fehlend.compactMap(\.versand).map { .init(id: $0.id, name: $0.name) }, in: buch)
        ersetzen(buch, durch: stand.buch)
        let ids = Set(fehlend.map(\.id))
        for a in auftraege.indices {
            for e in auftraege[a].ergebnisse.indices where ids.contains(auftraege[a].ergebnisse[e].id) {
                if let name = auftraege[a].ergebnisse[e].versand?.name, stand.drin.contains(name) { auftraege[a].ergebnisse[e].versand?.buch = stand.buch }
            }
        }
        return stand
    }

    /// Vergisst, dass die Rezepte schon in Tandoor sind, etwa weil sie dort gelöscht wurden.
    func erneutSenden(_ id: UUID) {
        guard let a = auftraege.firstIndex(where: { $0.id == id }) else { return }
        for e in auftraege[a].ergebnisse.indices { auftraege[a].ergebnisse[e].versand = nil }
    }

    private func packen(_ ergebnisse: [Ergebnis]) async throws -> Data {
        let rezepte = ergebnisse.map(\.bereinigt)
        try FileManager.default.createDirectory(at: arbeitsordner, withIntermediateDirectories: true)
        let entwurf = arbeitsordner.appendingPathComponent("export-\(UUID().uuidString).zip")
        _ = try await werkzeug(["--packen", entwurf.path], eingabe: JSONEncoder().encode(rezepte))
        defer { try? FileManager.default.removeItem(at: entwurf) }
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
            let rezepte = auftraege.flatMap { auftrag in
                auftrag.ergebnisse.map { $0.mitSchlagwort(auftrag.kochbuch?.schlagwort) }
            }
            try await packen(rezepte).write(to: ziel, options: .atomic)
            gesichert = ziel
        } catch {
            meldung = "Das ZIP konnte nicht gespeichert werden: \(error.localizedDescription)"
        }
    }
}
