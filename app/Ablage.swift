import AppKit
import Combine
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class Ablage: ObservableObject {
    enum ModellStand { case unbekannt, bereit, aus, zuAlt, ohneModell }

    static let typen: [UTType] = [.pdf, .jpeg, .png, .webP, .heic, .heif, .tiff]

    @Published var auftraege: [Auftrag] = []
    @Published var auswahl: UUID?
    @Published var modellStand = ModellStand.unbekannt
    @Published var modelle: [SprachModell] = []
    @Published var modell = UserDefaults.standard.string(forKey: "modell") ?? "" {
        didSet {
            guard modell != oldValue else { return }
            UserDefaults.standard.set(modell, forKey: "modell")
            bilder.modellGeaendert()
            modellFreigeben()       // das alte belegt sonst weiter Speicher
            if modellStand == .ohneModell, gewaehltesModell != nil { modellStand = .bereit }
        }
    }
    @Published private(set) var lmStudioAdresse = UserDefaults.standard.url(forKey: "lmStudioAdresse") ?? URL(string: LMStudio.standard)!
    private var geladen: Set<String> = []
    @Published var tagAuswahl: [TagGruppe] = []
    @Published var meldung: String?
    @Published var gesichert: URL?
    @Published var zugangOffen = false
    @Published var kochbuch = Kochbuch.gemerkt { didSet { Kochbuch.merken(kochbuch) } }
    @Published var kochbuchOffen = false
    @Published var linkOffen = false
    @Published var sendet = false
    @Published var gesendet: Importergebnis?
    @Published var bilderFrage: [URL]?
    @Published var sendeStand: (fertig: Int, gesamt: Int)?
    @Published var seitenFragen: [SeitenFrage] = []
    @Published var doppeltFrage: [String]?      // diese Rezepte gibt es in Tandoor wohl schon
    @Published private var gefunden: [UUID: (name: String, rezepte: [VorhandenesRezept])] = [:]
    lazy var bilder = BildSucher(ablage: self)
    lazy var nachruesten = NachruestListe(sucher: bilder)
    lazy var sammlung = Sammlung(ablage: self)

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

    // MARK: Dateien und Links annehmen

    /// Dateien, Links aus dem Browser und Aufrufe wie rezept2tandoor://lesen?link=https://…
    func annehmen(_ urls: [URL]) {
        for url in urls where !url.isFileURL {
            let angaben = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            linkAnnehmen(url.scheme == "rezept2tandoor" ? angaben?.first { $0.name == "link" }?.value ?? "" : url.absoluteString)
        }
        let urls = urls.filter(\.isFileURL)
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

    /// Ein geteilter Text, in dem es um ein Rezept geht.
    func linkAnnehmen(_ text: String) {
        guard let link = Links.erster(in: text) else {
            meldung = "Darin steckt kein Link zu einem Video oder einer Rezeptseite."
            return
        }
        linksAnnehmen([link])
    }

    func linksAnnehmen(_ links: [URL]) {
        for link in links {
            if let vorhanden = auftraege.first(where: { $0.link == link }) {
                auswahl = vorhanden.id
                if case .fehler = vorhanden.stand { wiederholen(vorhanden.id) }
            } else {
                let auftrag = Auftrag(dateien: [], kopien: [], kochbuch: kochbuch, link: link)
                auftraege.append(auftrag)
                auswahl = auftrag.id
            }
        }
        listeSichern()
        weiter()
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

    /// Liest noch einmal mit einem anderen Modell. Die bisherige Fassung bleibt aufgehoben.
    func neuLesen(_ id: UUID, mit modell: String) {
        guard let i = auftraege.firstIndex(where: { $0.id == id }) else { return }
        auftraege[i].modell = modell
        wiederholen(id)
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
            await modellPruefen()
            let stand: Auftrag.Stand
            var ergebnisse: [Ergebnis] = []
            if auftrag.modell != nil { modellFreigeben() }      // zwei Modelle zugleich brauchen zu viel Speicher
            do {
                if let modellFehlt { throw WerkzeugFehler(errorDescription: modellFehlt) }
                let daten = try await werkzeug(["--json", "--zusammen"] + modellArgumente(auftrag.modell) + linkArgumente
                                               + (auftrag.seiten.map { ["--seiten", $0] } ?? []) + ["--"] + auftrag.quellen) { schritt in
                    if let j = self.auftraege.firstIndex(where: { $0.id == auftrag.id }) { self.auftraege[j].fortschritt = schritt }
                }
                let antwort = try JSONDecoder().decode(Antwort.self, from: daten)
                geladenMerken(antwort.geladen)
                if let fehler = antwort.error { throw WerkzeugFehler(errorDescription: fehler) }
                ergebnisse = antwort.results ?? []
                tagAuswahl = antwort.vocabulary ?? tagAuswahl
                stand = .fertig
            } catch is DecodingError {
                stand = .fehler("Die Auswertung wurde unerwartet beendet.")
            } catch {
                stand = .fehler(error.localizedDescription)
            }
            if auftrag.modell != nil { modellFreigeben() }
            laufend = nil
            if let j = auftraege.firstIndex(where: { $0.id == auftrag.id }) {
                if let grund = auftraege[j].gelesen(ergebnisse, stand) {
                    meldung = "Neu lesen hat nicht geklappt, die bisherige Fassung bleibt. \(grund)"
                } else {
                    bilder.neueRezepte(ergebnisse)
                    Task { await vorhandeneSuchen(ergebnisse) }
                }
            }
            weiter()
        }
    }

    private struct Fortschritt: Decodable { var fortschritt: String }

    /// Ruft die Engine auf und gibt die letzte Zeile ihrer Ausgabe zurück. Die Zeilen davor sagen, was sie gerade tut.
    private func werkzeug(_ argumente: [String], eingabe: Data? = nil, umgebung: [String: String] = [:], fortschritt: (String) -> Void = { _ in }) async throws -> Data {
        let p = Werkzeug.prozess(argumente, umgebung: umgebung)
        let ausgabe = Pipe(), hinein = Pipe()
        p.standardOutput = ausgabe
        p.standardInput = hinein
        try p.run()
        if eingabe == nil { prozess = p }
        defer { if eingabe == nil { prozess = nil } }
        Task.detached {
            if let eingabe { try? hinein.fileHandleForWriting.write(contentsOf: eingabe) }
            try? hinein.fileHandleForWriting.close()
        }
        var letzte = Data()
        for try await zeile in ausgabe.fileHandleForReading.bytes.lines {
            letzte = Data(zeile.utf8)
            if letzte.count < 1000, let schritt = try? JSONDecoder().decode(Fortschritt.self, from: letzte) { fortschritt(schritt.fortschritt) }
        }
        p.waitUntilExit()
        return letzte
    }

    // MARK: Rezepte, die schon in Tandoor sind

    private struct TandoorAntwort<Inhalt: Decodable>: Decodable {
        var ergebnis: Inhalt?
        var error: String?
        var geladen: [String]?
    }

    /// Lässt die Engine etwas in Tandoor nachsehen oder eintragen. Den Token bekommt sie über die Umgebung, in den Argumenten wäre er für alle lesbar.
    func tandoorFragen<Inhalt: Decodable>(_ aufgabe: String, _ angaben: some Encodable, fortschritt: (String) -> Void = { _ in }) async throws -> Inhalt {
        guard let zugang = Zugang.laden() else { throw WerkzeugFehler(errorDescription: "Bitte erst Tandoor verbinden (Menü Rezept2Tandoor → „Tandoor verbinden …“).") }
        let daten = try await werkzeug(["--tandoor", aufgabe] + modellArgumente(), eingabe: JSONEncoder().encode(angaben),
                                       umgebung: ["TANDOOR_URL": zugang.adresse.absoluteString, "TANDOOR_TOKEN": zugang.token], fortschritt: fortschritt)
        guard let antwort = try? JSONDecoder().decode(TandoorAntwort<Inhalt>.self, from: daten) else {
            throw WerkzeugFehler(errorDescription: "Die Abfrage wurde unerwartet beendet.")
        }
        geladenMerken(antwort.geladen)
        guard let ergebnis = antwort.ergebnis else { throw WerkzeugFehler(errorDescription: antwort.error ?? "Tandoor hat nicht geantwortet.") }
        return ergebnis
    }

    /// Was es in Tandoor unter dem Namen eines Rezepts schon gibt.
    func vorhandene(_ ergebnis: Ergebnis) -> [VorhandenesRezept] {
        guard ergebnis.mussGesendetWerden, let stand = gefunden[ergebnis.id], stand.name == ergebnis.tandoorName else { return [] }
        return stand.rezepte
    }

    /// Sieht nach, sobald ein Rezept gelesen oder umbenannt ist. Klappt es nicht, fehlt nur der Hinweis.
    func vorhandeneSuchen(_ ergebnisse: [Ergebnis]) async {
        struct Frage: Encodable { var namen: [String] }
        let offen = ergebnisse.filter { $0.mussGesendetWerden && gefunden[$0.id]?.name != $0.tandoorName }
        guard !offen.isEmpty, Zugang.gemerkteAdresse != nil,
              let antwort: [String: [VorhandenesRezept]] = try? await tandoorFragen("vorhandene", Frage(namen: offen.map(\.tandoorName))) else { return }
        for ergebnis in offen { gefunden[ergebnis.id] = (ergebnis.tandoorName, antwort[ergebnis.tandoorName] ?? []) }
    }

    /// Für Links: Der Mac darf sich Zeit nehmen, darum das große Whisper-Modell.
    private var linkArgumente: [String] {
        let browser = VideoBrowser.gewaehlt
        return ["--whisper", "large-v3-turbo", "--ablage", NachruestListe.ordner.path] + (browser == .keiner ? [] : ["--browser", browser.rawValue])
    }

    func aufraeumen() {
        beobachter = nil        // Das abgebrochene Lesen soll nicht als Fehler gesichert werden
        prozess?.terminate()
        bilder.beenden()
        modellFreigeben()
        try? FileManager.default.removeItem(at: arbeitsordner)
    }

    // MARK: LM Studio

    var gewaehltesModell: SprachModell? { modelle.first { $0.schluessel == modell } }
    /// Was im Weg steht, nil, wenn gelesen werden kann.
    var modellFehlt: String? {
        switch modellStand {
        case .bereit: nil
        case .aus, .unbekannt: "LM Studio antwortet nicht unter \(lmStudioAdresse.absoluteString). Bitte dort den Server starten und erneut versuchen."
        case .zuAlt: "LM Studio ist zu alt. Die App braucht Version 0.4 oder neuer."
        case .ohneModell: "Bitte links unten ein Modell wählen und erneut versuchen."
        }
    }
    /// Was die Engine braucht, um dasselbe Modell zu fragen.
    func modellArgumente(_ anderes: String? = nil) -> [String] { ["--modell", anderes ?? modell, "--lmstudio", lmStudioAdresse.absoluteString] }

    func modellPruefen() async {
        let adresse = lmStudioAdresse
        do {
            let gefunden = try await LMStudio.modelle(adresse)
            guard adresse == lmStudioAdresse else { return }
            modelle = gefunden
            // Gibt es nur eins, muss niemand wählen
            let passend = gefunden.filter(\.geeignet)
            if modell.isEmpty, passend.count == 1 { modell = passend[0].schluessel }
            modellStand = passend.contains { $0.schluessel == modell } ? .bereit : .ohneModell
        } catch is LMStudio.ZuAlt {
            modellStand = .zuAlt
        } catch {
            modellStand = .aus
        }
    }

    func lmStudioAdresseSetzen(_ eingabe: String) {
        guard let adresse = LMStudio.adresse(aus: eingabe) else {
            meldung = "Das ist keine Adresse. Üblich ist \(LMStudio.standard)."
            return
        }
        modellFreigeben()
        lmStudioAdresse = adresse
        UserDefaults.standard.set(adresse, forKey: "lmStudioAdresse")
        modelle = []
        bilder.modellGeaendert()
        Task { await modellPruefen() }
    }

    /// Die Engine lädt ein Modell nur, wenn es noch nicht geladen ist. Das merkt sich die App, um am Ende aufzuräumen.
    func geladenMerken(_ instanzen: [String]?) { geladen.formUnion(instanzen ?? []) }

    /// Nimmt aus dem Speicher, was die App geladen hat. In LM Studio selbst Geladenes bleibt.
    private func modellFreigeben() {
        guard !geladen.isEmpty else { return }
        LMStudio.entladen(geladen, lmStudioAdresse)
        geladen = []
    }

    func lmStudioStarten() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "ai.elementlabs.lmstudio") else {
            meldung = "LM Studio wurde nicht gefunden. Du bekommst es auf lmstudio.ai."
            return
        }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
        Task {
            let befehl = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lmstudio/bin/lms")
            for versuch in 0..<30 {
                try? await Task.sleep(for: .seconds(1))
                await modellPruefen()
                if modellStand != .aus { return }
                // Die App allein startet den Server nicht immer
                if versuch % 10 == 4, FileManager.default.isExecutableFile(atPath: befehl.path) {
                    let p = Process()
                    p.executableURL = befehl
                    p.arguments = ["server", "start"]
                    p.standardOutput = FileHandle.nullDevice
                    p.standardError = FileHandle.nullDevice
                    try? p.run()
                }
            }
            meldung = "Der Server von LM Studio läuft noch nicht. Schalte ihn in LM Studio im Bereich „Developer“ ein."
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
        gefunden = [:]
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
    func senden(auchDoppelte: Bool = false) {
        guard !sendet else { return }
        let doppelt = auftraege.flatMap(\.ergebnisse).filter { !vorhandene($0).isEmpty }.map(\.recipe.name)
        guard auchDoppelte || doppelt.isEmpty else {
            doppeltFrage = doppelt
            return
        }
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
