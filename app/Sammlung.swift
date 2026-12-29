import AppKit

/// Rezepte, die schon in Tandoor sind: prüfen und fehlende Nährwerte ergänzen.
@MainActor
final class Sammlung: ObservableObject {
    @Published var offen = false
    @Published private(set) var pruefung: Pruefung?
    @Published private(set) var rezept: VorhandenesRezept?
    @Published var vorschlag: NaehrwertVorschlag?
    @Published private(set) var hinweise: [String] = []
    @Published private(set) var laeuft: String?      // was gerade geschieht
    @Published var meldung: String?

    private struct Nummer: Encodable { var id: Int }
    private struct Nichts: Encodable {}
    private struct Eingetragen: Decodable { var hinweise: [String] }
    private unowned let ablage: Ablage

    init(ablage: Ablage) { self.ablage = ablage }

    func pruefen() async {
        await arbeiten("Rezepte werden gelesen") { pruefung = try await fragen("pruefung", Nichts()) }
    }

    func zeigen(_ nummer: Int?) async {
        guard let nummer, laeuft == nil, nummer != rezept?.id else { return }
        (rezept, vorschlag, hinweise) = (nil, nil, [])
        await arbeiten("Rezept wird geladen") { rezept = try await fragen("rezept", Nummer(id: nummer)) }
    }

    func vorschlagen() async {
        guard let nummer = rezept?.id else { return }
        hinweise = []
        await arbeiten("Fehlende Nährwerte werden gesucht") {
            await ablage.modellPruefen()
            if let fehlt = ablage.modellFehlt { throw WerkzeugFehler(errorDescription: fehlt) }
            vorschlag = try await fragen("vorschlag", Nummer(id: nummer))
        }
    }

    func eintragen() async {
        guard let nummer = rezept?.id, let auftrag = vorschlag?.auftrag(rezept: nummer) else { return }
        await arbeiten("Nährwerte werden eingetragen") {
            let antwort: Eingetragen = try await fragen("setzen", auftrag)
            (vorschlag, hinweise) = (nil, antwort.hinweise)
            rezept = try await fragen("rezept", Nummer(id: nummer))
        }
    }

    private func fragen<Antwort: Decodable>(_ aufgabe: String, _ daten: some Encodable) async throws -> Antwort {
        try await ablage.tandoorFragen(aufgabe, daten) { self.laeuft = $0 }
    }

    private func arbeiten(_ was: String, _ arbeit: () async throws -> Void) async {
        guard laeuft == nil else { return }
        laeuft = was
        defer { laeuft = nil }
        do { try await arbeit() } catch { meldung = error.localizedDescription }
    }
}
