import SwiftUI

struct SchlagwortFeld: View {
    @EnvironmentObject var ablage: Ablage
    @Binding var rezept: Rezept
    let info: String
    @State private var eigenes = ""

    var body: some View {
        LabeledContent("Schlagwörter") {
            VStack(alignment: .trailing, spacing: 8) {
                Umbruch {
                    ForEach(rezept.keywords, id: \.name) { wort in
                        HStack(spacing: 4) {
                            Text(wort.name)
                            Button("\(wort.name) entfernen", systemImage: "xmark") { rezept.tagEntfernen(wort.name) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).imageScale(.small).help("Schlagwort entfernen")
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                    }
                }
                HStack {
                    if !ablage.tagAuswahl.isEmpty { auswahl }
                    TextField("Eigenes Schlagwort", text: $eigenes, prompt: Text("Eigenes Schlagwort"))
                        .labelsHidden().frame(width: 150)
                        .onSubmit {
                            rezept.tagHinzufuegen(eigenes)
                            eigenes = ""
                        }
                }
                if !info.isEmpty {
                    Text(info).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
        }
    }

    private var auswahl: some View {
        Menu("Schlagwort hinzufügen") {
            ForEach(ablage.tagAuswahl) { gruppe in
                Menu(gruppe.name) {
                    ForEach(gruppe.tags.filter { wort in !rezept.keywords.contains { $0.name == wort } }, id: \.self) { wort in
                        Button(wort) { rezept.tagHinzufuegen(wort) }
                    }
                }
            }
        }.fixedSize()
    }
}

/// Ordnet die Schlagwörter nebeneinander an und bricht in die nächste Zeile um, rechtsbündig wie die übrigen Felder.
struct Umbruch: Layout {
    var abstand: CGFloat = 6

    private func zeilen(_ subviews: Subviews, breite: CGFloat) -> [(inhalt: [(LayoutSubview, CGSize)], breite: CGFloat, hoehe: CGFloat)] {
        var ergebnis: [(inhalt: [(LayoutSubview, CGSize)], breite: CGFloat, hoehe: CGFloat)] = []
        for ansicht in subviews {
            let groesse = ansicht.sizeThatFits(.unspecified)
            if let letzte = ergebnis.last, letzte.breite + abstand + groesse.width <= breite {
                let i = ergebnis.count - 1
                ergebnis[i].inhalt.append((ansicht, groesse))
                ergebnis[i].breite += abstand + groesse.width
                ergebnis[i].hoehe = max(letzte.hoehe, groesse.height)
            } else {
                ergebnis.append(([(ansicht, groesse)], groesse.width, groesse.height))
            }
        }
        return ergebnis
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let alle = zeilen(subviews, breite: proposal.width ?? .infinity)
        return CGSize(width: alle.map(\.breite).max() ?? 0,
                      height: alle.map(\.hoehe).reduce(0, +) + abstand * CGFloat(max(0, alle.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for zeile in zeilen(subviews, breite: bounds.width) {
            var x = bounds.maxX - zeile.breite
            for (ansicht, groesse) in zeile.inhalt {
                ansicht.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(groesse))
                x += groesse.width + abstand
            }
            y += zeile.hoehe + abstand
        }
    }
}
