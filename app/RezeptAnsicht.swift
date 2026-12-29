import SwiftUI

struct RezeptFelder: View {
    @EnvironmentObject var ablage: Ablage
    @Binding var ergebnis: Ergebnis
    let original: [URL]
    let entfernen: () -> Void

    var body: some View {
        let vorhandene = ablage.vorhandene(ergebnis)
        if !vorhandene.isEmpty { VorhandeneAbschnitt(rezepte: vorhandene) }
        Section {
            TextField("Name", text: $ergebnis.recipe.name)
                .task(id: ergebnis.recipe.name) {
                    try? await Task.sleep(for: .seconds(1))     // erst zu Ende tippen lassen
                    if !Task.isCancelled { await ablage.vorhandeneSuchen([ergebnis]) }
                }
            LabeledContent("Portionen") {
                HStack {
                    TextField("Anzahl", value: $ergebnis.recipe.servings, format: .number).frame(width: 60)
                    TextField("Einheit", text: $ergebnis.recipe.servings_text, prompt: Text("z. B. Personen")).frame(width: 160)
                }.labelsHidden()
            }
            LabeledContent("Minuten") {
                HStack {
                    Text("Arbeit").foregroundStyle(.secondary)
                    TextField("Arbeitszeit", value: $ergebnis.recipe.working_time, format: .number).frame(width: 60)
                    Text("Warten").foregroundStyle(.secondary)
                    TextField("Wartezeit", value: $ergebnis.recipe.waiting_time, format: .number).frame(width: 60)
                }.labelsHidden()
            }
            TagFeld(rezept: $ergebnis.recipe, info: ergebnis.tag_info)
            BildFeld(ergebnis: $ergebnis)
        } header: {
            HStack {
                Text(ergebnis.recipe.name).font(.title2.bold())
                Spacer()
                Button("Original ansehen") { original.forEach { NSWorkspace.shared.open($0) } }
                Button("Entfernen", role: .destructive, action: entfernen)
            }
        }
        if !ergebnis.hints.isEmpty {
            Section("Bitte prüfen") {
                ForEach(ergebnis.hints, id: \.self) { hinweis in
                    Label { Text(hinweis) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
        }
        if !ergebnis.recipe.steps.isEmpty {
            // Stehen alle Zutaten im ersten Schritt, bleibt es bei einer einzigen Liste
            if ergebnis.recipe.zutatenGetrennt {
                ForEach(ergebnis.recipe.steps.indices, id: \.self) { schritt in
                    ZutatenAbschnitt(ergebnis: $ergebnis, schritt: schritt, getrennt: true)
                }
                Section {
                    Button("Alle Zutaten in den ersten Schritt legen", systemImage: "arrow.up.to.line") { ergebnis.recipe.zutatenZusammenlegen() }
                        .buttonStyle(.borderless)
                }
            } else {
                ZutatenAbschnitt(ergebnis: $ergebnis, schritt: 0, getrennt: false)
            }
        }
        Section("Zubereitung") {
            ForEach($ergebnis.recipe.steps) { $schritt in
                VStack(alignment: .leading) {
                    if !schritt.name.isEmpty { Text(schritt.name).font(.headline) }
                    TextField("Schritt", text: $schritt.instruction, axis: .vertical).labelsHidden()
                }
            }
        }
    }
}

struct TagFeld: View {
    @EnvironmentObject var ablage: Ablage
    @Binding var rezept: Rezept
    let info: String
    @State private var eigener = ""

    var body: some View {
        LabeledContent("Tags") {
            VStack(alignment: .trailing, spacing: 8) {
                Umbruch {
                    ForEach(rezept.keywords, id: \.name) { tag in
                        HStack(spacing: 4) {
                            Text(tag.name)
                            Button("\(tag.name) entfernen", systemImage: "xmark") { rezept.tagEntfernen(tag.name) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).imageScale(.small)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                    }
                }
                HStack {
                    if !ablage.tagAuswahl.isEmpty {
                        Menu("Tag hinzufügen") {
                            ForEach(ablage.tagAuswahl) { gruppe in
                                Menu(gruppe.name) {
                                    ForEach(gruppe.tags.filter { tag in !rezept.keywords.contains { $0.name == tag } }, id: \.self) { tag in
                                        Button(tag) { rezept.tagHinzufuegen(tag) }
                                    }
                                }
                            }
                        }.fixedSize()
                    }
                    TextField("Eigener Tag", text: $eigener, prompt: Text("Eigener Tag"))
                        .labelsHidden().frame(width: 130)
                        .onSubmit {
                            rezept.tagHinzufuegen(eigener)
                            eigener = ""
                        }
                }
                if !info.isEmpty {
                    Text(info).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
        }
    }
}

/// Ordnet die Tags nebeneinander an und bricht in die nächste Zeile um, rechtsbündig wie die übrigen Felder.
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

/// Die Zutaten eines Schritts. Stehen Zutaten in mehreren Schritten, gibt es je Schritt einen Abschnitt.
struct ZutatenAbschnitt: View {
    @Binding var ergebnis: Ergebnis
    let schritt: Int
    let getrennt: Bool

    var body: some View {
        if ergebnis.recipe.steps.indices.contains(schritt) {
            Section {
                ForEach($ergebnis.recipe.steps[schritt].ingredients) { $zutat in
                    let liste = ergebnis.recipe.steps[schritt].ingredients
                    let i = liste.firstIndex { $0.id == zutat.id } ?? 0
                    let id = zutat.id
                    ZutatZeile(zutat: $zutat, aktuell: schritt, schritte: schritte,
                               kannHoch: i > 0, kannRunter: i < liste.count - 1,
                               verschieben: { ergebnis.recipe.zutatVerschieben(id, nach: $0) },
                               ruecken: { ergebnis.recipe.zutatRuecken(id, um: $0) },
                               entfernen: { ergebnis.recipe.steps[schritt].ingredients.removeAll { $0.id == id } })
                }
                Button("Zutat hinzufügen", systemImage: "plus") { ergebnis.recipe.zutatAnlegen(in: schritt) }
                    .buttonStyle(.borderless)
            } header: {
                Text(getrennt ? "Zutaten · \(ergebnis.recipe.schrittTitel(schritt))" : "Zutaten")
            }
        }
    }

    private var schritte: [String] {
        (ergebnis.recipe.steps.indices).map { ergebnis.recipe.schrittTitel($0) }
    }
}

struct ZutatZeile: View {
    @Binding var zutat: Zutat
    let aktuell: Int
    let schritte: [String]
    let kannHoch: Bool
    let kannRunter: Bool
    let verschieben: (Int) -> Void
    let ruecken: (Int) -> Void
    let entfernen: () -> Void
    @State private var menge = ""

    var body: some View {
        HStack {
            if zutat.is_header {
                TextField("Überschrift", text: $zutat.note).font(.headline)
            } else {
                TextField("Menge", text: $menge, prompt: Text("Menge"))
                    .frame(width: 60)
                    .onAppear { menge = zutat.mengeText }
                    .onChange(of: menge) { zutat.mengeText = menge }
                TextField("Einheit", text: $zutat.einheitText, prompt: Text("Einheit")).frame(width: 100)
                TextField("Zutat", text: $zutat.nameText, prompt: Text("Zutat"))
                TextField("Notiz", text: $zutat.note, prompt: Text("Notiz")).foregroundStyle(.secondary)
            }
            Menu {
                Button("Nach oben", systemImage: "arrow.up") { ruecken(-1) }.disabled(!kannHoch)
                Button("Nach unten", systemImage: "arrow.down") { ruecken(1) }.disabled(!kannRunter)
                if schritte.count > 1 {
                    Divider()
                    Menu("In anderen Schritt") {
                        ForEach(schritte.indices.filter { $0 != aktuell }, id: \.self) { s in
                            Button(schritte[s]) { verschieben(s) }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Verschieben und sortieren")
            Button("Zutat entfernen", systemImage: "minus.circle", action: entfernen)
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .labelsHidden()
        .multilineTextAlignment(.leading)
    }
}
