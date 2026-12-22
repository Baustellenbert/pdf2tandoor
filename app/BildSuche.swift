import Foundation
import SwiftUI

/// Antwort der Engine auf eine Bildsuche (eine JSON-Zeile je Rezept).
struct BildAntwort: Decodable {
    var id: String
    var bild: String?
    var quelle: BildQuelle?
    var grund: String
    var fehler: String
    var geladen: [String]?       // Modelle, die die Engine in LM Studio geladen hat
    var anmeldung: String?       // Openverse hat die Zugangsdaten abgelehnt (Text), sonst leer
}

/// Startet die Engine im Bildsuch-Modus und fragt sie rezeptweise. Ein Prozess für viele Rezepte,
/// damit sich die Engine merkt, welche Quelle gerade bremst.
@MainActor
final class BildLaeufer {
    struct Abbruch: Error {}

    private var prozess: Process?
    private var eingabe: FileHandle?
    private var zeilen: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator?

    func suchen(id: String, name: String, modell: [String]) async throws -> BildAntwort {
        if prozess == nil { try starten(modell) }
        guard let eingabe, var zeilen else { throw Abbruch() }
        let auftrag = try JSONSerialization.data(withJSONObject: ["id": id, "name": name]) + Data("\n".utf8)
        try eingabe.write(contentsOf: auftrag)
        let zeile = try await zeilen.next()
        let vonAussenBeendet = prozess == nil      // beenden() lief, während wir gewartet haben
        if !vonAussenBeendet { self.zeilen = zeilen }
        guard let zeile, !vonAussenBeendet, let antwort = try? JSONDecoder().decode(BildAntwort.self, from: Data(zeile.utf8)) else {
            beenden()
            throw vonAussenBeendet ? Abbruch() : WerkzeugFehler(errorDescription: "Die Bildsuche wurde unerwartet beendet.")
        }
        return antwort
    }

    private func starten(_ modell: [String]) throws {
        signal(SIGPIPE, SIG_IGN)       // ein beendeter Prozess soll beim Schreiben einen Fehler geben, nicht die App beenden
        let p = Process()
        p.executableURL = Bundle.main.resourceURL!.appendingPathComponent("werkzeug/rezept2tandoor")
        p.arguments = ["--bildsuche"] + modell
        if let konto = OpenverseKonto.laden() {
            p.environment = ProcessInfo.processInfo.environment.merging(konto.umgebung) { $1 }
        }
        let aus = Pipe(), hinein = Pipe()
        p.standardOutput = aus
        p.standardInput = hinein
        p.standardError = FileHandle.nullDevice
        try p.run()
        prozess = p
        eingabe = hinein.fileHandleForWriting
        zeilen = aus.fileHandleForReading.bytes.lines.makeAsyncIterator()
    }

    /// Bricht eine laufende Suche ab. Das Rezept bleibt dann offen.
    func beenden() {
        try? eingabe?.close()
        prozess?.terminate()
        prozess = nil
        eingabe = nil
        zeilen = nil
    }
}

/// Sucht im Hintergrund Bilder: für neu gelesene Rezepte automatisch, für die in Tandoor auf Wunsch.
/// Das Lesen neuer Rezepte hat Vorrang: Sobald eines ansteht, wird die Suche angehalten und danach fortgesetzt.
@MainActor
final class BildSucher: ObservableObject {
    enum Stand: Equatable {
        case wartet, sucht, nichts(String), fehler(String)
    }
    enum Ziel: Equatable {
        case neu(UUID)
        case tandoor(Int)
    }
    struct Aufgabe: Equatable {
        var ziel: Ziel
        var name: String
        var id: String {
            switch ziel {
            case .neu(let id): "n-\(id.uuidString)"
            case .tandoor(let id): "t-\(id)"
            }
        }
    }

    private static let schluessel = "bildsucheImNetz"
    private static let hinweisSchluessel = "bildsuchHinweisGezeigt"

    @Published var imNetz = UserDefaults.standard.object(forKey: BildSucher.schluessel) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(imNetz, forKey: Self.schluessel)
            if imNetz { weiter() } else { alleAbbrechen() }
        }
    }
    @Published var stand: [UUID: Stand] = [:]          // neu gelesene Rezepte
    @Published var hinweisOffen = false                // einmaliger Hinweis, was nach außen geht
    @Published var meldung: String?
    @Published var offen = false                       // Fenster "Bilder für Tandoor"
    @Published var kontoOffen = false                  // Fenster "Openverse-Konto"
    /// Rezepte aus Tandoor, die gerade gesucht werden dürfen (siehe NachruestListe).
    var tandoorAufgaben: () -> [Aufgabe] = { [] }
    var tandoorErgebnis: (Int, BildAntwort) -> Void = { _, _ in }

    private weak var ablage: Ablage?
    private var neue: [Aufgabe] = []
    private var aktuell: Aufgabe?
    private var vorrang = false
    private var schleife: Task<Void, Never>?
    private let laeufer = BildLaeufer()
    private var fehlerInFolge = 0
    private var anmeldungGemeldet = ""

    init(ablage: Ablage) { self.ablage = ablage }

    // MARK: Auftraggeber

    func sucht(_ ergebnis: UUID) -> Bool { stand[ergebnis] == .wartet || stand[ergebnis] == .sucht }
    var suchtFuerNeue: Bool { !neue.isEmpty || { if case .neu? = aktuell?.ziel { true } else { false } }() }

    /// Nach dem Lesen: Rezepte ohne Bild bekommen eine Suche.
    func neueRezepte(_ ergebnisse: [Ergebnis]) {
        // Ohne Bildverständnis ließe sich kein Treffer prüfen, das steht schon bei der Modellauswahl
        guard imNetz, ablage?.gewaehltesModell?.siehtBilder != false else { return }
        for ergebnis in ergebnisse where ergebnis.photo == nil { suchen(ergebnis) }
    }

    func suchen(_ ergebnis: Ergebnis) {
        guard !sucht(ergebnis.id) else { return }
        guard UserDefaults.standard.bool(forKey: Self.hinweisSchluessel) else {
            hinweisOffen = true
            wartendeNamen[ergebnis.id] = ergebnis.recipe.name
            return
        }
        stand[ergebnis.id] = .wartet
        neue.append(Aufgabe(ziel: .neu(ergebnis.id), name: ergebnis.recipe.name))
        tandoorUnterbrechen()
        weiter()
    }

    private var wartendeNamen: [UUID: String] = [:]
    /// Was nach dem ersten "Im Netz suchen" weitergehen soll (zum Beispiel "Suche starten" im Nachrüst-Fenster)
    var nachHinweis: (() -> Void)?

    /// Antwort auf den einmaligen Hinweis.
    func hinweisBeantwortet(erlaubt: Bool) {
        hinweisOffen = false
        UserDefaults.standard.set(true, forKey: Self.hinweisSchluessel)
        let danach = nachHinweis
        nachHinweis = nil
        defer { if erlaubt { danach?() } }
        let wartende = wartendeNamen
        wartendeNamen = [:]
        if !erlaubt {
            imNetz = false
            return
        }
        for (id, name) in wartende {
            stand[id] = .wartet
            neue.append(Aufgabe(ziel: .neu(id), name: name))
        }
        if !wartende.isEmpty { tandoorUnterbrechen() }
        weiter()
    }

    /// Neue Rezepte gehen vor: Eine laufende Suche für Tandoor-Rezepte wird abgebrochen und später neu begonnen.
    private func tandoorUnterbrechen() {
        if case .tandoor? = aktuell?.ziel { laeufer.beenden() }
    }

    func abbrechen(_ ergebnis: UUID) {
        neue.removeAll { $0.ziel == .neu(ergebnis) }
        wartendeNamen[ergebnis] = nil
        if aktuell?.ziel == .neu(ergebnis) { laeufer.beenden() }
        if stand[ergebnis] == .wartet || stand[ergebnis] == .sucht { stand[ergebnis] = nil }
    }

    func alleAbbrechen() {
        neue.removeAll()
        wartendeNamen = [:]
        laeufer.beenden()
        for (id, s) in stand where s == .wartet || s == .sucht { stand[id] = nil }
    }

    /// Für Rezepte aus Tandoor: etwas ist dazugekommen oder wurde angehalten.
    func tandoorGeaendert() {
        if !tandoorAufgaben().contains(where: { $0 == aktuell }), case .tandoor? = aktuell?.ziel { laeufer.beenden() }
        weiter()
    }

    /// Openverse-Konto neu eingetragen oder entfernt: Die Engine startet beim nächsten Rezept mit den neuen Daten.
    func kontoGeaendert() {
        anmeldungGemeldet = ""
        laeufer.beenden()
        weiter()
    }

    /// Anderes Modell oder andere Adresse: Die Engine startet damit neu.
    func modellGeaendert() {
        laeufer.beenden()
        weiter()
    }

    func beenden() {
        schleife?.cancel()
        laeufer.beenden()
    }

    /// Das Lesen neuer Rezepte hat Vorrang. Die laufende Suche wird abgebrochen und später neu begonnen.
    func vorrang(_ lesen: Bool) {
        guard lesen != vorrang else { return }
        vorrang = lesen
        if lesen { laeufer.beenden() } else { weiter() }
    }

    // MARK: Ablauf

    private func naechste() -> Aufgabe? {
        neue.first ?? tandoorAufgaben().first
    }

    private func weiter() {
        guard schleife == nil, !vorrang, imNetz, naechste() != nil else { return }
        schleife = Task { [weak self] in
            await self?.abarbeiten()
            self?.schleife = nil
            // Während des Beendens kann etwas Neues dazugekommen sein
            self?.weiter()
        }
    }

    private func abarbeiten() async {
        guard let ablage else { return }
        await ablage.modellPruefen()
        if ablage.modellStand == .bereit, ablage.gewaehltesModell?.siehtBilder == false {
            meldeFehler("Das gewählte Modell versteht keine Bilder und kann Treffer nicht prüfen. Wähle links unten eins mit Bildverständnis.")
            return
        }
        guard ablage.modellStand == .bereit else {
            meldeFehler("Die Bildsuche ist angehalten. \(ablage.modellFehlt ?? "")")
            return
        }
        while !Task.isCancelled, !vorrang, imNetz, let aufgabe = naechste() {
            aktuell = aufgabe
            if case .neu(let id) = aufgabe.ziel { stand[id] = .sucht }
            do {
                let antwort = try await laeufer.suchen(id: aufgabe.id, name: aufgabe.name, modell: ablage.modellArgumente)
                fehlerInFolge = 0
                ablage.geladenMerken(antwort.geladen)
                if let text = antwort.anmeldung, !text.isEmpty, text != anmeldungGemeldet {
                    anmeldungGemeldet = text
                    meldung = text + " Das Konto lässt sich im Menü „Ablage“ unter „Openverse-Konto …“ ändern."
                }
                if aktuell == aufgabe { anwenden(antwort, auf: aufgabe) }
            } catch is BildLaeufer.Abbruch {
                // Vorrang, abgebrochen oder angehalten: bleibt offen
                if case .neu(let id) = aufgabe.ziel, stand[id] == .sucht { stand[id] = neue.contains(aufgabe) ? .wartet : nil }
            } catch {
                fehlerInFolge += 1
                if case .neu(let id) = aufgabe.ziel { neue.removeAll { $0 == aufgabe }; stand[id] = .fehler(error.localizedDescription) }
                if fehlerInFolge >= 2 {
                    aktuell = nil
                    meldeFehler(error.localizedDescription)
                    return
                }
            }
            aktuell = nil
        }
        aktuell = nil
    }

    private func meldeFehler(_ text: String) {
        meldung = text
        for (id, s) in stand where s == .wartet || s == .sucht { stand[id] = .fehler(text) }
        neue.removeAll()
        tandoorGestoppt?()
    }
    var tandoorGestoppt: (() -> Void)?

    private func anwenden(_ antwort: BildAntwort, auf aufgabe: Aufgabe) {
        switch aufgabe.ziel {
        case .tandoor(let id):
            tandoorErgebnis(id, antwort)
        case .neu(let id):
            neue.removeAll { $0 == aufgabe }
            guard let ablage else { return }
            for a in ablage.auftraege.indices {
                guard let e = ablage.auftraege[a].ergebnisse.firstIndex(where: { $0.id == id }) else { continue }
                if let bild = antwort.bild.flatMap({ Data(base64Encoded: $0) }) {
                    // Hat inzwischen jemand selbst ein Bild gesetzt, bleibt das
                    if ablage.auftraege[a].ergebnisse[e].photo == nil {
                        ablage.auftraege[a].ergebnisse[e].bildSetzen(bild, quelle: antwort.quelle)
                    }
                    stand[id] = nil
                } else if !antwort.fehler.isEmpty {
                    stand[id] = .fehler(antwort.grund)
                    if antwort.fehler == "netz" { meldeFehler(antwort.grund) }
                } else {
                    stand[id] = .nichts(antwort.grund)
                }
                return
            }
            stand[id] = nil
        }
    }
}

/// Die beiden Hinweise der Bildsuche. Ein Fenster (Sheet) verdeckt die Hinweise des Hauptfensters,
/// darum hängen sie am Hauptfenster und am Fenster "Bilder für Tandoor".
struct BildHinweise: ViewModifier {
    @ObservedObject var sucher: BildSucher

    func body(content: Content) -> some View {
        content
            .alert("Bilder im Netz suchen?", isPresented: $sucher.hinweisOffen) {
                Button("Im Netz suchen") { sucher.hinweisBeantwortet(erlaubt: true) }
                Button("Nicht suchen", role: .cancel) { sucher.hinweisBeantwortet(erlaubt: false) }
            } message: {
                Text("Fehlt einem Rezept das Bild, sucht die App eins zum Gericht auf Wikimedia Commons und Openverse (frei lizenzierte Fotos). Dorthin geht nur der Name des Gerichts, nie der Rezepttext, deine Tandoor-Adresse oder dein Token. Ob ein Bild passt, prüft das Modell in LM Studio. Das lässt sich jederzeit im Menü „Ablage“ ausschalten.")
            }
            .alert("Bildsuche", isPresented: .init(get: { sucher.meldung != nil }, set: { if !$0 { sucher.meldung = nil } })) {
                Button("OK") {}
            } message: { Text(sucher.meldung ?? "") }
    }
}

extension View {
    func bildHinweise(_ sucher: BildSucher) -> some View { modifier(BildHinweise(sucher: sucher)) }
}
