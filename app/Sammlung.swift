import AppKit

/// Rezepte, die schon in Tandoor sind: prüfen, fehlende Nährwerte ergänzen und Zutaten und Einheiten aufräumen.
@MainActor
final class Sammlung: ObservableObject {
    @Published var offen = false
    @Published private(set) var pruefung: Pruefung?
    @Published private(set) var fehler: String?                         // warum das Prüfen nicht ging
    @Published var auswahl: Int? { didSet { if auswahl != oldValue { rezeptLaden() } } }
    @Published private(set) var rezept: VorhandenesRezept?
    @Published private(set) var rezeptFehler: String?
    @Published var vorschlaege: [Int: NaehrwertVorschlag] = [:]         // je Rezept, damit ein Wechsel nichts verwirft
    @Published private(set) var hinweise: [Int: [String]] = [:]
    @Published var namen: Namen?
    @Published private(set) var namenFehler: String?
    @Published private(set) var laeuft: String?      // was gerade geschieht
    @Published private(set) var schreibt = false     // dabei ändert sich etwas in Tandoor
    @Published var meldung: String?

    private struct Nummer: Encodable { var id: Int }
    private struct Nichts: Encodable {}
    private struct Eingetragen: Decodable { var hinweise: [String] }
    private struct Erledigt: Decodable { var ok: Bool }
    private unowned let ablage: Ablage
    private var stand = 0           // steigt mit jedem Leeren
    private var arbeitsstand = 0    // der Stand, für den die laufende Arbeit begonnen hat
    private var ladung = 0          // die zuletzt gewünschte Anzeige eines Rezepts

    init(ablage: Ablage) { self.ablage = ablage }

    /// Nach dem Wechsel auf ein anderes Tandoor gilt nichts mehr, was hier steht. Was noch läuft, verwirft sein Ergebnis.
    func leeren() {
        stand += 1
        auswahl = nil
        (pruefung, fehler, namen, namenFehler, meldung) = (nil, nil, nil, nil, nil)
        (vorschlaege, hinweise) = ([:], [:])
    }

    // MARK: Rezepte

    func pruefen() async {
        fehler = nil
        await arbeiten("Rezepte werden gelesen", fehlerIn: \.fehler) { pruefung = try await fragen("pruefung", Nichts()) }
    }

    /// Lädt das ausgewählte Rezept. Kommt eine neue Auswahl dazwischen, gilt nur die letzte.
    func rezeptLaden() {
        ladung += 1
        (rezept, rezeptFehler) = (nil, nil)
        guard let nummer = auswahl else { return }
        let diese = ladung
        Task {
            // Wer mit den Pfeiltasten durch die Liste geht, soll nicht für jede Zeile eine Abfrage starten
            try? await Task.sleep(for: .milliseconds(200))
            guard diese == ladung else { return }
            do {
                let neu: VorhandenesRezept = try await ablage.tandoorFragen("rezept", Nummer(id: nummer))
                if diese == ladung { anzeigen(neu) }
            } catch {
                if diese == ladung { rezeptFehler = error.localizedDescription }
            }
        }
    }

    private func anzeigen(_ neu: VorhandenesRezept) {
        pruefung?.auffrischen(neu)
        guard auswahl == neu.id else { return }
        ladung += 1         // eine ältere Abfrage soll den neuen Stand nicht überschreiben
        (rezept, rezeptFehler) = (neu, nil)
    }

    // MARK: Nährwerte

    func vorschlagen() async {
        guard let nummer = rezept?.id else { return }
        await arbeiten("Fehlende Nährwerte werden gesucht") {
            hinweise[nummer] = nil
            await ablage.modellPruefen()
            if let fehlt = ablage.modellFehlt { throw WerkzeugFehler(errorDescription: fehlt) }
            vorschlaege[nummer] = try await fragen("vorschlag", Nummer(id: nummer))
        }
    }

    func eintragen() async {
        guard let nummer = rezept?.id, let auftrag = vorschlaege[nummer]?.auftrag(rezept: nummer), !auftrag.leer else { return }
        await arbeiten("Nährwerte werden eingetragen", schreibend: true) {
            let antwort: Eingetragen = try await fragen("setzen", auftrag)
            (vorschlaege[nummer], hinweise[nummer]) = (nil, antwort.hinweise)
            anzeigen(try await fragen("rezept", Nummer(id: nummer)))
        }
    }

    // MARK: Zutaten und Einheiten

    func namenLaden() async {
        namenFehler = nil
        await arbeiten("Zutaten und Einheiten werden gelesen", fehlerIn: \.namenFehler) { namen = try await fragen("namen", Nichts()) }
    }

    /// Trägt eine Mehrzahl nach der anderen ein. Beim ersten Fehler ist Schluss, der Rest bleibt stehen.
    func mehrzahlEintragen(_ eintraege: [Namen.Mehrzahl]) async {
        await arbeiten("Mehrzahl wird eingetragen", schreibend: true) {
            for (n, eintrag) in eintraege.enumerated() {
                if eintraege.count > 1 { laeuft = "Mehrzahl \(n + 1) von \(eintraege.count) wird eingetragen" }
                try await setzen("mehrzahl_setzen", eintrag.auftrag, name: eintrag.name)
                namen?.mehrzahl.removeAll { $0.id == eintrag.id }
            }
        }
    }

    func zusammenfuehren(_ paar: Namen.Paar) async {
        await arbeiten("„\(paar.weg.name)“ wird mit „\(paar.ziel.name)“ zusammengeführt", schreibend: true) {
            try await setzen("zusammenfuehren", paar.auftrag, name: paar.weg.name)
            namen?.zusammengefuehrt(paar)
            pruefung?.entfernen(paar)
        }
    }

    private func setzen(_ aufgabe: String, _ auftrag: some Encodable, name: String) async throws {
        do {
            let _: Erledigt = try await fragen(aufgabe, auftrag)
        } catch let fehler where !(fehler is CancellationError) {
            throw WerkzeugFehler(errorDescription: "„\(name)“: \(fehler.localizedDescription)")
        }
    }

    // MARK: Ablauf

    private func fragen<Antwort: Decodable>(_ aufgabe: String, _ daten: some Encodable) async throws -> Antwort {
        guard arbeitsstand == stand else { throw CancellationError() }
        let antwort: Antwort = try await ablage.tandoorFragen(aufgabe, daten) { self.laeuft = $0 }
        guard arbeitsstand == stand else { throw CancellationError() }
        return antwort
    }

    /// Immer nur eine Arbeit gleichzeitig, das Modell und Tandoor sollen nicht mehreres auf einmal bekommen.
    private func arbeiten(_ was: String, schreibend: Bool = false, fehlerIn ziel: ReferenceWritableKeyPath<Sammlung, String?>? = nil,
                          _ arbeit: () async throws -> Void) async {
        guard laeuft == nil else { return }
        (laeuft, schreibt, arbeitsstand) = (was, schreibend, stand)
        defer { (laeuft, schreibt) = (nil, false) }
        do { try await arbeit() } catch {
            if arbeitsstand == stand { self[keyPath: ziel ?? \.meldung] = error.localizedDescription }
        }
    }
}
