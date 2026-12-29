import SwiftUI

/// Fenster „Einstellungen“ (⌘,).
struct EinstellungenAnsicht: View {
    @EnvironmentObject var ablage: Ablage
    @State private var belegt: Int?
    @State private var leerenFrage = false

    var body: some View {
        Form {
            Section {
                Toggle("Originale aufheben", isOn: $ablage.originaleAufheben)
                Text("Die App behält zu jedem gesendeten Rezept die Dateien oder den Link, aus denen es stammt. Alles bleibt auf diesem Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Belegter Platz") {
                    HStack {
                        if let belegt { Text(Int64(belegt).formatted(.byteCount(style: .file))) } else { ProgressView().controlSize(.small).accessibilityLabel("Wird berechnet") }
                        Button("Archiv leeren …") { leerenFrage = true }.disabled((belegt ?? 0) == 0)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 220)
        .task { await messen() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in Task { await messen() } }
        .confirmationDialog("Alle aufgehobenen Originale löschen?", isPresented: $leerenFrage) {
            Button("Archiv leeren", role: .destructive) {
                ablage.archivLeeren()
                Task { await messen() }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die Rezepte in Tandoor und die Einträge in der Liste bleiben. Das Löschen lässt sich nicht rückgängig machen.")
        }
    }

    private func messen() async { belegt = await ablage.archivGroesse() }
}
