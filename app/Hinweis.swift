import SwiftUI

/// Ein kurzer Hinweis: Nur das Symbol ist farbig. Oranger oder grüner Text ist auf hellem Grund kaum zu lesen.
struct HinweisText: View {
    enum Art {
        case hinweis, fehler, erfolg

        var symbol: String {
            switch self {
            case .hinweis: "exclamationmark.triangle.fill"
            case .fehler: "xmark.octagon.fill"
            case .erfolg: "checkmark.circle.fill"
            }
        }
        var farbe: Color {
            switch self {
            case .hinweis: .orange
            case .fehler: .red
            case .erfolg: .green
            }
        }
        var name: String {
            switch self {
            case .hinweis: "Hinweis"
            case .fehler: "Fehler"
            case .erfolg: "Erledigt"
            }
        }
    }

    let text: String
    let art: Art
    let symbol: String

    init(_ text: String, art: Art = .hinweis, symbol: String? = nil) {
        self.text = text
        self.art = art
        self.symbol = symbol ?? art.symbol
    }

    var body: some View {
        Label {
            Text(text).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
        } icon: {
            Image(systemName: symbol).foregroundStyle(art.farbe)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(art.name): \(text)")
    }
}

/// Blatt mit einem Bild in voller Größe, damit man vor dem Übernehmen etwas erkennt.
struct GrossesBild: View {
    let bild: NSImage
    let titel: String
    var quelle: BildQuelle?
    @Environment(\.dismiss) private var schliessen

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(titel).font(.title2.bold()).lineLimit(2)
            Image(nsImage: bild).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Bild zu \(titel)")
            HStack(alignment: .bottom) {
                if let quelle { QuellenText(quelle: quelle, ausrichtung: .leading) }
                Spacer()
                Button("Fertig") { schliessen() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 820, minHeight: 400, idealHeight: 680)
    }
}
