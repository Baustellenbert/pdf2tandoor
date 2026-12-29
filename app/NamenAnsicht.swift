import SwiftUI

/// Bereich „Zutaten und Einheiten“: doppelte Einträge zusammenführen und fehlende Mehrzahlen eintragen.
struct NamenAnsicht: View {
    @EnvironmentObject var sammlung: Sammlung
    @State private var frage: Namen.Paar?

    var body: some View {
        inhalt
            .task { if sammlung.namen == nil { await sammlung.namenLaden() } }
            .alert("„\(frage?.weg.name ?? "")“ mit „\(frage?.ziel.name ?? "")“ zusammenführen?",
                   isPresented: .init(get: { frage != nil }, set: { if !$0 { frage = nil } }), presenting: frage) { paar in
                Button("Zusammenführen", role: .destructive) { Task { await sammlung.zusammenfuehren(paar) } }
                Button("Abbrechen", role: .cancel) {}
            } message: { paar in
                Text("Danach gibt es nur noch „\(paar.nameDanach)“, und alle Rezepte mit „\(paar.weg.name)“ oder „\(paar.ziel.name)“ nutzen diesen Eintrag. \(paar.hinweis.map { $0 + " " } ?? "")Das lässt sich nicht rückgängig machen.")
            }
    }

    @ViewBuilder private var inhalt: some View {
        if let namen = sammlung.namen, !namen.leer {
            VStack(alignment: .leading, spacing: 8) {
                leiste(namen)
                if let fehler = sammlung.namenFehler { HinweisText(fehler, art: .fehler).font(.callout) }
                List {
                    if let hinweise = namen.hinweise, !hinweise.isEmpty {
                        Section("Von Hand zu klären") { ForEach(hinweise, id: \.self) { HinweisText($0) } }
                    }
                    if !namen.zusammen.isEmpty { doppelte(namen.zusammen) }
                    if !namen.mehrzahl.isEmpty { mehrzahlen(namen.mehrzahl) }
                }
            }
        } else if sammlung.namen != nil {
            LeerAnsicht(laeuft: sammlung.laeuft, fehler: sammlung.namenFehler, titel: "Alles ordentlich", symbol: "checkmark.circle",
                        text: "Nichts ist doppelt, und überall steht die Mehrzahl.", knopf: "Noch einmal nachsehen", starten: laden)
        } else {
            LeerAnsicht(laeuft: sammlung.laeuft, fehler: sammlung.namenFehler, titel: "Noch nicht nachgesehen", symbol: "textformat",
                        text: "Die App sieht nach, welche Zutaten und Einheiten doppelt sind und wo die Mehrzahl fehlt. Dabei ändert sie nichts.",
                        knopf: "Jetzt nachsehen", starten: laden)
        }
    }

    private func laden() { Task { await sammlung.namenLaden() } }

    private func leiste(_ namen: Namen) -> some View {
        HStack {
            Text("Kennt Tandoor die Mehrzahl, steht im Rezept „2 Zwiebeln“ statt „2 Zwiebel“. Eingetragen wird nur, was du bestätigst.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Noch einmal nachsehen", systemImage: "arrow.clockwise", action: laden)
                .labelStyle(.iconOnly).help("Die Liste neu aus Tandoor lesen. Deine Änderungen an den Vorschlägen gehen dabei verloren.")
            if !namen.mehrzahl.isEmpty {
                let gewaehlte = namen.gewaehlte
                let alle = namen.mehrzahl.allSatisfy(\.gewaehlt)
                Button(alle ? "Keine anhaken" : "Alle anhaken") { anhaken(!alle) }
                Button("Angehakte eintragen (\(gewaehlte.count))") { Task { await sammlung.mehrzahlEintragen(gewaehlte) } }
                    .buttonStyle(.borderedProminent).disabled(gewaehlte.isEmpty)
            }
        }
        .disabled(sammlung.laeuft != nil)
    }

    private func anhaken(_ an: Bool) {
        guard var namen = sammlung.namen else { return }
        for i in namen.mehrzahl.indices { namen.mehrzahl[i].gewaehlt = an }
        sammlung.namen = namen
    }

    private func doppelte(_ paare: [Namen.Paar]) -> some View {
        Section("Doppelt (\(paare.count))") {
            ForEach(paare) { paar in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(paar.art.text).font(.caption).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                    PaarText(paar: paar)
                    Spacer()
                    Button("Zusammenführen …") { frage = paar }
                        .disabled(sammlung.laeuft != nil)
                        .accessibilityLabel("„\(paar.weg.name)“ mit „\(paar.ziel.name)“ zusammenführen")
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func mehrzahlen(_ eintraege: [Namen.Mehrzahl]) -> some View {
        Section("Mehrzahl fehlt (\(eintraege.count))") {
            ForEach(eintraege) { eintrag in
                MehrzahlZeile(eintrag: bindung(eintrag)) { neu in Task { await sammlung.mehrzahlEintragen([neu]) } }
                    .disabled(sammlung.laeuft != nil)
            }
        }
    }

    /// Über die id statt über die Stelle: Eingetragene Zeilen verschwinden, während andere Felder noch offen sind.
    private func bindung(_ eintrag: Namen.Mehrzahl) -> Binding<Namen.Mehrzahl> {
        Binding(get: { sammlung.namen?.mehrzahl.first { $0.id == eintrag.id } ?? eintrag }, set: { neu in
            guard let i = sammlung.namen?.mehrzahl.firstIndex(where: { $0.id == eintrag.id }) else { return }
            sammlung.namen?.mehrzahl[i] = neu
        })
    }
}

/// Was bleibt und was verschwindet.
private struct PaarText: View {
    let paar: Namen.Paar

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            zeile("Bleibt", paar.ziel.name, "checkmark.circle.fill", .green)
            zeile("Verschwindet", paar.weg.name, "minus.circle.fill", .red)
            if paar.nameDanach != paar.ziel.name { Text("Heißt danach: „\(paar.nameDanach)“").font(.caption).foregroundStyle(.secondary) }
            if let plural = paar.plural { Text("Mehrzahl danach: „\(plural)“").font(.caption).foregroundStyle(.secondary) }
            if let hinweis = paar.hinweis { Text(hinweis).font(.caption).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }

    private func zeile(_ was: String, _ name: String, _ symbol: String, _ farbe: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(farbe).accessibilityHidden(true)
            Text("\(was):").foregroundStyle(.secondary)
            Text(name).fontWeight(.semibold)
        }
    }
}

private struct MehrzahlZeile: View {
    @Binding var eintrag: Namen.Mehrzahl
    let eintragen: (Namen.Mehrzahl) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Toggle(eintrag.name, isOn: $eintrag.gewaehlt).labelsHidden()
            Text(eintrag.art.text).font(.caption).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
            Text(eintrag.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Mehrzahl", text: $eintrag.plural, prompt: Text("Mehrzahl")).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 220)
                .accessibilityLabel("Mehrzahl von \(eintrag.name)")
            Button("Eintragen") { eintragen(eintrag) }
                .disabled(eintrag.auftrag.plural.isEmpty)
                .accessibilityLabel("Mehrzahl von \(eintrag.name) eintragen")
        }
        .padding(.vertical, 2)
    }
}
