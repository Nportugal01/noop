#if os(iOS)
import FoodLog
import StrandDesign
import SwiftUI

/// How much of a food: typed in, or as a number of portions. Also changes or deletes an existing entry.
struct FoodAmountView: View {
    @State var entry: FoodEntry
    let isNew: Bool
    /// The saved entry, or nil when it was deleted or nothing changed.
    let done: (FoodEntry?) -> Void

    @ObservedObject private var store = FoodStore.shared
    @State private var amount: Double?
    @State private var correcting = false

    init(entry: FoodEntry, isNew: Bool, done: @escaping (FoodEntry?) -> Void) {
        _entry = State(initialValue: entry)
        _amount = State(initialValue: entry.amount)
        self.isNew = isNew
        self.done = done
    }

    private var quick: Bool { Diary.isQuick(entry.food) }
    private var valid: Double? { amount.flatMap { (0.1...5000).contains($0) ? $0 : nil } }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    Text(verbatim: entry.food.name).font(StrandFont.title2).foregroundStyle(StrandPalette.textPrimary)
                    if !entry.food.brand.isEmpty {
                        Text(verbatim: entry.food.brand).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                if !quick {
                    FoodNumberField(title: "Menge", unit: entry.food.unit, value: $amount)
                    shortcuts
                }
                Picker(selection: $entry.meal) {
                    ForEach(Meal.allCases, id: \.self) { german($0.title).tag($0) }
                } label: { german("Mahlzeit").font(StrandFont.body) }
            }
            .listRowBackground(StrandPalette.surfaceRaised)

            Section { values } header: { german(quick ? "Werte" : "Werte für diese Menge") }
                .listRowBackground(StrandPalette.surfaceRaised)

            Button { save() } label: { german(isNew ? "Hinzufügen" : "Speichern") }
                .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                .disabled(valid == nil)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())

            Section {
                if !quick {
                    Button { correcting = true } label: { Label { german("Werte korrigieren") } icon: { Image(systemName: "pencil") } }
                }
                if !isNew {
                    Button(role: .destructive) {
                        store.change { $0.removeEntry(entry.id) }
                        done(nil)
                    } label: { Label { german("Eintrag löschen") } icon: { Image(systemName: "trash") } }
                }
            }
            .listRowBackground(StrandPalette.surfaceRaised)
        }
        .foodForm()
        .navigationTitle(german(isNew ? "Menge" : "Eintrag"))
        .toolbar {
            if !quick {
                ToolbarItem(placement: .primaryAction) {
                    let on = store.diary.isFavorite(entry.food)
                    Button { store.change { $0.toggleFavorite(entry.food) } } label: { Image(systemName: on ? "star.fill" : "star") }
                        .accessibilityLabel(german(on ? "Aus den Favoriten nehmen" : "Zu den Favoriten"))
                }
            }
            if !isNew { ToolbarItem(placement: .cancellationAction) { Button { done(nil) } label: { german("Abbrechen") } } }
        }
        .navigationDestination(isPresented: $correcting) {
            FoodEditView(food: entry.food, barcode: nil) { entry.food = $0; correcting = false }
        }
    }

    private var shortcuts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopMetrics.space2) {
                if let portion = entry.food.portion {
                    let name = entry.food.portionName ?? "Portion"
                    ForEach([0.5, 1, 2, 3], id: \.self) { n in chip("\(n == 0.5 ? "½" : FoodText.number(n)) × \(name)", portion * n) }
                }
                chip("100 \(entry.food.unit)", 100)
            }
        }
    }

    private func chip(_ title: String, _ value: Double) -> some View {
        Button { amount = value } label: {
            german(title).font(StrandFont.subhead)
                .foregroundStyle(amount == value ? StrandPalette.accent : StrandPalette.textPrimary)
                .padding(.horizontal, NoopMetrics.space3).frame(minHeight: 44)
                .background(Capsule().fill(StrandPalette.surfaceInset))
                .overlay(Capsule().strokeBorder(amount == value ? StrandPalette.accent : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(amount == value ? .isSelected : [])
    }

    @ViewBuilder private var values: some View {
        let n = entry.food.per100 * ((valid ?? 0) / 100)
        value("Kalorien", n.kcal, "kcal", digits: 0)
        value("Protein", n.protein)
        value("Kohlenhydrate", n.carbs)
        if let sugar = n.sugar { value("davon Zucker", sugar) }
        value("Fett", n.fat)
        if let saturated = n.saturated { value("davon gesättigt", saturated) }
        if let fiber = n.fiber { value("Nahrungsfasern", fiber) }
        if let salt = n.salt { value("Salz", salt) }
    }

    private func value(_ name: String, _ value: Double, _ unit: String = "g", digits: Int = 1) -> some View {
        HStack {
            german(name).font(StrandFont.body)
                .foregroundStyle(name.hasPrefix("davon") ? StrandPalette.textSecondary : StrandPalette.textPrimary)
            Spacer()
            german("\(FoodText.number(value, digits: digits)) \(unit)").font(StrandFont.bodyNumber).foregroundStyle(StrandPalette.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private func save() {
        guard let valid else { return }
        entry.amount = valid
        let entry = self.entry
        store.change { $0.save(entry) }
        done(entry)
    }
}

/// Makes a food, or corrects one. A corrected product keeps its barcode, so the next scan finds this version.
struct FoodEditView: View {
    let food: Food?
    let barcode: Int64?
    let done: (Food) -> Void

    @State private var name: String
    @State private var brand: String
    @State private var liquid: Bool
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?
    @State private var portion: Double?

    init(food: Food?, barcode: Int64?, done: @escaping (Food) -> Void) {
        self.food = food
        self.barcode = barcode
        self.done = done
        _name = State(initialValue: food?.name ?? "")
        _brand = State(initialValue: food?.brand ?? "")
        _liquid = State(initialValue: food?.liquid ?? false)
        _kcal = State(initialValue: food?.per100.kcal)
        _protein = State(initialValue: food?.per100.protein)
        _carbs = State(initialValue: food?.per100.carbs)
        _fat = State(initialValue: food?.per100.fat)
        _portion = State(initialValue: food?.portion)
    }

    private var per100: Nutrients? {
        guard let kcal, let protein, let carbs, let fat else { return nil }
        var n = food?.per100 ?? .zero
        n.kcal = kcal
        n.protein = protein
        n.carbs = carbs
        n.fat = fat
        return n
    }

    private var problem: String? {
        guard let n = per100 else { return nil }
        if !n.isPossiblePer100 { return "So viel passt nicht in 100 \(liquid ? "ml" : "g"). Prüfe die Zahlen." }
        let expected = n.protein * 4 + n.carbs * 4 + n.fat * 9
        if abs(expected - n.kcal) > max(40, n.kcal * 0.3) {
            return "Aus Protein, Kohlenhydraten und Fett ergeben sich etwa \(FoodText.number(expected)) kcal. Stimmen die Zahlen? Speichern geht trotzdem."
        }
        return nil
    }

    var body: some View {
        Form {
            Section {
                TextField(text: $name, prompt: german("Name")) { german("Name") }.font(StrandFont.body)
                TextField(text: $brand, prompt: german("Marke, freiwillig")) { german("Marke") }.font(StrandFont.body)
                Toggle(isOn: $liquid) { german("Getränk, Angaben pro 100 ml").font(StrandFont.body) }
            }
            .listRowBackground(StrandPalette.surfaceRaised)
            Section {
                FoodNumberField(title: "Kalorien", unit: "kcal", value: $kcal)
                FoodNumberField(title: "Protein", unit: "g", value: $protein)
                FoodNumberField(title: "Kohlenhydrate", unit: "g", value: $carbs)
                FoodNumberField(title: "Fett", unit: "g", value: $fat)
            } header: { german("Pro 100 \(liquid ? "ml" : "g")") } footer: {
                if let problem { german(problem).foregroundStyle(StrandPalette.statusWarning) }
            }
            .listRowBackground(StrandPalette.surfaceRaised)
            Section {
                FoodNumberField(title: food?.portionName ?? "Eine Portion", unit: liquid ? "ml" : "g", value: $portion)
            } footer: { german("Freiwillig, für das schnelle Eintragen.") }
            .listRowBackground(StrandPalette.surfaceRaised)
            Button { save() } label: { german("Speichern") }
                .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || per100?.isPossiblePer100 != true)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
        .foodForm()
        .navigationTitle(german(food == nil ? "Eigenes Lebensmittel" : "Werte korrigieren"))
    }

    private func save() {
        guard let per100 else { return }
        let id = food?.id ?? barcode.map(Food.id(barcode:)) ?? Food.newOwnID()
        let new = Food(id: id, name: name.trimmingCharacters(in: .whitespaces), brand: brand.trimmingCharacters(in: .whitespaces),
                       per100: per100, portion: portion.flatMap { $0 > 0 ? $0 : nil }, portionName: food?.portionName, liquid: liquid)
        FoodStore.shared.change { $0.saveOwn(new) }
        done(new)
    }
}
#endif
