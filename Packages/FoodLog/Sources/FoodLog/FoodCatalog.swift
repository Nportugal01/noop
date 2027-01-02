import Foundation
import GRDB

/// The food database that comes with the app, written by Tools/build_food_catalog.py and only read here.
public final class FoodCatalog: Sendable {
    private let db: DatabaseQueue
    public let productCount: Int

    public init(path: String) throws {
        var config = Configuration()
        config.readonly = true
        db = try DatabaseQueue(path: path, configuration: config)
        productCount = try db.read { try Int.fetchOne($0, sql: "SELECT value FROM info WHERE key = 'products'") ?? 0 }
    }

    public func food(barcode: Int64) throws -> Food? {
        try db.read { try Row.fetchOne($0, sql: "SELECT * FROM food WHERE code = ?", arguments: [barcode]) }.map(Self.food)
    }

    /// Foods holding every word. Whole words come first, then words that only begin like the last one
    /// typed. Inside each group the row id is the order: basic foods, then the most scanned products.
    public func search(_ text: String, limit: Int = 60) throws -> [Food] {
        let words = Self.words(text)
        guard let last = words.last else { return [] }
        let whole = words.map { "\"\($0)\"" }.joined(separator: " AND ")
        let begun = (words.dropLast().map { "\"\($0)\"" } + ["\"\(last)\"*"]).joined(separator: " AND ")
        return try db.read { db in
            let sql = "SELECT rowid FROM foodSearch WHERE foodSearch MATCH ? ORDER BY rowid LIMIT ?"
            var ids = try Int64.fetchAll(db, sql: sql, arguments: [whole, limit])
            let seen = Set(ids)
            ids += try Int64.fetchAll(db, sql: sql, arguments: [begun, limit + ids.count]).filter { !seen.contains($0) }
            return try ids.prefix(limit).compactMap {
                try Row.fetchOne(db, sql: "SELECT * FROM food WHERE id = ?", arguments: [$0]).map(Self.food)
            }
        }
    }

    static func words(_ text: String) -> [String] {
        text.replacingOccurrences(of: "ß", with: "ss").lowercased()
            .split { !$0.isLetter && !$0.isNumber }.prefix(8).map(String.init)
    }

    private static func food(_ r: Row) -> Food {
        let code: Int64? = r["code"]
        let name: String = r["name"]
        return Food(id: code.map(Food.id(barcode:)) ?? "basis:\(name)", name: name, brand: r["brand"],
                    per100: Nutrients(kcal: r["kcal"], protein: r["protein"], carbs: r["carbs"], fat: r["fat"],
                                      sugar: r["sugar"], saturated: r["saturated"], fiber: r["fiber"], salt: r["salt"]),
                    portion: r["portion"], portionName: r["portionName"], liquid: r["liquid"])
    }
}
