import SwiftUI

extension VorhandenesRezept {
    var bild: NSImage? { bild_daten.flatMap { Data(base64Encoded: $0) }.flatMap { NSImage(data: $0) } }
}

/// Ein Rezept aus Tandoor zum Vergleichen: Bild, Zutaten und Zubereitung.
struct VorhandenesAnsicht: View {
    let rezept: VorhandenesRezept

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VorhandenesKopf(rezept: rezept)
            VorhandenesInhalt(rezept: rezept)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct VorhandenesKopf: View {
    let rezept: VorhandenesRezept

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let bild = rezept.bild {
                Color.clear.frame(width: 120, height: 80).overlay { Image(nsImage: bild).resizable().scaledToFill() }.clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Bild zu \(rezept.name)")
                    .accessibilityAddTraits(.isImage)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(rezept.name).font(.headline)
                Text(rezept.kurz).font(.caption).foregroundStyle(.secondary)
                Link("In Tandoor öffnen", destination: rezept.adresse)
            }
        }
    }
}

struct VorhandenesInhalt: View {
    let rezept: VorhandenesRezept

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                    HinweisText(rezept.name, symbol: "doc.on.doc.fill")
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
    private enum Bereich { case rezepte, namen }

    @EnvironmentObject var sammlung: Sammlung
    @Environment(\.dismiss) private var schliessen
    @State private var bereich = Bereich.rezepte

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                Text("Rezepte in Tandoor prüfen").font(.title2.bold())
                Spacer()
                Picker("Bereich", selection: $bereich) {
                    Text("Rezepte").tag(Bereich.rezepte)
                    Text("Zutaten und Einheiten").tag(Bereich.namen)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            switch bereich {
            case .rezepte: PruefungAnsicht { bereich = .namen }
            case .namen: NamenAnsicht()
            }
            HStack {
                if let laeuft = sammlung.laeuft {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text(laeuft).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Fertig") { schliessen() }.keyboardShortcut(.cancelAction).help("Fenster schließen. Was hier steht, bleibt bis zum Beenden der App erhalten.")
            }
        }
        .padding(20)
        .frame(minWidth: 820, idealWidth: 940, minHeight: 560, idealHeight: 680)
        .alert("Hinweis", isPresented: .init(get: { sammlung.meldung != nil }, set: { if !$0 { sammlung.meldung = nil } })) {
            Button("OK") {}
        } message: { Text(sammlung.meldung ?? "") }
    }
}

/// Füllt den Bereich, solange es nichts anzuzeigen gibt: Es läuft, es ging schief, oder es ist noch nichts geschehen.
struct LeerAnsicht: View {
    let laeuft: String?
    let fehler: String?
    let titel: String
    let symbol: String
    let text: String
    let knopf: String
    let starten: () -> Void

    var body: some View {
        if let laeuft {
            VStack(spacing: 12) {
                ProgressView()
                Text(laeuft).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let fehler {
            ContentUnavailableView {
                Label("Das hat nicht geklappt", systemImage: "exclamationmark.triangle")
            } description: { Text(fehler) } actions: { Button("Noch einmal versuchen", action: starten) }
        } else {
            ContentUnavailableView {
                Label(titel, systemImage: symbol)
            } description: { Text(text) } actions: { Button(knopf, action: starten) }
        }
    }
}

/// Alle Rezepte mit Lücken links, das ausgewählte rechts.
private struct PruefungAnsicht: View {
    @EnvironmentObject var sammlung: Sammlung
    @State private var art = ""
    let zuNamen: () -> Void

    var body: some View {
        if let pruefung = sammlung.pruefung, !pruefung.ordentlich {
            HSplitView {
                liste(pruefung).frame(minWidth: 280, idealWidth: 320)
                RezeptBefund().frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if let pruefung = sammlung.pruefung {
            LeerAnsicht(laeuft: sammlung.laeuft, fehler: sammlung.fehler, titel: pruefung.anzahl == 0 ? "Noch keine Rezepte in Tandoor" : "Alles ordentlich",
                        symbol: pruefung.anzahl == 0 ? "tray" : "checkmark.circle",
                        text: pruefung.anzahl == 0 ? "Sobald dort Rezepte sind, kannst du sie hier prüfen."
                            : pruefung.anzahl == 1 ? "Das Rezept ist vollständig." : "Alle \(pruefung.anzahl) Rezepte sind vollständig.",
                        knopf: "Noch einmal prüfen", starten: pruefen)
        } else {
            LeerAnsicht(laeuft: sammlung.laeuft, fehler: sammlung.fehler, titel: "Noch nichts geprüft", symbol: "checklist",
                        text: "Die App geht alle Rezepte in deinem Tandoor durch und zeigt, wo etwas fehlt oder unordentlich ist. Dabei ändert sie nichts.",
                        knopf: "Jetzt prüfen", starten: pruefen)
        }
    }

    private func pruefen() { Task { await sammlung.pruefen() } }

    private func liste(_ pruefung: Pruefung) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Picker("Zeige", selection: $art) {
                    Text("Alles (\(pruefung.rezepte.filter { !$0.funde.isEmpty }.count) von \(pruefung.anzahl))").tag("")
                    ForEach(pruefung.arten, id: \.art) { Text("\($0.name) (\($0.anzahl))").tag($0.art) }
                    // Ist die gewählte Lücke überall behoben, soll die Auswahl nicht leer dastehen
                    if !art.isEmpty, !pruefung.arten.contains(where: { $0.art == art }) { Text("Nichts mehr offen").tag(art) }
                }
                Button("Noch einmal prüfen", systemImage: "arrow.clockwise", action: pruefen)
                    .labelStyle(.iconOnly).disabled(sammlung.laeuft != nil).help("Alle Rezepte noch einmal prüfen")
            }
            if let fehler = sammlung.fehler { HinweisText(fehler, art: .fehler).font(.callout) }
            List(selection: $sammlung.auswahl) {
                ForEach(sichtbar(pruefung)) { rezept in
                    VStack(alignment: .leading) {
                        Text(rezept.name).lineLimit(1)
                        Text(untertitel(rezept)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }.tag(rezept.id)
                }
                schreibweisen("Zutaten mit mehreren Schreibweisen", pruefung.zutaten)
                schreibweisen("Einheiten mit mehreren Schreibweisen", pruefung.einheiten)
            }
        }
    }

    /// Das ausgewählte Rezept bleibt stehen, auch wenn seine Lücke gerade geschlossen wurde.
    private func sichtbar(_ pruefung: Pruefung) -> [Pruefung.Rezept] {
        pruefung.rezepte.filter { r in
            r.id == sammlung.auswahl || (art.isEmpty ? !r.funde.isEmpty : r.funde.contains { $0.art == art })
        }
    }

    private func untertitel(_ rezept: Pruefung.Rezept) -> String {
        if rezept.funde.isEmpty { return "Alles ordentlich" }
        let funde = rezept.funde.filter { art.isEmpty || $0.art == art }
        return funde.isEmpty ? "Erledigt" : funde.sorted { Fund.rang($0.art) < Fund.rang($1.art) }.map(\.text).joined(separator: " · ")
    }

    @ViewBuilder private func schreibweisen(_ titel: String, _ gruppen: [[String]]) -> some View {
        if !gruppen.isEmpty {
            Section {
                ForEach(gruppen, id: \.self) { Text($0.joined(separator: " / ")).selectionDisabled() }
                Button("Aufräumen …", action: zuNamen).buttonStyle(.link).selectionDisabled().help("Öffnet „Zutaten und Einheiten“. Dort lässt sich Doppeltes zusammenführen.")
            } header: { Text(titel) }
        }
    }
}

/// Was an einem Rezept auffällt, was sich ergänzen lässt, und darunter das Rezept selbst.
private struct RezeptBefund: View {
    @EnvironmentObject var sammlung: Sammlung
    @EnvironmentObject var ablage: Ablage

    var body: some View {
        if let rezept = sammlung.rezept {
            Form {
                Section { VorhandenesKopf(rezept: rezept) }
                Section("Das fällt auf") { befund(rezept) }
                naehrwerte(rezept)
                if let vorschlag = vorschlag(rezept.id) { VorschlagAbschnitt(vorschlag: vorschlag, verwerfen: { sammlung.vorschlaege[rezept.id] = nil }) }
                Section("Zutaten und Zubereitung") { VorhandenesInhalt(rezept: rezept) }
            }
            .formStyle(.grouped)
            .id(rezept.id)
        } else if let fehler = sammlung.rezeptFehler {
            ContentUnavailableView {
                Label("Das Rezept lässt sich nicht laden", systemImage: "exclamationmark.triangle")
            } description: { Text(fehler) } actions: { Button("Noch einmal versuchen") { sammlung.rezeptLaden() } }
        } else if sammlung.auswahl != nil {
            ProgressView("Rezept wird geladen")
        } else {
            Text("Links ein Rezept auswählen").foregroundStyle(.secondary)
        }
    }

    /// Ob ein Rezept doppelt ist, steht nur in der Liste, nicht am Rezept selbst.
    private func funde(_ rezept: VorhandenesRezept) -> [Fund] {
        let alle = sammlung.pruefung?.rezepte.first { $0.id == rezept.id }?.funde ?? rezept.funde ?? []
        return alle.sorted { Fund.rang($0.art) < Fund.rang($1.art) }
    }

    @ViewBuilder private func befund(_ rezept: VorhandenesRezept) -> some View {
        let funde = funde(rezept)
        ForEach(funde, id: \.text) { HinweisText($0.text) }
        if funde.isEmpty { HinweisText("Alles ordentlich", art: .erfolg) }
    }

    private func naehrwerte(_ rezept: VorhandenesRezept) -> some View {
        Section("Nährwerte je Portion") {
            ForEach(rezept.werte ?? [], id: \.name) { LabeledContent($0.name, value: $0.text) }
            ForEach(sammlung.hinweise[rezept.id] ?? [], id: \.self) { HinweisText($0) }
            // Hat der Vorschlag nichts ergeben, darf man es noch einmal versuchen
            if sammlung.vorschlaege[rezept.id]?.leer != false {
                Button("Fehlendes ergänzen") { Task { await sammlung.vorschlagen() } }
                    .disabled(sammlung.laeuft != nil || ablage.offen > 0)
                    .help(ablage.offen > 0 ? "Erst müssen die neuen Rezepte fertig gelesen sein" : "Sucht fehlende Nährwerte. Eingetragen wird erst, was du bestätigst.")
                VStack(alignment: .leading, spacing: 6) {
                    Text("Danach gelten alle Angaben je 100 g. Was schon je 100 g eingetragen ist, ändert die App nicht. Gilt etwas je Stück oder je Packung, auch ein Preis, zeigt sie dir die Umrechnung, und du entscheidest.")
                    Text("Die Werte kommen aus der Datenbank des US-Landwirtschaftsministeriums. Dorthin gehen nur die Namen der Zutaten auf Englisch. Ohne eigenen Schlüssel nimmt sie nur etwa 30 Anfragen in der Stunde an, das reicht für ein bis zwei Rezepte.")
                    Link("Kostenlosen Schlüssel holen", destination: URL(string: "https://fdc.nal.usda.gov/api-key-signup")!)
                        .help("Der Schlüssel gehört als FDC_API_KEY in die Umgebungsvariablen von Tandoor")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Wie Binding($optional), aber ohne Absturz, wenn der Vorschlag verschwindet, während ein Feld noch darauf zugreift.
    private func vorschlag(_ rezept: Int) -> Binding<NaehrwertVorschlag>? {
        guard let zuletzt = sammlung.vorschlaege[rezept] else { return nil }
        return Binding(get: { sammlung.vorschlaege[rezept] ?? zuletzt },
                       set: { if sammlung.vorschlaege[rezept] != nil { sammlung.vorschlaege[rezept] = $0 } })
    }
}

/// Zeigt, was sich ergänzen lässt. Eingetragen wird erst auf Knopfdruck.
struct VorschlagAbschnitt: View {
    @EnvironmentObject var sammlung: Sammlung
    @Binding var vorschlag: NaehrwertVorschlag
    let verwerfen: () -> Void

    var body: some View {
        if let grenze = vorschlag.grenze {
            Section { HinweisText(grenze).textSelection(.enabled) }
        }
        umrechnungen
        eintraege
        gewichte
        Section {
            if !vorschlag.neue_arten.isEmpty { Text("Legt in Tandoor diese Nährwertarten an oder verknüpft sie: \(vorschlag.neue_arten.gekuerzt()).") }
            if !vorschlag.teilweise.isEmpty { Text("Schon teilweise eingetragen und deshalb unberührt: \(vorschlag.teilweise.gekuerzt()).") }
            if vorschlag.leer {
                if vorschlag.teilweise.isEmpty, vorschlag.grenze == nil { HinweisText("Es fehlt nichts.", art: .erfolg) }
            } else {
                Text("Die Angaben gelten in Tandoor für alle Rezepte mit diesen Zutaten.").font(.caption).foregroundStyle(.secondary)
                abschluss
            }
        }
    }

    private var abschluss: some View {
        let leer = vorschlag.auftrag(rezept: 0).leer
        return HStack {
            Button("Verwerfen", action: verwerfen).help("Nichts davon eintragen")
            Spacer()
            Button("In Tandoor eintragen") { Task { await sammlung.eintragen() } }
                .buttonStyle(.borderedProminent)
                .help(leer ? "Noch ist nichts ausgewählt" : "Trägt nur ein, was hier ausgewählt oder bestätigt ist")
                .disabled(leer)
        }
        .disabled(sammlung.laeuft != nil)
    }

    @ViewBuilder private var umrechnungen: some View {
        if let liste = Binding($vorschlag.umrechnungen), !liste.wrappedValue.isEmpty {
            Section {
                ForEach(liste) { UmrechnungZeile(umrechnung: $0) }
            } header: { Text("Auf 100 g umrechnen") } footer: {
                Text("Bestätige jede Zutat einzeln. Ohne Haken bleibt sie ganz, wie sie ist, und bekommt auch keine neuen Nährwerte.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var eintraege: some View {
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
    }

    @ViewBuilder private var gewichte: some View {
        if !vorschlag.gewichte.isEmpty {
            Section("Geschätzte Gewichte, bitte prüfen") {
                ForEach($vorschlag.gewichte) { $gewicht in
                    GrammFeld(titel: "1 \(gewicht.einheit ?? "Stück") \(gewicht.name)", gramm: $gewicht.gramm)
                }
                if vorschlag.gewichte.contains(where: { $0.einheit == nil }) {
                    Text("Wo keine Einheit steht, trägt die App „Stück“ ein, sonst kann Tandoor nicht rechnen.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Eine Zutat mit Angaben je Stück oder Packung: jetzt und nachher nebeneinander, dazu das Gewicht und die Bestätigung.
private struct UmrechnungZeile: View {
    @Binding var umrechnung: Umrechnung

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(umrechnung.name).font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(umrechnung.werte, id: \.name) { zeile($0) }
            }
            if umrechnung.geschaetzt || umrechnung.gramm == nil {
                GrammFeld(titel: "1 \(umrechnung.einheit) wiegt etwa", gramm: $umrechnung.gramm)
            } else if let gewicht = umrechnung.gewichtText {
                Text(gewicht).foregroundStyle(.secondary)
            }
            if umrechnung.moeglich {
                Toggle("So umrechnen", isOn: $umrechnung.bestaetigt)
                    .accessibilityLabel("\(umrechnung.name) so umrechnen")
            } else {
                HinweisText("Ohne Gewicht bleibt „\(umrechnung.name)“ unverändert.")
            }
        }
    }

    private func zeile(_ wert: Umrechnung.Wert) -> some View {
        GridRow {
            Text(wert.name).foregroundStyle(.secondary).accessibilityLabel("\(wert.name), \(umrechnung.text(wert))")
            Text(umrechnung.vorherText(wert)).accessibilityHidden(true)
            Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(umrechnung.nachherText(wert) ?? "Gewicht fehlt").fontWeight(.semibold).accessibilityHidden(true)
        }
    }
}

/// Gewicht in Gramm. Gilt schon beim Tippen: Ein Zahlenfeld von SwiftUI übernähme den Wert erst mit der Eingabetaste.
private struct GrammFeld: View {
    let titel: String
    @Binding var gramm: Double?
    @State private var text = ""

    var body: some View {
        LabeledContent(titel) {
            HStack(spacing: 4) {
                TextField(titel, text: $text, prompt: Text("Gewicht")).labelsHidden().multilineTextAlignment(.trailing).frame(width: 80)
                    .accessibilityLabel("\(titel), in Gramm")
                Text("g").foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .onAppear { text = gramm.map { Zahl.text($0) } ?? "" }
        .onChange(of: text) {
            let neu = Zahl.lesen(text)
            if neu != gramm { gramm = neu }
        }
    }
}
