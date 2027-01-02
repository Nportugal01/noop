import Foundation

/// Energy and nutrients of an amount of food. The optional ones are missing on many labels.
public struct Nutrients: Codable, Equatable, Sendable {
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double
    public var sugar: Double?
    public var saturated: Double?
    public var fiber: Double?
    public var salt: Double?

    public static let zero = Nutrients(kcal: 0, protein: 0, carbs: 0, fat: 0)

    public init(kcal: Double, protein: Double, carbs: Double, fat: Double, sugar: Double? = nil,
                saturated: Double? = nil, fiber: Double? = nil, salt: Double? = nil) {
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
        self.sugar = sugar
        self.saturated = saturated
        self.fiber = fiber
        self.salt = salt
    }

    public static func * (n: Nutrients, factor: Double) -> Nutrients {
        Nutrients(kcal: n.kcal * factor, protein: n.protein * factor, carbs: n.carbs * factor, fat: n.fat * factor,
                  sugar: n.sugar.map { $0 * factor }, saturated: n.saturated.map { $0 * factor },
                  fiber: n.fiber.map { $0 * factor }, salt: n.salt.map { $0 * factor })
    }

    /// A value missing on one side counts as zero, so a sum of optional values is a lower bound.
    public static func + (a: Nutrients, b: Nutrients) -> Nutrients {
        func sum(_ x: Double?, _ y: Double?) -> Double? { x == nil && y == nil ? nil : (x ?? 0) + (y ?? 0) }
        return Nutrients(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs,
                         fat: a.fat + b.fat, sugar: sum(a.sugar, b.sugar), saturated: sum(a.saturated, b.saturated),
                         fiber: sum(a.fiber, b.fiber), salt: sum(a.salt, b.salt))
    }

    /// Whether 100 g of anything can hold these values.
    public var isPossiblePer100: Bool {
        let all = [kcal, protein, carbs, fat] + [sugar, saturated, fiber, salt].compactMap { $0 }
        return all.allSatisfy { $0.isFinite && $0 >= 0 } && kcal <= 930 && protein + carbs + fat <= 105
    }
}

/// One food with its values per 100 g, or per 100 ml when it is a drink.
public struct Food: Codable, Equatable, Identifiable, Sendable {
    /// `ean:<number>` for a product, `basis:<name>` for a basic food, `eigen:<uuid>` for the wearer's own.
    public var id: String
    public var name: String
    public var brand: String
    public var per100: Nutrients
    /// A usual amount in grams or millilitres, and what it is called.
    public var portion: Double?
    public var portionName: String?
    public var liquid: Bool

    public init(id: String, name: String, brand: String = "", per100: Nutrients, portion: Double? = nil,
                portionName: String? = nil, liquid: Bool = false) {
        self.id = id
        self.name = name
        self.brand = brand
        self.per100 = per100
        self.portion = portion
        self.portionName = portionName
        self.liquid = liquid
    }

    public static func id(barcode: Int64) -> String { "ean:\(barcode)" }
    public static func newOwnID() -> String { "eigen:\(UUID().uuidString)" }

    public var unit: String { liquid ? "ml" : "g" }
}

/// The number printed under a barcode. Leading zeros carry no meaning, so a number is enough to compare.
public enum Barcode {
    /// Nil when this is not an EAN-8, UPC-A, EAN-13 or GTIN-14 with a correct check digit.
    public static func parse(_ text: String) -> Int64? {
        let digits = text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map { Int($0.value) - 48 }
        guard [8, 12, 13, 14].contains(digits.count), digits.allSatisfy({ (0...9).contains($0) }) else { return nil }
        // From the right, the check digit itself first: weights 1, 3, 1, 3 …
        let sum = digits.reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 1 : 3) }
        guard sum.isMultiple(of: 10), sum > 0 else { return nil }
        return digits.reduce(Int64(0)) { $0 * 10 + Int64($1) }
    }
}
