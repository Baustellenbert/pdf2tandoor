import SwiftUI

/// Was die Engine beim Lesen nicht sicher wusste. Jeder Hinweis lässt sich abhaken.
struct PruefAbschnitt: View {
    @Binding var ergebnis: Ergebnis

    var body: some View {
        let offene = ergebnis.offeneHinweise, erledigte = ergebnis.hints.filter { !offene.contains($0) }
        if !offene.isEmpty {
            Section("Bitte prüfen") {
                ForEach(offene, id: \.self) { hinweis in
                    HinweisZeile(hinweis: hinweis, stellen: ergebnis.stellen(zu: hinweis), ergebnis: ergebnis.id) {
                        ergebnis.hinweisSetzen(hinweis, geprueft: true)
                    }
                }
            }
        }
        if !erledigte.isEmpty {
            Section {
                DisclosureGroup("Geprüft (\(erledigte.count))") {
                    ForEach(erledigte, id: \.self) { hinweis in
                        LabeledContent {
                            Button("Wieder öffnen") { ergebnis.hinweisSetzen(hinweis, geprueft: false) }.buttonStyle(.link)
                        } label: { Text(hinweis).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }
}

private struct HinweisZeile: View {
    let hinweis: String
    let stellen: [Stelle]
    let ergebnis: UUID
    let abhaken: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                HinweisText(hinweis)
                Spacer()
                Button("Geprüft", action: abhaken).help("Diesen Hinweis abhaken")
            }
            ForEach(stellen) { StellenFrage(stelle: $0, ergebnis: ergebnis) }
        }
    }
}

/// Zeigt eine unsichere Zahl auf der Vorlage und lässt die richtige wählen.
private struct StellenFrage: View {
    @EnvironmentObject var ablage: Ablage
    let stelle: Stelle
    let ergebnis: UUID
    @State private var unklar = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let bild = stelle.bild { Ausschnitt(daten: bild, zeile: stelle.zeile) } else { Text("„\(stelle.zeile)“").font(.callout) }
            HStack {
                Text("Was steht hier?")
                knopf(stelle.alt).help("So steht es jetzt im Rezept")
                knopf(stelle.neu).help("Ändert die Zahl im Rezept")
            }
            if unklar {
                HinweisText("Die App findet nicht eindeutig, wo diese Zahl im Rezept steht. Ändere sie bitte unten von Hand und hake den Hinweis dann ab.").font(.callout)
            }
        }
        .padding(.leading, 24)
    }

    private func knopf(_ wert: String) -> some View {
        Button(wert) { unklar = !ablage.beantworten(stelle, mit: wert, in: ergebnis) }
    }
}

/// Bildausschnitt der Vorlage. Eigene Ansicht, damit das Bild nicht bei jedem Tastendruck neu entsteht.
private struct Ausschnitt: View {
    let daten: String       // JPEG als Base64
    let zeile: String
    @State private var bild: NSImage?

    var body: some View {
        Group {
            if let bild {
                Image(nsImage: bild).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 6))
                    .frame(maxWidth: 420, maxHeight: 140, alignment: .leading)
                    .accessibilityLabel("Ausschnitt aus der Vorlage, gelesen als „\(zeile)“")
            } else {
                Text("„\(zeile)“").font(.callout)
            }
        }
        .task(id: daten) { bild = Data(base64Encoded: daten).flatMap { NSImage(data: $0) } }
    }
}

/// Was die Engine selbst berichtigt hat, nur zur Kenntnis.
struct BerichtigtAbschnitt: View {
    let texte: [String]

    var body: some View {
        if !texte.isEmpty {
            Section {
                DisclosureGroup("Automatisch berichtigt (\(texte.count))") {
                    ForEach(Array(texte.enumerated()), id: \.offset) { Text($0.element).foregroundStyle(.secondary).textSelection(.enabled) }
                }
            }
        }
    }
}
