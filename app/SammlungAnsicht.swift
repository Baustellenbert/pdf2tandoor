import SwiftUI

extension VorhandenesRezept {
    var bild: NSImage? { bild_daten.flatMap { Data(base64Encoded: $0) }.flatMap { NSImage(data: $0) } }
}

/// Ein Rezept aus Tandoor zum Vergleichen: Bild, Zutaten und Zubereitung.
struct VorhandenesAnsicht: View {
    let rezept: VorhandenesRezept

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                if let bild = rezept.bild {
                    Color.clear.frame(width: 120, height: 80).overlay { Image(nsImage: bild).resizable().scaledToFill() }.clipShape(RoundedRectangle(cornerRadius: 6))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(rezept.name).font(.headline)
                    Text(rezept.kurz).font(.caption).foregroundStyle(.secondary)
                    Link("In Tandoor öffnen", destination: rezept.adresse)
                }
            }
            Text(rezept.zutaten.joined(separator: "\n")).textSelection(.enabled)
            ForEach(Array(rezept.schritte.enumerated()), id: \.offset) { nummer, schritt in
                Text("\(nummer + 1). \(schritt)").textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Steht über einem gelesenen Rezept, wenn es in Tandoor schon so etwas gibt.
struct VorhandeneAbschnitt: View {
    let rezepte: [VorhandenesRezept]

    private var gleich: Bool { rezepte.contains(where: \.gleich) }

    var body: some View {
        Section(gleich ? "Gibt es schon in Tandoor" : "Ähnliches gibt es schon in Tandoor") {
            ForEach(rezepte) { rezept in
                DisclosureGroup {
                    VorhandenesAnsicht(rezept: rezept)
                } label: {
                    Label(rezept.name, systemImage: "doc.on.doc.fill").foregroundStyle(.orange)
                }
            }
            if gleich {
                Text("Gleiche Namen überspringt Tandoor. Willst du beide behalten, ändere hier den Namen.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Fenster „Rezepte in Tandoor prüfen“.
struct SammlungAnsicht: View {
    @EnvironmentObject var sammlung: Sammlung
    @EnvironmentObject var ablage: Ablage
    @Environment(\.dismiss) private var schliessen
    @State private var auswahl: Int?
    @State private var art = ""

    static let arten = ["doppelt": "Vielleicht doppelt", "bild": "Kein Bild", "tags": "Keine Schlagwörter", "zeit": "Keine Zeitangabe", "zutaten": "Zutaten fehlen",
                        "anleitung": "Keine Zubereitung", "zuordnung": "Zutaten nicht auf Schritte verteilt", "menge": "Mengen unklar", "zeichen": "Kaputte Zeichen",
                        "naehrwerte": "Nährwerte unvollständig"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Rezepte in Tandoor prüfen").font(.title2.bold())
                Spacer()
                if let laeuft = sammlung.laeuft {
                    ProgressView().controlSize(.small)
                    Text(laeuft).foregroundStyle(.secondary)
                }
                Button("Jetzt prüfen") { Task { await sammlung.pruefen() } }.disabled(sammlung.laeuft != nil)
                Button("Fertig") { schliessen() }.keyboardShortcut(.defaultAction)
            }
            if let pruefung = sammlung.pruefung {
                HSplitView {
                    liste(pruefung).frame(minWidth: 280, idealWidth: 320)
                    einzeln.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView("Noch nichts geprüft", systemImage: "checklist",
                                       description: Text("„Jetzt prüfen“ geht alle Rezepte in deinem Tandoor durch und zeigt, wo etwas fehlt oder unordentlich ist. Dabei wird nichts geändert."))
            }
        }
        .padding(20)
        .frame(minWidth: 820, idealWidth: 940, minHeight: 560, idealHeight: 680)
        .task(id: auswahl) { await sammlung.zeigen(auswahl) }
        .alert("Hinweis", isPresented: .init(get: { sammlung.meldung != nil }, set: { if !$0 { sammlung.meldung = nil } })) {
            Button("OK") {}
        } message: { Text(sammlung.meldung ?? "") }
    }

    private func liste(_ pruefung: Pruefung) -> some View {
        let zahlen = Dictionary(grouping: pruefung.rezepte.flatMap(\.funde), by: \.art).mapValues(\.count)
        return VStack(alignment: .leading) {
            Picker("Zeige", selection: $art) {
                Text("Alles (\(pruefung.rezepte.count) von \(pruefung.anzahl))").tag("")
                ForEach(zahlen.keys.sorted(), id: \.self) { Text("\(Self.arten[$0] ?? $0) (\(zahlen[$0] ?? 0))").tag($0) }
            }
            List(selection: $auswahl) {
                ForEach(pruefung.rezepte.filter { r in art.isEmpty || r.funde.contains { $0.art == art } }) { rezept in
                    VStack(alignment: .leading) {
                        Text(rezept.name).lineLimit(1)
                        Text(rezept.funde.filter { art.isEmpty || $0.art == art }.map(\.text).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }.tag(rezept.id)
                }
                schreibweisen("Zutaten mit mehreren Schreibweisen", pruefung.zutaten)
                schreibweisen("Einheiten mit mehreren Schreibweisen", pruefung.einheiten)
            }
            .disabled(sammlung.laeuft != nil)
        }
    }

    @ViewBuilder private func schreibweisen(_ titel: String, _ gruppen: [[String]]) -> some View {
        if !gruppen.isEmpty {
            Section(titel) {
                ForEach(gruppen, id: \.self) { Text($0.joined(separator: " / ")).selectionDisabled() }
            }
        }
    }

    @ViewBuilder private var einzeln: some View {
        if let rezept = sammlung.rezept {
            Form {
                Section { VorhandenesAnsicht(rezept: rezept) }
                if let funde = rezept.funde, !funde.isEmpty {
                    Section("Das fällt auf") { ForEach(funde, id: \.text) { Label($0.text, systemImage: "exclamationmark.triangle") } }
                }
                Section("Nährwerte je Portion") {
                    ForEach(rezept.werte ?? [], id: \.name) { LabeledContent($0.name, value: $0.text) }
                    ForEach(sammlung.hinweise, id: \.self) { Text($0).foregroundStyle(.orange) }
                    if sammlung.vorschlag == nil {
                        Button("Fehlendes ergänzen") { Task { await sammlung.vorschlagen() } }.disabled(sammlung.laeuft != nil || ablage.offen > 0)
                        Text("Die Werte kommen aus der Datenbank des US-Landwirtschaftsministeriums. Dorthin gehen nur die Namen der Zutaten auf Englisch. Vorhandene Werte ändert die App nicht.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let vorschlag = Binding($sammlung.vorschlag) { VorschlagAbschnitt(vorschlag: vorschlag) }
            }
            .formStyle(.grouped)
        } else {
            Text("Links ein Rezept auswählen").foregroundStyle(.secondary)
        }
    }
}

/// Zeigt, was sich ergänzen lässt. Eingetragen wird erst auf Knopfdruck.
struct VorschlagAbschnitt: View {
    @EnvironmentObject var sammlung: Sammlung
    @Binding var vorschlag: NaehrwertVorschlag

    var body: some View {
        if !vorschlag.zutaten.isEmpty {
            Section("Eintrag in der US-Datenbank") {
                ForEach($vorschlag.zutaten) { $zutat in
                    Picker(zutat.name, selection: $zutat.fdc_id) {
                        Text(zutat.auswahl.isEmpty ? "Nichts gefunden" : "Nicht eintragen").tag(Int?.none)
                        ForEach(zutat.auswahl, id: \.self) { Text($0.text).tag(Int?.some($0.fdc_id)) }
                    }
                }
            }
        }
        if !vorschlag.gewichte.isEmpty {
            Section("Geschätzte Gewichte, bitte prüfen") {
                ForEach($vorschlag.gewichte) { $gewicht in
                    TextField("1 \(gewicht.einheit ?? "Stück") \(gewicht.name) in Gramm", value: $gewicht.gramm, format: .number)
                }
                if vorschlag.gewichte.contains(where: { $0.einheit == nil }) {
                    Text("Wo keine Einheit steht, trägt die App „Stück“ ein, sonst kann Tandoor nicht rechnen.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        Section {
            if !vorschlag.neue_arten.isEmpty { Text("Legt in Tandoor diese Nährwertarten an oder verknüpft sie: \(vorschlag.neue_arten.joined(separator: ", ")).") }
            if !vorschlag.teilweise.isEmpty { Text("Schon teilweise eingetragen und deshalb unberührt: \(vorschlag.teilweise.joined(separator: ", ")).") }
            if vorschlag.leer {
                if vorschlag.teilweise.isEmpty { Text("Es fehlt nichts.") }
            } else {
                Text("Die Angaben gelten in Tandoor für alle Rezepte mit diesen Zutaten.").font(.caption).foregroundStyle(.secondary)
                Button("In Tandoor eintragen") { Task { await sammlung.eintragen() } }.buttonStyle(.borderedProminent).disabled(sammlung.laeuft != nil)
            }
        }
    }
}
