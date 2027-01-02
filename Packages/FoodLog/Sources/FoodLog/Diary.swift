import Foundation

public enum Meal: String, Codable, CaseIterable, Sendable {
    case breakfast, lunch, dinner, snacks
}

/// What was eaten: the food as it was at that moment, so a later correction never rewrites the past.
public struct FoodEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Local calendar day, `yyyy-MM-dd`.
    public var day: String
    public var meal: Meal
    public var food: Food
    /// Grams, or millilitres for a drink.
    public var amount: Double

    public init(id: UUID = UUID(), day: String, meal: Meal, food: Food, amount: Double) {
        self.id = id
        self.day = day
        self.meal = meal
        self.food = food
        self.amount = amount
    }

    public var nutrients: Nutrients { food.per100 * (amount / 100) }
}

/// Everything the wearer typed in. Saved as one JSON file.
public struct Diary: Codable, Equatable, Sendable {
    public private(set) var entries: [FoodEntry] = []
    /// Foods the wearer made, newest first.
    public private(set) var own: [Food] = []
    public private(set) var favorites: [Food] = []
    public var goal: Goal?

    public init() {}

    // MARK: Reading

    public func entries(on day: String, _ meal: Meal? = nil) -> [FoodEntry] {
        entries.filter { $0.day == day && (meal == nil || $0.meal == meal) }
    }

    public func total(on day: String, _ meal: Meal? = nil) -> Nutrients {
        entries(on: day, meal).reduce(.zero) { $0 + $1.nutrients }
    }

    /// The foods eaten last, each once with its latest amount, newest first. Foods usually eaten at
    /// this meal come before the others.
    public func recent(for meal: Meal, limit: Int = 30) -> [(food: Food, amount: Double)] {
        let newest = entries.enumerated()
            .filter { !Self.isQuick($0.element.food) }
            .sorted { ($0.element.day, $0.offset) > ($1.element.day, $1.offset) }
            .map(\.element)
        var seen = Set<String>()
        return (newest.filter { $0.meal == meal } + newest.filter { $0.meal != meal })
            .filter { seen.insert($0.food.id).inserted }
            .prefix(limit)
            .map { (food: $0.food, amount: $0.amount) }
    }

    /// The wearer's own version of a product, which wins over any database.
    public func own(id: String) -> Food? { own.first { $0.id == id } }

    public func isFavorite(_ food: Food) -> Bool { favorites.contains { $0.id == food.id } }

    // MARK: Changing

    public mutating func save(_ entry: FoodEntry) {
        if let i = entries.firstIndex(where: { $0.id == entry.id }) { entries[i] = entry } else { entries.append(entry) }
    }

    public mutating func removeEntry(_ id: UUID) { entries.removeAll { $0.id == id } }

    private static let quickPrefix = "schnell:"

    /// Calories without a food, for a meal nobody can look up.
    public mutating func quickAdd(name: String, _ nutrients: Nutrients, day: String, meal: Meal) {
        save(FoodEntry(day: day, meal: meal,
                       food: Food(id: Self.quickPrefix + UUID().uuidString, name: name, per100: nutrients), amount: 100))
    }

    public static func isQuick(_ food: Food) -> Bool { food.id.hasPrefix(quickPrefix) }

    /// Adds another day's meal to this one. Returns how many foods were copied.
    @discardableResult
    public mutating func copy(_ meal: Meal, from source: String, to day: String) -> Int {
        let copies = entries(on: source, meal).map { FoodEntry(day: day, meal: meal, food: $0.food, amount: $0.amount) }
        entries += copies
        return copies.count
    }

    /// The last day before `day` on which this meal was logged, within `days` days.
    public func lastDay(with meal: Meal, before day: String) -> String? {
        entries.lazy.filter { $0.meal == meal && $0.day < day }.map(\.day).max()
    }

    public mutating func saveOwn(_ food: Food) {
        own.removeAll { $0.id == food.id }
        own.insert(food, at: 0)
        if let i = favorites.firstIndex(where: { $0.id == food.id }) { favorites[i] = food }
    }

    public mutating func removeOwn(_ id: String) {
        own.removeAll { $0.id == id }
        favorites.removeAll { $0.id == id }
    }

    public mutating func toggleFavorite(_ food: Food) {
        if isFavorite(food) { favorites.removeAll { $0.id == food.id } } else { favorites.insert(food, at: 0) }
    }

    /// Adds what only the other diary has, a copy from another installation for example. Nothing that
    /// exists here changes. Returns how many entries and foods came in.
    @discardableResult
    public mutating func merge(_ other: Diary) -> Int {
        let known = Set(entries.map(\.id))
        let newEntries = other.entries.filter { !known.contains($0.id) }
        let newOwn = other.own.filter { own(id: $0.id) == nil }
        entries += newEntries
        own += newOwn
        favorites += other.favorites.filter { !isFavorite($0) }
        goal = goal ?? other.goal
        return newEntries.count + newOwn.count
    }
}
