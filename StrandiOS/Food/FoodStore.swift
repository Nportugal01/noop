#if os(iOS)
import FoodLog
import Foundation
import StrandImport
import WhoopStore

/// The food diary of the "Ernährung" screen: one JSON file beside NOOP's own data, plus the database that
/// comes with the app. The day's totals also go into NOOP's metric series, in the place a nutrition CSV
/// import uses, so Explore, Compare and the Coach know them without any change there.
@MainActor
final class FoodStore: ObservableObject {
    static let shared = FoodStore()

    /// Whether foods missing here may be looked up at Open Food Facts. Off until the wearer turns it on.
    static let onlineKey = "food.online"
    static var online: Bool { UserDefaults.standard.bool(forKey: onlineKey) }

    @Published private(set) var diary = Diary()
    /// Set when the file exists but cannot be read. Nothing is saved then, so it is never overwritten.
    @Published private(set) var unreadable = false
    @Published private(set) var saveFailed = false
    /// Nil in a build made without Tools/fetch_food_catalog.sh.
    let catalog: FoodCatalog?
    weak var repo: Repository?

    private let queue = DispatchQueue(label: "food.diary", qos: .userInitiated)
    private static let source = NutritionCsvImporter.sourceId

    private init() {
        catalog = Bundle.main.url(forResource: "lebensmittel", withExtension: "sqlite", subdirectory: "Katalog")
            .flatMap { try? FoodCatalog(path: $0.path) }
        do {
            let url = try Self.file()
            if FileManager.default.fileExists(atPath: url.path) {
                let data = try Data(contentsOf: url)
                if let saved = try? JSONDecoder().decode(Diary.self, from: data) {
                    diary = saved
                } else {
                    // Damaged: keep it aside and start again. A folder copy can bring the entries back.
                    let aside = url.deletingLastPathComponent()
                        .appendingPathComponent("ernaehrung-defekt-\(Int(Date().timeIntervalSince1970)).json")
                    try FileManager.default.moveItem(at: url, to: aside)
                }
            }
        } catch {
            unreadable = true
            NSLog("Food diary could not be read: \(error)")
        }
    }

    private static func file() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("ernaehrung.json")
    }

    // MARK: - Changing

    /// Applies a change, saves the diary and passes on the totals of every day it touched.
    func change(_ work: (inout Diary) -> Void) {
        guard !unreadable else { return }
        let before = diary
        work(&diary)
        guard diary != before else { return }
        let diary = self.diary
        queue.async {
            var failed = false
            do {
                let data = try JSONEncoder().encode(diary)
                try data.write(to: Self.file(), options: .atomic)
                GymBackup.foodSaved(data)
            } catch {
                failed = true
                NSLog("Food diary could not be saved: \(error)")
            }
            Task { @MainActor [failed] in self.saveFailed = failed }
        }
        let old = Dictionary(grouping: before.entries, by: \.day), new = Dictionary(grouping: diary.entries, by: \.day)
        let days = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }
        Task {
            await publish(days)
            SunsetGymBridge.current?.requestSync()
        }
    }

    private func publish(_ days: Set<String>) async {
        guard !days.isEmpty, let store = await repo?.storeHandle() else { return }
        typealias Key = NutritionCsvImporter.Keys
        do {
            for day in days {
                // Read now, not before the wait: a later change must not be undone by an earlier task.
                if diary.entries(on: day).isEmpty {
                    for key in [Key.caloriesIn, Key.proteinG, Key.carbsG, Key.fatG] {
                        try await store.deleteMetricSeriesPoint(deviceId: Self.source, day: day, key: key)
                    }
                } else {
                    let t = diary.total(on: day)
                    try await store.upsertMetricSeries([
                        MetricPoint(day: day, key: Key.caloriesIn, value: t.kcal.rounded()),
                        MetricPoint(day: day, key: Key.proteinG, value: t.protein.rounded()),
                        MetricPoint(day: day, key: Key.carbsG, value: t.carbs.rounded()),
                        MetricPoint(day: day, key: Key.fatG, value: t.fat.rounded()),
                    ], deviceId: Self.source)
                }
            }
        } catch { NSLog("Food totals could not be stored: \(error)") }
    }

    /// Adds what copies from earlier installations hold and this diary lacks. Returns how much that was.
    func restoreCopies() async -> Int? {
        guard let copies = try? await GymBackup.run({ try GymBackup.foodCopies() }) else { return nil }
        let diaries = copies.compactMap { try? JSONDecoder().decode(Diary.self, from: $0) }
        var added = 0
        change { d in for copy in diaries { added += d.merge(copy) } }
        return added
    }

    // MARK: - Finding

    /// The wearer's own foods first, then the built-in database. An own version replaces the original.
    func search(_ text: String) async -> [Food] {
        let words = text.lowercased().split(separator: " ")
        let own = diary.own.filter { food in
            let name = "\(food.name) \(food.brand)".lowercased()
            return words.allSatisfy { name.contains($0) }
        }
        guard let catalog else { return own }
        let found = await Task.detached { (try? catalog.search(text)) ?? [] }.value
        return own + found.filter { diary.own(id: $0.id) == nil }
    }

    enum Lookup { case found(Food), unknown, notAllowed, failed }

    func lookUp(barcode: Int64) async -> Lookup {
        if let food = diary.own(id: Food.id(barcode: barcode)) { return .found(food) }
        if let food = try? catalog?.food(barcode: barcode) { return .found(food) }
        guard Self.online else { return .notAllowed }
        do {
            let (data, answer) = try await URLSession.shared.data(for: OpenFoodFacts.request(barcode: barcode))
            let status = (answer as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 { return .unknown }
            guard status == 200 else { return .failed }
            return try OpenFoodFacts.product(data).map(Lookup.found) ?? .unknown
        } catch { return .failed }
    }

    /// Nil when Open Food Facts could not be reached.
    func searchOnline(_ text: String) async -> [Food]? {
        guard Self.online,
              let (data, answer) = try? await URLSession.shared.data(for: OpenFoodFacts.request(search: text)),
              (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? OpenFoodFacts.search(data)
    }

    // MARK: - Days

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func day(_ date: Date) -> String { dayFormat.string(from: date) }
    static func date(_ day: String) -> Date? { dayFormat.date(from: day) }

    #if DEBUG
    /// A filled diary for screenshots. Never saved.
    func showExample() {
        func food(_ name: String) -> Food? { (try? catalog?.search(name, limit: 1))?.first }
        var d = Diary()
        d.goal = Goal.suggested(kg: 95, cm: 178, age: 30, sex: "male", activity: .medium, aim: .lose)
        for back in 0..<7 {
            let day = Self.day(Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date())
            let meals: [(Meal, String, Double)] = [
                (.breakfast, "Haferflocken", 70), (.breakfast, "Milch teilentrahmt", 250), (.breakfast, "Banane", 120),
                (.lunch, "Pouletbrust", 180), (.lunch, "Reis gekocht", 220 + Double(back * 30)), (.lunch, "Broccoli", 150),
                (.snacks, "Skyr", 170), (.dinner, "Lasagne", back.isMultiple(of: 2) ? 380 : 250),
            ]
            for (meal, name, amount) in meals where back > 0 || meal != .dinner {
                if let f = food(name) { d.save(FoodEntry(day: day, meal: meal, food: f, amount: amount)) }
            }
        }
        diary = d
    }
    #endif
}

#if DEBUG
import SwiftUI

/// `--demo-screen food…`: the food screens with a made-up week, for screenshots.
struct FoodDemoHost: View {
    enum Part { case day, add, amount, settings }
    let part: Part
    @EnvironmentObject private var profile: ProfileStore
    @State private var ready = false

    var body: some View {
        ZStack {
            if ready {
                switch part {
                case .day: FoodView()
                case .add: FoodAddView(day: FoodStore.day(Date()), meal: .dinner)
                case .amount:
                    if let entry = FoodStore.shared.diary.entries.first { FoodAmountView(entry: entry, isNew: true) { _ in } }
                case .settings: FoodSettingsView(profile: profile)
                }
            }
        }
        .onAppear { FoodStore.shared.showExample(); ready = true }
    }
}
#endif
#endif
