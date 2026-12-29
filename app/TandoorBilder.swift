import Foundation

/// Ein Rezept, wie die Liste in Tandoor es führt.
struct TandoorRezept: Codable, Equatable, Identifiable {
    var id: Int
    var name: String
}

extension Tandoor {
    private struct Eintrag: Decodable {
        var id: Int
        var name: String
        var image: String?
    }

    /// Alle Rezepte, die in Tandoor noch kein Bild haben. Liest nur.
    func rezepteOhneBild(fortschritt: (Int) -> Void = { _ in }) async throws -> [TandoorRezept] {
        struct Seite: Decodable { var next: String?; var results: [Eintrag] }
        var ohne: [TandoorRezept] = [], nummer = 1, weiter = true, gelesen = 0
        while weiter {
            let seite = try await lesen(Seite.self, "api/recipe/?page_size=100&page=\(nummer)")
            ohne += seite.results.filter { ($0.image ?? "").isEmpty }.map { TandoorRezept(id: $0.id, name: $0.name) }
            gelesen += seite.results.count
            fortschritt(gelesen)
            weiter = seite.next != nil
            nummer += 1
        }
        return ohne.entdoppelt()
    }

    /// Setzt ein Bild, aber nur, wenn das Rezept noch keines hat. Gibt false zurück, wenn es inzwischen eines gibt.
    ///
    /// Tandoor löscht das Bild, wenn die Anfrage keine Datei enthält. Deshalb geht hier nie etwas anderes hinaus
    /// als genau eine JPEG-Datei, und davor wird noch einmal nachgesehen.
    func bildSetzen(_ rezept: Int, jpeg: Data) async throws -> Bool {
        guard !jpeg.isEmpty else { throw TandoorFehler("Das Bild ist leer.") }
        let (lesen, daten) = try await anfrage("api/recipe/\(rezept)/")
        switch lesen {
        case 200:
            guard let rezeptDaten = try? JSONDecoder().decode(Eintrag.self, from: daten) else {
                throw TandoorFehler("Tandoor antwortet anders als erwartet. Getestet ist die App mit Tandoor 2.7.9.")
            }
            if !(rezeptDaten.image ?? "").isEmpty { return false }
        case 404:
            throw TandoorFehler("Das Rezept gibt es in Tandoor nicht mehr.")
        default:
            throw TandoorFehler("Tandoor lässt das Rezept nicht lesen (\(lesen)).")
        }
        var formular = Formular()
        formular.datei("image", name: "bild.jpg", typ: "image/jpeg", jpeg)
        let (status, antwort) = try await anfrage("api/recipe/\(rezept)/image/", formular: formular, methode: "PUT")
        guard status == 200 else {
            if status == 404 { throw TandoorFehler("Das Rezept gibt es in Tandoor nicht mehr.") }
            throw TandoorFehler("Tandoor nimmt das Bild nicht an (\(status)).")
        }
        // Tandoor antwortet 200 auch dann, wenn es das Bild verworfen hat
        struct Antwort: Decodable { var image: String? }
        guard let neu = try? JSONDecoder().decode(Antwort.self, from: antwort), !(neu.image ?? "").isEmpty else {
            throw TandoorFehler("Tandoor hat das Bild nicht gespeichert.")
        }
        return true
    }
}
