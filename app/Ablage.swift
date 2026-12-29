import AppKit
import Combine
import PDFKit
import UniformTypeIdentifiers

@MainActor
final class Ablage: ObservableObject {
    enum ModellStand { case unbekannt, bereit, aus, zuAlt, ohneModell }

    static let typen: [UTType] = [.pdf, .jpeg, .png, .webP, .heic, .heif, .tiff, .plainText]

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
            schlangeFortsetzen()
        }
    }
    @Published private(set) var lmStudioStartet = false
    @Published private(set) var lmStudioAdresse = UserDefaults.standard.url(forKey: "lmStudioAdresse") ?? URL(string: LMStudio.standard)!
    private var geladen: Set<String> = []
    @Published var tagAuswahl: [TagGruppe] = []
    @Published var meldung: String?
    @Published var gesichert: URL?
    @Published var zugangOffen = false
    @Published var kochbuch = Kochbuch.gemerkt { didSet { Kochbuch.merken(kochbuch) } }
    @Published var kochbuchOffen = false
    @Published var linkOffen = false
    @Published var dateienOffen = false
    @Published var sendet = false
    @Published var gesendet: Importergebnis?
    @Published var bilderFrage: [URL]?
    @Published var sendeStand: (fertig: Int, gesamt: Int)?
    @Published var seitenFragen: [SeitenFrage] = []
    @Published var sendeFrage: SendeFrage?
    /// Hebt die Originale gesendeter Rezepte auf (siehe Archiv).
    @Published var originaleAufheben = UserDefaults.standard.object(forKey: "originaleAufheben") as? Bool ?? true {
        didSet { UserDefaults.standard.set(originaleAufheben, forKey: "originaleAufheben") }
    }
    @Published private var schlange = Warteschlange()
    @Published private var gefunden: [UUID: Nachgesehen] = [:]
    /// Der des Hauptfensters. Damit nimmt ⌘Z auch ein Entfernen zurück.
    weak var undoManager: UndoManager?
    lazy var bilder = BildSucher(ablage: self)
    lazy var nachruesten = NachruestListe(sucher: bilder)
    lazy var sammlung = Sammlung(ablage: self)

    private var leseProzess: Process?
    private var modellWarten: Task<Void, Never>?
    private var beendet = false
    private var gelesen = (rezepte: 0, fehler: 0)       // seit die Schlange zuletzt leer war
    private let mitteilung = Mitteilung()
    private let archiv = Archiv(wurzel: NachruestListe.ordner.appendingPathComponent("archiv"))
    private let arbeitsordner = FileManager.default.temporaryDirectory
        .appendingPathComponent("rezept2tandoor-\(UUID().uuidString)")
    private let speicher = ListenSpeicher(NachruestListe.ordner.appendingPathComponent("liste"))
    private var beobachter: AnyCancellable?
    private var letzteAdresse = Zugang.gemerkteAdresse

    init() {
        Werkzeug.sigpipeIgnorieren()
        auftraege = speicher.laden { [archiv, aufheben = originaleAufheben] auftrag in
            if aufheben, let tandoor = Zugang.gemerkteAdresse { archiv.aufheben(auftrag, tandoor: tandoor) }
        }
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

    /// Dateien (auch Textdateien), Links aus dem Browser und Aufrufe wie rezept2tandoor://lesen?link=https://…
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
            meldung = "Es gehen nur PDFs, Bilder (JPG, PNG, WebP, HEIC, TIFF) und Textdateien. Andere Dateien wurden ausgelassen."
        }
        let texte = passend.filter(Self.istText)
        for text in texte { hinzufuegen([text]) }
        let bilder = passend.filter { $0.pathExtension.lowercased() != "pdf" && !texte.contains($0) }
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

    private static func istText(_ url: URL) -> Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .plainText) == true }

    /// Ein geteilter Link oder Text.
    func linkAnnehmen(_ text: String) { annehmen(text: text) }

    /// Ein eingefügter Text: Links darin oder das Rezept selbst. false, wenn sich damit nichts anfangen lässt.
    @discardableResult
    func annehmen(text: String) -> Bool {
        switch Eingabe.deuten(text) {
        case .links(let links): linksAnnehmen(links)
        case .rezept(let rezept):
            return ausDaten([Data(rezept.utf8)]) { _, _ in "Rezept.txt" }.map { hinzufuegen($0, bezeichnung: Eingabe.titel(rezept)) } ?? false
        case .zuKurz:
            meldung = "Darin steckt weder ein Link noch ein ganzes Rezept. Füge den vollständigen Text mit Zutaten und Zubereitung ein."
            return false
        }
        return true
    }

    /// Ein Bild oder eine PDF aus der Zwischenablage oder vom iPhone.
    @discardableResult
    func annehmen(bild: Data) -> Bool { annehmen(bilder: [bild]) }

    @discardableResult
    func annehmen(bilder: [Data]) -> Bool {
        guard !bilder.isEmpty, bilder.allSatisfy({ Eingabe.endung($0) != nil }) else {
            meldung = "Das lässt sich nicht als Bild oder PDF lesen."
            return false
        }
        guard let dateien = ausDaten(bilder, name: { nummer, daten in
            "Eingefügt\(bilder.count > 1 ? " \(nummer + 1)" : "").\(Eingabe.endung(daten) ?? "")"
        }) else { return false }
        annehmen(dateien)
        return true
    }

    /// Legt Daten vorübergehend als Dateien ab, damit es mit ihnen weitergeht wie mit jeder anderen Datei.
    private func ausDaten(_ stuecke: [Data], name: (Int, Data) -> String) -> [URL]? {
        let ordner = arbeitsordner.appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
            return try stuecke.enumerated().map { nummer, daten in
                let datei = ordner.appendingPathComponent(name(nummer, daten))
                try daten.write(to: datei)
                return datei
            }
        } catch {
            meldung = "Das Eingefügte lässt sich nicht ablegen: \(error.localizedDescription)"
            return nil
        }
    }

    func linksAnnehmen(_ links: [URL]) {
        for link in links {
            if let vorhanden = auftraege.first(where: { $0.link == link }) {
                auswahl = vorhanden.id
                if vorhanden.gescheitert || vorhanden.stand == .angehalten { wiederholen(vorhanden.id) }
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

    @discardableResult
    private func hinzufuegen(_ dateien: [URL], seiten: String? = nil, bezeichnung: String? = nil) -> Bool {
        // Mit Kopien arbeiten: Das Original darf inzwischen verschoben werden
        let id = UUID()
        let ordner = speicher.ordner(id)
        do {
            try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true)
            let kopien = try dateien.enumerated().map { nummer, datei in
                if Self.istText(datei) {
                    guard let text = Eingabe.lesen(try Data(contentsOf: datei)) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
                    let ziel = ordner.appendingPathComponent("\(nummer + 1).txt")
                    try Data(text.utf8).write(to: ziel)
                    return ziel
                }
                let ziel = ordner.appendingPathComponent("\(nummer + 1).\(datei.pathExtension.lowercased())")
                try FileManager.default.copyItem(at: datei, to: ziel)
                return ziel
            }
            auftraege.append(Auftrag(id: id, dateien: dateien, kopien: kopien, seiten: seiten, bezeichnung: bezeichnung, kochbuch: kochbuch))
            listeSichern()
        } catch {
            meldung = "Die Datei lässt sich nicht lesen: \(error.localizedDescription)"
            try? FileManager.default.removeItem(at: ordner)
            return false
        }
        if auswahl == nil { auswahl = auftraege.last?.id }
        weiter()
        return true
    }

    // MARK: Entfernen, mit ⌘Z zurückzuholen

    func entfernen(_ id: UUID) { entfernen([id]) }

    func gesendeteEntfernen() { entfernen(Set(auftraege.filter(\.erledigt).map(\.id))) }

    private func entfernen(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        lesenVerwerfen(ids)
        bilderAbbrechen(ids)
        entfernt(auftraege.entfernen(ids))
    }

    /// Nimmt ein einzelnes Rezept heraus. War es das letzte seines Auftrags, geht der ganze Auftrag.
    func rezeptEntfernen(_ ergebnis: UUID) {
        bilder.abbrechen(ergebnis)
        if let weg = auftraege.rezeptEntfernen(ergebnis) { entfernt(weg) }
    }

    private func entfernt(_ weg: Entferntes) {
        if let auswahl, weg.auftragsIds.contains(auswahl) { self.auswahl = auftraege.first?.id }
        undoManager?.registerUndo(withTarget: self) { ablage in
            MainActor.assumeIsolated { ablage.zurueckholen(weg) }
        }
        undoManager?.setActionName("Entfernen")
        weiter()
    }

    private func zurueckholen(_ weg: Entferntes) {
        auftraege.zurueckholen(weg)
        undoManager?.registerUndo(withTarget: self) { ablage in      // für „Wiederholen“
            MainActor.assumeIsolated {
                if let rezept = weg.rezeptId { ablage.rezeptEntfernen(rezept) } else { ablage.entfernen(weg.auftragsIds) }
            }
        }
        undoManager?.setActionName("Entfernen")
        if let erster = weg.auftragsIds.first { auswahl = erster }
        weiter()
    }

    private func bilderAbbrechen(_ ids: Set<UUID>) {
        for auftrag in auftraege where ids.contains(auftrag.id) {
            for ergebnis in auftrag.fassungen.flatMap(\.ergebnisse) { bilder.abbrechen(ergebnis.id) }
        }
    }

    // MARK: Anhalten und noch einmal lesen

    /// Bricht das Lesen ab. Beim Neulesen geht es zurück zur bisherigen Fassung, sonst ist der Auftrag angehalten.
    func lesenAbbrechen(_ id: UUID) {
        if schlange.anhalten(id, &auftraege) { leseProzessBeenden() }
        weiter()
    }

    private func lesenVerwerfen(_ ids: Set<UUID>) {
        if schlange.verwerfen(ids) { leseProzessBeenden() }
    }

    /// Lädt die Engine gerade ein Modell, endet sie erst danach und nimmt es selbst wieder aus dem Speicher. Darum kein hartes Beenden,
    /// der nächste Auftrag wartet so lange.
    private func leseProzessBeenden() { leseProzess?.terminate() }

    /// Nach einem Fehler oder dem Anhalten.
    func wiederholen(_ id: UUID) { wiederholen([id]) }

    /// Alle, bei denen das Lesen nicht geklappt hat.
    func allesErneut() { wiederholen(Set(auftraege.filter(\.gescheitert).map(\.id))) }

    private func wiederholen(_ ids: Set<UUID>, mit modell: String? = nil) {
        schlange.wiederholen(ids, &auftraege, modell: modell)
        if schlange.pausiert != nil { Task { await modellPruefen() } }
        weiter()
    }

    /// Liest noch einmal mit einem anderen Modell. Die bisherigen Fassungen bleiben aufgehoben.
    func neuLesen(_ id: UUID, mit modell: String) {
        guard !sendet else { return }
        bilderAbbrechen([id])
        wiederholen([id], mit: modell)
    }

    // MARK: Auswertung, immer ein Auftrag nach dem anderen

    /// Warum gerade nichts gelesen wird, obwohl etwas wartet. Es geht von selbst weiter, sobald LM Studio wieder antwortet.
    var pausiert: String? { offen > 0 ? schlange.pausiert : nil }

    private func weiter() {
        guard !beendet else { return }
        if let id = schlange.naechster(auftraege) { Task { await lesen(id) } }
        bilder.vorrang(offen > 0 || schlange.laufend != nil)      // Das Lesen geht vor der Bildsuche
        if pausiert != nil { aufModellWarten() }
        mitteilung.stand(offen: offen, liest: schlange.laufend != nil)
        if offen == 0, schlange.laufend == nil {
            mitteilung.fertig(rezepte: gelesen.rezepte, fehler: gelesen.fehler)
            gelesen = (0, 0)
        }
    }

    private func lesen(_ id: UUID) async {
        await modellPruefen()
        let anderes = auftraege.first { $0.id == id }?.modell
        // Währenddessen kann der Auftrag entfernt oder angehalten worden sein
        guard !beendet, let auftrag = schlange.beginnen(&auftraege, modellFehlt: fehlt(anderes ?? modell)) else { return weiter() }
        if anderes != nil { await modellFreigeben()?.value }      // zwei Modelle zugleich brauchen zu viel Speicher
        let ausgang: Result<[Ergebnis], Error>
        do {
            var argumente = ["--json", "--zusammen"] + modellArgumente(anderes) + linkArgumente
            if let seiten = auftrag.seiten { argumente += ["--seiten", seiten] }
            argumente += ["--"] + auftrag.quellen
            let (daten, ende) = try await werkzeug(argumente, gestartet: { p in
                leseProzess = p
                if schlange.verworfen { leseProzessBeenden() }      // abgebrochen, bevor es losging
            }, zwischendurch: { zeile in
                guard let i = auftraege.firstIndex(where: { $0.id == id && $0.stand == .laeuft }), let schritt = zeile.fortschritt else { return }
                (auftraege[i].fortschritt, auftraege[i].anteil) = (schritt, zeile.anteil)
            })
            guard let antwort = try? JSONDecoder().decode(Antwort.self, from: daten) else { throw WerkzeugFehler.abgestuerzt }
            geladenMerken(antwort.geladen)
            let ergebnisse = try antwort.rezepte(ende: ende)
            tagAuswahl = antwort.vocabulary ?? tagAuswahl
            ausgang = .success(ergebnisse)
        } catch {
            ausgang = .failure(error)
        }
        leseProzess = nil
        guard !beendet else { return }
        if anderes != nil { await modellFreigeben()?.value }

        switch schlange.beenden(&auftraege, ausgang) {
        case .gelesen:
            let ergebnisse = (try? ausgang.get()) ?? []
            gelesen.rezepte += ergebnisse.count
            bilder.neueRezepte(ergebnisse)
            Task { await vorhandeneSuchen(ergebnisse) }
        case .gescheitert:
            gelesen.fehler += 1
        case .fassungBleibt(let grund):
            gelesen.fehler += 1
            meldung = "Neu lesen hat nicht geklappt, die bisherige Fassung bleibt. \(grund)"
        case .verworfen:
            // Nach einem Abbruch braucht das Modell so bald niemand mehr
            if offen == 0, !bilder.suchtFuerNeue { modellFreigeben() }
        case .wartet: break
        }
        weiter()
    }

    /// Sieht regelmäßig nach, ob LM Studio wieder da ist, solange etwas wartet.
    private func aufModellWarten() {
        guard modellWarten == nil else { return }
        modellWarten = Task {
            while pausiert != nil, !beendet {
                try? await Task.sleep(for: .seconds(10))
                await modellPruefen()
            }
            modellWarten = nil
        }
    }

    private func schlangeFortsetzen() {
        if schlange.pausiert != nil, schlange.fortsetzen(modellFehlt: fehlt(auftraege.first { $0.stand == .wartet }?.modell ?? modell)) { weiter() }
    }

    /// Ruft die Engine auf und gibt die letzte Zeile ihrer Ausgabe und ihren Endstand zurück. Die Zeilen davor sagen, was sie gerade tut.
    private func werkzeug(_ argumente: [String], eingabe: Data? = nil, umgebung: [String: String] = [:], gestartet: (Process) -> Void = { _ in },
                          zwischendurch: (Zwischenzeile) -> Void = { _ in }) async throws -> (letzte: Data, ende: Int32) {
        guard !beendet else { throw CancellationError() }
        let p = Werkzeug.prozess(argumente, umgebung: umgebung)
        let ausgabe = Pipe(), hinein = Pipe()
        p.standardOutput = ausgabe
        p.standardInput = hinein
        try p.run()
        gestartet(p)
        Task.detached {
            if let eingabe { try? hinein.fileHandleForWriting.write(contentsOf: eingabe) }
            try? hinein.fileHandleForWriting.close()
        }
        var letzte = Data()
        for try await zeile in ausgabe.fileHandleForReading.bytes.lines {
            letzte = Data(zeile.utf8)
            if let stand = Zwischenzeile(zeile) {
                geladenMerken(stand.geladen)        // sofort, damit das Modell auch nach einem Abbruch wieder aus dem Speicher geht
                zwischendurch(stand)
            }
        }
        return (letzte, await Werkzeug.ende(p))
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
        let (daten, _) = try await werkzeug(["--tandoor", aufgabe] + modellArgumente(), eingabe: JSONEncoder().encode(angaben),
                                            umgebung: ["TANDOOR_URL": zugang.adresse.absoluteString, "TANDOOR_TOKEN": zugang.token], zwischendurch: { zeile in
            if let schritt = zeile.fortschritt { fortschritt(schritt) }
        })
        guard let antwort = try? JSONDecoder().decode(TandoorAntwort<Inhalt>.self, from: daten), antwort.ergebnis != nil || antwort.error != nil else {
            throw WerkzeugFehler(errorDescription: "Die Abfrage wurde unerwartet beendet.")
        }
        geladenMerken(antwort.geladen)
        guard let ergebnis = antwort.ergebnis else { throw WerkzeugFehler(errorDescription: antwort.error ?? "Tandoor hat nicht geantwortet.") }
        return ergebnis
    }

    /// Was es in Tandoor unter dem Namen eines Rezepts schon gibt.
    func vorhandene(_ ergebnis: Ergebnis) -> [VorhandenesRezept] {
        guard ergebnis.mussGesendetWerden || ergebnis.uebersprungen, let stand = gefunden[ergebnis.id], stand.name == ergebnis.tandoorName else { return [] }
        return stand.rezepte
    }

    /// Sieht nach, sobald ein Rezept gelesen oder umbenannt ist. Klappt es nicht, fehlt nur der Hinweis, vor dem Senden kommt der nächste Versuch.
    func vorhandeneSuchen(_ ergebnisse: [Ergebnis]) async { try? await nachsehen(ergebnisse) }

    private func nachsehen(_ ergebnisse: [Ergebnis]) async throws {
        struct Frage: Encodable { var namen: [String] }
        let offen = ergebnisse.filter { $0.mussGesendetWerden && gefunden[$0.id]?.name != $0.tandoorName }
        guard !offen.isEmpty, Zugang.gemerkteAdresse != nil else { return }
        let antwort: [String: [VorhandenesRezept]] = try await tandoorFragen("vorhandene", Frage(namen: offen.map(\.tandoorName)))
        for ergebnis in offen { gefunden[ergebnis.id] = Nachgesehen(name: ergebnis.tandoorName, rezepte: antwort[ergebnis.tandoorName] ?? []) }
    }

    /// Für Links: Der Mac darf sich Zeit nehmen, darum das große Whisper-Modell.
    private var linkArgumente: [String] {
        let browser = VideoBrowser.gewaehlt
        return ["--whisper", Spracherkennung.modell, "--ablage", NachruestListe.ordner.path] + (browser == .keiner ? [] : ["--browser", browser.rawValue])
    }

    // MARK: Beenden

    /// Warum man vor dem Beenden nachfragen soll, nil, wenn nichts dagegen spricht.
    var grundGegenBeenden: String? {
        if sendet { return "Gerade werden Rezepte an Tandoor gesendet. Beendest du jetzt, kommen vielleicht nicht alle an." }
        if sammlung.schreibt || !nachruesten.setzt.isEmpty { return "Gerade wird etwas in Tandoor eingetragen. Beendest du jetzt, fehlt vielleicht ein Teil davon." }
        return nil
    }

    /// Beendet alles Laufende und nimmt das Modell aus dem Speicher. Dauert meist unter einer Sekunde, höchstens gut zehn. Für `.terminateLater` gedacht.
    func beenden() async {
        listeSichern()          // vorher, das abgebrochene Lesen soll nicht als Fehler gesichert werden
        beobachter = nil
        beendet = true
        bilder.beenden()
        await Werkzeug.alleBeenden()
        try? await Task.sleep(for: .milliseconds(50))       // die letzten Zeilen können noch ein geladenes Modell nennen
        await modellFreigeben(frist: 2)?.value
        aufraeumen()
    }

    /// Das Nötigste, falls die App ohne `beenden()` geschlossen wird.
    func aufraeumen() {
        beobachter = nil
        beendet = true
        Werkzeug.alleAbbrechen()
        speicher.aufraeumen()
        try? FileManager.default.removeItem(at: arbeitsordner)
    }

    // MARK: LM Studio

    var gewaehltesModell: SprachModell? { modelle.first { $0.schluessel == modell } }
    /// Was im Weg steht, nil, wenn gelesen werden kann.
    var modellFehlt: String? { fehlt(modell) }

    private func fehlt(_ schluessel: String) -> String? {
        // Zum Neulesen darf es auch ein anderes als das gewählte sein
        if modellStand == .ohneModell, modelle.contains(where: { $0.schluessel == schluessel && $0.geeignet }) { return nil }
        return switch modellStand {
        case .bereit: nil
        case .aus, .unbekannt: "LM Studio antwortet nicht unter \(lmStudioAdresse.absoluteString). Bitte dort den Server starten."
        case .zuAlt: "LM Studio ist zu alt. Die App braucht Version 0.4 oder neuer."
        case .ohneModell: "Bitte links unten ein Modell wählen."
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
        schlangeFortsetzen()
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
    @discardableResult
    private func modellFreigeben(frist: TimeInterval = 10) -> Task<Void, Never>? {
        guard !geladen.isEmpty else { return nil }
        let (weg, adresse) = (geladen, lmStudioAdresse)     // sofort merken, danach kann schon das nächste geladen werden
        geladen = []
        return Task { await LMStudio.entladen(weg, adresse, frist: frist) }
    }

    /// nil, wenn LM Studio nicht installiert ist.
    var lmStudioProgramm: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "ai.elementlabs.lmstudio") }

    func lmStudioStarten() {
        guard !lmStudioStartet, let app = lmStudioProgramm else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
        lmStudioStartet = true
        Task {
            defer { lmStudioStartet = false }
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
        sammlung.leeren()
        for i in auftraege.indices { auftraege[i].kochbuch?.id = nil }
        guard let adresse = Zugang.gemerkteAdresse, adresse != letzteAdresse else { return }
        letzteAdresse = adresse
        for i in auftraege.indices {
            for f in auftraege[i].fassungen.indices {
                for e in auftraege[i].fassungen[f].ergebnisse.indices { auftraege[i].fassungen[f].ergebnisse[e].versand = nil }
            }
        }
    }

    private func ersetzen(_ alt: Kochbuch, durch neu: Kochbuch) {
        if kochbuch == alt { kochbuch = neu }
        for i in auftraege.indices where auftraege[i].kochbuch == alt { auftraege[i].kochbuch = neu }
    }

    // MARK: Export

    /// Ändert ein Rezept, gleich in welchem Auftrag und in welcher Fassung es steht.
    func ergebnisAendern(_ id: UUID, _ aenderung: (inout Ergebnis) -> Void) {
        for i in auftraege.indices where auftraege[i].aendern(id, aenderung) { return }
    }

    /// Trägt die Zahl ein, die der Nutzer auf dem Ausschnitt erkennt. false: Es ist nicht eindeutig, wo sie hingehört.
    func beantworten(_ stelle: Stelle, mit wert: String, in ergebnis: UUID) -> Bool {
        var geklappt = false
        ergebnisAendern(ergebnis) { geklappt = $0.beantworten(stelle, mit: wert) }
        return geklappt
    }

    /// Sendet, was fertig gelesen und noch nicht in Tandoor ist. Gibt es etwas zu bedenken, steht es danach in `sendeFrage`.
    func senden(_ auswahl: SendeAuswahl = .alle) {
        guard !sendet else { return }
        guard let zugang = Zugang.laden() else {
            zugangOffen = true
            return
        }
        let plan = Sendeplan(auftraege, auswahl)
        guard !plan.leer else {
            meldung = "Hier ist nichts mehr zu senden. Hast du ein Rezept in Tandoor gelöscht, geht es mit Rechtsklick auf den Eintrag → „Noch einmal senden“."
            return
        }
        sendet = true
        Task {
            defer { sendet = false; sendeStand = nil }
            var fehler: String?
            do { try await nachsehen(plan.senden) } catch { fehler = error.localizedDescription }
            if let frage = SendeFrage(plan, gefunden: gefunden, suchtBild: { bilder.sucht($0) }, fehler: fehler) {
                sendeFrage = frage
            } else {
                await senden(plan.senden, betroffen: plan.betroffen, zugang)
            }
        }
    }

    /// Die Antwort auf `sendeFrage`. Bei „Abbrechen“ genügt es, `sendeFrage` auf nil zu setzen.
    func sendenBeantwortet(_ frage: SendeFrage, _ antwort: SendeAntwort) {
        sendeFrage = nil
        guard !sendet, let zugang = Zugang.laden() else { return }
        sendet = true
        Task {
            defer { sendet = false; sendeStand = nil }
            // Tandoor würde sie nur überspringen, also gar nicht erst schicken
            let gleich = frage.gleich.filter { $0.vorhanden != nil }
            versandMerken(Dictionary(uniqueKeysWithValues: gleich.map { ($0.id, Versand(id: $0.vorhanden ?? 0, name: $0.name, neu: false)) }), zugang)
            await senden(frage.senden(antwort), betroffen: frage.plan.betroffen, vorhanden: gleich.map(\.name), zugang)
        }
    }

    /// Je Kochbuch in kleinen Paketen, danach ins Kochbuch.
    private func senden(_ rezepte: [Ergebnis], betroffen: Set<UUID>, vorhanden: [String] = [], _ zugang: Zugang) async {
        let ids = Set(rezepte.map(\.id))
        // Zwischen Frage und Antwort kann sich die Liste geändert haben. Es gilt, was jetzt darin steht
        func offene(_ liste: [Auftrag]) -> [Ergebnis] { liste.flatMap(\.ergebnisse).filter { ids.contains($0.id) && $0.mussGesendetWerden } }
        for id in ids { bilder.abbrechen(id) }      // ein später gefundenes Bild käme nicht mehr in Tandoor an
        var buecher: [Kochbuch?] = []
        for auftrag in auftraege where auftrag.ergebnisse.contains(where: { betroffen.contains($0.id) }) && !buecher.contains(auftrag.kochbuch) { buecher.append(auftrag.kochbuch) }
        let alle = offene(auftraege), anzahlGesamt = alle.count
        sendeStand = (0, anzahlGesamt)
        let tandoor = Tandoor(zugang)
        var gesamt = Importergebnis(vorhanden: vorhanden), davor = 0, abbruch: Error?, fertig: [UUID: Ergebnis] = [:]
        do { fertig = try await angeglichen(alle) } catch { abbruch = error }
        for buch in buecher where abbruch == nil {
            let rezepte = offene(auftraege.filter { $0.kochbuch == buch }).compactMap { fertig[$0.id] }
            let teil = await Paketversand().senden(rezepte) { paket in
                try await tandoor.importieren(packen(paket), namen: paket.map(\.tandoorName))
            } angekommen: { versand, anzahl in
                versandMerken(versand, zugang)
                sendeStand = (davor + anzahl, anzahlGesamt)
            }
            davor += rezepte.count
            gesamt.dazu(teil.ergebnis)
            abbruch = teil.abbruch
            if let buch, let stand = await einsortieren(in: buch, nur: betroffen, tandoor) { gesamt.kochbuecher.append(stand) }
        }
        gefunden = gefunden.filter { !$0.value.rezepte.isEmpty }       // was eben hinausging, kann für die übrigen eine Dublette sein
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

    /// Die Rezepte, wie sie hinausgehen: Zutaten und Einheiten heißen so, wie Tandoor sie schon kennt. Beim Import vergleicht es nur den Namen
    /// und legte neben „Zwiebeln“ sonst eine zweite Zutat „Zwiebel“ an. In der Liste ändert sich nichts.
    private func angeglichen(_ ergebnisse: [Ergebnis]) async throws -> [UUID: Ergebnis] {
        struct Rezepte: Codable { var rezepte: [Rezept] }
        guard !ergebnisse.isEmpty else { return [:] }
        let antwort: Rezepte = try await tandoorFragen("angleichen", Rezepte(rezepte: ergebnisse.map(\.recipe)))
        guard let neue = ergebnisse.mit(antwort.rezepte) else { throw WerkzeugFehler(errorDescription: "Die Zutaten ließen sich nicht mit Tandoor abgleichen.") }
        return Dictionary(uniqueKeysWithValues: neue.map { ($0.id, $0) })
    }

    private func versandMerken(_ versand: [UUID: Versand], _ zugang: Zugang) {
        guard !versand.isEmpty else { return }
        for (id, neu) in versand { ergebnisAendern(id) { $0.versand = neu } }
        listeSichern()      // sofort, damit nach einem Absturz nichts doppelt gesendet wird
        guard originaleAufheben else { return }
        for auftrag in auftraege { archiv.aufheben(auftrag, nur: Set(versand.keys), tandoor: zugang.adresse) }
    }

    /// Legt die ausgewählten gesendeten Rezepte dieses Kochbuchs hinein, die dort noch fehlen. nil, wenn es nichts zu tun gibt.
    private func einsortieren(in buch: Kochbuch, nur betroffen: Set<UUID>, _ tandoor: Tandoor) async -> Einsortiert? {
        let fehlend = auftraege.filter { $0.kochbuch == buch }.flatMap(\.ergebnisse)
            .filter { betroffen.contains($0.id) && $0.mussEinsortiertWerden(in: buch) }
        guard !fehlend.isEmpty else { return nil }
        let stand = await tandoor.einsortieren(fehlend.compactMap(\.versand).map { .init(id: $0.id, name: $0.name) }, in: buch)
        ersetzen(buch, durch: stand.buch)
        for ergebnis in fehlend {
            ergebnisAendern(ergebnis.id) { if let name = $0.versand?.name, stand.drin.contains(name) { $0.versand?.buch = stand.buch } }
        }
        return stand
    }

    // MARK: Aufgehobene Originale

    /// Belegter Platz in Bytes.
    func archivGroesse() async -> Int { await Task.detached { [archiv] in archiv.groesse }.value }

    func archivLeeren() {
        do { try archiv.leeren() } catch { meldung = "Das Archiv lässt sich nicht leeren: \(error.localizedDescription)" }
    }

    /// Dateien oder Link, aus denen ein Rezept in Tandoor entstanden ist, falls aufgehoben.
    func originale(_ rezept: Int) -> [URL] {
        Zugang.gemerkteAdresse.flatMap { archiv.finden(rezept, tandoor: $0)?.originale } ?? []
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
        defer { try? FileManager.default.removeItem(at: entwurf) }
        let (_, ende) = try await werkzeug(["--packen", entwurf.path], eingabe: JSONEncoder().encode(rezepte))
        guard ende == 0 else { throw WerkzeugFehler(errorDescription: "Das Packen der Rezepte wurde unerwartet beendet.") }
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
