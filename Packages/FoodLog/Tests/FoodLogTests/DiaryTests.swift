import XCTest
@testable import FoodLog

final class DiaryTests: XCTestCase {
    private let oats = Food(id: "basis:Haferflocken", name: "Haferflocken",
                            per100: Nutrients(kcal: 372, protein: 13, carbs: 59, fat: 7, fiber: 10), portion: 50)
    private let milk = Food(id: "ean:7610000000001", name: "Milch",
                            per100: Nutrients(kcal: 64, protein: 3.3, carbs: 4.8, fat: 3.6), portion: 200, liquid: true)

    func testTotalsAddUpPerMealAndDay() {
        var d = Diary()
        d.save(FoodEntry(day: "2027-01-02", meal: .breakfast, food: oats, amount: 50))
        d.save(FoodEntry(day: "2027-01-02", meal: .breakfast, food: milk, amount: 200))
        d.save(FoodEntry(day: "2027-01-02", meal: .snacks, food: milk, amount: 100))
        d.save(FoodEntry(day: "2027-01-01", meal: .snacks, food: milk, amount: 100))
        XCTAssertEqual(d.total(on: "2027-01-02", .breakfast).kcal, 314, accuracy: 0.001)
        XCTAssertEqual(d.total(on: "2027-01-02").kcal, 378, accuracy: 0.001)
        XCTAssertEqual(d.total(on: "2027-01-02").protein, 16.4, accuracy: 0.001)
        XCTAssertEqual(d.total(on: "2027-01-02").fiber ?? 0, 5, accuracy: 0.001)
        XCTAssertNil(d.total(on: "2027-01-02").salt)
    }

    func testSavingAnEntryAgainChangesItInsteadOfAddingOne() {
        var d = Diary()
        var e = FoodEntry(day: "2027-01-02", meal: .lunch, food: oats, amount: 50)
        d.save(e)
        e.amount = 80
        d.save(e)
        XCTAssertEqual(d.entries.map(\.amount), [80])
    }

    func testCorrectingAFoodLeavesThePastAlone() {
        var d = Diary()
        d.save(FoodEntry(day: "2027-01-01", meal: .lunch, food: milk, amount: 100))
        d.toggleFavorite(milk)
        var fixed = milk
        fixed.per100.kcal = 47
        d.saveOwn(fixed)
        XCTAssertEqual(d.total(on: "2027-01-01").kcal, 64, accuracy: 0.001)
        XCTAssertEqual(d.own(id: milk.id)?.per100.kcal, 47)
        XCTAssertEqual(d.favorites.first?.per100.kcal, 47)
    }

    func testRecentPutsThisMealFirstAndSkipsQuickEntries() {
        var d = Diary()
        d.save(FoodEntry(day: "2027-01-01", meal: .breakfast, food: oats, amount: 40))
        d.save(FoodEntry(day: "2027-01-02", meal: .breakfast, food: oats, amount: 60))
        d.save(FoodEntry(day: "2027-01-02", meal: .dinner, food: milk, amount: 200))
        d.quickAdd(name: "Kantine", Nutrients(kcal: 700, protein: 0, carbs: 0, fat: 0), day: "2027-01-02", meal: .breakfast)
        XCTAssertEqual(d.recent(for: .breakfast).map(\.food.id), [oats.id, milk.id])
        XCTAssertEqual(d.recent(for: .breakfast).first?.amount, 60)
        XCTAssertEqual(d.recent(for: .dinner, limit: 1).map(\.food.id), [milk.id])
    }

    func testCopyingAMeal() {
        var d = Diary()
        d.save(FoodEntry(day: "2026-12-30", meal: .breakfast, food: oats, amount: 50))
        XCTAssertEqual(d.lastDay(with: .breakfast, before: "2027-01-02"), "2026-12-30")
        XCTAssertNil(d.lastDay(with: .lunch, before: "2027-01-02"))
        XCTAssertEqual(d.copy(.breakfast, from: "2026-12-30", to: "2027-01-02"), 1)
        XCTAssertEqual(d.total(on: "2027-01-02").kcal, 186, accuracy: 0.001)
        XCTAssertEqual(Set(d.entries.map(\.id)).count, 2)
    }

    func testMergeBringsBackWhatIsMissingAndNothingTwice() throws {
        var old = Diary()
        old.save(FoodEntry(day: "2027-01-01", meal: .lunch, food: milk, amount: 100))
        old.saveOwn(oats)
        old.goal = Goal(kcal: 2000, protein: 120, carbs: 200, fat: 70)
        let copy = try JSONDecoder().decode(Diary.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(copy, old)
        var new = Diary()
        new.save(FoodEntry(day: "2027-01-02", meal: .lunch, food: milk, amount: 100))
        XCTAssertEqual(new.merge(copy), 2)
        XCTAssertEqual(new.merge(copy), 0)
        XCTAssertEqual(new.entries.count, 2)
        XCTAssertEqual(new.goal, old.goal)
    }

    func testSuggestedGoal() {
        let g = Goal.suggested(kg: 95, cm: 178, age: 30, sex: "male", activity: .medium, aim: .lose)
        // Resting 950 + 1112.5 - 150 + 5 = 1917.5; times 1.6 times 0.85 = 2607.8.
        XCTAssertEqual(g.kcal, 2610)
        XCTAssertEqual(g.protein, 135)   // counted at BMI 27: 85.5 kg
        XCTAssertEqual(g.protein * 4 + g.carbs * 4 + g.fat * 9, g.kcal, accuracy: 9)
        XCTAssertEqual(Goal.suggested(kg: 70, cm: 175, age: 16, sex: "male", activity: .low, aim: .lose),
                       Goal.suggested(kg: 70, cm: 175, age: 16, sex: "male", activity: .low, aim: .keep))
    }

    func testBarcode() {
        XCTAssertEqual(Barcode.parse("3017620422003"), 3017620422003)
        XCTAssertEqual(Barcode.parse(" 012345678905 "), 12345678905)
        XCTAssertEqual(Barcode.parse("0012345678905"), 12345678905)
        XCTAssertNil(Barcode.parse("3017620422004"))
        XCTAssertNil(Barcode.parse("12345"))
        XCTAssertNil(Barcode.parse("00000000"))
        XCTAssertNil(Barcode.parse("https://a.ch/12"))
    }
}
