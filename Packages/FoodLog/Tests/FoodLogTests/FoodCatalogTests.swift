#if os(macOS) || os(Linux)
import XCTest
@testable import FoodLog

/// Reads a catalog written by the real Tools/build_food_catalog.py, so the two cannot drift apart.
final class FoodCatalogTests: XCTestCase {
    private var folder: URL!
    private var catalog: FoodCatalog!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tools = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Tools")
        let out = folder.appendingPathComponent("foods.sqlite")
        let script = """
        import pathlib, sys
        sys.path.insert(0, sys.argv[1])
        import build_food_catalog as b
        from test_build_food_catalog import row
        rows = [row(code="3017620422003", name="Nuss-Creme", brand="Alpha", kcal="539", fat="30.9", carb="57.5", prot="6.3", scans="5", quantity="400 g"),
                row(code="7610000000018", name="Vollmilch Schokolade", brand="Beta", kcal="540", fat="31", carb="57", prot="7", scans="900", serving="25", quantity="100 g"),
                row(code="0012345678905", name="Süsse Milch", brand="Gamma", scans="3"),
                row(code="7610000000025", name="Milchreis", brand="Alpha", kcal="120", fat="3", carb="19", prot="3.5", scans="800", quantity="200 g")]
        rows += [row(code="", name="", countries="en:france", category="en:x", kcal=str(k)) for k in range(60, 69)]
        header = "\\t".join(b.COLUMNS.values()) + "\\n"
        b.build(iter([header, *rows]), [({"en:x"}, "Milch, nature", "Glas", 200.0, None)], pathlib.Path(sys.argv[2]), 0)
        """
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        python.arguments = ["python3", "-B", "-c", script, tools.path, out.path]
        try python.run()
        python.waitUntilExit()
        XCTAssertEqual(python.terminationStatus, 0)
        catalog = try FoodCatalog(path: out.path)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testBarcode() throws {
        XCTAssertEqual(catalog.productCount, 4)
        let bar = try XCTUnwrap(catalog.food(barcode: 7610000000018))
        XCTAssertEqual(bar, Food(id: "ean:7610000000018", name: "Vollmilch Schokolade", brand: "Beta",
                                 per100: Nutrients(kcal: 540, protein: 7, carbs: 57, fat: 31), portion: 25))
        XCTAssertEqual(try catalog.food(barcode: 12345678905)?.name, "Süsse Milch")
        XCTAssertNil(try catalog.food(barcode: 1))
    }

    func testSearchOrder() throws {
        // Whole word first (basic food, then product), then words that begin like it.
        XCTAssertEqual(try catalog.search("milch").map(\.name), ["Milch, nature", "Süsse Milch", "Milchreis"])
        XCTAssertEqual(try catalog.search("milch", limit: 2).map(\.name), ["Milch, nature", "Süsse Milch"])
        XCTAssertEqual(try catalog.search("milch").first?.id, "basis:Milch, nature")
        XCTAssertEqual(try catalog.search("milch").first?.liquid, true)
    }

    func testSearchIgnoresAccentsCaseAndSpecialCharacters() throws {
        XCTAssertEqual(try catalog.search("SUSSE").map(\.name), ["Süsse Milch"])
        XCTAssertEqual(try catalog.search("süße").map(\.name), ["Süsse Milch"])
        XCTAssertEqual(try catalog.search("alpha nuss").map(\.name), ["Nuss-Creme"])
        XCTAssertEqual(try catalog.search("\"nuss* OR (").map(\.name), [])
        XCTAssertEqual(try catalog.search("  ").map(\.name), [])
    }
}
#endif
