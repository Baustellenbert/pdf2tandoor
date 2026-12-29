import SwiftUI

/// Die Zutaten eines Rezepts. Stehen welche in mehreren Schritten, gibt es je Schritt einen Abschnitt, sonst eine einzige Liste.
struct ZutatenTeil: View {
    @Binding var ergebnis: Ergebnis

    var body: some View {
        let offene = ergebnis.inTandoor ? [] : ergebnis.offeneHinweise.flatMap(ergebnis.stellen)
        let unsicher = Set(offene.compactMap(ergebnis.zutat))
        if ergebnis.recipe.zutatenGetrennt {
            ForEach(ergebnis.recipe.steps) { ZutatenAbschnitt(rezept: $ergebnis.recipe, schritt: $0, getrennt: true, unsicher: unsicher) }
            Section {
                Button("Alle Zutaten in den ersten Schritt legen", systemImage: "arrow.up.to.line") { ergebnis.recipe.zutatenZusammenlegen() }
                    .buttonStyle(.borderless)
            }
        } else if let erster = ergebnis.recipe.steps.first {
            ZutatenAbschnitt(rezept: $ergebnis.recipe, schritt: erster, getrennt: false, unsicher: unsicher)
        }
    }
}

private struct ZutatenAbschnitt: View {
    @Binding var rezept: Rezept
    let schritt: Schritt
    let getrennt: Bool
    let unsicher: Set<UUID>         // Zutaten mit einer unbeantworteten Frage zur Zahl

    private var nummer: Int { rezept.steps.firstIndex { $0.id == schritt.id } ?? 0 }

    var body: some View {
        Section {
            ForEach(schritt.ingredients) { zutat in
                HStack(alignment: .firstTextBaseline) {
                    ZutatZeile(zutat: $rezept.steps.element(schritt).ingredients.element(zutat), unsicher: unsicher.contains(zutat.id))
                    menue(zutat)
                    Button("Zutat entfernen", systemImage: "minus.circle") { rezept.zutatEntfernen(zutat.id) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("Zutat entfernen")
                }
            }
            Button("Zutat hinzufügen", systemImage: "plus") { rezept.zutatAnlegen(in: nummer) }.buttonStyle(.borderless)
        } header: {
            Text(getrennt && rezept.steps.indices.contains(nummer) ? "Zutaten · \(rezept.schrittTitel(nummer))" : "Zutaten")
        }
    }

    private func menue(_ zutat: Zutat) -> some View {
        Menu {
            Button("Nach oben", systemImage: "arrow.up") { rezept.zutatRuecken(zutat.id, um: -1) }.disabled(zutat.id == schritt.ingredients.first?.id)
            Button("Nach unten", systemImage: "arrow.down") { rezept.zutatRuecken(zutat.id, um: 1) }.disabled(zutat.id == schritt.ingredients.last?.id)
            if rezept.steps.count > 1 {
                Divider()
                Menu("In anderen Schritt") {
                    ForEach(rezept.steps.indices.filter { $0 != nummer }, id: \.self) { ziel in
                        Button(rezept.schrittTitel(ziel)) { rezept.zutatVerschieben(zutat.id, nach: ziel) }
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
        .accessibilityLabel("Zutat verschieben")
    }
}

private struct ZutatZeile: View {
    @Binding var zutat: Zutat
    let unsicher: Bool
    @State private var menge = ""
    @State private var unverstanden = false
    @FocusState private var tippt: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if zutat.is_header {
                    TextField("Überschrift", text: $zutat.note).font(.headline)
                } else {
                    mengenFeld
                    TextField("Einheit", text: $zutat.einheitText, prompt: Text("Einheit")).frame(width: 100)
                    TextField("Zutat", text: $zutat.nameText, prompt: Text("Zutat"))
                    TextField("Notiz", text: $zutat.note, prompt: Text("Notiz")).foregroundStyle(.secondary)
                }
            }
            .labelsHidden()
            .multilineTextAlignment(.leading)
            if unverstanden { HinweisText("Das verstehe ich nicht als Menge. Zum Beispiel 0,5 oder 1/2.", art: .fehler).font(.caption) }
        }
        .padding(unsicher ? 4 : 0)
        .background(unsicher ? Color.orange.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .help(unsicher ? "Diese Zahl ist unsicher, siehe „Bitte prüfen“" : "")
    }

    private var mengenFeld: some View {
        TextField("Menge", text: $menge, prompt: Text("Menge"))
            .frame(width: 60)
            .foregroundStyle(Menge.gueltig(menge) ? Color.primary : Color.red)
            .focused($tippt)
            .onAppear { menge = zutat.mengeText }
            .onChange(of: menge) { zutat.mengeText = menge }        // Ungültiges ändert dort nichts
            .onChange(of: zutat.mengeText) { if !zutat.entspricht(menge: menge) { menge = zutat.mengeText } }      // von außen geändert
            .onChange(of: tippt) { if !tippt { menge = zutat.mengeText } }
            .task(id: menge) {
                if !Menge.gueltig(menge) { try? await Task.sleep(for: .seconds(1)) }       // „1/“ ist auf dem Weg zu „1/2“
                if !Task.isCancelled { unverstanden = !Menge.gueltig(menge) }
            }
    }
}
