import SwiftUI
import UniformTypeIdentifiers

/// Fenster "Bilder für Tandoor": Rezepte ohne Bild suchen, Vorschläge prüfen, eigene Bilder hinzufügen.
struct NachruestAnsicht: View {
    @EnvironmentObject var liste: NachruestListe
    @EnvironmentObject var sucher: BildSucher
    @Environment(\.dismiss) private var schliessen
    @State private var filter = Filter.vorschlaege
    @State private var kontoOffen = false

    enum Filter: String, CaseIterable, Identifiable {
        case vorschlaege = "Vorschläge", offen = "Offen", keineBilder = "Ohne Treffer", abgelehnt = "Abgelehnt"
        var id: Self { self }
    }

    private var sichtbar: [NachruestEintrag] {
        liste.eintraege.filter {
            switch filter {
            case .vorschlaege: $0.stand == .vorschlag
            case .offen: $0.stand == .offen || $0.stand == .fehler
            case .keineBilder: $0.stand == .keinTreffer
            case .abgelehnt: $0.stand == .abgelehnt
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Bilder für Tandoor").font(.title2.bold())
                Spacer()
                Button("Fertig") { schliessen() }.keyboardShortcut(.defaultAction)
            }
            Text("Hier stehen die Rezepte aus deinem Tandoor, die noch kein Bild haben. Die App sucht im Hintergrund Bilder dazu. Gefundene Bilder setzt sie erst, wenn du sie übernimmst. Vorhandene Bilder und alles andere an den Rezepten bleiben unberührt.")
                .font(.callout).foregroundStyle(.secondary)
            Toggle(isOn: $sucher.imNetz) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bilder im Netz suchen")
                    Text("Dafür geht nur der Name des Gerichts an Wikimedia Commons und Openverse. Das Modell prüft die Bilder auf deinem Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Button("Openverse-Konto …", systemImage: "person.crop.circle") { kontoOffen = true }.buttonStyle(.link)
            steuerung
            if liste.eintraege.isEmpty {
                ContentUnavailableView(liste.laedt ? "Rezepte werden gelesen …" : "Noch nichts geladen",
                                       systemImage: "photo.on.rectangle",
                                       description: Text(liste.laedt ? "\(liste.gelesen ?? 0) gelesen" : "Mit „Rezepte ohne Bild laden“ liest die App die Liste aus Tandoor. Dabei ändert sie nichts."))
            } else {
                Picker("Anzeige", selection: $filter) {
                    ForEach(Filter.allCases) { f in Text("\(f.rawValue) (\(zahl(f)))").tag(f) }
                }.pickerStyle(.segmented).labelsHidden()
                List(sichtbar) { eintrag in NachruestZeile(eintrag: eintrag) }
                    .overlay { if sichtbar.isEmpty { Text(leer).foregroundStyle(.secondary) } }
            }
        }
        .padding(20)
        .frame(minWidth: 720, idealWidth: 780, minHeight: 560, idealHeight: 640)
        .task { await liste.laden() }
        .bildHinweise(sucher)
        .sheet(isPresented: $kontoOffen) { OpenverseAnsicht() }
        .alert("Hinweis", isPresented: .init(get: { liste.meldung != nil }, set: { if !$0 { liste.meldung = nil } })) {
            Button("OK") {}
        } message: { Text(liste.meldung ?? "") }
    }

    private func zahl(_ f: Filter) -> Int {
        switch f {
        case .vorschlaege: liste.anzahl(.vorschlag)
        case .offen: liste.anzahl(.offen) + liste.anzahl(.fehler)
        case .keineBilder: liste.anzahl(.keinTreffer)
        case .abgelehnt: liste.anzahl(.abgelehnt)
        }
    }

    private var leer: String {
        switch filter {
        case .vorschlaege: liste.laeuft ? "Noch keine Vorschläge, die Suche läuft." : "Keine Vorschläge."
        case .offen: "Alles gesucht."
        case .keineBilder: "Bisher gab es immer einen Treffer."
        case .abgelehnt: "Nichts abgelehnt."
        }
    }

    private var steuerung: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Rezepte ohne Bild laden", systemImage: "arrow.clockwise") { Task { await liste.laden() } }
                    .disabled(liste.laedt)
                if liste.laeuft {
                    Button("Suche anhalten", systemImage: "pause.fill") { liste.anhalten() }
                } else {
                    Button("Suche starten", systemImage: "play.fill") { liste.starten() }
                        .disabled(liste.offeneZahl == 0 || liste.laedt)
                }
                Spacer()
                Button(liste.anzahl(.vorschlag) == 1 ? "Den Vorschlag übernehmen" : "Alle \(liste.anzahl(.vorschlag)) Vorschläge übernehmen") { Task { await liste.alleUebernehmen() } }
                    .disabled(liste.anzahl(.vorschlag) == 0 || !liste.setzt.isEmpty)
            }
            if !liste.eintraege.isEmpty {
                ProgressView(value: Double(liste.gesucht), total: Double(max(1, liste.eintraege.count)))
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var status: String {
        var teile = [liste.eintraege.count == 1 ? "1 Rezept ohne Bild" : "\(liste.eintraege.count) Rezepte ohne Bild", "\(liste.gesucht) gesucht"]
        if liste.laeuft { teile.append(sucher.suchtFuerNeue ? "wartet, neue Rezepte haben Vorrang" : "läuft") }
        else if liste.offeneZahl > 0 { teile.append("angehalten, später geht es weiter") }
        if liste.erledigt > 0 { teile.append(liste.erledigt == 1 ? "1 Bild gesetzt" : "\(liste.erledigt) Bilder gesetzt") }
        return teile.joined(separator: " · ")
    }
}

struct NachruestZeile: View {
    @EnvironmentObject var liste: NachruestListe
    let eintrag: NachruestEintrag
    @State private var waehlen = false
    @State private var darueber = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            vorschau.frame(width: 120, height: 80).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                Text(eintrag.name).font(.headline).lineLimit(2)
                if let quelle = eintrag.quelle, eintrag.stand == .vorschlag {
                    QuellenText(quelle: quelle).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                } else {
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                if eintrag.stand == .vorschlag {
                    Button("Übernehmen") { Task { await liste.uebernehmen(eintrag.id) } }
                        .buttonStyle(.borderedProminent).disabled(liste.setzt.contains(eintrag.id))
                    Button("Ablehnen") { liste.ablehnen(eintrag.id) }
                }
                Menu("Eigenes Bild") {
                    Button("Datei wählen …") { waehlen = true }
                    Button("Aus der Zwischenablage einfügen") {
                        let daten = Bild.ausZwischenablage()
                        Task { await liste.eigenesBild(eintrag.id, jpeg: daten) }
                    }
                }.fixedSize()
                if eintrag.stand == .keinTreffer || eintrag.stand == .abgelehnt || eintrag.stand == .fehler {
                    Button("Noch einmal suchen") { liste.nochmalSuchen(eintrag.id) }.buttonStyle(.link)
                }
            }
            if liste.setzt.contains(eintrag.id) { ProgressView().controlSize(.small) }
        }
        .padding(.vertical, 4)
        .overlay { if darueber { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3) } }
        .onDrop(of: [.fileURL, .image], isTargeted: $darueber) { anbieter in
            Task { await liste.eigenesBild(eintrag.id, jpeg: await Bild.jpeg(aus: anbieter)) }
            return true
        }
        .fileImporter(isPresented: $waehlen, allowedContentTypes: [.image]) {
            if case .success(let url) = $0 {
                let zugriff = url.startAccessingSecurityScopedResource()
                defer { if zugriff { url.stopAccessingSecurityScopedResource() } }
                let daten = Bild.jpeg(aus: url)
                Task { await liste.eigenesBild(eintrag.id, jpeg: daten) }
            }
        }
    }

    @ViewBuilder private var vorschau: some View {
        if eintrag.stand == .vorschlag, let bild = liste.vorschauBild(eintrag.id) {
            Color.clear.overlay { Image(nsImage: bild).resizable().scaledToFill() }.overlay(alignment: .topLeading) {
                Image(systemName: "globe").font(.caption2).padding(4).background(.regularMaterial, in: Circle()).padding(4)
            }
        } else {
            Rectangle().fill(.quaternary).overlay {
                Image(systemName: darueber ? "arrow.down.circle" : "photo").foregroundStyle(.secondary)
            }
        }
    }

    private var text: String {
        switch eintrag.stand {
        case .offen: "Noch nicht gesucht"
        case .vorschlag: ""
        case .keinTreffer: "\(eintrag.grund.isEmpty ? "Nichts gefunden" : eintrag.grund). Ein eigenes Bild geht per Menü oder Hineinziehen."
        case .abgelehnt: "Abgelehnt"
        case .fehler: "Die Suche ging schief: \(eintrag.grund)"
        }
    }
}
