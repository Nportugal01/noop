import Foundation

/// The requests to Open Food Facts for what the built-in database lacks, and how their answers are read.
/// A request carries the barcode or the search words and a generic app name, nothing about the wearer.
public enum OpenFoodFacts {
    public static let userAgent = "NoopFoodLog/1.0"
    private static let fields = "code,product_name,product_name_de,brands,quantity,serving_quantity,nutriments"

    public static func request(barcode: Int64) -> URLRequest {
        let code = String(repeating: "0", count: max(0, (barcode < 100_000_000 ? 8 : 13) - String(barcode).count)) + String(barcode)
        return request("https://world.openfoodfacts.org/api/v2/product/\(code)", ["fields": fields])
    }

    public static func request(search text: String) -> URLRequest {
        request("https://search.openfoodfacts.org/search",
                ["q": FoodCatalog.words(text).joined(separator: " "), "langs": "de,fr,it,en", "page_size": "40", "fields": fields])
    }

    private static func request(_ url: String, _ query: [String: String]) -> URLRequest {
        var parts = URLComponents(string: url)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Nil when the product is unknown or its label is incomplete.
    public static func product(_ data: Data) throws -> Food? {
        struct Answer: Decodable { let product: Product? }
        return try JSONDecoder().decode(Answer.self, from: data).product?.food
    }

    public static func search(_ data: Data) throws -> [Food] {
        struct Answer: Decodable { let hits: [Product] }
        var seen = Set<String>()
        return try JSONDecoder().decode(Answer.self, from: data).hits.compactMap(\.food).filter { seen.insert($0.id).inserted }
    }

    /// The data is typed in by people: a number can arrive as text, brands as text or as a list.
    private struct Product: Decodable {
        let food: Food?

        private struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            func text(_ key: String) -> String? {
                let k = Key(stringValue: key)
                let value = (try? c.decode(String.self, forKey: k)) ?? (try? c.decode([String].self, forKey: k))?.first
                let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return trimmed.isEmpty ? nil : trimmed
            }
            let values = try? c.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue: "nutriments"))
            func number(_ key: String, in c: KeyedDecodingContainer<Key>?) -> Double? {
                let k = Key(stringValue: key)
                return (try? c?.decode(Double.self, forKey: k)) ?? (try? c?.decode(String.self, forKey: k)).flatMap(Double.init)
            }
            func per100(_ name: String) -> Double? { number("\(name)_100g", in: values) }
            guard let code = text("code").flatMap(Int64.init), let name = text("product_name_de") ?? text("product_name"),
                  let kcal = per100("energy-kcal") ?? per100("energy-kj").map({ $0 / 4.184 }),
                  let protein = per100("proteins"), let carbs = per100("carbohydrates"), let fat = per100("fat") else {
                food = nil
                return
            }
            let nutrients = Nutrients(kcal: kcal, protein: protein, carbs: carbs, fat: fat, sugar: per100("sugars"),
                                      saturated: per100("saturated-fat"), fiber: per100("fiber"), salt: per100("salt"))
            let quantity = text("quantity")?.lowercased() ?? ""
            let brand = text("brands")?.split(separator: ",").first.map(String.init) ?? ""
            food = nutrients.isPossiblePer100
                ? Food(id: Food.id(barcode: code), name: name.replacingOccurrences(of: "ß", with: "ss"), brand: brand,
                       per100: nutrients, portion: number("serving_quantity", in: c).flatMap { (1...1500).contains($0) ? $0 : nil },
                       liquid: quantity.range(of: #"\d\s*(ml|cl|dl|l)\b"#, options: .regularExpression) != nil)
                : nil
        }
    }
}
