import XCTest
@testable import FoodLog

final class OpenFoodFactsTests: XCTestCase {
    /// Shortened from a real answer of search.openfoodfacts.org on 2027-01-02.
    func testRealAnswer() throws {
        let foods = try OpenFoodFacts.search(Data("""
        {"hits":[{"code":"3017620422003","brands":["xx:ferrero","xx:nutella"],"quantity":"400 g e","nutriments":{
         "energy-kcal_100g":539.0,"energy-kj_100g":2252.0,"fat_100g":30.9,"saturated-fat_100g":10.6,"carbohydrates_100g":57.5,
         "sugars_100g":56.3,"proteins_100g":6.3,"fiber_100g":0.0,"salt_100g":0.107,"sodium_100g":0.0428},
         "product_name":"Nutella","product_name_de":"Nutella","_score":13.690193},
         {"code":"4750702000000001000000","product_name":"Pastel de nata","nutriments":{"energy-kcal_100g":309.0,
         "proteins_100g":4.6,"carbohydrates_100g":46.1,"fat_100g":11.5}}],"aggregations":null,"facets":{},"page":1,"count":2}
        """.utf8))
        XCTAssertEqual(foods, [Food(id: "ean:3017620422003", name: "Nutella", brand: "Ferrero",
                                    per100: Nutrients(kcal: 539, protein: 6.3, carbs: 57.5, fat: 30.9, sugar: 56.3,
                                                      saturated: 10.6, fiber: 0, salt: 0.107))])
    }

    func testIncompleteOrImpossibleProductsAreLeftOut() throws {
        func count(_ nutriments: String) throws -> Int {
            try OpenFoodFacts.search(Data(#"{"hits":[{"code":"1","product_name":"X","nutriments":\#(nutriments)}]}"#.utf8)).count
        }
        XCTAssertEqual(try count(#"{"energy-kcal_100g":"53","proteins_100g":"6","carbohydrates_100g":5,"fat_100g":1}"#), 1)
        XCTAssertEqual(try count(#"{"fat_100g":1}"#), 0)
        XCTAssertEqual(try count(#"{"energy-kcal_100g":5390,"proteins_100g":6,"carbohydrates_100g":5,"fat_100g":3}"#), 0)
        XCTAssertEqual(try OpenFoodFacts.search(Data(#"{"hits":[],"count":0}"#.utf8)), [])
        XCTAssertThrowsError(try OpenFoodFacts.search(Data("<html>".utf8)))
    }

    func testSearchReadsListsSkipsGapsAndDoubles() throws {
        let hit = #"{"code":"7610000000001","product_name":"Cola","brands":["Marke","B"],"quantity":"1,5 L","nutriments":{"energy-kj_100g":184.1,"proteins_100g":0,"carbohydrates_100g":11,"fat_100g":0}}"#
        let foods = try OpenFoodFacts.search(Data(#"{"hits":[\#(hit),{"code":"2","product_name":null},\#(hit)],"count":3}"#.utf8))
        XCTAssertEqual(foods.map(\.brand), ["Marke"])
        XCTAssertEqual(foods.first?.per100.kcal ?? 0, 44, accuracy: 0.01)
        XCTAssertEqual(foods.first?.liquid, true)
    }

    func testRequestsCarryOnlyTheQuestion() {
        func question(_ request: URLRequest) -> String? {
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
        }
        XCTAssertEqual(question(OpenFoodFacts.request(barcode: 12345678905)), "code:\"0012345678905\"")
        XCTAssertEqual(question(OpenFoodFacts.request(barcode: 76123459)), "code:\"76123459\"")
        let search = OpenFoodFacts.request(search: "Gruyère  \"mild\" & süss")
        XCTAssertEqual(question(search), "gruyère mild süss")
        XCTAssertEqual(search.value(forHTTPHeaderField: "User-Agent"), "NoopFoodLog/1.0")
    }
}
