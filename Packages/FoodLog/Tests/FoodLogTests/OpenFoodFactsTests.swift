import XCTest
@testable import FoodLog

final class OpenFoodFactsTests: XCTestCase {
    func testProductAsDocumented() throws {
        let food = try OpenFoodFacts.product(Data("""
        {"code":"3017624010701","product":{"code":"3017624010701","product_name":"Nutella","brands":"Nutella,Ferrero",
         "quantity":"400 g","serving_quantity":"15","nutriments":{"energy-kcal_100g":539,"proteins_100g":"6.3",
         "carbohydrates_100g":57.5,"fat_100g":30.9,"sugars_100g":56.3}},"status":1}
        """.utf8))
        XCTAssertEqual(food, Food(id: "ean:3017624010701", name: "Nutella", brand: "Nutella",
                                  per100: Nutrients(kcal: 539, protein: 6.3, carbs: 57.5, fat: 30.9, sugar: 56.3), portion: 15))
    }

    func testUnknownOrIncompleteProductIsNil() throws {
        XCTAssertNil(try OpenFoodFacts.product(Data(#"{"code":"1","status":0,"status_verbose":"product not found"}"#.utf8)))
        XCTAssertNil(try OpenFoodFacts.product(Data(#"{"product":{"code":"1","product_name":"X","nutriments":{"fat_100g":1}}}"#.utf8)))
        XCTAssertNil(try OpenFoodFacts.product(Data("""
        {"product":{"code":"1","product_name":"X","nutriments":{"energy-kcal_100g":5390,"proteins_100g":6,"carbohydrates_100g":5,"fat_100g":3}}}
        """.utf8)))
        XCTAssertThrowsError(try OpenFoodFacts.product(Data("<html>".utf8)))
    }

    func testSearchReadsListsSkipsGapsAndDoubles() throws {
        let hit = #"{"code":"7610000000001","product_name":"Cola","brands":["Marke","B"],"quantity":"1,5 L","nutriments":{"energy-kj_100g":184.1,"proteins_100g":0,"carbohydrates_100g":11,"fat_100g":0}}"#
        let foods = try OpenFoodFacts.search(Data(#"{"hits":[\#(hit),{"code":"2","product_name":null},\#(hit)],"count":3}"#.utf8))
        XCTAssertEqual(foods.map(\.brand), ["Marke"])
        XCTAssertEqual(foods.first?.per100.kcal ?? 0, 44, accuracy: 0.01)
        XCTAssertEqual(foods.first?.liquid, true)
    }

    func testRequestsCarryOnlyTheQuestion() {
        let product = OpenFoodFacts.request(barcode: 12345678905)
        XCTAssertEqual(product.url?.path, "/api/v2/product/0012345678905")
        XCTAssertEqual(OpenFoodFacts.request(barcode: 76123459).url?.lastPathComponent, "76123459")
        let search = OpenFoodFacts.request(search: "Gruyère  \"mild\" & süss")
        XCTAssertEqual(URLComponents(url: search.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value,
                       "gruyère mild süss")
        XCTAssertEqual(search.value(forHTTPHeaderField: "User-Agent"), "NoopFoodLog/1.0")
    }
}
