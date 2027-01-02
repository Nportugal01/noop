#if os(iOS)
import FoodLog
import StrandDesign
import SwiftUI

/// The day's goal, the online lookup and bringing back an earlier diary.
struct FoodSettingsView: View {
    static let onlineNote = "Die App fragt dann bei Open Food Facts nach, einer freien Datenbank mit fast 5 Millionen Produkten. Dorthin geht nur der Suchtext oder der Barcode, nie dein Tagebuch."

    let profile: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = FoodStore.shared
    @AppStorage(FoodStore.onlineKey) private var online = false
    @AppStorage("food.aim") private var aimRaw = Goal.Aim.lose.rawValue
    @AppStorage("food.activity") private var activityRaw = Goal.Activity.medium.rawValue
    @State private var weight: Double?
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?
    @State private var message: String?

    private var suggestion: Goal? {
        guard let weight, (30...300).contains(weight), profile.heightCm > 100 else { return nil }
        return Goal.suggested(kg: weight, cm: profile.heightCm, age: profile.age, sex: profile.sex,
                              activity: Goal.Activity(rawValue: activityRaw) ?? .medium, aim: Goal.Aim(rawValue: aimRaw) ?? .lose)
    }

    private var goal: Goal? {
        guard let kcal, let protein, let carbs, let fat, (800...8000).contains(kcal) else { return nil }
        return Goal(kcal: kcal, protein: protein, carbs: carbs, fat: fat)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(selection: $aimRaw) {
                        german("Fett verlieren").tag(Goal.Aim.lose.rawValue)
                        german("Gewicht halten").tag(Goal.Aim.keep.rawValue)
                        german("Zunehmen").tag(Goal.Aim.gain.rawValue)
                    } label: { german("Ziel").font(StrandFont.body) }
                    Picker(selection: $activityRaw) {
                        german("Viel Sitzen, wenig Sport").tag(Goal.Activity.low.rawValue)
                        german("3 bis 5 Trainings pro Woche").tag(Goal.Activity.medium.rawValue)
                        german("Körperliche Arbeit und Sport").tag(Goal.Activity.high.rawValue)
                    } label: { german("Alltag").font(StrandFont.body) }
                    FoodNumberField(title: "Gewicht", unit: "kg", value: $weight)
                    Button { if let suggestion { show(suggestion) } } label: {
                        german(suggestion.map { "Vorschlag übernehmen: \(FoodText.number($0.kcal)) kcal" } ?? "Trag zuerst dein Gewicht ein").font(StrandFont.body)
                    }
                    .disabled(suggestion == nil)
                } header: { german("Vorschlag berechnen") } footer: {
                    german("Grösse (\(FoodText.number(profile.heightCm)) cm), Alter (\(profile.age)) und Geschlecht kommen aus deinem NOOP-Profil. Der Vorschlag ist ein Startwert. Schau nach zwei bis drei Wochen auf dein Gewicht und passe ihn an.")
                }
                .listRowBackground(StrandPalette.surfaceRaised)

                Section {
                    FoodNumberField(title: "Kalorien", unit: "kcal", value: $kcal)
                    FoodNumberField(title: "Protein", unit: "g", value: $protein)
                    FoodNumberField(title: "Kohlenhydrate", unit: "g", value: $carbs)
                    FoodNumberField(title: "Fett", unit: "g", value: $fat)
                } header: { german("Dein Tagesziel") } footer: {
                    german("Das Gym nimmt dein Protein-Ziel von hier. Erreichst du es im Tagebuch, hakt es den Punkt von selbst ab.")
                }
                .listRowBackground(StrandPalette.surfaceRaised)

                Button {
                    store.change { $0.goal = goal }
                    dismiss()
                } label: { german("Ziel speichern") }
                    .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                    .disabled(goal == nil)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())

                Section {
                    Toggle(isOn: $online) { german("Online nachschlagen").font(StrandFont.body) }
                } footer: { german(Self.onlineNote) }
                .listRowBackground(StrandPalette.surfaceRaised)

                Section {
                    Button { restore() } label: { german("Tagebuch aus dem Sicherungs-Ordner holen").font(StrandFont.body) }
                } footer: {
                    german(message ?? (GymBackup.hasFolder
                        ? "Jede Änderung wird in den Ordner kopiert, den du unter Mehr > Gym-Daten gewählt hast."
                        : "Wähle unter Mehr > Gym-Daten einen Ordner, zum Beispiel in iCloud Drive. Dann bleibt dein Tagebuch auch erhalten, wenn du die App löschst."))
                }
                .listRowBackground(StrandPalette.surfaceRaised)
                Section { FoodCredit() }.listRowBackground(Color.clear)
            }
            .foodForm()
            .navigationTitle(german("Ziel und Einstellungen"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { german("Schliessen") } } }
        }
        .onAppear {
            weight = Self.latestWeight() ?? (profile.weightKg > 0 ? profile.weightKg : nil)
            if let goal = store.diary.goal ?? suggestion { show(goal) }
        }
    }

    private func show(_ goal: Goal) {
        kcal = goal.kcal
        protein = goal.protein
        carbs = goal.carbs
        fat = goal.fat
    }

    private func restore() {
        Task {
            switch await store.restoreCopies() {
            case nil: message = "Der Ordner ist nicht erreichbar. Wähle ihn unter Mehr > Gym-Daten neu."
            case 0?: message = "Im Ordner liegt nichts, was hier fehlt."
            case let n?: message = "\(n) Einträge geholt."
            }
        }
    }

    /// The newest weight in the game, which also takes over Apple Health's. NOOP's profile can be older.
    private static func latestWeight() -> Double? {
        guard let text = SunsetGymBridge.savedState(),
              let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let measures = root["meas"] as? [String: [String: Any]] else { return nil }
        return measures.sorted { $0.key > $1.key }.lazy.compactMap { ($0.value["w"] as? NSNumber)?.doubleValue }.first { $0 > 30 }
    }
}
#endif
