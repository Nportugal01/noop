#if os(iOS)
import Foundation
import AppIntents

/// Save a scale reading that the wearer's Shortcut read from Apple Health, without opening NOOP.
///
/// Unlike the `noop://import-health` link, which any app or web page can open and which therefore asks
/// first, an App Intent runs only from the wearer's own Shortcuts, automations or Siri. So it needs no
/// question, and the iPhone has to be unlocked. It returns text rather than a dialog, which keeps an
/// automation silent.
struct LogWeightIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Weight"
    static var description = IntentDescription(
        "Save a scale reading from Apple Health in NOOP. Use it in an automation to keep your weight up to date.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    // Optional: with no sample in Health yet, the automation ends quietly instead of asking.
    @Parameter(title: "Weight (kg)")
    var weight: Double?

    @Parameter(title: "Measured At")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$weight) kg, measured at \(\.$date)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppModel.saveScaleReading(weightKg: weight, bodyFat: nil, measuredAt: date))
    }
}

/// The body fat twin of `LogWeightIntent`. It is an action of its own because Health keeps the two as separate
/// samples with separate dates: a scale used with socks on writes a weight and no body fat, and the older
/// body fat must then stay on its own day.
struct LogBodyFatIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Body Fat"
    static var description = IntentDescription(
        "Save a scale reading from Apple Health in NOOP. Use it in an automation to keep your body fat up to date.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Body Fat (%)")
    var bodyFat: Double?

    @Parameter(title: "Measured At")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$bodyFat) % body fat, measured at \(\.$date)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await AppModel.saveScaleReading(weightKg: nil, bodyFat: bodyFat, measuredAt: date))
    }
}

enum LogWeightError: Swift.Error, CustomLocalizedStringResourceConvertible {
    case dateMissing, outOfRange, notSaved

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .dateMissing: return "Choose when this was measured. In a Shortcut, use the Start Date of the Health sample."
        case .outOfRange: return "That doesn't look like a scale reading. NOOP expects kilograms and percent."
        case .notSaved: return "NOOP couldn't save the reading. Open NOOP once and try again."
        }
    }
}

extension AppModel {
    /// Checks and writes the reading, then shows it: on the dashboard, the Health screen and in the gym.
    /// Returns the sentence the Shortcut gets as its result.
    static func saveScaleReading(weightKg: Double?, bodyFat: Double?, measuredAt: Date?) async throws -> String {
        let reading: ScaleReading?
        do {
            reading = try ScaleReading(weightKg: weightKg, bodyFat: bodyFat, measuredAt: measuredAt)
        } catch ScaleReading.Problem.dateMissing {
            throw LogWeightError.dateMissing
        } catch {
            throw LogWeightError.outOfRange
        }
        guard let reading else { return String(localized: "No new reading.") }
        // A cold launch can hand the intent its first tick before the model exists.
        for _ in 0..<20 where shared == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
        guard let model = shared, let store = await model.repo.storeHandle() else { throw LogWeightError.notSaved }
        do { try await reading.save(to: store, heightCm: model.profile.heightCm) } catch { throw LogWeightError.notSaved }
        await model.repo.refresh()
        // The metric series sits outside refresh()'s comparison, so the Health screen's cache goes too.
        model.repo.appleHealthCache = nil
        model.repo.appleHealthLoadedSeq = -1
        SunsetGymBridge.current?.requestSync()
        return String(localized: "Saved for \(reading.day).")
    }
}
#endif
