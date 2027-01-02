import Foundation
import WhoopStore

/// One reading of a body scale, handed over by the wearer's own Shortcut (`LogWeightIntent` and `LogBodyFatIntent` on iOS).
///
/// A free signing identity cannot carry the HealthKit entitlement, so NOOP cannot read the weight itself.
/// This is the checked form of what the Shortcut sends: a value only gets in with the day it was measured,
/// so running the Shortcut again with an old sample rewrites the old day and never invents a new one.
struct ScaleReading: Equatable {
    enum Problem: Error, Equatable { case dateMissing, outOfRange }

    let day: String
    let weightKg: Double?
    let bodyFatPct: Double?

    /// Nil when there is nothing to save, which is normal: Health may hold no sample yet.
    init?(weightKg: Double?, bodyFat: Double?, measuredAt: Date?, now: Date = Date()) throws {
        guard weightKg != nil || bodyFat != nil else { return nil }
        guard let measuredAt else { throw Problem.dateMissing }
        // Health stores body fat as a fraction (0.22), a person or a scale says 22.
        let percent = bodyFat.map { $0 <= 1 ? $0 * 100 : $0 }
        guard weightKg.map((25...400).contains) ?? true,
              percent.map((3...70).contains) ?? true,
              measuredAt <= now.addingTimeInterval(300) else { throw Problem.outOfRange }
        day = Repository.localDayKey(measuredAt)
        self.weightKg = weightKg
        bodyFatPct = percent
    }

    /// Saved under the Apple Health source, never the strap's, like every other Health import.
    func save(to store: WhoopStore, heightCm: Double?) async throws {
        try await store.upsertBodyMeasurement(day: day, weightKg: weightKg, bodyFatPct: bodyFatPct,
                                              heightCm: heightCm, deviceId: ShortcutHealthImport.targetSource)
    }
}
