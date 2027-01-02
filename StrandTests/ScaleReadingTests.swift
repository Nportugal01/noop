import XCTest
import WhoopStore
@testable import Strand

final class ScaleReadingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_880_400)

    func testNothingToSaveIsNotAnError() throws {
        XCTAssertNil(try ScaleReading(weightKg: nil, bodyFat: nil, measuredAt: nil, now: now))
    }

    func testKeepsTheDayItWasMeasured() throws {
        let measured = now.addingTimeInterval(-3 * 86_400)
        let reading = try XCTUnwrap(try ScaleReading(weightKg: 94.3, bodyFat: 0.27, measuredAt: measured, now: now))
        XCTAssertEqual(reading.day, Repository.localDayKey(measured))
        XCTAssertEqual(reading.weightKg, 94.3)
        XCTAssertEqual(try XCTUnwrap(reading.bodyFatPct), 27, accuracy: 1e-9)
    }

    func testRefusesAValueWithoutItsDate() {
        XCTAssertThrowsError(try ScaleReading(weightKg: 94.3, bodyFat: nil, measuredAt: nil, now: now)) {
            XCTAssertEqual($0 as? ScaleReading.Problem, .dateMissing)
        }
    }

    func testRefusesImplausibleValues() {
        let bad: [(Double?, Double?, Date)] = [
            (0, nil, now), (.nan, nil, now), (94_300, nil, now), (nil, 95, now), (nil, 0, now),
            (94.3, nil, now.addingTimeInterval(86_400)),
        ]
        for (kg, fat, at) in bad {
            XCTAssertThrowsError(try ScaleReading(weightKg: kg, bodyFat: fat, measuredAt: at, now: now)) {
                XCTAssertEqual($0 as? ScaleReading.Problem, .outOfRange)
            }
        }
    }

    func testSavesUnderAppleHealth() async throws {
        let store = try await WhoopStore.inMemory()
        let reading = try XCTUnwrap(try ScaleReading(weightKg: 94.3, bodyFat: 27, measuredAt: now, now: now))
        try await reading.save(to: store, heightCm: 178)
        let points = try await store.metricSeries(deviceId: "apple-health", key: "weight",
                                                  from: reading.day, to: reading.day)
        XCTAssertEqual(points.map(\.value), [94.3])
    }
}
