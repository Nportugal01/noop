#if os(iOS)
import FoodLog
import StrandDesign
import SwiftUI

/// Finds a food and puts it into a meal. Stays open, so a whole meal can be entered in one go.
struct FoodAddView: View {
    let day: String
    let meal: Meal

    private struct Pick: Hashable {
        let food: Food
        let amount: Double
        static func == (a: Pick, b: Pick) -> Bool { a.food == b.food && a.amount == b.amount }
        func hash(into hasher: inout Hasher) { hasher.combine(food.id); hasher.combine(amount) }
    }
    private enum Route: Hashable { case amount(Pick), own(barcode: Int64?), quick, scan }
    private enum OnlineState: Equatable { case idle, searching, done, failed }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = FoodStore.shared
    @AppStorage(FoodStore.onlineKey) private var online = false
    @State private var path: [Route] = []
    @State private var text = ""
    @State private var results: [Food] = []
    @State private var onlineState = OnlineState.idle
    @State private var onlineResults: [Food] = []
    @State private var added: String?
    @State private var askOnline = false

    private var typed: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if typed.isEmpty { suggestions } else { found }
                more
            }
            .listStyle(.insetGrouped)
            .foodForm()
            .navigationTitle(german(meal.title))
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: german("Lebensmittel oder Marke"))
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { german("Fertig") } }
                ToolbarItem(placement: .primaryAction) {
                    Button { path.append(.scan) } label: { Image(systemName: "barcode.viewfinder") }
                        .accessibilityLabel(german("Barcode scannen"))
                }
            }
            .navigationDestination(for: Route.self, destination: destination)
            .safeAreaInset(edge: .bottom) { confirmation }
            .alert(german("Online suchen?"), isPresented: $askOnline) {
                Button { online = true; searchOnline() } label: { german("Einschalten") }
                Button(role: .cancel) {} label: { german("Abbrechen") }
            } message: { german(FoodSettingsView.onlineNote) }
        }
        .tint(StrandPalette.accent)
        .task(id: typed) {
            onlineState = .idle
            onlineResults = []
            guard !typed.isEmpty else { results = []; return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let found = await store.search(typed)
            if !Task.isCancelled { results = found }
        }
    }

    // MARK: - Lists

    @ViewBuilder private var suggestions: some View {
        let recent = store.diary.recent(for: meal)
        if !store.diary.favorites.isEmpty {
            Section { ForEach(store.diary.favorites) { row($0, lastAmount($0)) } } header: { german("Favoriten") }
        }
        if !recent.isEmpty {
            Section { ForEach(recent, id: \.food.id) { row($0.food, $0.amount) } } header: { german("Zuletzt gegessen") }
        }
        if !store.diary.own.isEmpty {
            Section { ForEach(store.diary.own) { row($0, lastAmount($0)) } } header: { german("Eigene") }
        }
        if recent.isEmpty && store.diary.favorites.isEmpty && store.diary.own.isEmpty {
            Section {
                german(store.catalog.map { "Tippe oben einen Namen ein oder scanne einen Barcode. \(FoodText.number(Double($0.productCount))) Produkte sind schon auf deinem iPhone." }
                       ?? "In dieser Version fehlt die Lebensmittel-Datenbank. Eigene Lebensmittel und die Online-Suche gehen trotzdem.")
                    .font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary)
                    .listRowBackground(StrandPalette.surfaceRaised)
            }
        }
    }

    @ViewBuilder private var found: some View {
        if !results.isEmpty { Section { ForEach(results) { row($0, lastAmount($0)) } } }
        let new = onlineResults.filter { o in !results.contains { $0.id == o.id } }
        if !new.isEmpty {
            Section { ForEach(new) { row($0, lastAmount($0)) } } header: { german("Online gefunden") }
        }
        Section {
            switch onlineState {
            case .idle: action("Auch online suchen", "globe") { if online { searchOnline() } else { askOnline = true } }
            case .searching:
                HStack { ProgressView(); german("Sucht online …").font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary) }
                    .listRowBackground(StrandPalette.surfaceRaised)
            case .done: if new.isEmpty { note("Online gibt es nichts Weiteres.") }
            case .failed:
                note("Die Online-Suche ist gerade nicht erreichbar.")
                action("Nochmals versuchen", "arrow.clockwise") { searchOnline() }
            }
        } header: { if results.isEmpty && new.isEmpty { german("Nichts auf dem iPhone gefunden") } }
    }

    private var more: some View {
        Section {
            action("Eigenes Lebensmittel erfassen", "square.and.pencil") { path.append(.own(barcode: nil)) }
            action("Nur Kalorien eintragen", "flame") { path.append(.quick) }
        }
    }

    private func row(_ food: Food, _ amount: Double) -> some View {
        HStack(spacing: NoopMetrics.space2) {
            Button { path.append(.amount(Pick(food: food, amount: amount))) } label: { FoodRow(food: food, amount: amount) }
                .buttonStyle(.plain)
            Button { add(FoodEntry(day: day, meal: meal, food: food, amount: amount)) } label: {
                Image(systemName: "plus.circle.fill").font(StrandFont.title2).foregroundStyle(StrandPalette.accent)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(german("\(food.name) direkt hinzufügen"))
        }
        .listRowBackground(StrandPalette.surfaceRaised)
    }

    private func action(_ title: String, _ icon: String, _ work: @escaping () -> Void) -> some View {
        Button(action: work) { Label { german(title) } icon: { Image(systemName: icon) } }
            .foregroundStyle(StrandPalette.accent).font(StrandFont.body)
            .listRowBackground(StrandPalette.surfaceRaised)
    }

    private func note(_ text: String) -> some View {
        german(text).font(StrandFont.body).foregroundStyle(StrandPalette.textSecondary).listRowBackground(StrandPalette.surfaceRaised)
    }

    @ViewBuilder private var confirmation: some View {
        if let added {
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(StrandPalette.statusPositive)
                german(added).font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary).lineLimit(1)
                Spacer(minLength: NoopMetrics.space2)
                german("\(FoodText.number(store.diary.total(on: day, meal).kcal)) kcal")
                    .font(StrandFont.captionNumber).foregroundStyle(StrandPalette.textSecondary)
            }
            .padding(NoopMetrics.space4)
            .background(StrandPalette.surfaceOverlay)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Screens behind

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .amount(let pick):
            FoodAmountView(entry: FoodEntry(day: day, meal: meal, food: pick.food, amount: pick.amount), isNew: true) { entry in
                noteAdded(entry)
                path = []
            }
        case .own(let barcode):
            FoodEditView(food: nil, barcode: barcode) { food in path = [.amount(Pick(food: food, amount: lastAmount(food)))] }
        case .quick: FoodQuickView(day: day, meal: meal) { name in added = "\(name) hinzugefügt"; path = [] }
        case .scan:
            FoodScanView(found: { food in path = [.amount(Pick(food: food, amount: lastAmount(food)))] },
                         create: { barcode in path = [.own(barcode: barcode)] })
        }
    }

    private func add(_ entry: FoodEntry) {
        store.change { $0.save(entry) }
        noteAdded(entry)
    }

    private func noteAdded(_ entry: FoodEntry?) {
        guard let entry else { return }
        added = "\(entry.food.name) hinzugefügt"
        UIAccessibility.post(notification: .announcement, argument: added)
    }

    /// The amount eaten last time, else a usual portion, else 100.
    private func lastAmount(_ food: Food) -> Double {
        store.diary.entries.last { $0.food.id == food.id }?.amount ?? food.portion ?? 100
    }

    private func searchOnline() {
        let question = typed
        guard !question.isEmpty else { return }
        onlineState = .searching
        Task {
            let found = await store.searchOnline(question)
            guard question == typed else { return }
            onlineResults = found ?? []
            onlineState = found == nil ? .failed : .done
        }
    }
}

/// Calories without a food, for a meal nobody can look up.
private struct FoodQuickView: View {
    let day: String
    let meal: Meal
    let done: (String) -> Void
    @State private var name = ""
    @State private var kcal: Double?
    @State private var protein: Double?
    @State private var carbs: Double?
    @State private var fat: Double?

    var body: some View {
        Form {
            Section {
                TextField(text: $name, prompt: german("Zum Beispiel Kantine")) { german("Name") }.font(StrandFont.body)
                FoodNumberField(title: "Kalorien", unit: "kcal", value: $kcal)
                FoodNumberField(title: "Protein", unit: "g", value: $protein)
                FoodNumberField(title: "Kohlenhydrate", unit: "g", value: $carbs)
                FoodNumberField(title: "Fett", unit: "g", value: $fat)
            } footer: { german("Nur die Kalorien sind nötig.") }
            .listRowBackground(StrandPalette.surfaceRaised)
            Button {
                let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Schnelleintrag" : name
                FoodStore.shared.change {
                    $0.quickAdd(name: title, Nutrients(kcal: kcal ?? 0, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0), day: day, meal: meal)
                }
                done(title)
            } label: { german("Hinzufügen") }
                .buttonStyle(NoopButtonStyle(.primary, fullWidth: true))
                .disabled(!((1...10_000).contains(kcal ?? 0)))
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        }
        .foodForm()
        .navigationTitle(german("Nur Kalorien"))
    }
}
#endif
