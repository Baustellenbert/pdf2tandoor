// Prüft das Verschieben, Anlegen, Sortieren und Entfernen von Zutaten gegen dieselben Modelle wie die App.
// Ausführen (aus dem Ordner app):
//   xcrun swiftc -parse-as-library -swift-version 5 -o "$TMPDIR/zutaten-test" Modelle.swift tests/zutaten/main.swift
//   "$TMPDIR/zutaten-test"
import Foundation

var fehler = 0
var pruefungen = 0

func pruefe(_ bedingung: Bool, _ beschreibung: String, line: Int = #line) {
    pruefungen += 1
    if !bedingung {
        fehler += 1
        print("FEHLER (Zeile \(line)): \(beschreibung)")
    }
}

func zutat(_ name: String, header: Bool = false) -> Zutat {
    Zutat(food: Benannt(name: name), unit: nil, amount: 1, note: "", order: 0, is_header: header, no_amount: false)
}

func schritt(_ name: String, _ zutaten: [Zutat] = [], anweisung: String = "Anweisung") -> Schritt {
    Schritt(name: name, instruction: anweisung, ingredients: zutaten, time: 0, order: 0,
            show_as_header: !name.isEmpty, show_ingredients_table: true)
}

func rezept(_ schritte: [Schritt]) -> Rezept {
    Rezept(name: "Testrezept", description: "", keywords: [], steps: schritte, working_time: 0, waiting_time: 0,
            internal: false, servings: 2, servings_text: "")
}

func namen(_ r: Rezept, _ s: Int) -> [String] { r.steps[s].ingredients.map(\.nameText) }

// 1. Getrennte Ansicht erst, wenn eine Zutat nicht im ersten Schritt steht
var einfach = rezept([schritt("", [zutat("Mehl"), zutat("Eier")]), schritt("Soße")])
pruefe(!einfach.zutatenGetrennt, "Alle Zutaten im ersten Schritt: keine getrennte Ansicht")
var leerVorn = rezept([schritt("", []), schritt("", [zutat("Milch")])])
pruefe(leerVorn.zutatenGetrennt, "Zutat nur im zweiten Schritt: getrennte Ansicht")

// 2. Verschieben: Zutat wandert ans Ende des Ziels, Reihenfolge stimmt, nichts geht verloren
var r = rezept([
    schritt("Teig", [zutat("Mehl"), zutat("Eier"), zutat("Zucker")]),
    schritt("Guss", [zutat("Milch")]),
    schritt("Glasur"),
])
let eier = r.steps[0].ingredients[1].id
r.zutatVerschieben(eier, nach: 2)
pruefe(namen(r, 0) == ["Mehl", "Zucker"], "Verschieben: Quelle ohne Eier, war \(namen(r, 0))")
pruefe(namen(r, 2) == ["Eier"], "Verschieben: Eier stehen in Schritt 3, war \(namen(r, 2))")
pruefe(r.steps[2].ingredients.first?.id == eier, "Verschieben: gleiche Zutat-Kennung")
pruefe(r.steps[0].ingredients.map(\.order) == [0, 1], "Verschieben: Quelle neu nummeriert \(r.steps[0].ingredients.map(\.order))")
pruefe(r.steps[2].ingredients.map(\.order) == [0], "Verschieben: Ziel nummeriert")
pruefe(r.steps.map(\.order) == [0, 1, 2], "Schritte nummeriert")
pruefe(r.steps.reduce(0) { $0 + $1.ingredients.count } == 4, "Verschieben: Anzahl bleibt gleich")

// Ans Ende eines bestehenden Schritts
r.zutatVerschieben(eier, nach: 1)
pruefe(namen(r, 1) == ["Milch", "Eier"], "Verschieben ans Ende: \(namen(r, 1))")
pruefe(namen(r, 2).isEmpty, "Verschieben: leerer Schritt bleibt leer")

// Kein Effekt: gleicher Schritt, unbekannte Zutat, ungültiges Ziel
let vorher = r
r.zutatVerschieben(eier, nach: 1)
pruefe(r == vorher, "Gleicher Schritt: keine Änderung")
r.zutatVerschieben(UUID(), nach: 0)
pruefe(r == vorher, "Unbekannte Zutat: keine Änderung")
r.zutatVerschieben(eier, nach: 9)
pruefe(r == vorher, "Ungültiges Ziel: keine Änderung")

// 3. Sortieren innerhalb eines Schritts
var s = rezept([schritt("", [zutat("A"), zutat("B"), zutat("C")])])
let b = s.steps[0].ingredients[1].id
s.zutatRuecken(b, um: -1)
pruefe(namen(s, 0) == ["B", "A", "C"], "Nach oben: \(namen(s, 0))")
pruefe(s.steps[0].ingredients.map(\.order) == [0, 1, 2], "Nach oben: Nummern")
s.zutatRuecken(b, um: 1)
s.zutatRuecken(b, um: 1)
pruefe(namen(s, 0) == ["A", "C", "B"], "Nach unten zweimal: \(namen(s, 0))")
let vorOben = s
s.zutatRuecken(b, um: 1)
pruefe(s == vorOben, "Ganz unten: keine Änderung")
s.zutatRuecken(s.steps[0].ingredients[0].id, um: -1)
pruefe(s == vorOben, "Ganz oben: keine Änderung")

// 4. Anlegen in jedem Schritt
var a = rezept([schritt("", [zutat("Mehl")]), schritt("Soße")])
a.zutatAnlegen(in: 1)
pruefe(a.steps[1].ingredients.count == 1, "Anlegen im leeren Schritt")
let neu = a.steps[1].ingredients[0]
pruefe(neu.nameText.isEmpty && neu.no_amount && !neu.is_header, "Neue Zutat ist leer mit Menge leer")
pruefe(neu.order == 0, "Neue Zutat Nummer 0")
a.zutatAnlegen(in: 0)
pruefe(a.steps[0].ingredients.map(\.order) == [0, 1], "Anlegen am Ende: Nummern")
a.zutatAnlegen(in: 5)
pruefe(a.steps[0].ingredients.count == 2 && a.steps[1].ingredients.count == 1, "Anlegen in fehlendem Schritt: keine Änderung")
pruefe(a.zutatenGetrennt, "Nach Anlegen im zweiten Schritt: getrennte Ansicht")

// 5. Schritt entfernen: Zutaten bleiben erhalten
var e = rezept([
    schritt("Teig", [zutat("Mehl")]),
    schritt("Vorschlag: vegetarisch möglich", [zutat("Tofu")]),
    schritt("Ende", [zutat("Salz")]),
])
pruefe(e.schrittEntfernen(1), "Mittleren Schritt entfernen gelingt")
pruefe(e.steps.map(\.name) == ["Teig", "Ende"], "Schritt weg: \(e.steps.map(\.name))")
pruefe(namen(e, 0) == ["Mehl", "Tofu"], "Zutaten gehen an den davorliegenden Schritt: \(namen(e, 0))")
pruefe(e.steps.map(\.order) == [0, 1], "Schritte nach Entfernen nummeriert")

var f = rezept([schritt("Erster", [zutat("Eier")]), schritt("Zweiter", [zutat("Mehl")])])
pruefe(f.schrittEntfernen(0), "Ersten Schritt entfernen gelingt")
pruefe(namen(f, 0) == ["Eier", "Mehl"], "Erster Schritt weg: Zutaten vorne angehängt, war \(namen(f, 0))")

var g = rezept([schritt("Einzig", [zutat("Salz")])])
pruefe(!g.schrittEntfernen(0), "Einzigen Schritt entfernen wird verweigert")
pruefe(namen(g, 0) == ["Salz"], "Einziger Schritt bleibt mit Zutat")
pruefe(!g.schrittEntfernen(3), "Fehlender Schritt: nichts")

// 6. Vorschlag-Schritt: Tag weg, Zutaten bleiben
var t = rezept([
    schritt("", [zutat("Speck")]),
    schritt("Vorschlag: vegetarisch möglich", [], anweisung: "Räuchertofu"),
])
t.keywords = [Benannt(name: Rezept.vorschlag)]
t.tagEntfernen(Rezept.vorschlag)
pruefe(t.steps.count == 1 && t.keywords.isEmpty, "Leerer Vorschlag-Schritt verschwindet mit dem Tag")

var u = rezept([
    schritt("", [zutat("Speck")]),
    schritt("Vorschlag: vegetarisch möglich", [zutat("Räuchertofu")]),
])
u.keywords = [Benannt(name: Rezept.vorschlag)]
u.tagEntfernen(Rezept.vorschlag)
pruefe(u.steps.count == 1, "Vorschlag mit Zutat: Schritt verschwindet")
pruefe(namen(u, 0) == ["Speck", "Räuchertofu"], "Vorschlag mit Zutat: Zutat bleibt, war \(namen(u, 0))")

var w = rezept([schritt("Eins", [zutat("X")]), schritt("Vorschlag: vegetarisch möglich")])
w.tagEntfernen("anderer Tag")
pruefe(w.steps.count == 2, "Anderer Tag: Schritte bleiben")

// 7. Export: leere Zutaten raus, Überschriften bleiben, Nummern stimmen, Zutaten bleiben am Schritt
var ex = rezept([
    schritt("Teig", [zutat("Mehl"), Zutat(food: Benannt(name: ""), unit: nil, amount: 0, note: "", order: 0, is_header: false, no_amount: true),
                     zutat("Für die Soße", header: true)]),
    schritt("Soße", [zutat("Butter"), zutat("Sahne")]),
])
ex.zutatAnlegen(in: 1)
let ergebnis = Ergebnis(recipe: ex, photo: nil, hints: [], tag_info: "")
let sauber = ergebnis.bereinigt.recipe
pruefe(namen(sauber, 0) == ["Mehl", "Für die Soße"], "Export: leere Zutat entfernt, Überschrift bleibt: \(namen(sauber, 0))")
pruefe(sauber.steps[0].ingredients.map(\.order) == [0, 1], "Export: Nummern Schritt 1")
pruefe(sauber.steps[1].ingredients.map(\.order) == [0, 1], "Export: Nummern Schritt 2 (ohne leere Zutat)")
pruefe(namen(sauber, 1) == ["Butter", "Sahne"], "Export: Schritt 2 unverändert: \(namen(sauber, 1))")

// Export als JSON: Zutaten stehen im richtigen Schritt, Felder wie Tandoor sie erwartet
let json = try JSONEncoder().encode([ergebnis.bereinigt])
let objekt = try JSONSerialization.jsonObject(with: json) as? [[String: Any]]
let schritte = (objekt?.first?["recipe"] as? [String: Any])?["steps"] as? [[String: Any]] ?? []
pruefe(schritte.count == 2, "JSON: zwei Schritte")
let zweite = schritte.last?["ingredients"] as? [[String: Any]] ?? []
pruefe(zweite.count == 2 && (zweite.first?["food"] as? [String: Any])?["name"] as? String == "Butter", "JSON: Butter im zweiten Schritt")
pruefe(zweite.allSatisfy { $0["food"] != nil && $0["unit"] != nil }, "JSON: food und unit immer vorhanden")

// Mit einem Pfad als Argument schreibt das Programm ein Beispiel-Rezept als JSON, das die App
// in die Engine gibt (--packen). So lässt sich der ZIP-Export mit verschobenen und neuen Zutaten prüfen.
if let ziel = CommandLine.arguments.dropFirst().first {
    var beispiel = rezept([
        schritt("", [zutat("Mehl"), zutat("Butter"), zutat("Eier")], anweisung: "Mehl und Eier verrühren."),
        schritt("Soße", [], anweisung: "Butter schmelzen."),
        schritt("Ende", [], anweisung: "Servieren."),
    ])
    beispiel.name = "Zutaten-Testrezept"
    let butter = beispiel.steps[0].ingredients[1].id
    beispiel.zutatVerschieben(butter, nach: 1)
    beispiel.steps[1].ingredients.insert(zutat("Für die Soße", header: true), at: 0)
    beispiel.zutatAnlegen(in: 2)
    beispiel.steps[2].ingredients[0].nameText = "Salz"
    beispiel.steps[2].ingredients[0].mengeText = "1"
    beispiel.steps[2].ingredients[0].einheitText = "Prise"
    beispiel.zutatAnlegen(in: 2)   // bleibt leer und fliegt beim Export raus
    let ergebnis = Ergebnis(recipe: beispiel, photo: nil, hints: [], tag_info: "")
    try JSONEncoder().encode([ergebnis.bereinigt]).write(to: URL(fileURLWithPath: ziel))
    print("Beispiel geschrieben: \(ziel)")
}

if fehler == 0 {
    print("Alle \(pruefungen) Prüfungen bestanden.")
} else {
    print("\(fehler) von \(pruefungen) Prüfungen fehlgeschlagen.")
    exit(1)
}
