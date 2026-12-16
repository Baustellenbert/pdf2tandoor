import SwiftUI

/// Ein Tandoor-Kochbuch. Ohne id ist es nur ein Name: Gibt es das Buch in Tandoor nicht, entsteht es beim Senden.
struct Kochbuch: Codable, Equatable {
    var id: Int?
    var name: String

    init(id: Int? = nil, name: String) {
        self.id = id
        self.name = name
    }

    /// Aus einer Eingabe, so begrenzt, wie Tandoor den Namen annimmt.
    init?(eingabe: String) {
        let name = String(eingabe.split(whereSeparator: \.isWhitespace).joined(separator: " ").unicodeScalars.prefix(128))
        guard !name.isEmpty else { return nil }
        self.init(name: name)
    }

    func heisst(_ anderer: String) -> Bool { name.compare(anderer, options: .caseInsensitive) == .orderedSame }

    /// Das Importformat kennt keine Kochbücher, im ZIP steht der Name deshalb als Schlagwort (höchstens 64 Zeichen).
    var schlagwort: String {
        let text = "Kochbuch: \(name)"
        return text.unicodeScalars.count <= 64 ? text : String(text.unicodeScalars.prefix(63)) + "…"
    }

    // MARK: Auswahl merken

    private static let schluessel = "kochbuch"

    static var gemerkt: Kochbuch? {
        UserDefaults.standard.data(forKey: schluessel).flatMap { try? JSONDecoder().decode(Kochbuch.self, from: $0) }
    }

    static func merken(_ buch: Kochbuch?) {
        UserDefaults.standard.set(buch.flatMap { try? JSONEncoder().encode($0) }, forKey: schluessel)
    }
}

/// Steht immer über der Liste, damit ein altes Kochbuch nicht unbemerkt stehen bleibt.
struct KochbuchKnopf: View {
    @EnvironmentObject var ablage: Ablage

    var body: some View {
        Button { ablage.kochbuchOffen = true } label: {
            HStack {
                Image(systemName: ablage.kochbuch == nil ? "book.closed" : "book.closed.fill")
                    .foregroundStyle(ablage.kochbuch == nil ? Color.secondary : Color.accentColor)
                VStack(alignment: .leading) {
                    Text("Neue Rezepte kommen in").font(.caption).foregroundStyle(.secondary)
                    Text(ablage.kochbuch?.name ?? "Kein Kochbuch").fontWeight(.semibold).lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
            }
            .padding(8)
            .background(ablage.kochbuch == nil ? Color.secondary.opacity(0.1) : Color.accentColor.opacity(0.15),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .disabled(ablage.sendet)
        .help("Kochbuch wählen, in das neue Rezepte beim Senden kommen")
    }
}

/// Wählt das Kochbuch für alle folgenden Rezepte: ein vorhandenes, ein neues oder keins.
struct KochbuchAnsicht: View {
    private enum Wahl: Hashable { case keins, vorhanden(Int) }

    @EnvironmentObject var ablage: Ablage
    @Environment(\.dismiss) private var schliessen
    @State private var buecher: [Kochbuch] = []
    @State private var wahl: Wahl?
    @State private var neu = ""
    @State private var auchListe = false
    @State private var laedt = false
    @State private var verbunden = true
    @State private var verbinden = false
    @State private var fehler: String?

    private var eingegeben: Kochbuch? { Kochbuch(eingabe: neu) }
    private var vorhandenes: Kochbuch? { eingegeben.flatMap { buch in buecher.first { $0.heisst(buch.name) } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Kochbuch für neue Rezepte").font(.title2.bold())
            Text("Alles, was du ab jetzt hinzufügst, kommt beim Senden in Tandoor in dieses Kochbuch, bis du hier etwas anderes wählst.")
                .fixedSize(horizontal: false, vertical: true)
            ScrollViewReader { rolle in
                List(selection: $wahl) {
                    Text("Kein Kochbuch").tag(Wahl.keins)
                    if !buecher.isEmpty {
                        Section("In Tandoor") {
                            ForEach(buecher, id: \.id) { Label($0.name, systemImage: "book.closed").tag(Wahl.vorhanden($0.id!)) }
                        }
                    }
                }
                .listStyle(.bordered)
                .onChange(of: buecher) {
                    // Das bisherige Buch soll auch in einer langen Liste gleich zu sehen sein
                    if let buch = ablage.kochbuch.flatMap({ Kochbuch.finden($0, in: buecher) }) {
                        DispatchQueue.main.async { rolle.scrollTo(buch.id, anchor: .center) }
                    }
                }
            }
            .frame(height: 200)
            .overlay { if laedt { ProgressView() } }
            if !verbunden {
                HStack {
                    Text("Die Kochbücher aus Tandoor erscheinen hier, sobald die App verbunden ist.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Verbinden …") { verbinden = true }
                }.font(.callout)
            }
            if let fehler {
                Label("Die Kochbücher lassen sich gerade nicht laden. \(fehler)", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                TextField("Neues Kochbuch", text: $neu, prompt: Text("Oder neues Kochbuch: Name eingeben")).labelsHidden()
                if let vorhandenes {
                    Text("„\(vorhandenes.name)“ gibt es schon und wird verwendet.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !ablage.auftraege.isEmpty {
                Toggle(ablage.auftraege.count == 1 ? "Auch für den Eintrag, der schon in der Liste steht"
                       : "Auch für die \(ablage.auftraege.count) Einträge, die schon in der Liste stehen", isOn: $auchListe)
            }
            Text("Im ZIP gibt es keine Kochbücher. Dort bekommt jedes Rezept stattdessen ein Schlagwort wie „Kochbuch: Omas Backbuch“.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen") { schliessen() }.keyboardShortcut(.cancelAction)
                Button("Übernehmen") { uebernehmen() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(wahl == nil && eingegeben == nil)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onChange(of: neu) { if eingegeben != nil { wahl = nil } }
        .onChange(of: wahl) { if wahl != nil { neu = "" } }
        .sheet(isPresented: $verbinden, onDismiss: { Task { await laden() } }) { ZugangAnsicht() }
        .task {
            // Wer erst die Dateien hineinzieht und dann das Buch wählt, meint meist auch diese Dateien
            auchListe = ablage.auftraege.allSatisfy { $0.kochbuch == nil && !$0.gesendet }
            if let buch = ablage.kochbuch { neu = buch.name } else { wahl = .keins }
            await laden()
        }
    }

    private func laden() async {
        fehler = nil
        guard let zugang = Zugang.laden() else {
            verbunden = false
            return
        }
        verbunden = true
        laedt = true
        defer { laedt = false }
        do {
            buecher = try await Tandoor(zugang).kochbuecher()
        } catch {
            fehler = error.localizedDescription
            return
        }
        // Die bisherige Wahl in der Liste zeigen, außer es wurde schon etwas anderes eingegeben
        if let buch = ablage.kochbuch, neu == buch.name, let id = Kochbuch.finden(buch, in: buecher)?.id { wahl = .vorhanden(id) }
    }

    private func uebernehmen() {
        var buch = vorhandenes ?? eingegeben
        if case .vorhanden(let id) = wahl { buch = buecher.first { $0.id == id } }
        // Ohne geladene Liste die bekannte id behalten
        if let alt = ablage.kochbuch, buch?.id == nil, buch?.name == alt.name { buch = alt }
        ablage.kochbuchWaehlen(buch, auchListe: auchListe)
        schliessen()
    }
}

extension Kochbuch {
    /// Sucht erst nach der id, dann nach dem Namen. So findet die App auch ein inzwischen umbenanntes Buch.
    static func finden(_ buch: Kochbuch, in buecher: [Kochbuch]) -> Kochbuch? {
        if let id = buch.id, let treffer = buecher.first(where: { $0.id == id }) { return treffer }
        return buecher.first { $0.name == buch.name } ?? buecher.first { $0.heisst(buch.name) }
    }
}
